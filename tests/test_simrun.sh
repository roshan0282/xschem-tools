#!/usr/bin/env bash
# Simulate extracted views (tcl/simrun.tcl): its state in tclsh, then in xschem under Xvfb on a testbench whose
# config binds inv to rc, with a stand-in kpex netlist (klayout-tools assembles the deck, ngspice runs it).
#   tests/test_simrun.sh     (the xschem parts skip without xschem, xvfb-run, ngspice or klayout-tools)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
tcl() { printf 'source %s/tcl/simcfg.tcl\nsource %s/tcl/simrun.tcl\n%s\n' "$here" "$here" "$1" | tclsh 2>&1; }
eq() { check "$1" "[ \"\$(tcl '$2')\" = '$3' ]"; }

eq "views: none in the fixture (all schematic)" \
  "puts [xschem_tools::simrun::views [xschem_tools::simcfg::read $fix/sch/tb_inv.sim.json]]" ""
eq "views: cells and instances bound to extracted views" \
  "puts [xschem_tools::simrun::views {default schematic cells {inv rc buf schematic} instances {X1.XOTA cc}}]" \
  "cells.inv rc instances.X1.XOTA cc"
eq "views: an extracted default" "puts [xschem_tools::simrun::views {default devices}]" "default devices"
eq "raw file: output.raw" "puts [xschem_tools::simrun::raw_file /a/tb.sim.json {output {raw x.raw}}]" x.raw
eq "raw file: <stem>.raw" "puts [xschem_tools::simrun::raw_file /a/tb.sim.json {}]" tb.raw
eq "load: the first tran, ac or dc" \
  "puts [xschem_tools::simrun::load_plan {analyses {{type op} {type ac} {type tran}}}]" "raw_read ac"
eq "load: op alone is annotated" \
  "puts [xschem_tools::simrun::load_plan {analyses {{type op} {type noise}}}]" annotate_op
eq "deck-only output: the deck, then the notes" \
  "puts [xschem_tools::simrun::deck_of \"/n/tb.spice.kt/tb.schematic.spice\nnote: inv: stale\n\"]" \
  "/n/tb.spice.kt/tb.schematic.spice {{inv: stale}}"
mkdir -p "$work/kt/python/klayout_tools/sim"; touch "$work/kt/python/klayout_tools/sim/__main__.py"
check "klayout-tools: \$KLAYOUT_TOOLS first" \
  "[ \"\$(KLAYOUT_TOOLS=$work/kt tcl 'puts [xschem_tools::simrun::python_path]')\" = '$work/kt/python' ]"
mkdir -p "$work/KLayout data/salt"
ln -s "$work/kt" "$work/KLayout data/salt/klayout-tools"
check "klayout-tools: custom KLayout data folder" \
  "[ \"\$(KLAYOUT_TOOLS= KLAYOUT_HOME='$work/KLayout data' tcl 'puts [xschem_tools::simrun::python_path]')\" = '$work/kt/python' ]"

for t in xschem xvfb-run ngspice; do
  command -v $t >/dev/null || { echo "skip xschem parts: no $t"; exit $fail; }
done
kt=$(tcl 'puts [xschem_tools::simrun::python_path]')
[ -n "$kt" ] || { echo "skip xschem parts: klayout-tools not found"; exit $fail; }

# a project like a user's, its xschemrc hooked; inv has a layout and a stand-in kpex RC netlist
proj=$work/proj; mkdir "$proj"
cp "$fix"/sch/inv.sch "$fix"/sch/inv.sym "$fix"/sch/tb_inv.sch "$proj/"
printf 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc\nappend XSCHEM_LIBRARY_PATH :[pwd]\n' \
  > "$proj/xschemrc"
XSCHEM_TOOLS=$here "$here/scripts/hook-xschemrc.sh" "$proj/xschemrc" >/dev/null
touch "$proj/inv.gds"; mkdir -p "$proj/inv.gds.kt/pex"
cat > "$proj/inv.gds.kt/pex/inv_RC.spice" <<'EOF'
* stand-in for kpex's RC netlist of inv
.subckt inv in out vdd vss
XM1 out in vss vss sky130_fd_pr__nfet_01v8 L=0.15 W=1 nf=1
XM2 out in vdd vdd sky130_fd_pr__pfet_01v8 L=0.15 W=2 nf=1
C1 out vss 5f
.ends
EOF
export PDK=sky130A PDK_ROOT=${PDK_ROOT:-/foss/pdks} XSCHEM_TOOLS=$here
# sky130 needs no .spiceinit; the container's (IHP's) would fail with PDK=sky130A
export SPICE_USERINIT_DIR=$work/init; mkdir -p "$work/init"
gui() {   # gui <mode>
  rm -f "$work/out"
  (cd "$proj" && MODE=$1 OUT=$work/out timeout 120 xvfb-run -a -s "-screen 0 1600x1000x24" \
     xschem -q --command "source $here/tests/tcl/simrun_gui.tcl" tb_inv.sch >"$work/gui.log" 2>&1)
  if [ -s "$work/out" ]; then cat "$work/out"; else echo "FAIL xschem ($1) gave no results"; tail -5 "$work/gui.log"; fi
}
cp "$fix/sch/tb_inv.sim.json" "$proj/"
res=$(gui schematic); echo "$res"; echo "$res" | grep -q '^FAIL' && fail=1
python3 - "$proj/tb_inv.sim.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["cells"] = {"inv": "rc"}
json.dump(d, open(sys.argv[1], "w"), indent=2)
PY
res=$(gui extracted); echo "$res"; echo "$res" | grep -q '^FAIL' && fail=1
exit $fail
