# Proposal for klayout-tools: three TODO(verify) answers and how to find `klayout_tools.sim`

Status: **proposal**, written 2026-12-07 in xschem-tools, to take to a klayout-tools session (CLAUDE.md: contract
changes start there, `docs/contracts/xschem/`, with its README's change process and a version bump). Nothing here
changes `contract/` in this repository.

Against contract **0.7.1**. Checked with xschem 3.4.8RC, ngspice 47 and KLayout in IIC-OSIC-TOOLS. Items 1–3 only
resolve TODO(verify) without changing behaviour (patch). Item 4 adds a rule (minor, or patch if worded as a
clarification).

## 1. messages.md, section 3, rule 5: no case-insensitive fallback

Answer: **not needed; keep the exact comparison and drop the TODO.**

* xschem keeps an instance name's case everywhere: `xschem getprop instance <i> name`, `xschem instance_list`, and
  the netlist (`mN1` is netlisted as `XmN1`, `MN1` as `XMN1`).
* xschem treats names as case-sensitive: `mN1` and `MN1` can sit in one schematic, both are netlisted, and
  `xschem select instance mn1` finds nothing when the instance is `mN1`.
* klayout-tools' own reader (`schematic/netlist.py`) keeps the case too (`XmN1` and `XMN1` stay two devices), so
  names xschem netlisted match exactly.
* A case-insensitive fallback would be ambiguous: `mN1` and `MN1` would both match either device.

Caution for klayout-tools: KLayout's `db.NetlistSpiceReader` upper-cases every name (`XmN1` becomes subcircuit
`MN1`, device `mLow` becomes `LOW`). klayout-tools does not use it for the sidecar today. If it ever does, exact
matching breaks for any name that isn't already upper case.

Proposed wording for rule 5:

> 5. Names are compared exactly, case included. xschem keeps the case of instance names in the netlist and
>    treats `M1` and `m1` as two instances (checked in xschem 3.4.8RC), so no case-insensitive fallback is used.

## 2. sim-config.md, Output: the working folder of xschem's default ngspice command

Answer: **xschem's netlist folder.** In `xschem.tcl`, `proc simulate` does `cd $netlist_dir` before it starts the
simulator command (`set id [eval execute $st $cmd]`) and returns to the previous folder afterwards. `$netlist_dir`
is the folder `set_netlist_dir 0` settles on: `local_netlist_dir` (the schematic's `simulation/` folder) when
it is set, otherwise the netlist folder from the xschemrc. So `write <name>.raw` lands next to `<name>.spice`.

Proposed wording (replacing the TODO in the `write` bullet):

> ngspice writes the file in its working folder: xschem's netlist folder when the schematic netlist is simulated
> (xschem's `simulate` runs the simulator there; checked in xschem 3.4.8RC), the assembled deck's folder
> (`<netlist>.kt/`) for extracted views.

## 3. sim-config.md, Models: IHP's `hbt_bcs` and `hbt_wcs`

Answer: **`hbt_bcs` is fast, `hbt_wcs` is slow** (best-case and worst-case speed). From the multipliers in
`libs.tech/ngspice/models/cornerHBT.lib`, relative to `hbt_typ` (1.0):

| Parameter | `hbt_bcs` | `hbt_wcs` | Faster when |
|---|---|---|---|
| `vbic_cje`, `vbic_cjc`, `vbic_cjcp` | 0.83, 0.87, 0.89 | 1.17, 1.13, 1.11 | smaller |
| `vbic_tf` (transit time) | 0.89 | 1.11 | smaller |
| `vbic_re`, `vbic_rcx`, `vbic_rbx` | 0.73, 0.79, 0.88 | 1.27, 1.21, 1.12 | smaller |
| `vbic_is` | 1.26 | 0.74 | larger |
| `vbic_ibei` (base current) | 0.67 | 1.33 | smaller (higher beta) |
| `sgp_mpa_bf` | 1.24 | 0.76 | larger |

Every parameter moves the fast way in `hbt_bcs` and the slow way in `hbt_wcs`. No IHP document in the PDK states
the names in words; this is from the parameters only. The `_mismatch` sections follow the same pattern.

Proposed change: in the ihp-sg13g2 row of the Models table, map the HBTs like the FETs where the corner is
uniform: `ff` → `hbt_bcs`, `ss` → `hbt_wcs`, `tt`/`sf`/`fs` → `hbt_typ`; drop the TODO. If klayout-tools prefers
to keep the HBTs at typical in every corner, keep the table but replace the TODO with the answer. xschem-tools'
`tcl/simcfg.tcl` (`PDKS`) and `tests/tcl/pdk_table.tcl` follow whichever the contract says.

## 4. sim-config.md, Netlist source: how a caller finds `klayout_tools.sim`

The contract says `python3 -m klayout_tools.sim …`, but in the supported install (klayout-tools linked into
KLayout's Salt folder, README "Install") `klayout_tools` is not importable by `python3`:

```text
$ python3 -m klayout_tools.sim --help
No module named 'klayout_tools'
```

It runs with `PYTHONPATH=~/.klayout/salt/klayout-tools/python`. The same applies to `python3 -m klayout_tools
doctor`, which the hook messages and README quote.

xschem-tools now looks in `$KLAYOUT_TOOLS/python`, then `~/.klayout/salt/klayout-tools/python`, then
`/foss/designs/klayout-tools/python`, and sets `PYTHONPATH` (`tcl/simrun.tcl`, `python_path`). Proposed: write
that search order into `environment.md` (or have klayout-tools' install add a `.pth` file or a `klayout-tools`
launcher on `PATH`), so both sides agree on it.
