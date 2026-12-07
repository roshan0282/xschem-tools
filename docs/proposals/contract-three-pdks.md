# Proposal for klayout-tools: sky130A, gf180mcuD and ihp-sg13g2 in the sim config

Status: **proposal**, written 2026-12-06 in xschem-tools, to take to a klayout-tools session (CLAUDE.md: contract
changes start there, `docs/contracts/xschem/`, with its README's change process and a version bump). Nothing here
changes `contract/` in this repository.

Against contract **0.5.1** (`sim-config.md`, section "Models"; `sim-config.schema.json`, `models`).

## Goal

The user wants all three open PDKs in the container supported the same way: nominal runs, the five corners, and
statistical (mismatch / Monte Carlo) runs, with the same `corner` names on every PDK, so a sweep or a SIM-7 grid
reads the same whichever PDK the testbench uses.

## What the PDKs ship (read 2026-12-06 from upstream sources; to confirm against `/foss/pdks`)

| | sky130A | gf180mcuD | ihp-sg13g2 |
|---|---|---|---|
| Model entry | `libs.tech/ngspice/sky130.lib.spice` | `libs.tech/ngspice/design.ngspice` + `sm141064.ngspice` (+ `sm141064_mim.ngspice`) | `libs.tech/ngspice/models/corner*.lib`, one file per device family |
| MOS corners | `tt ss ff sf fs` | `typical ss ff sf fs` | `mos_tt ss ff sf fs` in `cornerMOSlv.lib` and `cornerMOShv.lib` |
| What a MOS corner section loads | **Everything**: FETs at the corner, non-FET devices (diodes, BJTs) from `corners/<c>/nonfet.spice`, R and C **typical** | **FETs only** (plus noise and mismatch parameter sections). Resistors, MIM and MOS caps, BJTs and diodes have their own sections | MOS only. Every family is its own file and section |
| Other families' sections | R/C corners as whole-PDK sections: `ll hh hl lh` (MOS `tt`, R/C low/high) | `res_typical/ss/ff`, `mimcap_typical/ss/ff`, `moscap_typical/ss/ff`, `bjt_typical/ss/ff`, `diode_typical/ss/ff` | `res_typ/bcs/wcs`, `cap_typ/bcs/wcs`, `hbt_typ/bcs/wcs`, `dio_tt/ss/ff`, `cornerMOSCAP.lib` |
| Mismatch | `.param MC_MM_SWITCH=1` (open_pdks' `mismatch_params.py` rewrites the models) | `.param sw_stat_mismatch=1` (default 0 in `design.ngspice`) | `*_mismatch` sections (`mos_tt_mismatch`, `res_typ_mismatch`, …), one per corner |
| Process variation (MC) | `.lib sky130.lib.spice mc` instead of a corner | `.param sw_stat_global=1`, `statistical` sections (`statistical`, `res_statistical`, `bjt_statistical`, `mimcap_statistical`); `mc_skew` sets the sigma | `*_stat` sections (`mos_tt_stat`, `res_stat`, `hbt_typ_stat`, `cap_typ_stat`, `dio_tt_stat`): typical only; `num_sigmas` |
| Compact models | Built into ngspice | Built into ngspice | **OSDI**: `psp103.osdi`, `psp103_nqs.osdi`, `r3_cmc.osdi`, `mosvar.osdi`, `cap_cmomi.osdi`, `cap_cmomf.osdi` in `libs.tech/ngspice/osdi/`, loaded by IHP's `.spiceinit` |
| Relative includes | `../cells/…` inside `sky130.lib.spice`, resolved next to the file | Within `libs.tech/ngspice` | Bare `.lib cornerMOSlv.lib …` in IHP's own testbenches; IHP's `.spiceinit` adds `models/` to `sourcepath` |

## Problems with 0.5.1

1. `models.pdk` doesn't allow `ihp-sg13g2`, the container's default `PDK`.
2. **gf180mcuD loads only the FET section.** `typical` (and `ss`, …) in `sm141064` covers FETs, so a gf180
   testbench with a resistor, MIM cap, BJT or diode has no model for it. IIC's gf180 xschem templates load the
   other sections too. TODO(verify) in the container: netlist and run a gf180 testbench with a `ppolyf_u`
   resistor using only the 0.5.1 lines.
3. Nothing in the contract covers mismatch or Monte Carlo, and each PDK switches it differently.

## Proposed change (minor: additive, plus a fix of the gf180 lines)

### 1. `models.pdk` gains `ihp-sg13g2`

### 2. A corner means the same on every PDK: sky130's rule

A `corner` sets the FETs to that corner and the other active devices (diodes, BJTs/HBTs) to the matching
slow/fast corner where the PDK has one, and keeps resistors and capacitors **typical**. That is what sky130's own
`ss` section does (`corners/ss/nonfet.spice` + `res_typical__cap_typical`). `sf`/`fs` put the non-FET actives at
typical, since no PDK defines a skewed diode or BJT.

| Corner | sky130A | gf180mcuD | ihp-sg13g2 |
|---|---|---|---|
| tt | `tt` | `typical`, `bjt_typical`, `diode_typical`, `res_typical`, `mimcap_typical`, `moscap_typical` | `mos_tt` (lv, hv), `hbt_typ`, `dio_tt`, `res_typ`, `cap_typ`, MOSCAP typical |
| ss | `ss` | `ss`, `bjt_ss`, `diode_ss`, `res_typical`, `mimcap_typical`, `moscap_typical` | `mos_ss`, `hbt_<slow>`, `dio_ss`, `res_typ`, `cap_typ`, … |
| ff | `ff` | `ff`, `bjt_ff`, `diode_ff`, typical R/C | `mos_ff`, `hbt_<fast>`, `dio_ff`, typical R/C |
| sf | `sf` | `sf`, `bjt_typical`, `diode_typical`, typical R/C | `mos_sf`, `hbt_typ`, `dio_tt`, typical R/C |
| fs | `fs` | `fs`, `bjt_typical`, `diode_typical`, typical R/C | `mos_fs`, `hbt_typ`, `dio_tt`, typical R/C |

Open for klayout-tools: whether IHP's `hbt_wcs` / `hbt_bcs` are "worst / best case speed" and so `ss` / `ff`.
IHP's model files don't say; check IHP's model documentation. Same check for gf180's `moscap_ss`/`ff` (kept
typical above, as a capacitor).

### 3. Optional `models.rc`: resistor/capacitor corner (`typical` default, `low`, `high`)

For the R/C spread sky130 calls `ll`/`hh` (and gf180 `res_ss`/`res_ff`, IHP `res_bcs`/`res_wcs`). Kept apart
from `corner` so the five FET corners stay identical across PDKs. Mapping `low`/`high` to each PDK's names needs
the same check as the HBTs. sky130 has R and C on one switch (`hl`/`lh` exist), so one `rc` value covers it.
Could be left out of the first version.

### 4. Optional `models.statistical`: `none` (default), `mismatch`, `process`, `both`

| Value | sky130A | gf180mcuD | ihp-sg13g2 |
|---|---|---|---|
| `none` | `.param MC_MM_SWITCH=0` | `sw_stat_global=0`, `sw_stat_mismatch=0` (the defaults) | corner sections as above |
| `mismatch` | `.param MC_MM_SWITCH=1`, corner as given | `.param sw_stat_mismatch=1` | the `*_mismatch` sections of the given corner |
| `process` | `.lib … mc` (in place of the corner) | `.param sw_stat_global=1` + `statistical` sections | the `*_stat` sections (corner must be `tt`) |
| `both` | `mc` + `MC_MM_SWITCH=1` | both switches on | `_stat` + mismatch (TODO(verify): does IHP combine them?) |

The schema should refuse `process`/`both` with a corner other than `tt`, since all three PDKs define process
variation around typical only. TODO(verify): whether sky130's models need `MC_MM_SWITCH` written even for
`none`, as the open_pdks notes say. If so, 0.5.1's sky130 lines are also missing it.

The run loop, the sample count and the seed are not models: they belong to the sweep, not to `models`.

### 5. IHP's OSDI models

Two ways; the contract should pick one:

* **(a) Rely on IHP's `.spiceinit`.** Write it in the contract's environment section: ngspice must find IHP's
  `.spiceinit` (in the netlist folder, `~/.spiceinit`, or `SPICE_USERINIT_DIR`). Simple, but a deck that runs
  in one folder fails in another, which is what bit Chipify (its sky130 example sets `SPICE_USERINIT_DIR`).
* **(b) Self-contained SIMMODELS** (preferred): write the OSDI loads into the deck with ngspice's `pre_osdi`
  (`.control` / `pre_osdi $PDK_ROOT/ihp-sg13g2/libs.tech/ngspice/osdi/psp103.osdi` / … / `.endc`; the manual
  says `pre_osdi` exists for loading OSDI models from a `.control` section) and give the corner files by full
  path (`.lib $PDK_ROOT/ihp-sg13g2/libs.tech/ngspice/models/cornerMOSlv.lib mos_tt`). TODO(verify):
  `pre_osdi` in an xschem-netlisted deck, together with a PDK `.spiceinit` that loads the same files again;
  and that `cornerMOSlv.lib`'s own relative `.include sg13g2_moslv_mod.lib` resolves next to the file without
  `sourcepath`.

### 6. Schema

```json
"pdk": {"enum": ["sky130A", "gf180mcuD", "ihp-sg13g2"]},
"corner": {"enum": ["tt", "ss", "ff", "sf", "fs"]},
"rc": {"enum": ["typical", "low", "high"], "default": "typical"},
"statistical": {"enum": ["none", "mismatch", "process", "both"], "default": "none"}
```

with an `if`/`then` that refuses `statistical` `process`/`both` unless `corner` is `tt`.

### 7. Fixtures and tests

* `fixtures/sim-config/valid/`: one config per PDK; one with `statistical: mismatch`.
* `fixtures/sim-config/invalid/`: `pdk: "ihp-sg13g2a"`; `statistical: "process"` with `corner: "ss"`.
* `fixtures/sch/`: an IHP and a gf180 testbench that use a resistor and a capacitor besides the FETs, so that a
  gf180 run with only the FET section fails the test.
* klayout-tools: `sim/pvt.py`'s PVT table gains the IHP row and the per-family lines, and its contract test
  checks the table in `sim-config.md` against it, as now.

## What xschem-tools does once it lands

* `tcl/simcfg.tcl` writes the new lines (and `pre_osdi`, if 5b) into SIMMODELS; the dialog's Models tab gets the
  PDK `ihp-sg13g2`, an R/C corner box and a statistical box.
* The L1 sweep (integration map §2) loops over `corner` by writing one netlist per corner, unchanged across PDKs.
* Copy the contract, run `scripts/check-contract.sh` and the tests, commit naming the new version.
