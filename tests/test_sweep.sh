#!/usr/bin/env bash
# Sweeps (tcl/sweep.tcl, tcl/sweeprun.tcl): the sweep file, the loop and the decks in tclsh; the ngspice loop
# itself; then the dialog and a full run in xschem under Xvfb (corners tt and ss x two temperatures x two VDD).
#   tests/test_sweep.sh          SHOTS=<dir> tests/test_sweep.sh   (also saves screenshots)
#   (the ngspice and xschem parts skip without them)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures
work=$(mktemp -d); [ -n "${KEEP:-}" ] && echo "work: $work" || trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
tcl() {
  printf 'foreach f {simcfg simrun sweep sweeprun} { source %s/tcl/$f.tcl }\n%s\n' "$here" "$1" | tclsh 2>&1
}
eq() { check "$1" "[ \"\$(tcl '$2')\" = '$3' ]"; }
sw() { printf '%s' "$2" > "$work/$1.sweep.json"; }

eq "numbers: SPICE suffixes" "puts [lmap x {10p 1meg 2.5k -40 1e-3 3MEG} {xschem_tools::sweep::num \$x}]" \
  "1e-11 1000000.0 2500.0 -40.0 0.001 3000000.0"
eq "values: lin includes both ends" \
  "puts [xschem_tools::sweep::values {type param name r lin {start 1k stop 4k step 1k}}]" "1000 2000 3000 4000"
eq "values: dec, points per decade" \
  "puts [xschem_tools::sweep::values {type param name r dec {start 1 stop 100 points 2}}]" "1 3.16228 10 31.6228 100"
eq "values: oct" "puts [xschem_tools::sweep::values {type source name V1 oct {start 1 stop 8 points 1}}]" "1 2 4 8"
sw ok '{"version": "0.1.0", "axes": [{"type": "corner", "values": ["tt", "ss"]},
  {"type": "temperature", "values": [-40, 125]}, {"type": "source", "name": "VDD", "values": [1.62, 1.98]}],
  "plot": ["out"]}'
eq "reads a valid file" "puts [catch {xschem_tools::sweep::read $work/ok.sweep.json}]" 0
for bad in \
  'unknown-key|{"version": "0.1.0", "axes": [{"type": "temperature", "values": [27]}], "x": 1}|unknown key' \
  'no-axes|{"version": "0.1.0", "axes": []}|axes: none' \
  'bad-type|{"version": "0.1.0", "axes": [{"type": "vdd", "values": [1]}]}|unknown type' \
  'no-name|{"version": "0.1.0", "axes": [{"type": "param", "values": [1]}]}|missing .name.' \
  'bad-source|{"version": "0.1.0", "axes": [{"type": "source", "name": "R1", "values": [1]}]}|not a source name' \
  'bad-corner|{"version": "0.1.0", "axes": [{"type": "corner", "values": ["typ"]}]}|unknown corner' \
  'two-hows|{"version": "0.1.0", "axes": [{"type": "temperature", "values": [1], "lin": {}}]}|one of values' \
  'twice|{"version": "0.1.0", "axes": [{"type": "temperature", "values": [1]}, {"type": "temperature", "values": [2]}]}|stepped twice' \
  'not-number|{"version": "0.1.0", "axes": [{"type": "param", "name": "r", "values": ["1k", "big"]}]}|not a number' \
  'too-many|{"version": "0.1.0", "axes": [{"type": "param", "name": "a", "lin": {"start": 1, "stop": 100, "step": 1}}, {"type": "param", "name": "b", "lin": {"start": 1, "stop": 100, "step": 1}}]}|more than 1000'; do
  IFS='|' read -r name json want <<<"$bad"
  sw "$name" "$json"
  check "rejects $name" "tcl 'catch {xschem_tools::sweep::read $work/$name.sweep.json} e; puts \$e' | grep -q '$want'"
done
eq "plan: one deck per corner, runs in loop order" \
  "puts [xschem_tools::sweep::plan [xschem_tools::sweep::read $work/ok.sweep.json] {models {corner tt}}]" \
  "{tt {{temperature -40 VDD 1.62} {temperature -40 VDD 1.98} {temperature 125 VDD 1.62} {temperature 125 VDD 1.98}}} {ss {{temperature -40 VDD 1.62} {temperature -40 VDD 1.98} {temperature 125 VDD 1.62} {temperature 125 VDD 1.98}}}"
