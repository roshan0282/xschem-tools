# xschem-tools

A Tcl add-on for xschem: LTspice-style hotkeys and placement, a simulation-command dialog, parametric stimulus
symbols, and two-way cross-probing with [klayout-tools](https://github.com/uoftasic/klayout-tools). It is
loaded from an xschemrc and never patches xschem. The interface with klayout-tools is the contract in
[contract/](contract/README.md), a read-only copy of klayout-tools' `docs/contracts/xschem/`.

Runs in the IIC-OSIC-TOOLS container (or one laid out like it), from `/foss/designs/xschem-tools`.

## Install

Hook the xschemrc of each project you start xschem from (see [contract/environment.md](contract/environment.md)):

```sh
/foss/designs/xschem-tools/scripts/hook-xschemrc.sh /foss/designs/<project>/xschemrc
/foss/designs/xschem-tools/scripts/hook-xschemrc.sh --create /foss/designs/<project>/xschemrc   # no rc yet
```

The script only appends a marked block, once, after a timestamped backup.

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

## Tests

```sh
scripts/check-contract.sh      # contract/ matches klayout-tools
tests/test_hook.sh             # hook-xschemrc.sh
tests/test_symbols.sh          # the stimulus symbols, netlisted by xschem and run in ngspice
tests/test_simcfg.sh           # sim config -> SIMCMD/SIMMODELS, applied in xschem and simulated
tests/test_simdlg.sh           # the dialog, driven in xschem under Xvfb (SHOTS=<dir> saves screenshots)
```
