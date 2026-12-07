#!/usr/bin/env bash
# gm/ID (tcl/gmid.tcl, python/xt_gmid.py): the Tcl parts in tclsh, the helper against ngspice, then the readout
# and sizing in xschem under Xvfb on an IHP testbench (tests/gmid). Needs the IHP tables of IIC-OSIC-TOOLS'
# analog course (/foss/examples/analog-course/gmid) and pygmid; skips the rest without them.
#   tests/test_gmid.sh          SHOTS=<dir> tests/test_gmid.sh   (also saves screenshots)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); [ -n "${KEEP:-}" ] && echo "work: $work" || trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
tcl() { printf 'foreach f {simcfg sweep gmid} { source %s/tcl/$f.tcl }\n%s\n' "$here" "$1" | tclsh 2>&1; }
eq() { check "$1" "[ \"\$(tcl '$2')\" = '$3' ]"; }

eq "lengths: 0.5u and 5e-7 are 0.5 um, sky130's W=1 is 1 um" \
  "puts [lmap v {0.5u 5e-7 1 0.15 10U} {format %.4g [xschem_tools::gmid::to_um \$v]}]" "0.5 0.5 1 0.15 10"
eq "widths are written like the instance's" \
  "puts [list [xschem_tools::gmid::fmt_um 16.24 10u] [xschem_tools::gmid::fmt_um 16.24 1] [xschem_tools::gmid::fmt_um 2 1e-6]]" \
  "16.24u 16.24 2e-06"
eq "bias: nmos" "puts [xschem_tools::gmid::bias nmos 0.8 0.6 0 0]" "VGS 0.6 VDS 0.8 VSB 0"
eq "bias: nmos with drain and source swapped" "puts [xschem_tools::gmid::bias nmos 0.1 0.6 0.5 0]" "VGS 0.5 VDS 0.4 VSB 0.1"
eq "bias: pmos as magnitudes (VSG VSD VBS)" "puts [xschem_tools::gmid::bias pmos 0.2 0.6 1.2 1.2]" "VGS 0.6 VDS 1.0 VSB 0.0"
eq "L entries: um, or with a unit" "puts [lmap v {0.5 .5 0.5u 500n} {format %.4g [xschem_tools::gmid::entry_um \$v]}]" "0.5 0.5 0.5 0.5"
mkdir -p "$work/t1" "$work/t2"; touch "$work/t2/mymos.mat"
check "tables: \$XT_GMID_DIR first, colon separated" \
  "[ \"\$(XT_GMID_DIR=$work/t1:$work/t2 tcl 'puts [xschem_tools::gmid::find_table mymos {}]')\" = '$work/t2/mymos.mat' ]"
check "tables: a missing one names the file and where it looked" \
  "tcl 'catch {xschem_tools::gmid::find_table nosuch /x/tb.sch} e; puts \$e' | grep -q 'nosuch.mat (looked in /x/gmid'"

T=/foss/examples/analog-course/gmid
if ! python3 -I -c 'import pygmid' 2>/dev/null || [ ! -f "$T/sg13_lv_nmos.mat" ]; then
  echo "skip the helper and xschem parts: no pygmid or no IHP tables in $T"; exit $fail
fi
gm() { python3 -I "$here/python/xt_gmid.py" "$1"; }
j() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
check "helper: info gives the axes, corner and temperature" \
  "[ \"\$(gm '{\"op\":\"info\",\"table\":\"$T/sg13_lv_nmos.mat\"}' | j 'd[\"L\"][0], d[\"W\"], d[\"corner\"], round(d[\"temp_c\"])')\" = '0.13 5.0 NOM 27' ]"
check "helper: outside the table is an error (exit 1), not a number" \
  "! gm '{\"op\":\"point\",\"table\":\"$T/sg13_lv_nmos.mat\",\"L\":0.5,\"VGS\":2,\"VDS\":0.6,\"VSB\":0}' >'$work/oor.json' && grep -q 'VGS = 2 is outside the table' '$work/oor.json'"
check "helper errors reach Tcl as their message only" \
  "[ \"\$(tcl 'catch {xschem_tools::gmid::ask {op point table $T/sg13_lv_nmos.mat L 0.5 VGS 2 VDS .6 VSB 0}} e; puts \$e')\" = 'VGS = 2 is outside the table (0 to 1.5)' ]"
