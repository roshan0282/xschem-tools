#!/usr/bin/env bash
# The stimulus symbols (symbols/xschem_tools) against contract/symbols.md, netlisted by xschem and run in ngspice.
#   tests/test_symbols.sh        needs xschem and ngspice (skips without them)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
lib=$here/symbols
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

for s in vpulse vsin vpwl vexp ipulse isin ipwl iexp; do
  f=$lib/xschem_tools/$s.sym
  want=vsource; [ "${s:0:1}" = i ] && want=isource
  check "$s: type=$want, pins p and m, lvs_ignore=open in the K block" \
    "grep -q '^K {type=$want\$' '$f' && grep -qx 'lvs_ignore=open' '$f' && grep -q '{name=p dir=inout}' '$f' && grep -q '{name=m dir=inout}' '$f'"
done

if ! command -v xschem >/dev/null || ! command -v ngspice >/dev/null; then
  echo "skip netlist and simulation: xschem or ngspice missing"; exit $fail
fi
tb=$here/tests/stimulus/tb_stimulus.sch
(cd "$(dirname "$tb")" && xschem -q -x -r -n -o "$work/sim" --tcl "append XSCHEM_LIBRARY_PATH :$lib" "$tb" >"$work/xs.log" 2>&1)
net=$work/sim/tb_stimulus.spice
expect_line() { check "netlist: $1" "grep -qxF '$1' '$net'"; }
expect_line "V0 n0 0 pulse(0 1.8 0 1n 1n 5n 10n )"
expect_line "V1 n1 0 sin(0.9 0.9 1meg 0 0 0 )"
expect_line "V2 n2 0 pwl(0 0 1n 1.8 )"
expect_line "V3 n3 0 exp(0 1.8 1n 1n 10n 1n )"
expect_line "V4 n4 0 dc 0.9 pulse(0 1.8 0 1n 1n 5n 10n )"
expect_line "I5 0 n5 pulse(0 1u 0 1n 1n 5n 10n )"
expect_line "V9 n9 0 ac 1 pulse(0 1.8 0 1n 1n 5n 10n )"

# No PDK models here: an empty user-init folder keeps the container's PDK .spiceinit out (IHP's loads OSDI files
# from $PDK_ROOT/$PDK, which fail with PDK=sky130A or gf180mcuD).
mkdir -p "$work/init"
(cd "$work/sim" && SPICE_USERINIT_DIR="$work/init" ngspice -b tb_stimulus.spice >"$work/ng.log" 2>&1)
val() { awk -v k="$1" '$1==k && $2=="=" {print $3; exit}' "$work/ng.log"; }
near() { python3 -c "import sys; a,b,t=map(float,sys.argv[1:]); sys.exit(abs(a-b)>t)" "${1:-nan}" "$2" "$3"; }
check "ngspice: no errors" "! grep -qi 'error' '$work/ng.log'"
check "op without dc: the value at t=0 (0 V)" "near '$(val op_pulse)' 0 1e-9"
check "op with dc=0.9: 0.9 V" "near '$(val op_dc)' 0.9 1e-9"
for k in pulse_max:1.8 sin_max:1.8 sin_min:0 pwl_end:1.8 exp_max:1.8 ipulse_max:1e-3 isin_max:1e-3 ipwl_end:1e-3 iexp_max:1e-3 ac_mag:1; do
  name=${k%%:*}; want=${k#*:}
  check "tran/ac: $name = $want" "near '$(val $name)' $want $(python3 -c "print(abs($want)*0.001+1e-9)")"
done

(cd "$(dirname "$tb")" && xschem -q -x -r -n -o "$work/lvs" \
   --tcl "set lvs_netlist 1; set top_is_subckt 1; set lvs_ignore 1; append XSCHEM_LIBRARY_PATH :$lib" "$tb" >/dev/null 2>&1)
check "lvs_ignore 1: no sources netlisted (instances carry no lvs_ignore of their own)" "! grep -qE '^[VI][0-9]' '$work/lvs/tb_stimulus.spice' && grep -q '^R0 ' '$work/lvs/tb_stimulus.spice'"
exit $fail
