# xschem-tools

A Tcl add-on for xschem: LTspice-style hotkeys and placement, a simulation-command dialog, parametric stimulus
symbols, sweeps across corners, temperatures, parameters and supplies, PVT batches, gm/ID readout and sizing,
optimization, post-layout simulation, and two-way cross-probing with
[klayout-tools](https://github.com/uoftasic/klayout-tools). It is loaded from an xschemrc and never patches
xschem.

**[docs/guide.md](docs/guide.md)** covers every part in detail: the files read and written, how each run works,
requirements and troubleshooting. This README is the short version.

| Part | Menu | Section |
|---|---|---|
| Hotkeys, stimulus symbols | | [Hotkeys](#hotkeys), [Stimulus symbols](#stimulus-symbols) |
| Simulation config and its dialog | Simulation > Simulation command… | [Simulation config](#simulation-config) |
| Post-layout views (kpex netlists) | Simulation > Simulate extracted views | [Extracted views](#extracted-views) |
| LTspice-style `.step` sweeps | Simulation > Sweep (.step)… | [Sweeps](#sweeps-step) |
| PVT batches (klayout-tools) | Sweep dialog > PVT batch; Simulation > Open PVT results… | [PVT batches](#pvt-batches-klayout-tools) |
| gm/ID readout and sizing | Simulation > gm/ID of selected transistor | [gm/ID](#gmid) |
| Optimization (PyOPUS) | Simulation > Optimize… | [Optimization](#optimization) |
| Cross-probing with KLayout | Layout | [Cross-probing](#cross-probing-with-klayout) | The interface with klayout-tools is the contract in
[contract/](contract/README.md), a read-only copy of klayout-tools' `docs/contracts/xschem/`.

Runs in the IIC-OSIC-TOOLS container (or one laid out like it), from `/foss/designs/xschem-tools`.

## Install and start

### Project launcher

From a graphical session in the container, run:

```sh
/foss/designs/xschem-tools/scripts/project-launcher.py
```

Choose a project folder, PDK, and schematic. You can also select a layout and change
the simulation output folder (the default is `simulations/` inside the project).
Use **Set Up Xschem Integration** once to create or hook the project's xschemrc, then
**Save Project** to keep the settings. Use **Open Xschem**, **Open KLayout**, or
**Open Both**.

Use **Installation → Find Tools in Folder…** for an installation under a folder such
as `.tooling`. It fills in paths it recognizes. You can also browse for the
`xschem-tools` and `klayout-tools` folders individually, and set the KLayout data
folder, PDK root, and tool executables. Use **Cross-probing** to set the ports.

The launcher passes the selected add-on paths to both tools. The existing Xschem
hook respects `XSCHEM_TOOLS`, so moving the add-on only requires selecting its
new folder. KLayout can load a selected checkout directly. If the KLayout data
folder already loads another copy of klayout-tools through Salt, choose that
copy or use a separate KLayout data folder.

The launcher uses Python 3 with Tkinter. In the container, it saves named
profiles in `/foss/designs/.xschem-tools/projects.json` so they survive recreation.
Use `--profiles /path/to/projects.json` to select another file.

### Manual setup

**Once per project:** hook the project's xschemrc (see [contract/environment.md](contract/environment.md)). The
script only appends a marked block, once, after a timestamped backup; `--create` writes a new rc that loads the
PDK's rc, then the add-on.

```sh
/foss/designs/xschem-tools/scripts/hook-xschemrc.sh /foss/designs/<project>/xschemrc
/foss/designs/xschem-tools/scripts/hook-xschemrc.sh --create /foss/designs/<project>/xschemrc   # no rc yet
```

**Every time, in the shell you start xschem from:**

```sh
sak-pdk sky130A                  # or gf180mcuD, ihp-sg13g2: the container starts with ihp-sg13g2
cd /foss/designs/<project>       # xschem reads ./xschemrc from the folder it is started in
xschem top.sch &
```

For a manual launch with the add-ons under a different directory, set their paths
before starting the tools. Use the path as seen inside the container:

```sh
export XSCHEM_TOOLS=/path/to/.tooling/xschem-tools
export KLAYOUT_TOOLS=/path/to/.tooling/klayout-tools
```

* **Pick the PDK first.** The rc loads `$PDK_ROOT/$PDK/libs.tech/xschem/xschemrc`, so with the container's
  default a sky130 project gets IHP's libraries. `sak-pdk` also sets `SPICE_USERINIT_DIR`, which ngspice
  needs to load IHP's models; `export PDK=sky130A` alone does not.
* **Start xschem in the project folder.** The folder of the schematic doesn't count: `xschem
  /foss/designs/<project>/top.sch` started elsewhere reads `~/.xschem/xschemrc` instead, and the add-on doesn't
  load. Hooking `~/.xschem/xschemrc` too works, but `$HOME` is not kept when the container is recreated, so
  that hook has to be redone then.
* **Settings go in the project rc, before the hook block** (`set xschem_tools_keys ltspice`, see
  [Hotkeys](#hotkeys)). Ports come from the environment, set before starting xschem and KLayout alike:
  `KT_XSCHEM_PORT` (xschem's Tcl server, default 2021) and `KT_LAYOUT_PORT` (KLayout's listener, default 2023).
* **Netlists and results go to xschem's netlist folder.** IHP's rc sets `./simulations`; sky130A and gf180mcuD
  leave xschem's default `~/.xschem/simulations`, which is lost when the container is recreated. Add
  `set netlist_dir [pwd]/simulations` to the project rc, before the hook block, to keep them.
* **One xschem for cross-probing.** Only the first xschem gets port 2021; a second one starts normally, with no
  warning, but KLayout's Show selection in xschem keeps going to the first. Give the second its own
  `KT_XSCHEM_PORT` (and start a KLayout with the same value) if both need it.
* **Check it loaded:** xschem has a **Layout** menu, and **Simulation > Simulation command…**, **Simulate
  extracted views**, **Sweep (.step)…**, **gm/ID of selected transistor**, **Open PVT results…** and
  **Optimize…**. Cross-probing also needs KLayout running with klayout-tools and the layout linked to the
  schematic; **Layout > Check KLayout connection** tells you whether it is listening.

## Hotkeys

LTspice-style keys, in two keymaps. Pick one with a line in the xschemrc, before the hook block:

```tcl
set xschem_tools_keys ltspice   ;# or free (the default), or none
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

`free` uses only keys xschem leaves unused, so all of xschem's own keys keep working. `ltspice` adds keys that
replace xschem's: `r` (rectangle), `c` (copy; F6 still copies), `l` (line), `d` (unselect), `g` (half snap),
`a` (Symbol > Make symbol from schematic, whose menu entry still shows `A`), Ctrl+E (back to parent; BackSpace still goes
back), Ctrl+Z (zoom out; the mouse wheel still zooms). A key you have set yourself in `replace_key` is left
alone. Keys that stand for an xschem action are added to xschem's `replace_key` table; the others are bound on a
bind tag in front of each drawing window's own.

## Cross-probing with KLayout

The **Layout** menu talks to klayout-tools in KLayout over `127.0.0.1`, port `$KT_LAYOUT_PORT` (default 2023)
([contract/messages.md](contract/messages.md)):

* **Show selection in layout** (Ctrl+Shift+L): selects and zooms to the selected instances in the layout linked
  to this schematic. Vector instances are sent one bit each (`M5[1:0]` as `M5[1]`, `M5[0]`), and inside a block
  the path starts at the top (`x2[1]/M1`). Labels and pins are left out.
* **Push to layout (saves first)**: saves the schematic if it has changes, then runs Update from schematic in
  KLayout; its report is shown there. Only from the top schematic, and never for a testbench (a schematic with a
  SIMCMD block).
* **Check KLayout connection**: whether KLayout is listening.

Replies are shown at the right end of xschem's status bar for 15 s. xschem never waits on KLayout: if it is not
listening, the message says so at once; if it doesn't answer, the request gives up after 2 s.

The other direction (KLayout's Show selection in xschem and Follow xschem selection) uses xschem's own Tcl
server, which the add-on turns on (`xschem_listen_port`, `$KT_XSCHEM_PORT`, default 2021).

## Stimulus symbols

`xschem_tools/vpulse.sym`, `vsin.sym`, `vpwl.sym`, `vexp.sym` and the current versions `ipulse.sym`, `isin.sym`,
`ipwl.sym`, `iexp.sym`. Each writes an ngspice source; `dc` and `ac` (for example `ac="1 90"`) are written only
when set. They are left out of LVS netlists (`lvs_ignore=open`), so a layout import never sees them.

![The eight stimulus symbols](docs/img/stimulus-symbols.png)

## Simulation config

Each testbench `<name>.sch` has a config next to it, `<name>.sim.json`
([contract/sim-config.md](contract/sim-config.md)): the analyses (op, tran, ac, dc, noise), the raw file, extra
control lines, and the PDK, corner and temperature. It is the source of truth. `tcl/simcfg.tcl` checks it and
writes two code blocks into the testbench: SIMMODELS (the PDK's model lines for the corner, `.temp`) and SIMCMD
(the `.control` block: each analysis followed by `write <name>.raw`, so all analyses land in one raw file). Each
block starts with the config's SHA-256, so a block older than its config is noticed.

**Simulation > Simulation command…** opens a dialog for the testbench shown: one tab per analysis (DC op pnt,
Transient, AC Analysis, DC Sweep, Noise), each with a *Run this analysis* box and the ngspice line it gives, and
a tab for the PDK, corner, temperature, raw file, extra model files and extra `.control` lines. OK checks the
values, writes `<name>.sim.json` and places or updates both blocks; an invalid value is reported and nothing is
written. Save the schematic afterwards as usual. The dialog notes a SIMCMD written by hand (OK asks before
replacing it) and other blocks with `.lib` lines, such as a PDK template's `TT_MODELS`, which would load the
models twice.

![The Transient tab](docs/img/simcmd-transient.png)
![The Models and output tab](docs/img/simcmd-models.png)

The same from xschem's Tcl console, after editing the file by hand:

```tcl
xschem_tools::simcfg::apply          ;# reads <name>.sim.json, places or updates both blocks
```

![The inverter testbench after apply](docs/img/sim-blocks.png)

### Extracted views

A config can bind a cell to its layout's kpex netlist instead of its schematic: `"cells": {"inv": "rc"}` (or
`c`, `cc`, `devices`; see [contract/sim-config.md](contract/sim-config.md), Netlist source), with `"layouts":
{"inv": "inv.gds"}`. The kpex netlists come from KLayout (**Verify > Extract parasitics**) and sit in
`inv.gds.kt/pex/`. **Simulation > Simulate extracted views** then:

1. regenerates SIMCMD and SIMMODELS if they are older than the config (it asks first),
2. netlists the testbench into xschem's netlist folder, as Simulate does,
3. has klayout-tools assemble the deck (`python3 -m klayout_tools.sim <netlist> --config <name>.sim.json
   --deck-only`): the netlist with each bound cell replaced by its extracted netlist, in `<netlist>.kt/`,
4. runs `ngspice -b` on that deck in its folder, keeping ngspice's output next to it (`<deck>.log`),
5. loads the raw file into xschem (the first tran, ac or dc plot; an op-only run is annotated on the schematic).

Every step runs in the background. The status bar shows progress, then the `meas` results and any klayout-tools
note, such as an extracted netlist that is older than its layout. klayout-tools is found in `$KLAYOUT_TOOLS/python`,
the active KLayout data folder's `salt/klayout-tools/python`, or `/foss/designs/klayout-tools/python`. A config with only schematic views
is refused: use xschem's own **Simulate**, which this leaves untouched.

## Sweeps (.step)

**Simulation > Sweep (.step)…** steps a testbench the way LTspice's `.step` does. It edits `<name>.sweep.json` next
to the testbench (up to four rows, every combination runs, first row outermost):

| Step | Name | Values |
|---|---|---|
| corner | | `tt ss ff sf fs` (any of them) |
| temperature | | °C: a list, or start stop step (lin) |
| param | a `.param` of the testbench | a list (`1k 2k 4k`), lin, or start stop points per decade (dec) / octave (oct) |
| source | a V or I source | its DC value, as for param |

**Run** netlists the testbench and writes one deck per corner into `<netlist folder>/<name>.sweep/`. The SIMCMD
block becomes a loop: each pass sets the parameters (`alterparam`), resets, sets the temperature and sources,
then runs the testbench's analyses, so every run lands in the corner's raw file as one dataset. A `.lib` section
can't change inside an ngspice run, so each corner is its own ngspice process; they run in parallel in the
background. Then:

* a graph below the drawing shows the nodes listed under *Plot*: one wave per run, each with its own color and a
  legend naming its values (`ss 125°C VDD=1.98`), x and y set to the data. Running again updates the same graph;
* a table lists each run's `meas` results (sortable by column), also saved as `<name>.sweep/measures.csv`.

![The sweep dialog](docs/img/sweep-dialog.png)
![Eight runs of the inverter in one graph](docs/img/sweep-graph.png)
![The measurements of each run](docs/img/sweep-table.png)

**Post-layout corners:** when `<name>.sim.json` binds a cell to an extracted view (`"cells": {"inv": "rc"}`, as
for Simulate extracted views), Run first has klayout-tools assemble the deck with the kpex netlist
(`--deck-only`), then makes every corner's deck from it. Run once with `schematic` and once with `rc` to compare
pre- and post-layout across the same corners.

### PVT batches (klayout-tools)

When the rows are only corners, temperatures and one supply source, the dialog's **PVT batch** runs the same
conditions through klayout-tools instead (`python3 -m klayout_tools.sim.pvt`, contract `pvt-results.md`):
xschem netlists the testbench, klayout-tools assembles the deck with the config's views, writes one deck and raw
file per condition in `<netlist>.kt/pvt/`, runs them (resuming conditions whose deck and inputs haven't changed)
and writes `results.json`. Rows left out stay at the config's corner and temperature; without a source row the
supply stays as the netlist has it. Then:

* a table lists every condition, its status and measurements (a failed one in red, its error shown when
  selected); double-click loads a condition's raw file into xschem;
* the sweep graph shows the plotted nodes of every condition;
* a note warns when the sim config changed since the batch ran.

**Simulation > Open PVT results…** shows any `results.json`. A PVT batch needs klayout-tools with contract 0.8.0
(SIM-9). Both give the same numbers: the test runs eight conditions both ways and compares `tpd_hl`.

![The conditions of a PVT batch](docs/img/pvt-table.png)
![Every condition in the sweep graph](docs/img/pvt-graph.png)

Monte Carlo is not in this dialog: see [docs/integration-map.md](docs/integration-map.md).

## gm/ID

After an operating-point run, select a transistor and use **Simulation > gm/ID of selected transistor**
(Ctrl+Shift+G). The add-on reads its terminal voltages from the op results, also inside a subcircuit (ports map to
the testbench's nets), and looks them up in a gm/ID table: gm/ID and the inversion level, fT, gm/gds, VT and the
drain current the table predicts for the device's W. **Size…** goes the other way: give gm/ID, the drain current,
L and the bias, and it computes W, VGS and the number of fingers. **Apply** writes W, L and the fingers to the
instance as one undo step; run the op again to check.

![gm/ID of a transistor](docs/img/gmid-readout.png)
![Sizing it for gm/ID 12 and 20 uA](docs/img/gmid-size.png)

Tables are pygmid techsweep files named after the device's model, `<model>.mat` (`sg13_lv_nmos.mat`), found in
`$XT_GMID_DIR` (colon separated), the testbench's `gmid/` folder, or `/foss/examples/analog-course/gmid`, where
IIC-OSIC-TOOLS ships IHP's (lv and hv, nmos and pmos). sky130A and gf180mcuD have none: make them once with
`python3 -m pygmid --mode sweep --config <file>`. A table holds one device of a reference width (IHP's: 5 µm);
current per µm is the table's only for fingers of that width, so the readout warns when the device's finger width
(W/ng) is far from it, and Size… picks fingers close to it. On IHP's tables the predicted drain current matches
ngspice within 1% at the reference finger width; at 1 µm fingers it is 14% off.

The lookups run in `python/xt_gmid.py` (pygmid, numpy), started as a separate process for each request
(about a second).

## Optimization

**Simulation > Optimize…** varies `.param`s of the testbench until its `meas` results meet their goals, judged
on the worst case over the conditions you give (corners, temperatures, supply values). The dialog edits
`<name>.opt.json`:

* **Variables** (up to four): a `.param` the circuit uses (`W={wn}`), its range, lin or log scale, an optional
  start (else its value in the schematic). The dialog offers the testbench's `.params` (from a code block's
  `.param` lines or a `param.sym`) and shows where each is defined.
* **Conditions:** corners, temperatures, a supply source and its values; every candidate runs at all of them.
* **Goals** (up to four), each on a measurement: `min`, `max` (objectives), `below`, `above` (limits) or `target`.
* **Method:** `hj` (Hooke-Jeeves, the default), `boxcomplex` or `psade` (global), and the most candidates.

Run netlists the testbench (with extracted views, through klayout-tools, as for sweeps), writes one deck per
corner into `<netlist folder>/<name>.opt/` with the sweep's loop over the other conditions, and starts
`python/xt_opt.py` (PyOPUS). It keeps one ngspice per corner running (`ngspice -p`), so the PDK's models load
once and each candidate takes well under a second for a small circuit. A progress window shows each candidate
and the best so far; **Stop** keeps the best found. The result shows each variable's start and best value and
each goal's worst case before and after; **Apply** writes the best values into the `.param` lines as one undo
step.

![The Optimize dialog](docs/img/opt-dialog.png)
![The result of a run](docs/img/opt-result.png)

Checked: the inverter's NMOS width, aimed at the `tpd_hl` of `wn = 2` from `wn = 1`, comes out at 2 (45
candidates, 29 s on sky130A); on a divider with known answers, all three methods find them within 1%. Cost
function, files and limits: [docs/guide.md](docs/guide.md#8-optimization).

## Tests

```sh
scripts/check-contract.sh      # contract/ matches klayout-tools
tests/test_hook.sh             # hook-xschemrc.sh
tests/test_symbols.sh          # the stimulus symbols, netlisted by xschem and run in ngspice
tests/test_simcfg.sh           # sim config -> SIMCMD/SIMMODELS, applied in xschem and simulated
tests/test_simdlg.sh           # the dialog, driven in xschem under Xvfb (SHOTS=<dir> saves screenshots)
tests/test_simrun.sh           # Simulate extracted views: klayout-tools' deck and ngspice, in xschem under Xvfb
tests/test_sweep.sh            # sweeps: the file, the ngspice loop, and a run in xschem under Xvfb (SHOTS=<dir>)
tests/test_gmid.sh             # gm/ID: the helper against ngspice, readout and sizing in xschem (IHP, SHOTS=<dir>)
tests/test_pvt.sh              # PVT batches: options, the contract's fixtures, a batch in xschem against the sweep
tests/test_opt.sh              # optimization: the file, .params, the helper on known answers, a run in xschem (SHOTS=<dir>)
tests/test_keys.sh             # the hotkeys, each keymap, key events sent to xschem under Xvfb
tests/test_layout.sh           # cross-probing, against a stand-in for klayout-tools' listener
```
