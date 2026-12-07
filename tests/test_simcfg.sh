#!/usr/bin/env bash
# tcl/simcfg.tcl against contract/sim-config.md and its fixtures; in xschem, apply writes the blocks and the
# testbench simulates.   tests/test_simcfg.sh   (the xschem and ngspice parts skip without them)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
tcl() { printf 'source %s/tcl/simcfg.tcl\n%s\n' "$here" "$1" | tclsh 2>&1; }

for f in "$fix"/sim-config/valid/*.json "$fix"/sch/tb_inv.sim.json; do
  check "accepts $(basename "$f")" "[ \"\$(tcl 'puts [catch {xschem_tools::simcfg::read $f}]')\" = 0 ]"
done
for f in "$fix"/sim-config/invalid/*.json; do
  check "rejects $(basename "$f")" "[ \"\$(tcl 'puts [catch {xschem_tools::simcfg::read $f}]')\" = 1 ]"
done
check "the PDK table is contract/sim-config.md's" "[ \"\$(tclsh '$here/tests/tcl/pdk_table.tcl' '$here')\" = 1 ]"
check "status: the fixture's blocks are current" \
  "[ \"\$(tcl 'puts [xschem_tools::simcfg::status $fix/sch/tb_inv.sim.json [xschem_tools::simcfg::simcmd $fix/sch/tb_inv.sim.json]]')\" = current ]"
cp "$fix/sch/tb_inv.sim.json" "$work/tb_inv.sim.json"
old=$(tcl "puts -nonewline [xschem_tools::simcfg::simcmd $work/tb_inv.sim.json]")
sed -i 's/"corner": "tt"/"corner": "ff"/' "$work/tb_inv.sim.json"
check "status: stale after the config changes" \
  "[ \"\$(tcl 'puts [xschem_tools::simcfg::status $work/tb_inv.sim.json {$old}]')\" = stale ]"

if ! command -v xschem >/dev/null || ! command -v ngspice >/dev/null; then
  echo "skip xschem and ngspice parts"; exit $fail
fi
rc=${PDK_ROOT:-/foss/pdks}/sky130A/libs.tech/xschem/xschemrc
probe() {   # probe <sch> <tcl>: run tcl in xschem (batch) with the schematic loaded; prints what it writes to $OUT
  printf 'source %s/tcl/simcfg.tcl\nset f [open $::env(OUT) w]\n%s\nclose $f\n' "$here" "$2" > "$work/p.tcl"
  (cd "$(dirname "$1")" && PDK=sky130A OUT=$work/out timeout 60 xschem --rcfile "$rc" -q -x \
     --tcl "append XSCHEM_LIBRARY_PATH :$(dirname "$1")" --script "$work/p.tcl" "$1" >/dev/null 2>&1)
  cat "$work/out" 2>/dev/null
}
for b in SIMCMD SIMMODELS; do
  lower=$(echo $b | tr A-Z a-z)
  check "the fixture testbench's $b is exactly what simcfg generates" "[ \"\$(probe $fix/sch/tb_inv.sch '
    set want [xschem_tools::simcfg::$lower $fix/sch/tb_inv.sim.json]
    puts \$f [expr {[xschem getprop instance_notcl $b value] eq \$want}]')\" = 1 ]"
done

# apply on a testbench without blocks: they are placed, the schematic saves, netlists and simulates
mkdir "$work/tb"; cp "$fix"/sch/inv.sch "$fix"/sch/inv.sym "$work/tb/"
python3 - "$fix/sch/tb_inv.sch" "$work/tb/tb_inv.sch" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
t = re.sub(r"\nC \{code_shown\.sym\}.*?\n\"\}", "", t, flags=re.S)       # drop both blocks
open(sys.argv[2], "w").write(t)
PY
cp "$work/tb_inv.sim.json" "$work/tb/tb_inv.sim.json"            # corner ff
sed -i 's/"temperature": 27/"temperature": 85/' "$work/tb/tb_inv.sim.json"
check "the copy has no blocks" "! grep -q SIMCMD '$work/tb/tb_inv.sch'"
did=$(probe "$work/tb/tb_inv.sch" 'puts $f [join [xschem_tools::simcfg::apply] ", "]; xschem save')
check "apply places both blocks ($did)" "[ \"$did\" = 'placed SIMMODELS, placed SIMCMD' ]"
did=$(probe "$work/tb/tb_inv.sch" 'puts $f [join [xschem_tools::simcfg::apply] ", "]; xschem save')
check "apply again updates them in place ($did)" "[ \"$did\" = 'updated SIMMODELS, updated SIMCMD' ]"
(cd "$work/tb" && PDK=sky130A xschem --rcfile "$rc" -q -x -r -n -o "$work/sim" \
   --tcl "append XSCHEM_LIBRARY_PATH :$work/tb" tb_inv.sch >/dev/null 2>&1)
net=$work/sim/tb_inv.spice
check "netlist: the corner from the config (ff)" "grep -q '^\.lib /.*/sky130A/libs.tech/ngspice/sky130.lib.spice ff\$' '$net'"
check "netlist: the temperature from the config (85)" "grep -qx '.temp 85' '$net'"
check "netlist: the analyses" "grep -qx 'tran 10p 20n' '$net' && grep -qx 'write tb_inv.raw' '$net'"
(cd "$work/sim" && ngspice -b tb_inv.spice > "$work/ng.log" 2>&1)
check "ngspice writes tb_inv.raw with the op and tran plots" \
  "grep -aq 'Plotname: Operating Point' '$work/sim/tb_inv.raw' && grep -aq 'Plotname: Transient Analysis' '$work/sim/tb_inv.raw'"
check "the measurement runs" "grep -q '^tpd_hl ' '$work/ng.log'"
exit $fail
