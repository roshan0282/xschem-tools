# xschem-tools guide

A walk through everything the add-on does, with the files it reads and writes and how each part works inside.
The [README](../README.md) is the short version. The interface with klayout-tools is the contract in
[contract/](../contract/README.md); planning and research notes are in [integration-map.md](integration-map.md).

Contents:

1. [Setting up](#1-setting-up)
2. [Drawing: hotkeys and stimulus symbols](#2-drawing-hotkeys-and-stimulus-symbols)
3. [The simulation config and the Simulation command dialog](#3-the-simulation-config-and-the-simulation-command-dialog)
4. [Extracted (post-layout) views](#4-extracted-post-layout-views)
5. [Sweeps (.step)](#5-sweeps-step)
6. [PVT batches through klayout-tools](#6-pvt-batches-through-klayout-tools)
7. [gm/ID readout and sizing](#7-gmid-readout-and-sizing)
8. [Optimization](#8-optimization)
9. [Cross-probing with KLayout](#9-cross-probing-with-klayout)
10. [Files the add-on writes](#10-files-the-add-on-writes)
11. [Requirements](#11-requirements)
12. [Troubleshooting](#12-troubleshooting)
13. [How it is built](#13-how-it-is-built)

A worked example runs through sections 3 to 8: the inverter testbench of `contract/fixtures/sch/` (`tb_inv.sch`,
the cell `inv.sch`), sky130A, a 20 ns transient with the measurement
`meas tran tpd_hl trig v(in) val=0.9 rise=1 targ v(out) val=0.9 fall=1`.

---

## 1. Setting up

The add-on is Tcl loaded by xschem through an xschemrc; it never patches xschem or redefines its procedures. Its
Python helpers (`python/`) run as separate processes.

**Hook the project's xschemrc once:**

```sh
/foss/designs/xschem-tools/scripts/hook-xschemrc.sh /foss/designs/<project>/xschemrc
/foss/designs/xschem-tools/scripts/hook-xschemrc.sh --create /foss/designs/<project>/xschemrc   # no rc yet
```

The script appends a marked block (`# >>> xschem-tools >>>` … `# <<< xschem-tools <<<`) that sources
`xschemrc.snippet`, after a timestamped backup (`xschemrc.bak.<date>`), and only if the block isn't there.
`--create` writes a new rc that loads the PDK's rc first. It never edits a PDK's or the system's xschemrc
([contract/environment.md](../contract/environment.md)).

**Start xschem from the project folder, with the PDK chosen:**

```sh
sak-pdk sky130A                  # or gf180mcuD, ihp-sg13g2 (the container starts with ihp-sg13g2)
cd /foss/designs/<project>       # xschem reads ./xschemrc from the folder it starts in
xschem tb_inv.sch &
```

What can go wrong here:

* The rc loads `$PDK_ROOT/$PDK/libs.tech/xschem/xschemrc`. With the container's default PDK a sky130 project
  gets IHP's symbols. `sak-pdk` also sets `SPICE_USERINIT_DIR`, which IHP's models need in plain xschem
  simulations (the add-on's own runs load IHP's OSDI models themselves).
* Started elsewhere, xschem reads `~/.xschem/xschemrc` instead and the add-on doesn't load.
* Settings go in the project rc **before** the hook block: `set xschem_tools_keys ltspice` (section 2).
* Netlisting never depends on the add-on: klayout-tools netlists the same schematics in batch with only the PDK's
  rc.

**Check it loaded:** a **Layout** menu, and in **Simulation**: Simulation command…, Simulate extracted views,
Sweep (.step)…, gm/ID of selected transistor, Open PVT results…, Optimize….

**Where netlists go.** Everything that netlists (sweeps, PVT, optimization, extracted views) uses xschem's netlist
folder, as xschem's own Simulate does. IHP's xschemrc sets it to `./simulations` in the project; sky130A and
gf180mcuD leave xschem's default, `~/.xschem/simulations`, which is **not kept** when the IIC-OSIC-TOOLS container
is recreated. Set `netlist_dir` in the project rc (before the hook) to keep results:

```tcl
set netlist_dir [pwd]/simulations
```

---

## 2. Drawing: hotkeys and stimulus symbols

### Keymaps

```tcl
set xschem_tools_keys free      ;# the default: only keys xschem leaves unused
set xschem_tools_keys ltspice   ;# free plus LTspice's single keys, replacing xschem's
set xschem_tools_keys none      ;# no keys (the menus still work)
```

| Key | Does | Keymap |
|---|---|---|
| F2 | Place a symbol (xschem's Insert) | free |
| F3 | Draw a wire | free |
| F4 | Place a net label | free |
| F5 | Delete | free |
| F6 | Copy (duplicate) | free |
| F7 | Move | free |
| F8 | Move, stretching wires (drag) | free |
| F9, Shift+F9 | Undo, redo | free |
| Ctrl+R | Rotate | free |
| Ctrl+Y | Redo | free |
| Ctrl+Shift+D | Simulation command dialog | free |
| Ctrl+Shift+L | Show the selection in the layout (KLayout) | free |
| Ctrl+Shift+G | gm/ID of the selected transistor (after an op run) | free |
| R, C, L, D, G | Place a resistor, capacitor, inductor, diode, ground (`devices/`) | ltspice |
| A | Simulation command dialog | ltspice |
| Ctrl+E | Mirror | ltspice |
| Ctrl+Z | Undo | ltspice |

`ltspice` replaces these xschem keys: `r` (rectangle), `c` (copy; F6 still copies), `l` (line), `d` (unselect),
`g` (half snap), `a` (make symbol from schematic; its menu entry still says `A`), Ctrl+E (back to parent;
BackSpace still works), Ctrl+Z (zoom out; the wheel still zooms). A key you set yourself in `replace_key` is left
alone. Keys standing for an xschem action go into xschem's `replace_key` table; the others are bound on a bind tag
placed before each drawing window's own, so windows opened later get them too.

### Stimulus symbols

`xschem_tools/vpulse.sym`, `vsin.sym`, `vpwl.sym`, `vexp.sym` and the current sources `ipulse.sym`, `isin.sym`,
`ipwl.sym`, `iexp.sym`: each writes one ngspice source line from its attributes; `dc` and `ac` (`ac="1 90"`) only
when set. All have `lvs_ignore=open`, so klayout-tools' importer keeps them out of layouts
([contract/symbols.md](../contract/symbols.md)). Note for sweeps: `alter <source> dc = …` changes a source's DC
value, not a pulse's levels, so step a plain DC source (`vsource.sym`).

---

## 3. The simulation config and the Simulation command dialog

### The config file

Each testbench `<name>.sch` has `<name>.sim.json` next to it ([contract/sim-config.md](../contract/sim-config.md),
schema `contract/sim-config.schema.json`). It is the source of truth; klayout-tools reads the same file.

```json
{
  "version": "0.8.1",
  "default": "schematic",
  "cells": {"inv": "schematic"},
  "layouts": {"inv": "inv.gds"},
  "models": {"pdk": "sky130A", "corner": "tt", "temperature": 27},
  "analyses": [
    {"type": "op"},
    {"type": "tran", "step": "10p", "stop": "20n"}
  ],
  "output": {"raw": "tb_inv.raw"},
  "control": ["meas tran tpd_hl trig v(in) val=0.9 rise=1 targ v(out) val=0.9 fall=1"]
}
```

* `analyses`: op, tran, ac, dc, noise, in the order they run.
* `models`: the PDK, the corner (`tt ss ff sf fs`, mapped onto each PDK's library sections) and the temperature.
* `control`: extra `.control` lines after the analyses: `meas`, `print`, `let`. **Sweeps, PVT batches and the
  optimizer read their measurements from `meas` lines here.**
* `cells`, `instances`, `default`, `layouts`: which netlist each cell is simulated from (section 4).

### The blocks it writes

`xschem_tools::simcfg::apply` (and OK in the dialog) writes two `code_shown.sym` blocks into the testbench:

* **SIMMODELS**: the PDK's model lines for the corner (`.lib …/sky130.lib.spice tt`; for IHP, `pre_osdi` lines
  and one `.lib` per device family), and `.temp`. PDK paths go through `tcleval($::env(PDK_ROOT)…)`, so no path is
  fixed in the schematic.
* **SIMCMD**: the `.control` block: `save all`, then each analysis followed by `write <name>.raw` (with
  `set appendwrite` after the first), so all analyses land in one raw file; then the control lines.

Both start with `* kt-sim-config <file> sha256=<hash of the config>`: a block older than its config is noticed,
and every run below offers to regenerate stale blocks before netlisting.

### The dialog

**Simulation > Simulation command…** (Ctrl+Shift+D, or A in the ltspice keymap): one tab per analysis (DC op pnt,
Transient, AC Analysis, DC Sweep, Noise), each with *Run this analysis* and the ngspice line it gives, and a tab
for the PDK, corner, temperature, raw file, extra model files and control lines. OK checks every value, writes
`<name>.sim.json` and places or updates both blocks; an invalid value is reported and nothing is written. A SIMCMD
written by hand is noticed (OK asks before replacing it), and so are other blocks with `.lib` lines (a PDK
template's `TT_MODELS`), which would load the models twice. Save the schematic afterwards as usual.

Then run with xschem's own **Simulate** (netlist + ngspice + the raw file), or any of the runs below.

---

## 4. Extracted (post-layout) views

A config can simulate a cell from its layout's extracted netlist:

```json
"cells": {"inv": "rc"},
"layouts": {"inv": "inv.gds"}
```

Views: `rc` (R and C), `c` (C only), `cc` (coupling C), `devices` (devices only), `schematic`. The kpex netlists
come from KLayout (**Verify > Extract parasitics**) and live in `inv.gds.kt/pex/<cell>_<MODE>.spice`.
`"instances": {"X1": "c"}` binds one instance and beats the cell's binding.

**Simulation > Simulate extracted views**:

1. offers to regenerate SIMCMD and SIMMODELS if they are older than the config;
2. netlists the testbench into the netlist folder;
3. runs `python3 -m klayout_tools.sim <netlist> --config <name>.sim.json --deck-only` (SIM-8): klayout-tools
   writes the deck with every bound cell replaced by a wrapper around its extracted netlist, in `<netlist>.kt/`,
   and prints its path and notes (an extracted netlist older than its layout, a missing view simulated from the
   schematic);
4. runs `ngspice -b` on that deck in its folder; ngspice's output goes to `<deck>.log`;
5. loads the raw file: the first tran, ac or dc plot into xschem's waves, or annotates an op-only run on the
   schematic.

All in the background; the status bar shows the steps, then the `meas` results and klayout-tools' notes.
klayout-tools is found in `$KLAYOUT_TOOLS/python`, `~/.klayout/salt/klayout-tools/python` or
`/foss/designs/klayout-tools/python`. A config with only schematic views is refused: that is xschem's Simulate.

The same bindings apply to sweeps, PVT batches and optimization: each assembles the deck the same way first.

---

## 5. Sweeps (.step)

**Simulation > Sweep (.step)…** steps the testbench like LTspice's `.step`: every combination of up to four rows
runs, the first row outermost. The dialog edits `<name>.sweep.json`:

```json
{"version": "0.1.0",
 "axes": [
   {"type": "corner",      "values": ["tt", "ss"]},
   {"type": "temperature", "values": [-40, 125]},
   {"type": "source", "name": "VDD", "values": [1.62, 1.98]}
 ],
 "plot": ["out"]}
```

| Row type | Name | Values |
|---|---|---|
| corner | | any of `tt ss ff sf fs` |
| temperature | | °C: a list, or `lin` start stop step |
| param | a `.param` of the testbench | a list (`1k 2k 4k`), `lin` {start, stop, step}, `dec`/`oct` {start, stop, points per decade/octave} |
| source | a V or I source | its DC value, as for param |

Numbers take SPICE suffixes (`10p`, `2.2k`, `1meg`); units after them are ignored (`27C`, `1.8V`), and ngspice
gets plain numbers. At most 1000 runs. *Plot* lists the nodes for the graph (`out`, `v(out)`, `i(vdd)`). The
dialog counts the runs as you type and refuses an invalid row before writing anything.

### What Run does

1. Regenerates stale blocks (asks), netlists the testbench; with extracted views, klayout-tools assembles it.
2. Writes one deck per corner into `<netlist folder>/<name>.sweep/` (`<name>.<corner>.spice`): a `.lib` section
   can't change inside one ngspice run, so each corner is its own process. SIMMODELS gets the corner's sections,
   and SIMCMD becomes a loop:

   ```text
   foreach xt_0 -40 125
     foreach xt_1 1.62 1.98
       reset
       option temp = $xt_0
       alter VDD dc = $xt_1
       echo xt-run
       op
       write tb_inv.tt.raw
       set appendwrite
       tran 1e-11 2e-08
       write tb_inv.tt.raw
       meas tran tpd_hl …
       meas tran xt_hi0 max v(out)
       meas tran xt_lo0 min v(out)
     end
   end
   ```

   Parameters are set with `alterparam` before `reset` (which re-reads the netlist with them); temperature and
   sources after it (reset would undo them). Every pass appends its plots to the corner's raw file, one dataset
   per run. `echo xt-run` separates the runs' measurements in ngspice's output; the hidden `xt_hi`/`xt_lo`
   measures give the graph's y range (for ac, in dB).
3. Runs the corners in parallel (up to the number of cores), in the background.
4. Places a graph below the drawing (or updates the one it placed before, marked `xt_sweep=1`): one wave per run
   and plotted node, each with its own color and a legend naming the run (`ss 125°C VDD=1.98`), x set to the
   analysis (log frequency for ac, in dB), y to the data. The graph names each run's raw file and dataset, so it
   reloads by itself (`autoload=1`).
5. Shows a table of every run's measurements, sortable by column, also written to `measures.csv`.

If you leave the testbench (another schematic, or into a subcircuit) before the runs end, no graph is placed;
the status bar says where the raw files are.

**Pre- vs post-layout:** run once with `"inv": "schematic"`, once with `"inv": "rc"`. The decks are the same apart
from the cell, so the two `measures.csv` compare run by run.

---

## 6. PVT batches through klayout-tools

When the sweep's rows are only corners, temperatures and one supply (a V source), the dialog's **PVT batch** runs
them through klayout-tools' batch runner instead (contract [pvt-results.md](../contract/pvt-results.md), SIM-9):

```text
python3 -m klayout_tools.sim.pvt <netlist> --config <name>.sim.json \
    --corners=tt,ss --temps=-40,125 --supply=VDD --supplies=1.62,1.98
```

Rows left out stay at the config's corner and temperature, as in an interactive sweep; without a source row the
supply stays as the netlist has it. klayout-tools assembles the deck with the config's views, writes one deck per
condition in `<netlist>.kt/pvt/` with its own raw file (`<stem>.<tag>.raw`, tags like `ss_v1620_t125`), runs them
(a smoke run first, one ngspice thread each, a memory cap, and **resume**: a condition whose deck and inputs
haven't changed since a successful run isn't run again), and writes `results.json`.

The add-on then shows:

* a table of the conditions: tag, corner, supply, temperature, status, every measurement. A failed condition is
  red; selecting it shows its error. Double-click loads a condition's raw file into xschem;
* the sweep graph with the plotted nodes of every successful condition, y from the raw files;
* a note when the sim config changed since the batch ran (its SHA-256 is in `results.json`).

**Simulation > Open PVT results…** shows any `results.json` (it starts in this testbench's
`<netlist>.kt/pvt/`). It reads contract 0.8 and later 0.x files.

Interactive sweep or PVT batch? The same conditions give the same numbers (the tests compare `tpd_hl` for eight
conditions, within 0.5%). The sweep loads the models once per corner and can step parameters; the batch keeps
run records, resumes, and writes the contract's file that other klayout-tools tools read.

---

## 7. gm/ID readout and sizing

### Readout

Run the testbench with an op analysis, select a transistor (an instance whose symbol's `type` is nmos or pmos),
and use **Simulation > gm/ID of selected transistor** (Ctrl+Shift+G). It works inside subcircuits too.

* **Bias:** the add-on reads the testbench's op raw file again each time (`<netlist folder>/<raw name>`, from the
  config's `output.raw`), so a new run is always seen, and pins the file to the top level
  (`xschem set raw_level 0`) so ports map up to the testbench's nets. Each pin's net goes through
  `xschem resolved_net`; ground (`0`, `gnd`) is 0 V. Drain and source swap when the drain is the lower end (NMOS)
  or higher (PMOS); PMOS tables hold magnitudes (VSG, VSD, VBS).
* **Device:** `w`/`W`, `l`/`L`, `ng`/`nf`, `m`/`mult`, read in µm: `0.5u` and `5e-7` are metres, a plain number
  of 1e-3 or more is µm (sky130's `W=1`).
* **Table:** `<model>.mat`, the model being the instance's `model` attribute or its symbol's name, looked for in
  `$XT_GMID_DIR` (colon separated), `<testbench folder>/gmid/`, then `/foss/examples/analog-course/gmid` (IHP's
  `sg13_lv_nmos`, `sg13_lv_pmos`, `sg13_hv_nmos`, `sg13_hv_pmos`, from IIC-OSIC-TOOLS' analog course).
* **Shown:** gm/ID and the inversion level (weak ≥ 20/V, moderate ≥ 10/V, else strong), fT (gm/Cgg/2π), gm/gds,
  VT, the drain current the table predicts for W × m, the table's corner and temperature.

A table holds one device of a reference width (IHP's: 5 µm). Current per µm depends on the finger width (W/ng),
so the predicted current is the table's only near that width: on IHP's tables it matches ngspice within 1% at
5 µm fingers (also 10 µm in two fingers), but is 10% off for one 10 µm finger and 14% off at 1 µm. The readout
warns when the finger width is more than 20% from the table's. gm/ID, fT and gm/gds change much less.

No drain current (VDS = 0, or the device off) is reported as such: gm/ID isn't defined there.

### Sizing

**Size…** in the readout: give gm/ID, the drain current (`20u`), L (µm or with a unit: `0.5`, `500n`), VDS and
VSB (preset from the operating point). **Compute** gives W, the number of fingers (`round(W / table width)`, so
each finger is near the table's width), VGS, fT and gm/gds; with `m` > 1 the current is shared by the m devices.
**Apply** writes W, L and the fingers to the instance with their attribute names and unit style (`10u` stays
`…u`, sky130's plain µm stays plain), as one undo step. Changing a field after Compute disables Apply until the
next Compute; Apply refuses if you have moved to another schematic.

### Tables for sky130A and gf180mcuD

None ship with the PDKs. Make them once with pygmid's sweep mode (`python3 -m pygmid --mode sweep --config
<file>`, a techsweep config naming the PDK's models and ranges), and put `<model>.mat` in the testbench's `gmid/`
folder or a folder in `$XT_GMID_DIR`.

The lookups run in `python/xt_gmid.py` (pygmid, numpy), one process per request (about a second).

---

## 8. Optimization

**Simulation > Optimize…** sizes the circuit automatically: it varies `.param`s of the testbench until the
measurements meet their goals, at every condition you give. The engine is [PyOPUS](https://codeberg.org/arpadbuermen/PyOPUS)'s
optimizers; the evaluation is the add-on's own (the same loop as a sweep).

### Preparing the testbench

* The circuit uses the variables as parameters: in `inv.sch`, M1's `W={wn}` (in the `.sch` file, `W=\{wn\}`).
* The testbench defines them, in a code block (`code_shown.sym`, value `.param wn=1`) or a `param.sym`
  (value `wn=1`). Apply writes the result back there. A `.param` defined elsewhere (an included file) can still
  be optimized, but not applied.
* The config's `control` lines have the `meas` results the goals use.

### The dialog and `<name>.opt.json`

```json
{"version": "0.1.0",
 "variables": [{"name": "wn", "min": "0.42", "max": "5", "scale": "log"}],
 "conditions": [{"type": "corner", "values": ["tt", "ss"]},
                {"type": "temperature", "values": [-40, 125]}],
 "goals": [{"measure": "tpd_hl", "kind": "below", "value": "15p"},
           {"measure": "tpd_lh", "kind": "min"}],
 "method": "hj", "max_evals": 200}
```

* **Variables:** up to four rows: the `.param`'s name, its range, `lin` or `log` scale (log for widths and
  resistors spanning decades), and optionally a start (`init`; else its value in the schematic, else the middle
  of the range). A first dialog offers the testbench's `.params`, a quarter to four times their value, log; the
  *Now in the schematic* column shows each one's value and where it is defined.
* **Conditions:** corners, temperatures, and a supply source with its values: every candidate runs at all of
  them (every combination, as a sweep). Empty: the config's corner and temperature.
* **Goals**, on `meas` results, each judged on its **worst case** over all conditions:

  | Kind | Means | Worst case |
  |---|---|---|
  | `min` | as small as possible (the objective) | the largest value |
  | `max` | as large as possible | the smallest value |
  | `below` | at most `value` (a limit) | the largest value |
  | `above` | at least `value` | the smallest value |
  | `target` | as close to `value` as possible | the value furthest from it |

* **Method:** `hj` (Hooke-Jeeves: local, quick with few variables, the default), `boxcomplex` (Box's complex:
  local, robust), `psade` (parallel simulated annealing / differential evolution: global, needs many
  candidates). **Most candidates** caps the run.

![The Optimize dialog](img/opt-dialog.png)

### What Run does

1. Regenerates stale blocks, netlists the testbench (with extracted views, klayout-tools assembles it), and
   writes one deck per corner into `<netlist folder>/<name>.opt/`, with the sweep's loop over the other
   conditions, a `* xt-opt-params` line before each `reset`, and no raw files.
2. Starts `python/xt_opt.py` with `job.json` (decks, variables in SI units, goals, method). It keeps **one
   ngspice running per corner** (`ngspice -p` on the deck's netlist, `<corner>.base.spice`): loading sky130's
   models takes about 13 s, so they load once, and each candidate sends the control block through stdin with
   `alterparam <name> = <value>` lines, then reads the measurements back (well under a second per run for the
   inverter). Corners run side by side.
3. Each candidate's cost, from the goals' worst cases:
   * objectives: `min` adds worst / |its value at the start|, `max` subtracts it, `target` adds
     |worst − value| / |value|;
   * limits: `below`/`above` add 100 × how far past the limit (relative to it) when violated;
   * a run that misses a measurement costs 1 000 000, so the optimizer leaves that region.
   Variables are normalized to 0…1 (log scale: of the logarithm), so the optimizers see a unit box.
4. A progress window shows each candidate, its cost and the best point so far. **Stop** ends it; the best point
   found is kept (the helper rewrites `result.json` at every improvement).
5. The result window: each variable's start and best value and where it is defined; each goal's worst case at
   the start and at the best point, with *met* / *NOT met* for limits.
6. **Apply** writes the best values into the `.param` definitions, in their unit style (`1u` stays `…u`), as one
   undo step. Run the testbench again (or a sweep) to look at the result.

![The result of a run](img/opt-result.png)

Checked (tests/test_opt.sh): the inverter's NMOS width as `wn`, the target `tpd_hl` taken from a sweep at
`wn = 2`, started from `wn = 1`: Hooke-Jeeves finds 2 within 3% and the target within 1%, Apply writes
`.param wn=2`, and one undo restores `wn=1` (45 candidates, 29 s on sky130A). On a resistor divider with known
answers, Hooke-Jeeves, BoxComplex and PSADE find them within 1%, also the worst case over two corners.

Limits: no Monte Carlo yet; variables are `.param`s (not instance attributes directly); a `tcleval(…)` block's
`.param`s are not rewritten.

---

## 9. Cross-probing with KLayout

The **Layout** menu talks to klayout-tools in KLayout on `127.0.0.1`, port `$KT_LAYOUT_PORT` (default 2023), in
newline-delimited JSON ([contract/messages.md](../contract/messages.md)):

* **Show selection in layout** (Ctrl+Shift+L): selects and zooms to the selected instances in the layout linked
  to this schematic. Vector instances go one bit each (`M5[1:0]` as `M5[1]`, `M5[0]`); inside a block the path
  starts at the top (`x2[1]/M1`). Labels and pins are left out.
* **Push to layout (saves first)**: saves the schematic if needed, then runs Update from schematic in KLayout.
  Top schematic only, and never a testbench (a schematic with a SIMCMD block).
* **Check KLayout connection**.

Replies show at the right end of the status bar for 15 s. xschem never waits: no listener is reported at once,
no answer after 2 s. The other direction (KLayout's Show selection in xschem, Follow xschem selection) uses
xschem's own Tcl server, which the add-on turns on (`xschem_listen_port`, `$KT_XSCHEM_PORT`, default 2021). Only
the first xschem gets the port; give a second one its own `KT_XSCHEM_PORT` (and a KLayout with the same value).

---

## 10. Files the add-on writes

Next to the testbench (`<name>.sch`):

| File | Written by | What |
|---|---|---|
| `<name>.sim.json` | Simulation command dialog | The simulation config (contract) |
| `<name>.sweep.json` | Sweep dialog | Sweep rows and plotted nodes |
| `<name>.opt.json` | Optimize dialog | Variables, conditions, goals, method |
| SIMCMD, SIMMODELS blocks in `<name>.sch` | apply / dialog OK | The control block and model lines |
| a graph (rect, `xt_sweep=1`) in `<name>.sch` | Sweep, PVT | The sweep graph |
| `.param` lines in `<name>.sch` | Optimize > Apply | The best values |

In xschem's netlist folder (section 1):

| Path | What |
|---|---|
| `<name>.spice`, `<name>.raw` | xschem's netlist, the plain run's raw file |
| `<name>.spice.kt/` | klayout-tools' assembled deck (extracted views), `<deck>.log` |
| `<name>.sweep/` | `<name>.<corner>.spice`, `.raw` (one dataset per run), `.log`; `measures.csv` |
| `<name>.spice.kt/pvt/` | PVT batch: one deck, raw file, log and run record per condition; `results.json` |
| `<name>.opt/` | `job.json`, `<name>.<corner>.spice` and `.base.spice`, `.eval.log` (last candidate), `result.json` |

Each run replaces its own folder (`.sweep/`, `.opt/`); a PVT batch keeps its folder to resume.

---

## 11. Requirements

All in IIC-OSIC-TOOLS:

| Needs | For | Found |
|---|---|---|
| xschem 3.4.8RC, Tcl 8.6, tcllib (json) | everything | the container |
| ngspice (47 checked) | every run | `PATH` |
| klayout-tools (contract 0.8.x) | extracted views, PVT batches, cross-probing | `$KLAYOUT_TOOLS/python`, KLayout's Salt folder, `/foss/designs/klayout-tools/python` |
| pygmid, numpy, scipy | gm/ID | system Python (`python3 -I`) |
| PyOPUS 0.14 (AGPL-3.0), numpy | optimization | `/foss/tools/pyopus` through `PYTHONPATH` (`python3 -P -s`) |
| gm/ID tables | gm/ID | IHP's in `/foss/examples/analog-course/gmid`; others made with pygmid |

A missing piece is reported when its menu entry is used; the rest keeps working.

---

## 12. Troubleshooting

| Symptom | Cause, fix |
|---|---|
| No Layout menu, no Simulation entries | xschem not started in the project folder, or the rc not hooked (section 1) |
| "The SIMCMD and SIMMODELS blocks don't match" | The config changed since the blocks were written: answer OK to regenerate |
| "the netlist's SIMCMD block is not the config's" | The blocks were edited by hand: regenerate them (Simulation command…, OK) |
| Sweep: "is stepped twice", "not a source name" | The sweep file's rows; the dialog shows the reason under the rows |
| Sweep graph empty after a sweep | No *Plot* nodes, or the config has no tran/ac/dc analysis |
| PVT batch button greyed out | A param row, two source rows, or an I source: those are interactive only |
| "This klayout-tools has no PVT batch command" | klayout-tools older than contract 0.8.0: update it |
| PVT: "didn't run (exit 2)" | klayout-tools' message follows: often a netlist without the PDK's `.lib` line (regenerate SIMMODELS) or a supply source that isn't in the netlist |
| gm/ID: "No operating point" | Run the testbench with an op analysis first; the raw file is `<netlist folder>/<raw name>` |
| gm/ID: "No gm/ID table <model>.mat" | No table for that device (sky130A, gf180mcuD): make one with pygmid (section 7) |
| gm/ID: "outside the table" | The bias or L is outside the table's sweep (IHP: VGS, VDS 0–1.5 V, L 0.13–10 µm) |
| Optimize: every candidate costs 1e6 | A goal's measurement is missing in some run: check the `meas` line in the config and `<name>.opt/<name>.<corner>.eval.log` |
| Optimize: Apply greyed out | None of the variables is defined by a `.param` in the testbench (section 8) |
| Results gone after recreating the container | The netlist folder was `~/.xschem/simulations`: set `netlist_dir` in the project rc |

---

## 13. How it is built

### Layout of the repository

| Path | What |
|---|---|
| `xschemrc.snippet` | rc-time settings (ports, symbol path, keymap), sourced by the hook block, guarded against twice |
| `tcl/xschem_tools.tcl` | Loaded through `tcl_files`; sources the rest; menus |
| `tcl/keys.tcl` | Keymaps |
| `tcl/layout.tcl` | Cross-probing |
| `tcl/simcfg.tcl`, `tcl/simdlg.tcl` | The sim config, its blocks, the dialog |
| `tcl/simrun.tcl` | Simulate extracted views; background processes; the deck (netlist or assembled) |
| `tcl/sweep.tcl`, `tcl/sweeprun.tcl` | Sweeps: file, plan, loop decks, measures (plain Tcl); dialog, runs, graph, table |
| `tcl/pvt.tcl` | PVT batches and results |
| `tcl/gmid.tcl`, `python/xt_gmid.py` | gm/ID |
| `tcl/opt.tcl`, `python/xt_opt.py` | Optimization |
| `symbols/xschem_tools/` | Stimulus symbols |
| `scripts/hook-xschemrc.sh`, `scripts/check-contract.sh` | Hooking an rc; comparing `contract/` with klayout-tools |
| `contract/` | Read-only copy of klayout-tools' `docs/contracts/xschem/` |
| `tests/` | One script per part; the xschem parts run under Xvfb (`tests/tcl/*_gui.tcl`) |

Each Tcl file has a plain part (no `xschem` calls) that the tests run in `tclsh`, and an xschem part. Long work
runs in the background through pipes and fileevents, so xschem stays responsive; nothing redefines xschem's
procedures or changes its own Simulate.

### xschem behaviour the add-on works around

Found while building (xschem 3.4.8RC); each is handled in the code:

* `xschem setprop rect … -fast` (the order the manual shows) crashes xschem; `setprop -fast rect …` is the
  working order. Graph attributes are set when the graph is placed, or with plain `setprop`.
* `xschem raw clear` on the loaded file, then `xschem raw rawfile`, crashes xschem: y ranges come from hidden
  `meas` lines (sweeps) or from reading each raw file (PVT) instead.
* `xschem raw_read` inside a subcircuit ties the file to that level, and `resolved_net` stops mapping ports up:
  the gm/ID readout sets `raw_level 0`.
* `xschem descend` into a modified schematic waits on a save dialog.
* xschem's `simulate` changes to the netlist folder; a graph's `fullxzoom` needs a loaded raw file, and
  `fullyzoom` sets nothing: the add-on sets x1/x2/y1/y2 itself, and `autoload=1` for graphs naming their own raw
  files.

### ngspice behaviour it relies on

* `alterparam` before `reset` re-evaluates `.param`s, also those used inside subcircuits; `option temp` and
  `alter <src> dc` must come after `reset`. Nested `foreach` works, also typed into `ngspice -p`.
* `alter dc` doesn't change a pulse source's levels.
* `meas` has `vdb()` for voltages only; currents are left out of ac y ranges.
* In pipe mode ngspice answers line by line; the optimizer reads it through a thread (a `select()` on Python's
  buffered pipe would miss lines it had already read).

### Tests

```sh
scripts/check-contract.sh      # contract/ matches klayout-tools
tests/test_hook.sh             # hook-xschemrc.sh against contract/fixtures/xschemrc
tests/test_keys.sh             # keymaps, key events sent to xschem under Xvfb
tests/test_layout.sh           # cross-probing, against a stand-in listener
tests/test_symbols.sh          # stimulus symbols netlisted by xschem and run in ngspice, every PDK
tests/test_simcfg.sh           # config -> blocks, applied in xschem and simulated
tests/test_simdlg.sh           # the dialog under Xvfb
tests/test_simrun.sh           # extracted views: klayout-tools' deck, ngspice, loading
tests/test_sweep.sh            # sweeps: file, loop in ngspice (tran and ac), a run in xschem, post-layout corners
tests/test_pvt.sh              # PVT batches against the interactive sweep; results.json against the schema
tests/test_gmid.sh             # gm/ID against ngspice (IHP), readout and sizing in xschem
tests/test_opt.sh              # optimization: file, .params, the helper on known answers, a run in xschem
```

`KEEP=1` keeps a test's work folder; `SHOTS=<dir>` saves the screenshots used in these docs. The xschem parts
skip, with a note, when xschem, Xvfb, ngspice, klayout-tools, pygmid or PyOPUS is missing.
