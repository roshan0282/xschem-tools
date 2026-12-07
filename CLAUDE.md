# xschem-tools

A Tcl add-on for xschem: LTspice-style hotkeys and placement, an LTspice-style simulation-command dialog,
parametric stimulus symbols, and two-way cross-probing with klayout-tools (`/foss/designs/klayout-tools`, a
separate repository developed in separate sessions). The two repositories share only the written contract in
`contract/`.

## Start of every session

Run `scripts/check-contract.sh`. It compares `contract/` with klayout-tools' `docs/contracts/xschem/` (pass
another path as its argument) and fails on any difference. If it fails, stop and tell the user: either the
contract changed in klayout-tools and needs copying here, or `contract/` was edited here by mistake.

## Rules

- **Tcl only, loaded through an xschemrc** (`tcl_files` or `source`). Never patch xschem, never edit files
  under xschem's install (`/foss/tools/xschem`), and never redefine xschem's own procedures
  (`xschem_server`, `xschem_getdata`, ...) or change what its subcommands answer. klayout-tools talks to xschem's
  Tcl server and depends on those answers (`contract/messages.md`, section 1).
- **Verify xschem subcommand syntax; don't guess.** Before using `xschem setprop`, `getprop`, instance
  placement, selection (`select`, `selected_set`, `unselect_all`), `netlist`, `simulate`, raw loading
  (`raw_read` and friends) or `annotate_op`, check it in xschem's Tcl console or read
  `/foss/tools/xschem/share/xschem/xschem.tcl` and the xschem docs. Batch checks work too:
  `xschem -q -x --script probe.tcl file.sch` with the script writing its results to a file.
- **`contract/` is read-only here.** Contract changes go to klayout-tools first, made in a klayout-tools session
  (`docs/contracts/xschem/`, following its README's change process, version bump included). Write the proposed
  change down for the user to take there. Once it is committed there, copy it here with
  `rm -rf contract && cp -a /foss/designs/klayout-tools/docs/contracts/xschem contract`, run
  `scripts/check-contract.sh` and this repo's tests, and commit naming the contract version.
- Anything the contract marks **TODO(verify)** that this repo depends on: check it in xschem and report the
  answer to the user, so the contract can be updated in klayout-tools. Don't settle it only here.
- Messages and sim configs this repo writes must pass `contract/messages.schema.json` and
  `contract/sim-config.schema.json`; test against `contract/fixtures/`.
- Netlisting must never depend on the add-on: klayout-tools netlists schematics in batch with only the PDK's
  xschemrc (`contract/environment.md`).

## Environment

- The repositories live in `/foss/designs` inside the IIC-OSIC-TOOLS container, the persistent mount:
  `/foss/designs/xschem-tools` and `/foss/designs/klayout-tools`. Don't hard-code host paths. `$HOME`
  (`/headless`) is not persistent.
- `PDK_ROOT` is `/foss/pdks`. The container sets `PDK=ihp-sg13g2`; set `PDK=sky130A` (or `gf180mcuD`) before
  starting xschem for those PDKs. xschem is 3.4.8RC.

## Git

- Use git in this repository only: `git -C /foss/designs/xschem-tools ...`. Never commit, branch or reset in
  klayout-tools from a session working on this repository.
- Commit and push only when the user asks.
