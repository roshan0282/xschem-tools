#!/usr/bin/env bash
# Optimization (tcl/opt.tcl, python/xt_opt.py): the file, .param editing and the deck loop in tclsh; the helper on
# a resistor divider with known answers (PyOPUS, ngspice); then in xschem under Xvfb: the inverter with W={wn},
# the target tpd_hl taken from a sweep at wn=2, optimized from wn=1, applied to the .param line and undone.
#   tests/test_opt.sh          KEEP=1 tests/test_opt.sh   SHOTS=<dir> tests/test_opt.sh
#   (parts skip without PyOPUS, ngspice, xschem or xvfb-run)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures
work=$(mktemp -d); [ -n "${KEEP:-}" ] && echo "work: $work" || trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
tcl() {
  printf 'foreach f {simcfg simrun sweep sweeprun pvt opt} { source %s/tcl/$f.tcl }\n%s\n' "$here" "$1" | tclsh 2>&1
}
eq() { check "$1" "[ \"\$(tcl '$2')\" = '$3' ]"; }
of() { printf '%s' "$2" > "$work/$1.opt.json"; }

eq ".params of a code block: several per line, braces kept, any case" \
  "puts [xschem_tools::opt::params \".param wn=1 wp = {2*wn}\n* no\n.PARAM l=0.15u\"]" "wn 1 wp {{2*wn}} l 0.15u"
eq ".params of a param.sym (name=value pairs)" "puts [xschem_tools::opt::params {w=10u l=1u} 1]" "w 10u l 1u"
eq "set a .param: only that name (awn stays)" \
  "puts [xschem_tools::opt::set_param {.param awn=5 wn=1 wp={2*wn}} wn 2]" ".param awn=5 wn=2 wp={2*wn}"
eq "set a braced .param" "puts [xschem_tools::opt::set_param {.param wn=1 wp = {2*wn}} wp 3]" ".param wn=1 wp = 3"
eq "set a param.sym pair" "puts [xschem_tools::opt::set_param {w=10u l=1u} l 2u 1]" "w=10u l=2u"
eq "set a .param that isn't there: an error" "puts [catch {xschem_tools::opt::set_param {.param a=1} b 2}]" 1
eq "values keep their unit style" \
  "puts [list [xschem_tools::opt::fmt_like 2.5e-6 1u] [xschem_tools::opt::fmt_like 1.234 1] [xschem_tools::opt::fmt_like 4700 2.2k]]" \
  "2.5u 1.234 4.7k"
of ok '{"version": "0.1.0", "variables": [{"name": "wn", "min": "0.42", "max": "5", "scale": "log"}],
  "conditions": [{"type": "corner", "values": ["tt", "ss"]}, {"type": "temperature", "values": [-40, 125]}],
  "goals": [{"measure": "tpd_hl", "kind": "min"}, {"measure": "tpd_lh", "kind": "below", "value": "40p"}],
  "method": "hj", "max_evals": 50}'
eq "reads a valid file" "puts [catch {xschem_tools::opt::load $work/ok.opt.json} e]" 0
eq "writes what it reads" \
  "set d [xschem_tools::opt::load $work/ok.opt.json]; set f [open $work/rt.opt.json w]; puts \$f [xschem_tools::opt::to_json \$d]; close \$f
   puts [expr {[xschem_tools::opt::load $work/rt.opt.json] eq \$d}]" 1
for bad in \
  'no-goals|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2}], "goals": []}|goals: none' \
  'min-max|{"version": "0.1.0", "variables": [{"name": "a", "min": 2, "max": 1}], "goals": [{"measure": "m", "kind": "min"}]}|min must be below max' \
  'log-zero|{"version": "0.1.0", "variables": [{"name": "a", "min": 0, "max": 1, "scale": "log"}], "goals": [{"measure": "m", "kind": "min"}]}|log scale needs min > 0' \
  'init-out|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2, "init": 3}], "goals": [{"measure": "m", "kind": "min"}]}|init is outside' \
  'twice|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2}, {"name": "A", "min": 1, "max": 2}], "goals": [{"measure": "m", "kind": "min"}]}|twice' \
  'no-limit|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2}], "goals": [{"measure": "m", "kind": "below"}]}|below needs a number' \
  'bad-kind|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2}], "goals": [{"measure": "m", "kind": "less"}]}|kind is one of' \
  'param-cond|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2}], "conditions": [{"type": "param", "name": "r", "values": [1]}], "goals": [{"measure": "m", "kind": "min"}]}|corner, temperature and source rows only' \
  'bad-corner|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2}], "conditions": [{"type": "corner", "values": ["typ"]}], "goals": [{"measure": "m", "kind": "min"}]}|unknown corner' \
  'method|{"version": "0.1.0", "variables": [{"name": "a", "min": 1, "max": 2}], "goals": [{"measure": "m", "kind": "min"}], "method": "ga"}|method is one of'; do
  IFS='|' read -r name json want <<<"$bad"
  of "$name" "$json"
  check "rejects $name" "tcl 'catch {xschem_tools::opt::load $work/$name.opt.json} e; puts \$e' | grep -q '$want'"
done
eq "the loop's opt mode: params line before reset, no raw writes, no range measures" \
  "puts [xschem_tools::sweep::loop_block {axes {{type temperature values {-40 125}}} plot out} {analyses {{type tran step 1p stop 1n}} control {{meas tran x max v(out)}}} r.raw {* m} opt]" \
  "* m
.control
save all
foreach xt_0 -40 125
  * xt-opt-params
  reset
  option temp = \$xt_0
  echo xt-run
  tran 1p 1n
  meas tran x max v(out)
