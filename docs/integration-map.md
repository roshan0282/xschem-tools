# Integration map: PVT, Monte Carlo, gm/ID and optimization around xschem-tools

Status: draft, 2026-12-06; phases 1–6 built 2026-12-07 (§5.1–5.5); the user guide is [guide.md](guide.md). A planning document, not a contract. Anything
here that crosses into klayout-tools is a *proposal* to be made there (see [CLAUDE.md](../CLAUDE.md) and
[contract/README.md](../contract/README.md)).

## 1. What exists (checked 2026-12-06)

Every tool below except BAIcO and the LLM agents already ships in the IIC-OSIC-TOOLS image (its README, "Installed
Tools"), so nothing needs installing to try them.

| Tool | Role | License | Activity | Fit with this repo |
|---|---|---|---|---|
| [Chipify](https://github.com/iic-jku/chipify) (moved from `santihofi/chipify`; PyPI 0.2.3, 2026-11-09) | Parallel corner / Monte Carlo / parameter sweeps, specs, yield, PDF/Markdown reports. Qt GUI + `chipify-cli` | Apache-2.0 | Very active (JKU, created 2026-05) | **High.** YAML datasheet; netlists an xschem `.sch` *or* takes a ready deck (`source: netlist`) with Jinja2 `{{ param }}` placeholders; `--json`, `--strict`, `--case K`, `--preflight`, `--resume` |
| [CACE](https://github.com/fossi-foundation/cace) (moved from `efabless/cace`; PyPI 2.13.0, 2026-09-23) | Characterization from a datasheet: conditions × parameters, Monte Carlo / mismatch, schematic / layout / pex / rcx netlist sources | Apache-2.0 | Active under FOSSi after Efabless closed | **Medium.** The community-standard datasheet (Tiny Tapeout / chipalooza style designs). Placeholders `CACE{name}` in an xschem template; its extraction path is magic-based, not kpex |
| xschem 3.4.8RC graphs | Plots raw files; picks one dataset of a multi-run raw | GPL-2.0 (NOASSERTION on GitHub) | Active | Where sweep results should be *seen* |
| klayout-tools SIM-7 (`sim/pvt.py`) | PVT grid that rewrites `.lib` and `.temp` in a netlist ([sim-config.md](../contract/sim-config.md#models)) | ours | ours | **Already exists**: overlaps Chipify/CACE. See §4 |
| [pygmid](https://github.com/dreoilin/pygmid) | gm/ID lookup tables (Murmann starter kit port), techsweep | Apache-2.0 | Repo active 2026-05; last PyPI release 2024-07 | Tables for an in-schematic gm/ID readout |
| [iic-jku/analog-circuit-design](https://github.com/iic-jku/analog-circuit-design) | Course: SG13G2 gm/ID notebooks driven by xschem testbenches | Apache-2.0 | Very active (340★) | Reference `.mat` table layout; PDKs ship `libs.tech/pygmid/techsweep_*.py` in that layout (seen for asap7; check sky130A / sg13g2) |
| [medwatt/gmid](https://github.com/medwatt/gmid) | Another gm/ID table generator + plotting | Apache-2.0 | Active | Alternative to pygmid |
| [PyOPUS](https://codeberg.org/arpadbuermen/PyOPUS) (PyPI 0.17, 2026-12-04) | Optimizers (Nelder-Mead, Hooke-Jeeves, PSADE, MADS…), corner-aware design evaluation; ngspice, Xyce, VACASK | AGPL-3.0-or-later (0.14 in the container, checked 2026-12-07) | Active | The optimization engine to drive, not reimplement |
| [VACASK](https://codeberg.org/arpadbuermen/VACASK) | Verilog-A (OSDI) simulator, faster than ngspice on the authors' benchmarks | GPL (check) | Active (pushed 2026-12-03) | Optional backend via Chipify / PyOPUS; no native sky130 model dir yet |
| [spicelib](https://github.com/nunobrum/spicelib) (1.6.4) | Run sims, edit netlists, read/write raw files; LTspice-born | GPL-3.0 | Active | Raw-file reading in any Python helper |
| [PySpice](https://github.com/PySpice-org/PySpice) / [InSpice](https://github.com/insim-ai/InSpice) | Python circuit API over libngspice | GPL-3.0 / AGPL-3.0 on GitHub but GPL-3.0+ on PyPI | PySpice: no release since 2021. InSpice: active | Not needed: we already have netlists |
| [BAIcO](https://github.com/nunocclourenco/BAIcO) | Sizing benchmark on ngspice | MIT | Dormant since 2023-12 | Reference only |
| [AnalogCoder](https://github.com/laiyao1/AnalogCoder), [EEsizer](https://github.com/eelab-dev/EEsizer), [SPICEPilot](https://github.com/ACADLab/SPICEPilot), [AnalogSAGE](https://github.com/xz-group/AnalogSAGE) | LLM sizing / netlist agents | MIT, MIT, MIT, **none** | Research code | Out of scope. AnalogSAGE has no license, so it can't be reused |

Licensing: this repo stays Tcl and runs these tools as **separate processes** (`exec`, file and JSON handoff).
The Tcl never imports or links them. The Python helpers may: `python/xt_opt.py` imports PyOPUS
(AGPL-3.0-or-later), which the user accepted on 2026-12-07.

## 2. The shape

One schematic testbench, one config, several engines. xschem stays the place you edit and look. Python tools do
the heavy runs, and their results come back into xschem.

```
                    ┌──────────────── xschem + xschem-tools (Tcl) ────────────────┐
  edit ───────────► │ testbench.sch ── <tb>.sim.json (nominal: contract)          │
                    │                  <tb>.sweep.json (conditions, measures,      │
                    │                                   specs, variables) [new]   │
                    │                                                             │
  look ◄─────────── │ graphs (raw, multi-dataset) · results table · gm/ID readout │
                    └──────┬───────────────┬───────────────┬────────────────┬─────┘
                           │ L1            │ L2            │ L3             │ L4
                           ▼               ▼               ▼                ▼
                     ngspice .control   Chipify        pygmid tables     PyOPUS
                     foreach (in-proc   datasheet +    (techsweep once   (variables,
                     sweep, one raw)    Jinja deck     per PDK)          specs, corners)
                                        (or CACE)
                           ▲               ▲
                           │               │  extracted views: klayout-tools assembles the deck
                           └─── klayout-tools (SIM-1 views, SIM-7 PVT, SIM-8 --deck-only) ───┘
```

### L0: nominal (exists)

`<tb>.sim.json` → SIMMODELS + SIMCMD → ngspice → one raw file → xschem graphs. Measurements are free-form
`control` lines (`meas …`).

### L1: interactive sweeps, LTspice `.step` style (no new dependencies)

The LTspice habit this repo targets: change a parameter list, run, and see every trace overlaid. The design
below follows the findings in §7.

* **Set up in xschem.** The dialog gets a **Sweep** tab: rows of *what* (temperature, a `.param`, a source value,
  a device value) × *how* (`list`, `lin`, `dec`, `oct`), plus a **corner** row. Several rows form a full grid, as
  in LTspice. A run count shows before running.
* **Two loop levels:**
  * *Inside one ngspice run* (§7.1): parameters, temperature and source values. SIMCMD becomes a `.control`
    loop of `alterparam` (or `alter`) → `reset` → the analyses → `write` with `set appendwrite`, so all runs
    land as successive plots in **one** raw file. A sidecar `<tb>.sweep.runs.json` maps run index → values.
  * *One ngspice process per corner* (§7.1, §7.6): a `.lib` section can't be swapped inside a run. xschem-tools
    writes one netlist per corner (its SIMMODELS lines changed) and starts the processes in parallel, each
    writing its own raw file.
* **See it in xschem's graphs** (§7.3): `node%n` picks one dataset, an empty or `-1` index shows all, and each
  wave may name its own raw file (3.4.5+). So overlays within one raw file and across corner files need no new
  viewer. The add-on writes the wave lines with aliases from the sidecar (`out ss 125C; v(out) % 3 <raw> tran`),
  and that alias is the legend LTspice calls "Annotate Steps".
* **Measures per run** (§7.4): `meas` results printed for each run are collected into a table (run, swept
  values, measures), the counterpart of LTspice's per-step `.meas` table and its "Plot .step'ed .meas data".
  This table, and any measure-vs-parameter plot, is where an external window helps (§2a).
* Size: tens to a few hundred runs. Batch and CI go to SIM-7 (§4.1).

### 2a. External GUI (allowed: it needn't all live in xschem)

Split by what each side is good at:

| Piece | Where | Why |
|---|---|---|
| Sweep setup | xschem dialog (Tcl/Tk) | The parameters, sources and `.sim.json` already live there |
| Waveform overlays | xschem graphs | Datasets and per-wave raw files are built in (§7.3) |
| Measure table, measure-vs-parameter plots, histograms (MC) | **External window**, Python + Qt | Tk is weak at this, and the Python tools in §1 already do it |
| Cross-probe: click a row → show that run in xschem | External window → xschem's Tcl server | xschem already listens (`xschem_listen_port`, set by the snippet) |

Candidates for the external window, all checked 2026-12-06:
* [cicwave](https://github.com/wulffern/cicwave) (Carsten Wulff, MIT, 0.7.4 on 2026-11-07): a PyQtGraph waveform
  viewer for ngspice raw and Xyce `.prn` files, with "pivot" plots built from data. Best base for a viewer we
  extend rather than write.
* Chipify's Qt GUI (§1): histograms, scatter, yield, a multi-plot dashboard. Heavier, and built around its own
  datasheet, but already does the MC and yield views.
* A small purpose-built PyQtGraph window reading `<tb>.sweep.runs.json` + the raw files (spicelib or a ~100-line
  raw reader). Most control, most work.

Rules for any external window: it runs as its own process, it reads files and talks to xschem only through the
Tcl server, and netlisting never depends on it. A message it sends xschem beyond plain `xschem` subcommands is a
*new* message type, and it doesn't touch the klayout-tools contract unless klayout-tools sends or reads it too.

### L2: batch PVT / Monte Carlo / yield (optional, see §4.1)

Batch PVT belongs to klayout-tools' SIM-7 (decision §4.1). The Chipify and CACE export below is kept as an
option, not planned work.

* **Export, don't embed.** xschem-tools writes a Chipify project next to the testbench: `datasheets/<tb>.yaml`
  (parameters = the sweep conditions; tests = the measures with `min`/`max`) and `tb/<tb>.spice` = xschem's
  netlist with the swept values replaced by `{{ name }}`. It uses `source: netlist`, so Chipify never needs this
  add-on or our symbols, which matches the rule that netlisting must not depend on the add-on.
* Run `chipify-cli -c … --json --reports` in the background (`open |…` + `fileevent`) and show progress. The
  `--json` summary fills a **results table** in xschem (case, conditions, measures, pass/fail, yield).
* Click a row → `chipify-cli --case K` keeps that case's deck and waveforms in `out/debug/…` → load its raw into
  xschem's graph. That's cross-probing from a yield table back to waveforms.
* Monte Carlo needs the PDK's statistical section: sky130A `.lib … mc` plus `MC_MM_SWITCH` (open_pdks). The
  export must set those, since forgetting the switch silently gives no mismatch.
* **CACE export** from the same `<tb>.sweep.json` (conditions → `default_conditions`/`conditions`, measures →
  `spec`, template with `CACE{…}`), for designs headed to CACE-based reviews. Second priority.

### L3: gm/ID in the schematic

* Once per PDK: run the PDK's `techsweep_*.py` (or pygmid's sweep mode) into a project-level cache.
* In xschem: after an OP run (`annotate_op` already loads the values), a hotkey on a transistor shows gm/ID, fT,
  gm/gds and the inversion level from its operating point, looked up in the table.
* Sizing helper: pick the transistor, enter gm/ID, L and Id, get W, then `setprop` it.
* One small Python helper (`exec python3 -I helper.py <table> <query-json>`, answering in JSON). This repo's
  first Python, so it needs its own tests and no import-time dependency on the add-on.

### L4: optimization (built, §5.5)

* Planned: `<tb>.sweep.json` gains `variables` and `objectives`. Built instead: its own `<tb>.opt.json`
  (variables are `.param`s, conditions as sweep rows, goals), since a sweep and an optimization are run
  separately.
* PyOPUS runs out of process (`python/xt_opt.py`); the best point is written back with `xschem setprop` as one
  undoable step.
* Corners in the loop are what make an optimizer's result usable: every goal is judged on its worst case.

### L5: post-layout across corners (where the two repos meet)

`cells` / `views` in `<tb>.sim.json` already switch the DUT to a kpex view. With SIM-8's `--deck-only`,
klayout-tools hands back an assembled deck, and that deck is exactly what Chipify's `source: netlist` (or L1's
loop) needs. Then "pre-layout vs post-layout across PVT" is the same table with one more column.

## 3. New file: `<tb>.sweep.json` (sketch)

Kept apart from `<tb>.sim.json`, so the contract stays the nominal run until klayout-tools wants the rest.

```json
{
  "version": "0.1.0",
  "conditions": {
    "corner":      {"values": ["tt", "ss", "ff"]},
    "temperature": {"values": [-40, 27, 125]},
    "vdd":         {"param": "vdd", "values": [1.62, 1.8, 1.98]}
  },
  "montecarlo": {"runs": 200, "mismatch": true, "process": false, "seed": 1},
  "measures": {
    "tpd_hl": {"meas": "tran tpd_hl trig v(in) val='vdd/2' rise=1 targ v(out) val='vdd/2' fall=1",
               "max": "120p", "unit": "s"}
  },
  "variables": {"XM1:W": {"min": "1u", "max": "20u"}},
  "backend": "ngspice-loop | chipify | cace"
}
```

Open point: if klayout-tools' SIM-7 has a grid format already, match its names for `conditions` (corner,
temperature, supply), so a sweep set up interactively here can be handed to SIM-7 for a batch run unchanged (§4).

## 4. Decisions and proposals for klayout-tools

These go to a klayout-tools session. They aren't settled here.

1. **Who owns batch PVT? Decided 2026-12-06: (c), keep both.** xschem-tools owns *interactive* sweeps (L1:
   a few to tens of runs, in the GUI, overlaid in xschem's graphs). klayout-tools' SIM-7 (`sim/pvt.py`) owns
   *batch* PVT and CI. Rejected: (a) SIM-7 as the only engine, with xschem-tools only editing and displaying;
   (b) both exporting to Chipify, with SIM-7 as a thin adapter. What follows from (c):
   * The two engines must agree on corners. L1 builds its model lines from the contract's PVT table, the same
     table SIM-7 uses, never from its own copy. A new PDK or corner goes into the contract first.
   * L2 (Chipify / CACE export) is now optional and off the critical path. It comes back only if SIM-7 lacks
     something interactive users need, such as Monte Carlo yield or reports.
   * Open: should xschem-tools *show* SIM-7's batch results (results table, click to waveform)? That needs SIM-7
     to write a results file whose format is in the contract. Propose it only after reading `sim/pvt.py`.
2. **Three PDKs: sky130A, gf180mcuD and ihp-sg13g2 (decided 2026-12-06).** All three get nominal, corner and
   statistical runs with the same corner names. Written up for klayout-tools in
   [proposals/contract-three-pdks.md](proposals/contract-three-pdks.md). In short:
   * Add `ihp-sg13g2` to `models.pdk`. Its five device families have different section names (§7.6).
   * One meaning of a corner on every PDK, sky130's: FETs at the corner, diodes and BJTs/HBTs following
     `ss`/`ff`, resistors and capacitors typical.
   * **Fix gf180mcuD:** 0.5.1 loads only the FET section, so resistors, capacitors, BJTs and diodes have no models
     (to verify in the container).
   * Optional `models.rc` (R/C corner) and `models.statistical` (`none`, `mismatch`, `process`, `both`),
     mapped per PDK.
   * IHP's OSDI models: preferably loaded with `pre_osdi` in SIMMODELS rather than relying on IHP's `.spiceinit`.
3. **Sweep / measure / spec schema in the contract?** Only if klayout-tools consumes it (for example SIM-7 reading
   `<tb>.sweep.json`, or kpex-vs-schematic comparisons using the same specs). Until then it stays here.
4. **SIM-8 `--deck-only`** (already proposed in sim-config.md) is a prerequisite for L5.
5. **Statistical model sections:** folded into item 2 (`models.statistical`), so both repos generate mismatch
   and Monte Carlo decks the same way on all three PDKs.

## 5. To verify in the container before building

* L1: an `alterparam` → `reset` → analyses → `write` + `set appendwrite` loop writes one raw file that xschem
  3.4.8RC loads as several datasets. Does it hold with several analyses per run (op + tran + ac each appended)?
  Does `reset` keep the OSDI models loaded?
* L1: one graph overlaying waves from several raw files (one per corner) via the per-wave raw-file override.
* L1, IHP: does switching the MOS corner by `alterparam` on the `sg13g2_lv_nmos_*` parameters work in one run
  (§7.6)? If so, MOS-only corners need no extra processes. Fragile, so only as an optimization.
* L1, IHP MC: does `reset` redraw the `gauss()` values in `*_stat` each run, as IHP's `mc_lv_nmos_cs_loop.sch`
  relies on, and does `setseed` make it repeatable?
* Xyce in the container: which IHP and sky130 models it runs (IHP ships `sg13g2_tests_xyce/`), and whether
  xschem loads its `.STEP` RAW output as datasets (§7.2).
* External window: cicwave against our raw files (multi-plot, ngspice binary), and how much of the measure table
  it can show.
* L2: Chipify on sky130A and gf180mcuD (its examples have both, but the README says only IHP is fully supported);
  whether `SPICE_USERINIT_DIR` is needed for our decks; the exact `--json` summary shape.
* L2: CACE in the container: its version (the image README still links `efabless/cace`) and the `CACE{}`
  placeholder syntax in xschem attributes.
* L3: which PDKs under `/foss/pdks` ship `libs.tech/pygmid/techsweep_*.py`. The upstream IHP-Open-PDK tree has
  none for sg13g2 (checked 2026-12-06); the JKU course's own techsweep is the sg13g2 source.
* Licenses of PyOPUS and VACASK (Codeberg; not checked here).

### 5.1 Results of the L1 and L3 checks (2026-12-07)

Run in IIC-OSIC-TOOLS with ngspice 47, xschem 3.4.8RC and pygmid 1.2.12.

| Check | Result |
|---|---|
| One raw file from a loop, several analyses per run | **Holds.** `foreach v 1k 2k 4k` / `alterparam rl = $v` / `reset` / `op`, `write`, `tran`, `write`, `ac`, `write` with `set appendwrite` writes 9 plots into one file. `meas` runs in each pass (`f3db` 159, 79, 40 MHz for R 1k, 2k, 4k). `appendwrite` also appends to a raw file left from the previous run, and `rm` in `.control` does nothing: the generated block must `shell rm -f` the file first, or set `appendwrite` only after the first `write`. ngspice's `$&vec[$&i]` indexing is not accepted in `alterparam`: generate a `foreach` over the literal values |
| xschem loads it as datasets | **Holds.** `xschem raw_read <file> tran` (or `ac`, `op`) takes that analysis's plots from every run: `xschem raw datasets` is 3 for each, and `xschem raw value out <i> <dset>` differs per run. The vector is named `out` in xschem, not `v(out)` |
| `reset` keeps IHP's OSDI models | **Holds.** `pre_osdi psp103.osdi`, then a W loop with `reset` each pass: Id 0.40, 0.85, 1.79 mA, no errors |
| IHP MOS corner by `alterparam` in one run | **Holds, exactly.** Setting the 36 `sg13g2_lv_*` parameters of `mos_ss` or `mos_ff` with `alterparam`, then `reset`, gives the same Id to 7 digits as loading `.lib … mos_ss` (`mos_ff`) in a separate run. Every plain corner section (tt, ss, ff, sf, fs) of `cornerMOSlv.lib` and `cornerMOShv.lib` is `.param` lines plus the same `.include`s, so it is safe for those. The `_mismatch` and `_stat` sections include other files and can't be switched this way |
| IHP Monte Carlo with `reset` and `setseed` | **Holds.** With `mos_tt_stat`, each `reset` draws new values (4 runs, 4 different Id). `setseed 7` repeats the sequence exactly, run for run; `setseed 8` gives another |
| One graph overlaying several raw files | **Holds.** Wave lines `"ss all; out % -1 <abs>/ss.raw tran"` and `"ff run0; out % 0 <abs>/ff.raw tran"` in one graph load both files (`xschem raw info` lists them) and draw them together. `% -1` draws every dataset of the wave in that wave's one color under one label, so a legend per run needs one wave line per dataset |
| gm/ID tables (L3) | No PDK in `/foss/pdks` ships `libs.tech/pygmid/techsweep_*.py` for sky130A, gf180mcuD or ihp-sg13g2 (only asap7). The JKU course in the image has IHP tables: `/foss/examples/analog-course/gmid/sg13_{lv,hv}_{nmos,pmos}.mat`. pygmid 1.2.12 (with `--mode sweep`) and PyOPUS 0.14 are installed. `pygmid.Lookup` loads `sg13_lv_nmos.mat` (L 0.13–10 µm in 12 steps, VGS 0–1.5 V): at L = 0.5 µm, gm/ID 5 → 20 gives ID/W 48 → 1.3 µA/µm and fT 8.0 → 1.5 GHz. sky130A and gf180mcuD need a techsweep run once per PDK (pygmid's sweep mode), into a project-level cache |

klayout-tools' `sim/pvt.py` (read for phase 2): corners `tt ss ff sf fs` with the same per-PDK model table as
SIMMODELS; a condition is tagged `ss_v1620_t-40` (corner, supply in mV, temperature); supply and temperature
come from each PDK's `PVT` table (sky130A 1.62/1.8/1.98 V, gf180mcuD 2.97/3.3/3.63 V, both −40/27/125 °C).
ihp-sg13g2 has model lines but no `PVT` table, so no default grid. Sweep runs here should use the same tags, so
a run in xschem and a SIM-7 run of the same condition have the same name.

Found while building phase 2 (same versions):

* **Order inside a pass:** `alterparam` before `reset`; `option temp = …` (or `set temp`) and `alter <src> dc = …`
  after it, since `reset` undoes both. A `.temp` line in the netlist doesn't override the loop's temperature.
  `alter … dc` changes only the DC value: a `pulse` source keeps its levels.
* **Nested `foreach`** works; an `echo` marker per pass lines up with the `meas` lines on stdout. ngspice writes
  errors to stderr unbuffered, so they don't interleave in order with stdout: a failed `meas` is detected by its
  missing result, not by its error line.
* **Graph:** a graph whose waves name their own raw files needs `autoload=1`, or nothing is drawn. With a base raw
  file loaded, only waves from that file were drawn, so the sweep loads no base file. `setprop rect 2 n fullxzoom`
  needs a base raw file, and `fullyzoom` set nothing in any case, so the axes are set from the analysis and from
  hidden per-run `meas … max/min` lines. `vlegend=1` stacks the legend (one line per run).
* **xschem bugs (3.4.8RC):** `xschem setprop rect -fast 2 n tok val`, the order the manual gives, crashes xschem;
  xschem's own code writes `xschem setprop -fast rect …`. And `xschem raw clear` on the current raw file, followed
  by `xschem raw rawfile`, crashed it too. The add-on uses neither.

Consequences for phase 2:

* Parameters, temperature, source values and, on IHP, MOS corners all fit in **one** ngspice run and one raw
  file. Only sky130A and gf180mcuD corners (whole `.lib` sections) and IHP's non-MOS families need one process
  per corner.
* Monte Carlo on IHP fits in the same loop: a `_stat` section, `setseed`, N passes of `reset`.
* The wave lines are generated per dataset, with the run's values as the alias, to get LTspice's step legend.

### 5.2 Phase 3 (gm/ID), built 2026-12-07

`tcl/gmid.tcl` and `python/xt_gmid.py`, the repo's first Python (a separate process per request, `python3 -I`,
JSON in and out; it imports only pygmid and numpy). Checked on IHP sg13_lv_nmos/pmos with the course tables:

* Bias comes from the op raw file through `xschem resolved_net` (ports map up to the testbench's nodes; ground is
  not in the raw file and reads as 0 V). PMOS tables hold magnitudes (VSG, VSD, VBS).
* The table is exact at its reference finger width: ID 183.9 µA from the table and from ngspice for W = 5 µm, and
  for W = 10 µm in 2 fingers. One finger of 10 µm is 10% off, 1 µm is 14% off: IHP's `w` is the total width over
  `ng` fingers, and current per µm depends on the finger width. The readout warns past 20% difference; sizing picks
  `ng = round(W / W_table)`.
* `xschem descend` into a modified schematic waits on a save dialog: the test saves first.
* `xschem raw_read` inside a subcircuit ties the raw file to that level: `resolved_net` then stops mapping ports
  up, and a port such as `vss` has no voltage. The readout reads the op file again each time (a new run rewrites
  it) and then sets `xschem set raw_level 0`.

Not done: sky130A and gf180mcuD tables (a techsweep config per PDK for pygmid's sweep mode, run once into a
project-level cache), and a gm/ID chart (gm/ID vs. fT, ID/W) next to the readout.

### 5.3 Phase 5 (post-layout corners), built 2026-12-07

`sweeprun::run` checks the sim config's view bindings (`simrun::views`). With an extracted one, klayout-tools'
`--deck-only` assembles the deck once (in the background), and `sweep::decks` replaces its SIMCMD and SIMMODELS
blocks per corner exactly as in a schematic netlist: `sim.config.assemble` keeps every line but the retargeted
`X` lines and relative includes, and both blocks hold only absolute paths, so the blocks survive verbatim. The
assembled deck includes its cells file by absolute path, so the corners' decks still live in `<stem>.sweep/`.
Checked in `tests/test_sweep.sh`: inv bound to `rc` (a stand-in kpex netlist, 50 fF more on `out`), 8 runs over
tt/ss × 2 temperatures × 2 supplies, each slower than its schematic run.

Not done: a pre- vs post-layout column in one table (today: two runs, two `measures.csv`), and running kpex when
the extracted netlist is missing or stale (klayout-tools' `--extract`; `--deck-only` only reports it in a note).

### 5.4 Phase 4 (PVT batches through klayout-tools), built 2026-12-07

Contract 0.8.0 (`pvt-results.md`, klayout-tools' SIM-9). `tcl/pvt.tcl`: the Sweep dialog's **PVT batch** maps
corner, temperature and one source row onto `--corners`, `--temps`, `--supply`/`--supplies` (rows left out:
the config's corner and temperature, as an interactive sweep), runs the command in the background, and shows
`results.json` (table, graph, stale-config note). Checked: 8 conditions through klayout-tools give the
interactive sweep's `tpd_hl`, and the file passes the schema.

Found: the options must be passed as `--temps=-40,125`. argparse takes `--temps -40,125` for an unknown option
and exits 2, and that is the form `pvt-results.md` and klayout-tools' guide show (reported to klayout-tools,
docs/proposals/contract-0.8.0-verify.md).

### 5.5 Phase 6 (optimization), built 2026-12-07

`tcl/opt.tcl` (dialog, runs, result, Apply) and `python/xt_opt.py` (PyOPUS: Hooke-Jeeves, BoxComplex, PSADE).
Variables are `.param`s of the testbench, read from `code_shown.sym` `.param` lines or `param.sym` values; the
decks are the sweep's (`sweep.tcl`'s loop in an "opt" mode: a `* xt-opt-params` line before each `reset`, no
raw writes). Cost: objectives relative to their start, limits as 100 × relative violation, 1e6 for a missing
measurement, all on the worst case over the conditions. Checked: the inverter's `wn` back to 2 from a `tpd_hl`
target (45 candidates, 29 s); a divider's known answers with all three methods and over two corners.

Found:

* **Model loading dominates.** sky130A's models take about 13 s to load and a candidate under one; running
  `ngspice -b` per candidate made a 60-candidate run take over 10 minutes. The helper now keeps one ngspice per
  corner (`ngspice -p` on the netlist, the control block sent through stdin per candidate, ending with an
  `echo` tag). `alterparam` + `reset` in pipe mode gives the same numbers as batch runs.
* Reading ngspice with `select()` on Python's line-buffered pipe misses lines already buffered and hangs; the
  helper reads it with a thread and a queue.
* PyOPUS 0.14's `HookeJeeves` wants a scalar `step0`; an array fails ("setting an array element with a
  sequence"). PyOPUS comes through `PYTHONPATH` (`/foss/tools/pyopus`), so the helper runs with
  `python3 -P -s`, not `-I`.
* A helper whose stdout xschem has closed (Stop) gets `BrokenPipeError`: it then saves "stopped" with the best
  point instead of failing.

## 6. Suggested order

| Phase | Deliverable | Depends on |
|---|---|---|
| 1 | §5 checks (L1 and L3); read `sim/pvt.py` in klayout-tools | none |
| 2 | Sweep tab; `alterparam`/`reset` loop in SIMCMD; one process per corner; wave lines with legends; run sidecar and measure table | L1 checks |
| 3 | gm/ID readout and sizing helper | techsweep tables |
| 4 | Show SIM-7 batch results in xschem (results table, click to waveform) | a SIM-7 results format in the contract (§4.1) |
| 5 | Post-layout corners in the L1 loop | SIM-8 in klayout-tools |
| 6 | PyOPUS optimization (built); Chipify / CACE export only if needed | phase 2 |

Decided 2026-12-06: interactive sweeps here, batch PVT in klayout-tools' SIM-7 (§4.1). Phase 2 may add the
external measure window (§2a) once the xschem side works.

## 7. Research findings (2026-12-06)

From documentation and source files, not yet run in the container (§5 lists the runs).

### 7.1 ngspice sweep mechanics (ngspice manual, HTML edition)

* **No `.step`.** The manual's compatibility chapter says repeated analysis is done "by a short script inside of a
  .control section". Its example replaces `.STEP R1 1k 10k 1k` with a `while` loop of `alter r1 …` → `run` →
  `write dc-sweep.out v(2)` → `set appendwrite`.
* **`alterparam`** changes a global `.param` or a subcircuit's `.param` (`alterparam sname subpar=11`). It takes
  effect only after **`reset`**, which re-parses the input and drops earlier `set`/`alter` changes. So in a loop
  the order is `alterparam` → `reset` → `alter`s → analyses.
* **`mc_source`** reloads the stored, preprocessed netlist as a new circuit, "used in conjunction with the
  alterparam command". It's an alternative to `reset`.
* **`write` + `set appendwrite`** appends; vectors are grouped by plot, so each run becomes its own plot in one
  raw file.
* **Corners:** `.lib file section` has no in-run switch. The ways around it are a separate process per corner
  (our choice), `remcirc` + `source <corner netlist>` inside one session, or, for PDKs whose corner sections
  only set `.param`s (IHP MOS, §7.6), `alterparam` on those parameters.
* **Monte Carlo:** `setseed n` gives a repeatable sequence; the statistical chapter covers `agauss`/`gauss`.
  Each `reset` re-evaluates the random parameters.
* In a `.control` loop analysis arguments can come from vectors (`dc VIN 0 $&vmax …`), so unlike Xyce the
  analysis itself can change per run.

### 7.2 Xyce `.STEP` (Xyce Reference Guide 7.9, §2.1.36 and §2.1.31.10)

* Native **`.STEP`** with `LIN` (default), `DEC`, `OCT`, `LIST` and `DATA=<table>` (several parameters per row).
  One parameter per line. Several lines nest, and the **first line is the innermost loop**.
* What can be stepped: `TEMP`, a device's primary value (`R1`, `V1`), an instance parameter (`C101:C`), a model
  parameter (`DLEAK:IS`), a `.global_param` or a global `.param`. Not a `.lib` section, so corners still need
  separate runs. Analysis lines can't use stepped values either ("separate runs of Xyce").
* Output: `FORMAT=RAW` starts each step with a plot named "Step Analysis: Step N of M params", so one raw file
  holds every step. A `.res` file always lists each step's parameter values (plus `.RESULT` columns). `.MEASURE`
  runs per step.
* Monte Carlo: `.SAMPLING` (and `.EMBEDDEDSAMPLING`) with `.MEASURE` statistics.
* **Fit:** Xyce's `.STEP` is the closest to LTspice's syntax, and xschem already supports Xyce. But the contract's
  sim config is ngspice-only and SIM-7 uses ngspice, so ngspice stays the L1 engine. Xyce is a later, optional
  backend behind the same Sweep tab.

### 7.3 xschem multi-dataset and multi-raw graphs (xschem manual, "Viewing simulation data")

* The graph dialog can "select the dataset to show in case of multiple sweep simulations".
* Per wave: `node%n` shows only dataset `n` (from 0); this works for nodes, buses and expressions
  (`"Power dataset 6; I(VVCC) VCC * %6"`).
* Full per-wave form: `alias; expression % dataset raw_file sim_type`; an empty or `-1` dataset shows all.
  `$netlist_dir` may be used in the raw file path. Several raw files per schematic since 3.4.5.
* Several graphs may read one raw file, each showing a different analysis. The manual's own example is DC, AC
  and transient, each with **3 runs varying a bias current**, plus `annotate_op`. That's exactly L1's output.
* So the add-on writes graph wave lines and doesn't need a viewer of its own for waveforms.

### 7.4 LTspice `.step` experience (Analog Devices articles and help)

* `.step param X list 1k 2k 5k`, `.step param X <start> <stop> <incr>`, `.step oct|dec param …`, and stepping a
  source, model parameter or `temp`. Several `.step` lines give every combination, so the run count grows fast.
* Waveform view: all steps overlaid; right-click → Notes & Annotations → **Annotate Steps** adds a legend.
* `.meas` runs per step, and the results are **tabulated in the log**. In the log (Ctrl-L), right-click →
  **"Plot .step'ed .meas data"** plots a measure against the stepped parameter.
* What to copy: the grid, the overlay with a legend, the per-run measure table and measure-vs-parameter plot,
  and the run count shown up front. One forum report of an extra step on fine ranges with recent LTspice versions
  is a reminder to compute `lin` points the way users expect (inclusive end, guarding against float error).

### 7.5 Prior art and external viewers

| Tool | What's relevant | Status |
|---|---|---|
| Qucs-S (26.1.0) | A whole simulation environment (ngspice, Xyce, Qucsator) with a redesigned parameter sweep (lin, log, list) and IHP sg13g2 corner examples (ESSERC 2024) | Active, but a separate schematic editor: an example to learn from, not to integrate |
| [cicwave](https://github.com/wulffern/cicwave) | PyQtGraph viewer: ngspice raw, Xyce `.prn`, pivot plots, sessions | MIT, 0.7.4 on 2026-11-07. Candidate for §2a |
| Chipify Qt GUI | Histograms, scatter, yield, dashboard | Apache-2.0, active |
| `cace-web` | CACE's web interface | Apache-2.0 |
| gaw (`gaw3-xschem`) | xschem sends nets to it (Alt-G); in the container | Bare-bones UI |
| Surfer | Analog raw support only requested (GitLab issue 391), not found shipped | Not usable for analog |
| spyci | Raw parser and plot CLI | MIT, last release 2020: use spicelib instead |
| IHP `ngspice_parallel_mc.py` | Parallel Monte Carlo from an xschem netlist (in `sg13g2_tests/`) | Reference for running corners and MC in parallel |

### 7.6 IHP sg13g2 models (IHP-Open-PDK `main`, `ihp-sg13g2/libs.tech/ngspice/`)

* Corner files under `models/`, by family: `cornerMOSlv.lib` and `cornerMOShv.lib` (`mos_tt`, `mos_ss`,
  `mos_ff`, `mos_sf`, `mos_fs`, each with `_mismatch`, plus `mos_tt_stat`); `cornerRES.lib` (`res_typ`,
  `res_bcs`, `res_wcs`, `_mismatch` versions, `res_stat`, `res_stat_mismatch`); `cornerHBT.lib` and
  `cornerCAP.lib` (`*_typ`, `*_bcs`, `*_wcs`, `_mismatch`, `*_typ_stat`); `cornerDIO.lib` (`dio_tt`, `dio_ss`,
  `dio_ff`, `dio_tt_stat`). `cornerMOSCAP.lib` also exists.
* A MOS corner section only sets `.param`s (for example `sg13g2_lv_nmos_ctl = 1.2080` in `mos_tt`) and then
  includes `sg13g2_moslv_mod.lib`. That is why `alterparam` might switch MOS corners in one run (§5).
* `mos_tt_stat` sets `*_norm` parameters, and `sg13g2_moslv_stat.lib` draws them with
  `gauss(<norm>, <sigma>, num_sigmas)`. IHP's `mc_lv_nmos_cs_loop.sch` runs 1000 samples in a `dowhile` loop with
  `reset` each time and `.param mc_ok=1`.
* IHP's `.spiceinit` adds `libs.tech/ngspice/models` (and the stdcell and IO spice folders) to `sourcepath`, and
  loads `psp103.osdi`, `psp103_nqs.osdi`, `r3_cmc.osdi`, `mosvar.osdi`, `cap_cmomi.osdi` and `cap_cmomf.osdi`.
* IHP ships Xyce versions of its MC tests (`libs.tech/xschem/sg13g2_tests_xyce/`).
