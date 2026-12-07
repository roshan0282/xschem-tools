# For klayout-tools: contract 0.8.0 (pvt-results.md), checked from xschem-tools

Checked 2026-12-07 with klayout-tools `main` 903f176 and xschem-tools' PVT batch (tcl/pvt.tcl, tests/test_pvt.sh).

* **Works:** a sky130A batch of 8 conditions (tt/ss × −40/125 °C × VDD 1.62/1.98) through
  `python3 -m klayout_tools.sim.pvt`: exit 0, path on the last line, `results.json` valid against the schema, one
  raw file per condition, and every condition's `tpd_hl` equal to xschem-tools' interactive sweep of the same
  condition (within 0.5%).
* **Bug in the documented command line:** `--temps -40,27,125` (pvt-results.md, The run; docs/guide/simulation.md,
  PVT batches) fails: argparse reads `-40,27,125` as an option and exits 2 with
  `argument --temps: expected one argument`. `--temps=-40,27,125` works. Suggest writing the `=` form in both
  places (a patch-level contract change), and a test of the CLI with a negative temperature. xschem-tools passes every option in the `=` form.
* The netlist folder may be outside the project: sky130A's xschemrc sets xschem's netlist folder to
  `~/.xschem/simulations`, so `results.json` lands in `~/.xschem/simulations/<tb>.spice.kt/pvt/`, which is not
  persistent in IIC-OSIC-TOOLS. Not a contract bug; worth a line in pvt-results.md's `--work`.