check "helper: no drain current (VDS 0) is an error, not a null gm/ID" \
  "! gm '{\"op\":\"point\",\"table\":\"$T/sg13_lv_nmos.mat\",\"L\":0.5,\"VGS\":0.6,\"VDS\":0,\"VSB\":0,\"W\":5}' >'$work/off.json' && grep -q 'No drain current' '$work/off.json'"
check "helper: m copies carry m times the current; size divides it among them" "python3 - '$here' '$T' <<'PY'
import json, subprocess, sys
h, T = sys.argv[1] + '/python/xt_gmid.py', sys.argv[2] + '/sg13_lv_nmos.mat'
ask = lambda q: json.loads(subprocess.run(['python3', '-I', h, json.dumps(q)], capture_output=True, text=True).stdout)
b = dict(op='point', table=T, L=0.5, VGS=0.6, VDS=0.8, VSB=0, W=5, NG=1)
p1, p2 = ask(b), ask(dict(b, M=2))
s1 = ask({'op': 'size', 'table': T, 'L': 0.5, 'GM_ID': 12, 'ID': 2e-5, 'VDS': 0.6, 'VSB': 0})
s2 = ask({'op': 'size', 'table': T, 'L': 0.5, 'GM_ID': 12, 'ID': 2e-5, 'VDS': 0.6, 'VSB': 0, 'M': 2})
sys.exit(not (abs(p2['id'] - 2 * p1['id']) < 1e-12 and p2['w_finger'] == p1['w_finger'] == 5
              and abs(s2['w'] - s1['w'] / 2) < 1e-9))
PY"
check "helper: size then point at its VGS gives the requested ID back (within 2%)" "python3 - '$here' '$T' <<'PY'
import json, subprocess, sys
h, T = sys.argv[1] + '/python/xt_gmid.py', sys.argv[2] + '/sg13_lv_nmos.mat'
ask = lambda q: json.loads(subprocess.run(['python3', '-I', h, json.dumps(q)], capture_output=True, text=True).stdout)
s = ask({'op': 'size', 'table': T, 'L': 0.5, 'GM_ID': 12, 'ID': 2e-5, 'VDS': 0.6, 'VSB': 0})
p = ask({'op': 'point', 'table': T, 'L': 0.5, 'VGS': s['vgs'], 'VDS': 0.6, 'VSB': 0, 'W': s['w'], 'NG': s['ng']})
sys.exit(not (abs(p['id'] - 2e-5) < 0.02 * 2e-5 and abs(p['gm_id'] - 12) < 0.3 and s['ng'] >= 1))
PY"

for t in xschem xvfb-run ngspice; do
  command -v $t >/dev/null || { echo "skip xschem parts: no $t"; exit $fail; }
done
[ -d "${PDK_ROOT:-/foss/pdks}/ihp-sg13g2" ] || { echo "skip xschem parts: no ihp-sg13g2"; exit $fail; }
proj=$work/proj; mkdir "$proj"
cp "$here"/tests/gmid/* "$proj/"
printf 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc\nappend XSCHEM_LIBRARY_PATH :[pwd]\n' \
  > "$proj/xschemrc"
XSCHEM_TOOLS=$here "$here/scripts/hook-xschemrc.sh" "$proj/xschemrc" >/dev/null
export PDK=ihp-sg13g2 PDK_ROOT=${PDK_ROOT:-/foss/pdks} XSCHEM_TOOLS=$here
# SIMMODELS loads IHP's OSDI models itself: no .spiceinit needed
export SPICE_USERINIT_DIR=$work/init; mkdir -p "$work/init"
(cd "$proj" && OUT=$work/out timeout 300 xvfb-run -a -s "-screen 0 1600x1000x24" \
   xschem -q --command "source $here/tests/tcl/gmid_gui.tcl" tb_gmid.sch >"$work/gui.log" 2>&1)
if [ -s "$work/out" ]; then cat "$work/out"; grep -q '^FAIL' "$work/out" && fail=1
else echo "FAIL xschem gave no results"; tail -5 "$work/gui.log"; fail=1; fi
exit $fail
