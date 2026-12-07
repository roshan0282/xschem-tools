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

## Tests

```sh
scripts/check-contract.sh      # contract/ matches klayout-tools
tests/test_hook.sh             # hook-xschemrc.sh
tests/test_symbols.sh          # the stimulus symbols, netlisted by xschem and run in ngspice
```
