#!/usr/bin/env bash
# The simulation-command dialog (tcl/simdlg.tcl): its state in tclsh, then in xschem under Xvfb, opened from the
# Simulation menu of a project whose xschemrc is hooked. The xschem parts skip without xschem or xvfb-run.
#   tests/test_simdlg.sh          SHOTS=<dir> tests/test_simdlg.sh   (also saves screenshots, .xwd)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
tcl() { printf 'source %s/tcl/simcfg.tcl\nsource %s/tcl/simdlg.tcl\n%s\n' "$here" "$here" "$1" | tclsh 2>&1; }

# state: every valid fixture survives config -> dialog -> config (uic false is the default and may go)
for f in "$fix"/sim-config/valid/*.json "$fix"/sch/tb_inv.sim.json; do
  tcl "set d [xschem_tools::simcfg::read $f]; xschem_tools::simdlg::from_config \$d
       xschem_tools::simcfg::write $work/rt.sim.json [xschem_tools::simdlg::to_config \$d]" >/dev/null
  check "the dialog keeps $(basename "$f")" "python3 - '$f' '$work/rt.sim.json' <<'PY'
import json, sys
a, b = (json.load(open(p)) for p in sys.argv[1:])
for x in a['analyses']:
    if x.get('uic') is False: del x['uic']
a['version'] = b['version']
sys.exit(a != b)
PY"
done
check "two analyses of one type are refused" \
  "tcl 'catch {xschem_tools::simdlg::from_config {models {pdk sky130A corner tt} analyses {{type op} {type op}}}} e; puts \$e' | grep -q 'two .op. analyses'"
check "the preview is ngspice's line" \
  "[ \"\$(tcl 'xschem_tools::simdlg::defaults; set xschem_tools::simdlg::v(dc,source) VIN; puts [xschem_tools::simdlg::preview dc]')\" = 'dc VIN 0 1.8 10m' ]"

if ! command -v xschem >/dev/null || ! command -v xvfb-run >/dev/null; then echo "skip xschem parts"; exit $fail; fi
# a project like a user's: its xschemrc sources the PDK's, then the hook
proj=$work/proj; mkdir "$proj"
cp "$fix"/sch/inv.sch "$fix"/sch/inv.sym "$proj/"
python3 - "$fix/sch/tb_inv.sch" "$proj/tb_inv.sch" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(re.sub(r"\nC \{code_shown\.sym\}.*?\n\"\}", "", t, flags=re.S))
PY
printf 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc\nappend XSCHEM_LIBRARY_PATH :[pwd]\n' > "$proj/xschemrc"
XSCHEM_TOOLS=$here "$here/scripts/hook-xschemrc.sh" "$proj/xschemrc" >/dev/null
export PDK=sky130A PDK_ROOT=${PDK_ROOT:-/foss/pdks} XSCHEM_TOOLS=$here
gui() {   # gui <mode>: run tests/tcl/dialog_gui.tcl in xschem with tb_inv.sch open
  rm -f "$work/out"
  (cd "$proj" && MODE=$1 OUT=$work/out timeout 90 xvfb-run -a -s "-screen 0 1600x1000x24" \
     xschem -q --command "source $here/tests/tcl/dialog_gui.tcl" tb_inv.sch >"$work/gui.log" 2>&1)
  if [ -s "$work/out" ]; then cat "$work/out"; else echo "FAIL xschem ($1) gave no results"; tail -5 "$work/gui.log"; fi
}
res=$(gui new; gui edit); echo "$res"; echo "$res" | grep -q '^FAIL' && fail=1
(cd "$proj" && xschem -q -x -r -n -o "$work/sim" tb_inv.sch >/dev/null 2>&1)
net=$work/sim/tb_inv.spice
check "the saved testbench netlists with corner ss and .temp 85" \
  "grep -q 'sky130.lib.spice ss\$' '$net' && grep -qx '.temp 85' '$net'"
(cd "$work/sim" && ngspice -b tb_inv.spice >"$work/ng.log" 2>&1)
check "ngspice runs it: op and tran plots, the measurement" \
  "grep -aq 'Plotname: Operating Point' '$work/sim/tb_inv.raw' && grep -aq 'Plotname: Transient Analysis' '$work/sim/tb_inv.raw' && grep -q '^tpd_hl ' '$work/ng.log'"

# a testbench made from the PDK's template: hand-written commands and its own models block
python3 - "$fix/sch/tb_inv.sch" "$proj/tb_inv.sch" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
t = re.sub(r"\nC \{code_shown\.sym\}.*?\n\"\}", "", t, flags=re.S)
t += ('\nC {code_shown.sym} 0 -600 0 0 {name=SIMCMD only_toplevel=true value=".control\ntran 1n 10n\n.endc"}'
      '\nC {code_shown.sym} 400 -600 0 0 {name=TT_MODELS only_toplevel=true value=".lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice tt"}\n')
open(sys.argv[2], "w").write(t)
PY
rm -f "$proj/tb_inv.sim.json"
res=$(gui handwritten); echo "$res"; echo "$res" | grep -q '^FAIL' && fail=1
exit $fail