eq "plan: without a corner axis, the config's corner" \
  "puts [xschem_tools::sweep::plan {axes {{type temperature values {27}}}} {models {corner ff}}]" "{ff {{temperature 27}}}"
eq "measures: per xt-run marker, failed ones missing" \
  "puts [xschem_tools::sweep::measures \"xt-run\na = 1e-3 targ=2\nxt-run\nError: meas failed\nxt-run\na = 2.5\nb = -1\"]" \
  "0 {a 1e-3} 1 {} 2 {a 2.5 b -1}"
eq "label: corner, °C, name=value" \
  "puts [xschem_tools::sweep::label {axes {{type corner} {type temperature} {type param name rl}}} ss {temperature 125 rl 2k}]" \
  "ss 125°C rl=2k"
eq "dialog rows round-trip" \
  "set r {{corner {} list {tt ss}} {param rl lin {1k 4k 1k}} {source VDD dec {1 10 2}}}
   puts [expr {[xschem_tools::sweeprun::axes_to_rows [xschem_tools::sweeprun::rows_to_axes \$r]] eq \$r}]" 1
eq "dialog: lin needs three numbers" \
  "catch {xschem_tools::sweeprun::rows_to_axes {{param r lin {1 2}}}} e; puts \$e" "row 1: lin needs start, stop, step"
eq "dialog: JSON numbers only as JSON spells them" \
  "package require json::write; puts [lmap x {-40 1.5e3 .5 +5 0x10 10p} {xschem_tools::sweeprun::value \$x}]" '-40 1.5e3 {".5"} {"+5"} {"0x10"} {"10p"}'
eq "loop: values reach ngspice as plain numbers (27C, 1V, 4k)" \
  "puts [regexp -all -inline -line {foreach.*} [xschem_tools::sweep::loop_block {axes {{type temperature values {27C}} {type source name V1 values {1V 4k}}}} {analyses {{type op}}} r.raw {*}]]" \
  "{foreach xt_0 27} {foreach xt_1 1 4000}"
eq "loop: in ac, a voltage's range in dB, a current's left out" \
  "puts [regexp -all -inline -line {meas.*} [xschem_tools::sweep::loop_block {axes {{type temperature values 27}} plot {out i(vdd)}} {analyses {{type ac sweep dec points 10 start 1 stop 1g}}} r.raw {*}]]" \
  "{meas ac xt_hi0 max vdb(out)} {meas ac xt_lo0 min vdb(out)}"

# the loop block in ngspice: a param, the temperature and a source value per pass, one raw file, one meas each
if command -v ngspice >/dev/null; then
  cat > "$work/rc.spice" <<'EOF'
* rc
.param rl=1k
V1 in 0 dc 1
R1 in out {rl} tc1=0.01
R2 out 0 1k
C1 out 0 1p
.temp 27
EOF
  tcl "puts [xschem_tools::sweep::loop_block {axes {{type param name rl values {1k 4k}} {type temperature values {-40 125}}
         {type source name V1 values {1 2}}}} {analyses {{type op} {type tran step 0.1n stop 20n}}
         control {{meas tran vmax max v(out)}}} rc.raw {* xt-sweep}]
       puts .end" >> "$work/rc.spice"
  (cd "$work" && SPICE_USERINIT_DIR=$work ngspice -b rc.spice >"$work/rc.log" 2>&1)
  check "ngspice: 8 passes, 16 plots in one raw file" \
    "[ \$(grep -c '^xt-run' '$work/rc.log') = 8 ] && [ \$(grep -ac '^Plotname' '$work/rc.raw') = 16 ]"
  check "ngspice: each pass applies its values (8 different results)" "python3 - '$work/rc.log' <<'PY'
import re, sys
vmax = [float(x) for x in re.findall(r'^vmax\s+=\s+(\S+)', open(sys.argv[1]).read(), re.M)]
# V1 dc 2 doubles the steady state; R1 4k lowers it; 125 C raises R1 (tc1) and lowers it more
ok = len(vmax) == 8 and len(set(round(v, 6) for v in vmax)) == 8
sys.exit(not ok)
PY"
  cat > "$work/ac.spice" <<'EOF'
