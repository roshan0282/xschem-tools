# Proposal for klayout-tools: batch PVT runs from a testbench, and their results file (contract 0.8.0)

Status: **proposal**, written 2026-12-07 in xschem-tools, to take to a klayout-tools session (CLAUDE.md: contract
changes start there, `docs/contracts/xschem/`, with its README's change process and a version bump). Nothing here
changes `contract/` in this repository. Against contract **0.7.1**.

Drafts ready to copy: [pvt-results/pvt-results.md](pvt-results/pvt-results.md) (the new contract file),
[pvt-results/pvt-results.schema.json](pvt-results/pvt-results.schema.json) and
[pvt-results/fixtures/](pvt-results/fixtures/) (3 valid and 7 invalid examples; each passes or fails the schema
as intended, checked with Python's jsonschema, draft 2020-12).

## Why

Phase 4 of xschem-tools' integration map: show klayout-tools' batch PVT results in xschem (a results table, and
a click on a row loads that condition's waveforms). Decided 2026-12-06 (integration map §4.1): xschem-tools owns
interactive sweeps, klayout-tools' SIM-7 owns batch PVT. Today nothing connects them:

1. **No command runs a PVT grid on a testbench.** `sim.pvt.grid` and `pvt.apply` are a Python API; a caller
   writes the decks and calls `sim.runner.run_many` itself.
2. **No file says which run was which condition.** Each run's `<deck>.run.json` (SIM-6) has its results and
   hashes, but not its corner, supply and temperature: those live only in the deck's file name
   (`ss_v1620_t125`).
3. **Every condition overwrites one raw file.** The SIMCMD block xschem-tools writes ends each analysis with
   `write <stem>.raw` (a bare name, sim-config.md), and `sim.config.simulate` runs each deck from its folder,
   so decks of one batch in one folder all write the same file. Checked in klayout-tools' code:
   `subprocess.run(["ngspice", "-b", deck], cwd=os.path.dirname(deck))`, and `pvt.apply` leaves `write` lines
   as they are.
4. **ihp-sg13g2 has no PVT table**, so `grid("ihp-sg13g2")` raises: no default supplies or temperatures.

## Proposed (summary; details in the draft file)

**A. `python3 -m klayout_tools.sim.pvt`** (klayout-tools; a CLI over `pvt.grid`, `pvt.apply`, `sim.config.assemble`
and `runner.run_many`):

```text
python3 -m klayout_tools.sim.pvt <testbench netlist> --config <tb>.sim.json
    [--corners tt,ss,ff] [--supply VDD --supplies 1.62,1.8,1.98] [--temps -40,27,125]
    [--parallel N] [--work DIR] [--no-resume]
```

* Extracted views work as in SIM-8: the config's view bindings are assembled first, so post-layout corners (the
  integration map's phase 5) come with it.
* Defaults: every corner, the PDK's PVT supplies and temperatures. Without `--supply` the supply stays as the
  netlist has it (and the grid has one supply). Tags then drop the supply part (`ss_t125`); today's
  `Condition.tag` always has one (`%s_v%d_t%s`), so this is new in `sim.pvt`.
* It writes the decks and their raw files under `<netlist>.kt/pvt/`, then `results.json` there, and prints that
  file's path as its last line. Exit 0 when every condition ran, 1 when one failed (the file is written either
  way), 2 when nothing ran (a bad config, `SmokeFailed`).

**B. One raw file per condition.** `pvt.apply` (or the CLI) rewrites each `write <stem>.raw` of the deck's
control blocks to `write <stem>.<tag>.raw`, so conditions run side by side in one folder keep their waveforms.

**C. `results.json`** (new contract file `pvt-results.md`, schema `pvt-results.schema.json`): the testbench and
config (with its SHA-256), the PDK, the axes, and one entry per condition: tag, corner, supply, temperature,
status, error, the measurements, and the deck, raw file and run record paths. Measurement names are lower case
(as `sim.config.simulate` already records them), values are numbers, a failed measurement is absent.

**D. A PVT table for ihp-sg13g2**: supply 1.08 / 1.2 / 1.32 V, temperatures −40 / 27 / 125 °C. The PDK's own
standard-cell libraries are characterized at exactly these supplies and extremes
(`libs.ref/sg13g2_stdcell/lib/sg13g2_stdcell_{slow_1p08V_125C,typ_1p20V_25C,fast_1p32V_m40C}.lib.gz`); 27 °C
is kept as nominal for the same reason as the other PDKs (`pvt.nominal` picks 27 when the table has it).
TODO(verify) in klayout-tools: whether the HV devices (3.3 V) want their own supply row.

## What each side does

| Side | Work |
|---|---|
| klayout-tools | The CLI (A), the raw-file rename (B), writing `results.json` (C) with its schema and fixtures in `tests/docs/test_contract_xschem.py`, the IHP table (D) |
| xschem-tools | In the Sweep dialog, **Run as PVT batch** when the rows are only corner, temperature and one supply source: maps them onto the CLI (`corner` → `--corners`, `temperature` → `--temps`, `source` → `--supply`, `--supplies`), runs it in the background, then reads `results.json` into the same table and graph as an interactive sweep (one wave per condition, legend from the tag). **Simulation > Open PVT results…** opens an existing `results.json`. Rows with a `param` axis stay interactive only |

## Contract changelog entry (draft)

```text
### 0.8.0

* New: pvt-results.md and pvt-results.schema.json, with fixtures in fixtures/pvt-results/. Proposed on both
  sides. klayout-tools: `python3 -m klayout_tools.sim.pvt` runs a PVT grid on a testbench netlist and its
  sim config (extracted views as in SIM-8) and writes <netlist>.kt/pvt/results.json; each condition writes its
  own raw file (<stem>.<tag>.raw). xschem-tools: runs it from the Sweep dialog and shows results.json.
* sim-config.md, Output: in a PVT batch the raw file of each condition is <stem>.<tag>.raw (the `write` lines
  are rewritten in the batch's decks; the SIMCMD block in the schematic is unchanged).
* sim-config.md, Models: ihp-sg13g2 gets a PVT table: 1.08, 1.2, 1.32 V; -40, 27, 125 °C.
```
