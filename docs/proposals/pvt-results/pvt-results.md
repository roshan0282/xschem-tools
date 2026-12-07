# PVT batch results `results.json`

> Draft for contract 0.8.0, written in xschem-tools: to be copied into klayout-tools'
> `docs/contracts/xschem/` and edited there (see [../contract-pvt-results.md](../contract-pvt-results.md)).

**Proposed** on both sides. klayout-tools runs a PVT grid on a testbench and writes this file; xschem-tools
reads it to show the results in xschem.

## The run

```text
python3 -m klayout_tools.sim.pvt <testbench netlist> --config <tb>.sim.json
    [--corners tt,ss,ff] [--supply VDD --supplies 1.62,1.8,1.98] [--temps -40,27,125]
    [--parallel N] [--work DIR] [--no-resume]
```

| Option | Default | Meaning |
|---|---|---|
| `<testbench netlist>` | | xschem's netlist of the testbench, with the SIMCMD and SIMMODELS blocks of `--config` (sim-config.md) |
| `--config` | | The testbench's `<tb>.sim.json`. Its view bindings apply as in SIM-8: extracted views are assembled first |
| `--corners` | all five | Corner names of sim-config.md, Models |
| `--supply` | none | The voltage source whose DC value is the supply. Without it the supply is left as the netlist has it and the grid has one supply value (written as `null`) |
| `--supplies` | the PDK's PVT table | Supply values in V. Needs `--supply` |
| `--temps` | the PDK's PVT table | Temperatures in °C |
| `--parallel` | a quarter of the cores | ngspice runs side by side (one thread each, `sim.runner`) |
| `--work` | `<netlist>.kt/pvt/` | Folder for the decks, raw files, logs, run records and `results.json` |
| `--no-resume` | resume on | Run every condition again, ignoring run records that still match |

PVT tables (supply low, nominal, high; temperatures): sky130A 1.62, 1.8, 1.98 V; gf180mcuD 2.97, 3.3, 3.63 V;
ihp-sg13g2 1.08, 1.2, 1.32 V; all −40, 27, 125 °C.

The command writes, for each condition with tag `<tag>` (`ss_v1620_t125`, as `sim.pvt.Condition.tag`; without
`--supply`, `ss_t125`):

* `<stem>.<tag>.spice`: the deck, with the condition's `.lib` sections, `.temp`, the supply's DC value, and each
  `write <stem>.raw` in a control block rewritten to `write <stem>.<tag>.raw`;
* `<stem>.<tag>.raw`, `<stem>.<tag>.spice.log` and `<stem>.<tag>.spice.run.json` (SIM-6) next to it;

then `results.json`, written atomically once the batch ends, and prints its path as the last line of its output.
Exit status: 0 every condition ran; 1 at least one failed (`results.json` is written, with `status` `failed`
for those); 2 nothing ran (bad arguments or config, or the smoke run failed: no `results.json`).

`<stem>` is the netlist's name without `.spice`.

## The file

```json
{
  "version": "0.8.0",
  "testbench": "/home/u/proj/simulations/tb_inv.spice",
  "config": {"path": "/home/u/proj/tb_inv.sim.json", "sha256": "9da9e7bb…"},
  "pdk": "sky130A",
  "supply": "VDD",
  "axes": {"corner": ["tt", "ss", "ff"], "supply": [1.62, 1.8, 1.98], "temperature": [-40, 27, 125]},
  "views": {"x1": "rc"},
  "date": "2026-12-07T18:00:00Z",
  "conditions": [
    {"tag": "ss_v1620_t125", "corner": "ss", "supply": 1.62, "temperature": 125,
     "status": "ok", "resumed": false, "seconds": 2.41, "error": null,
     "results": {"tpd_hl": 3.21e-11},
     "deck": "tb_inv.ss_v1620_t125.spice", "raw": "tb_inv.ss_v1620_t125.raw",
     "record": "tb_inv.ss_v1620_t125.spice.run.json"}
  ]
}
```

| Field | Meaning |
|---|---|
| `version` | The contract version the writer implements |
| `testbench` | Absolute path of the netlist the batch ran |
| `config` | Absolute path and SHA-256 of the sim config, so a reader can tell the results are older than the config |
| `pdk` | `models.pdk` of the config |
| `supply` | The source name given with `--supply`, or `null` |
| `axes` | The values of each axis, in the order given. `supply` is `[null]` without `--supply` |
| `views` | `{instance path: view}` of the batch (SIM-6's `views`); `{}` when every cell is its schematic |
| `date` | UTC time the batch ended |
| `conditions` | One entry per condition, in the order they were run (`pvt.grid`'s extremes first) |

Each condition:

| Field | Meaning |
|---|---|
| `tag` | File-name tag, unique in the file |
| `corner`, `supply`, `temperature` | The condition. `supply` is `null` without `--supply` |
| `status` | `ok` or `failed` |
| `resumed` | `true` when the results came from a run record that still matched (nothing ran) |
| `seconds` | ngspice's run time (of the original run when resumed) |
| `error` | `null`, or why it failed (ngspice's error lines, as the run record has them) |
| `results` | `{name: value}`: every `meas` result, names lower case, values numbers. A measurement that failed is absent. `{}` when the run failed |
| `deck`, `raw`, `record` | Paths relative to the folder holding `results.json`. `raw` is `null` when ngspice wrote none |

A reader ignores fields it does not know (minor versions add them).

## What xschem-tools does with it

* Shows `conditions` as a table: tag, corner, supply, temperature, then one column per measurement name seen in
  any condition (empty where a condition lacks it); failed conditions marked, with `error` on hover.
* Plots the testbench's chosen nodes from each `raw` in one graph, one wave per condition, the tag as legend; a
  click on a table row selects that condition's wave.
* Warns when `config.sha256` is not the current config's: the results are older than the analyses.

## Checks

* klayout-tools: `tests/docs/test_contract_xschem.py` checks `fixtures/pvt-results/valid/*.json` against the
  schema and that `fixtures/pvt-results/invalid/*.json` fail it; its PVT tests write a `results.json` and check
  it against the schema.
* xschem-tools: reads every valid fixture into its table.