end
.endc"

if ! python3 -P -s -c 'import pyopus.optimizer.hj' 2>/dev/null || ! command -v ngspice >/dev/null; then
  echo "skip the helper and xschem parts: no PyOPUS or no ngspice"; exit $fail
fi
# the helper on a divider: vo = R2 / (rl + R2); two "corners" with R2 = 1k and 2k
for r2 in 1k 2k; do
  c=$([ $r2 = 1k ] && echo tt || echo ss)
  cat > "$work/div.$c.spice" <<EOF
* divider
.param rl=1k
V1 in 0 1
R1 in out {rl}
R2 out 0 $r2
.control
* xt-opt-params
reset
echo xt-run
op
let vo = v(out)
print vo
.endc
.end
EOF
done
job() {   # job <method> <goals json> <decks: tt or tt,ss> [most candidates]
  local decks=""
  for c in ${3//,/ }; do decks="$decks${decks:+,}{\"corner\": \"$c\", \"path\": \"$work/div.$c.spice\", \"runs\": [\"$c\"]}"; done
  cat > "$work/job.json" <<EOF
{"decks": [$decks], "variables": [{"name": "rl", "lo": 100, "hi": 100000, "init": 1000, "scale": "log"}],
 "goals": $2, "method": "$1", "max_evals": ${4:-120}, "jobs": 2, "out": "$work/result.json"}
EOF
  (cd "$work" && SPICE_USERINIT_DIR=$work python3 -P -s "$here/python/xt_opt.py" job.json > "$work/opt.out" 2>&1)
}
r() { python3 -c "import json; d=json.load(open('$work/result.json')); print($1)"; }
for m in hj boxcomplex psade; do        # psade is global and needs more candidates
  job $m '[{"measure": "vo", "kind": "target", "value": 0.25}]' tt $([ $m = psade ] && echo 400)
  check "helper ($m): target vo 0.25 gives rl 3k (within 1%)" "[ \"\$(r \"d['status'], abs(d['best']['x']['rl'] / 3000 - 1) < 0.01\")\" = 'done True' ]"
done
check "helper: one progress line per candidate, then done" \
  "[ \$(grep -c '\"eval\"' '$work/opt.out') = \$(r \"d['evals']\") ] && tail -1 '$work/opt.out' | grep -q '\"done\": true'"
job hj '[{"measure": "vo", "kind": "below", "value": 0.4}, {"measure": "vo", "kind": "max"}]' tt,ss
# the worst corner is tt (R2 = 1k gives the lower vo for max, the higher for below): vo(ss) = 0.4 -> rl = 3k;
# max vo with vo <= 0.4 in both corners: tt's vo = 0.25 there
check "helper: worst case over corners (below 0.4 in both, then max): rl 3k" \
  "[ \"\$(r \"abs(d['best']['x']['rl'] / 3000 - 1) < 0.02, d['best']['met']['vo below']\")\" = 'True True' ]"
check "helper: start and best recorded" "[ \"\$(r \"d['initial']['x']['rl'], len(d['best']['runs'])\")\" = '1000.0000000000002 2' ] || [ \"\$(r \"round(d['initial']['x']['rl']), len(d['best']['runs'])\")\" = '1000 2' ]"
sed -i 's/^print vo$/* no measurement/' "$work/div.ss.spice"
job hj '[{"measure": "vo", "kind": "target", "value": 0.25}]' tt,ss
check "helper: a missing measurement costs 1e6, the result says not met" \
  "[ \"\$(r \"d['best']['cost'] >= 1e6, d['best']['worst']['vo target']\")\" = 'True None' ]"

for t in xschem xvfb-run; do command -v $t >/dev/null || { echo "skip xschem part: no $t"; exit $fail; }; done
proj=$work/proj; mkdir "$proj"
cp "$fix"/sch/inv.sym "$fix"/sch/tb_inv.sim.json "$proj/"
# M1 W={wn}; the testbench defines wn in a code block, and wq in a param.sym (only read)
awk 'BEGIN{n=0} /^W=1$/ && n==0 {print "W=\\{wn\\}"; n=1; next} {print}' "$fix/sch/inv.sch" > "$proj/inv.sch"
cp "$fix/sch/tb_inv.sch" "$proj/tb_inv.sch"
cat >> "$proj/tb_inv.sch" <<'EOF'
C {code_shown.sym} 100 -400 0 0 {name=PARAMS only_toplevel=true value=".param wn=1"}
C {param.sym} 400 -400 0 0 {name=s1 value="wq=2"}
EOF
printf 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc\nappend XSCHEM_LIBRARY_PATH :[pwd]\n' \
  > "$proj/xschemrc"
XSCHEM_TOOLS=$here "$here/scripts/hook-xschemrc.sh" "$proj/xschemrc" >/dev/null
export PDK=sky130A PDK_ROOT=${PDK_ROOT:-/foss/pdks} XSCHEM_TOOLS=$here
export SPICE_USERINIT_DIR=$work/init; mkdir -p "$work/init"
(cd "$proj" && OUT=$work/out timeout 900 xvfb-run -a -s "-screen 0 1600x1000x24" \
   xschem -q --command "source $here/tests/tcl/opt_gui.tcl" tb_inv.sch >"$work/gui.log" 2>&1)
if [ -s "$work/out" ]; then cat "$work/out"; grep -q '^FAIL' "$work/out" && fail=1
else echo "FAIL xschem gave no results"; tail -5 "$work/gui.log"; fail=1; fi
exit $fail
