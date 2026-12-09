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
cp "$work/tb_inv.sim.json" "$work/clock bench.sim.json"
status=$(tcl "set cfg {$work/clock bench.sim.json}; puts [xschem_tools::simcfg::status \$cfg [xschem_tools::simcfg::simmodels \$cfg]]")
check "status: generated block for a spaced filename" '[ "$status" = current ]'
old=$(tcl "puts -nonewline [xschem_tools::simcfg::simcmd $work/tb_inv.sim.json]")
sed -i 's/"corner": "tt"/"corner": "ff"/' "$work/tb_inv.sim.json"
check "status: stale after the config changes" \
  "[ \"\$(tcl 'puts [xschem_tools::simcfg::status $work/tb_inv.sim.json {$old}]')\" = stale ]"

# SIMMODELS for gf180mcuD and ihp-sg13g2 loads every device family: expanded as tcleval would, with a FET,
# resistor, capacitor and diode, run in ngspice without any .spiceinit. The analyses' .control block comes first,
# so IHP's pre_osdi block works wherever xschem puts SIMMODELS.
if command -v ngspice >/dev/null && [ -d "${PDK_ROOT:-/foss/pdks}/ihp-sg13g2" ]; then
  declare -A dev
  dev[gf180mcuD]='XM1 d g 0 0 nfet_03v3 L=0.28u W=1u nf=1 m=1
XR1 d r 0 ppolyf_u_1k r_width=1e-6 r_length=10e-6 m=1
XC1 r 0 cap_mim_2f0_m2m3_noshield c_width=10e-6 c_length=10e-6 m=1
D1 0 r diode_nd2ps_03v3 area=1e-12 pj=4e-6 m=1'
  dev[ihp-sg13g2]='XM1 d g 0 0 sg13_lv_nmos w=1u l=0.13u ng=1 m=1
XR1 d r 0 rppd w=0.5e-6 l=5e-6 m=1 b=0
XC1 r 0 cap_cmim w=5e-6 l=5e-6 m=1
XD1 0 r dantenna l=780n w=780n'
  for pdk in gf180mcuD ihp-sg13g2; do
    d=$work/run_$pdk; mkdir -p "$d"
    printf '{"version": "0.6.0", "models": {"pdk": "%s", "corner": "ss"}, "analyses": [{"type": "op"}]}\n' "$pdk" > "$d/tb.sim.json"
    { echo "* $pdk"; echo ".control"; echo "op"; echo "print i(V1)"; echo ".endc"
      PDK_ROOT=${PDK_ROOT:-/foss/pdks} tcl "set env(PDK_ROOT) \$::env(PDK_ROOT)
        set v [xschem_tools::simcfg::simmodels $d/tb.sim.json]
        puts [subst -nobackslashes -nocommands [string range \$v 8 end-1]]"
      echo "V1 d 0 1"; echo "V2 g 0 0.8"; echo "${dev[$pdk]}"; echo ".end"; } > "$d/t.spice"
    (cd "$d" && HOME=$d SPICE_USERINIT_DIR=$d ngspice -b t.spice > "$d/ng.log" 2>&1)
    check "$pdk: SIMMODELS loads FET, resistor, capacitor and diode models" \
      "grep -q '^i(v1) = ' '$d/ng.log' && ! grep -qi 'error' '$d/ng.log'"
  done
else
  echo "skip ngspice model checks (no ngspice or no ihp-sg13g2)"
fi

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