* rc lowpass
.param rl=1k
V1 in 0 dc 0 ac 1
R1 in out {rl}
C1 out 0 1n
EOF
  tcl "puts [xschem_tools::sweep::loop_block {axes {{type param name rl values {1k 10k}}} plot {out}} {analyses {{type ac sweep dec points 10 start 1k stop 10meg}}} ac.raw {* xt-sweep}]
       puts .end" >> "$work/ac.spice"
  (cd "$work" && SPICE_USERINIT_DIR=$work ngspice -b ac.spice >"$work/ac.log" 2>&1)
  check "ngspice ac: 2 passes, each with its dB range (0 dB at the low end, lower with the larger R)" "python3 - '$work/ac.log' <<'PY'
import re, sys
t = open(sys.argv[1]).read()
hi = [float(x) for x in re.findall(r'^xt_hi0\s+=\s+(\S+)', t, re.M)]
lo = [float(x) for x in re.findall(r'^xt_lo0\s+=\s+(\S+)', t, re.M)]
sys.exit(not (t.count('xt-run') >= 2 and len(hi) == 2 and len(lo) == 2 and all(abs(h) < 0.1 for h in hi) and lo[1] < lo[0] < -20))
PY"
  check "sweep axes for ac: log10 of the frequencies, logx" \
    "[ \"\$(tcl 'puts [xschem_tools::sweep::axes {analyses {{type ac sweep dec points 10 start 1k stop 10meg}}} {{measures {xt_hi0 0 xt_lo0 -40}}}]')\" = 'logx 1 x1 3 x2 7 y1 -42 y2 2' ]"
fi

for t in xschem xvfb-run ngspice; do
  command -v $t >/dev/null || { echo "skip xschem parts: no $t"; exit $fail; }
done
proj=$work/proj; mkdir "$proj"
cp "$fix"/sch/inv.sch "$fix"/sch/inv.sym "$fix"/sch/tb_inv.sch "$fix"/sch/tb_inv.sim.json "$proj/"
cp "$work/ok.sweep.json" "$proj/tb_inv.sweep.json"
printf 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc\nappend XSCHEM_LIBRARY_PATH :[pwd]\n' \
  > "$proj/xschemrc"
XSCHEM_TOOLS=$here "$here/scripts/hook-xschemrc.sh" "$proj/xschemrc" >/dev/null
export PDK=sky130A PDK_ROOT=${PDK_ROOT:-/foss/pdks} XSCHEM_TOOLS=$here
export SPICE_USERINIT_DIR=$work/init; mkdir -p "$work/init"
# post-layout part: inv's RC view, a stand-in kpex netlist (skipped without klayout-tools)
kt=$(printf 'source %s/tcl/simcfg.tcl\nsource %s/tcl/simrun.tcl\nputs [xschem_tools::simrun::python_path]\n' "$here" "$here" | tclsh)
if [ -n "$kt" ]; then
  export KT=$kt
  touch "$proj/inv.gds"; mkdir -p "$proj/inv.gds.kt/pex"
  cat > "$proj/inv.gds.kt/pex/inv_RC.spice" <<'EOF'
* stand-in for kpex's RC netlist of inv: the schematic's devices and 50 fF on out
.subckt inv in out vdd vss
XM1 out in vss vss sky130_fd_pr__nfet_01v8 L=0.15 W=1 nf=1
XM2 out in vdd vdd sky130_fd_pr__pfet_01v8 L=0.15 W=2 nf=1
C1 out vss 50f
.ends
EOF
else echo "skip the post-layout part: klayout-tools not found"; fi
(cd "$proj" && OUT=$work/out timeout 300 xvfb-run -a -s "-screen 0 1600x1000x24" \
   xschem -q --command "source $here/tests/tcl/sweep_gui.tcl" tb_inv.sch >"$work/gui.log" 2>&1)
if [ -s "$work/out" ]; then cat "$work/out"; grep -q '^FAIL' "$work/out" && fail=1
else echo "FAIL xschem gave no results"; tail -5 "$work/gui.log"; fail=1; fi
exit $fail
