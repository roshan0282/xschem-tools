#!/usr/bin/env bash
# PVT batches (tcl/pvt.tcl, contract pvt-results.md): the plain parts and the contract's fixtures in tclsh, then
# in xschem under Xvfb a batch through klayout-tools' `python3 -m klayout_tools.sim.pvt` on the fixture inverter,
# checked against the same conditions run as an interactive sweep.
#   tests/test_pvt.sh            KEEP=1 tests/test_pvt.sh   SHOTS=<dir> tests/test_pvt.sh
#   (the xschem part skips without xschem, xvfb-run, ngspice, or a klayout-tools with the PVT command)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures
work=$(mktemp -d); [ -n "${KEEP:-}" ] && echo "work: $work" || trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
tcl() {
  printf 'foreach f {simcfg simrun sweep sweeprun pvt} { source %s/tcl/$f.tcl }\n%s\n' "$here" "$1" | tclsh 2>&1
}
eq() { check "$1" "[ \"\$(tcl '$2')\" = '$3' ]"; }
sim='{models {corner tt temperature 27}}'

eq "options: corners, temperatures and the supply" \
  "puts [xschem_tools::pvt::cli_args {axes {{type corner values {tt ss}} {type temperature values {-40 125}} {type source name VDD values {1.62 1.98}}}} $sim]" \
  "--corners=tt,ss --temps=-40,125 --supply=VDD --supplies=1.62,1.98"
eq "options: negative temperatures as --temps=-40 (argparse refuses --temps -40)" \
  "puts [lindex [xschem_tools::pvt::cli_args {axes {{type temperature values {-40 27}}}} $sim] 1]" "--temps=-40,27"
eq "options: rows left out stay at the config's corner and temperature, units dropped" \
  "puts [xschem_tools::pvt::cli_args {axes {{type temperature lin {start 0C stop 50 step 25}}}} {models {corner ff temperature 27}}]" \
  "--corners=ff --temps=0,25,50"
eq "options: a param row can't be a batch" \
  "catch {xschem_tools::pvt::cli_args {axes {{type param name r values 1}}} $sim} e; puts \$e" \
  "a PVT batch steps corners, temperatures and one supply, not a param"
eq "options: two supplies can't" \
  "catch {xschem_tools::pvt::cli_args {axes {{type source name V1 values 1} {type source name V2 values 1}}} $sim} e; puts \$e" \
  "a PVT batch steps one supply source, not two"
check "options: a current source is not a supply" \
  "tcl 'catch {xschem_tools::pvt::cli_args {axes {{type source name I1 values 1}}} $sim} e; puts \$e' | grep -q 'voltage source, not I1'"
for f in "$fix"/pvt-results/valid/*.json; do
  check "reads the fixture $(basename "$f")" "tcl 'xschem_tools::pvt::load $f; puts ok' | grep -qx ok"
done
eq "measurement names across conditions (a failed one has none)" \
  "puts [xschem_tools::pvt::measure_names [xschem_tools::pvt::load $fix/pvt-results/valid/one_failed.json]]" "tpd_hl tpd_lh"
eq "waves: one per condition with a raw file, failed ones left out" \
  "puts [xschem_tools::pvt::waves [xschem_tools::pvt::load $fix/pvt-results/valid/one_failed.json] /r {out} tran]" \
  "ss 1.62 V 125°C; out % 0 /r/tb_inv.ss_v1620_t125.raw tran
tt 1.8 V 27°C; out % 0 /r/tb_inv.tt_v1800_t27.raw tran"
eq "waves: no supply in the label without --supply; ac in dB" \
  "puts [lindex [split [xschem_tools::pvt::waves [xschem_tools::pvt::load $fix/pvt-results/valid/no_supply_extracted.json] /r {out} ac] \\n] 0]" \
  "ss 125°C; out db20() % 0 /r/tb_inv.ss_t125.raw ac"
eq "y range: 5% margin; ac in dB of the magnitudes" \
  "puts [list [xschem_tools::pvt::y_range {{0 1} {2}} tran] [xschem_tools::pvt::y_range {{1 0.01}} ac]]" "{-0.1 2.1} {-42 2}"
sed 's/"0.8.0"/"0.7.1"/' "$fix/pvt-results/valid/sky130a_grid.json" > "$work/old.json"
eq "an older contract's file is refused" \
  "catch {xschem_tools::pvt::load $work/old.json} e; puts \$e" "old.json: contract version 0.7.1, this add-on reads 0.8 and later 0.x"
check "a sim config is not PVT results" \
  "tcl 'catch {xschem_tools::pvt::load $fix/sim-config/valid/all_analyses.sim.json} e; puts \$e' | grep -q 'is not PVT results'"

for t in xschem xvfb-run ngspice; do
  command -v $t >/dev/null || { echo "skip xschem part: no $t"; exit $fail; }
done
kt=$(tcl 'set p [xschem_tools::simrun::python_path]; if {[xschem_tools::pvt::has_cli $p]} {puts $p}')
[ -n "$kt" ] || { echo "skip xschem part: no klayout-tools with the PVT command (contract 0.8.0)"; exit $fail; }
proj=$work/proj; mkdir "$proj"
cp "$fix"/sch/inv.sch "$fix"/sch/inv.sym "$fix"/sch/tb_inv.sch "$fix"/sch/tb_inv.sim.json "$proj/"
cat > "$proj/tb_inv.sweep.json" <<'EOF'
{"version": "0.1.0", "axes": [{"type": "corner", "values": ["tt", "ss"]},
  {"type": "temperature", "values": [-40, 125]}, {"type": "source", "name": "VDD", "values": [1.62, 1.98]}],
  "plot": ["out"]}
EOF
printf 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc\nappend XSCHEM_LIBRARY_PATH :[pwd]\n' \
  > "$proj/xschemrc"
XSCHEM_TOOLS=$here "$here/scripts/hook-xschemrc.sh" "$proj/xschemrc" >/dev/null
export PDK=sky130A PDK_ROOT=${PDK_ROOT:-/foss/pdks} XSCHEM_TOOLS=$here KLAYOUT_TOOLS=$(dirname "$kt")
export SPICE_USERINIT_DIR=$work/init; mkdir -p "$work/init"
(cd "$proj" && OUT=$work/out RESULTS=$work/results timeout 600 xvfb-run -a -s "-screen 0 1600x1000x24" \
   xschem -q --command "source $here/tests/tcl/pvt_gui.tcl" tb_inv.sch >"$work/gui.log" 2>&1)
if [ -s "$work/out" ]; then cat "$work/out"; grep -q '^FAIL' "$work/out" && fail=1
else echo "FAIL xschem gave no results"; tail -5 "$work/gui.log"; fail=1; fi
results=$(cat "$work/results" 2>/dev/null)   # where xschem's netlist folder put it (sky130A: ~/.xschem/simulations)
check "results.json passes the contract's schema" "[ -n '$results' ] && python3 - '$here/contract/pvt-results.schema.json' '$results' <<'PY'
import json, sys, jsonschema
jsonschema.Draft202012Validator(json.load(open(sys.argv[1]))).validate(json.load(open(sys.argv[2])))
PY"
exit $fail
