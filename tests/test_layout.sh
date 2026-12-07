#!/usr/bin/env bash
# xschem -> KLayout cross-probing (tcl/layout.tcl) against a stand-in for klayout-tools' listener
# (tests/probe/mock_klayout.py), which checks every request against contract/messages.schema.json. Also checks
# that the KLayout -> xschem channel (xschem's Tcl server) answers as contract/messages.md section 1 says with
# the add-on loaded. The xschem parts skip without xschem or xvfb-run.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures
work=$(mktemp -d)
pids=()
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }
mock() {   # mock <port> <log> [args]: start the stand-in listener, wait until it listens
  python3 "$here/tests/probe/mock_klayout.py" "$@" > "$work/mock.$1" 2>&1 & pids+=($!)
  for _ in $(seq 50); do grep -q listening "$work/mock.$1" 2>/dev/null && return; sleep 0.1; done
  echo "mock on $1 did not start"; cat "$work/mock.$1"
}
logq() { python3 - "$@" <<'PY'
import json, sys
log, expr = sys.argv[1], sys.argv[2]
entries = [json.loads(l) for l in open(log)]
sys.exit(0 if eval(expr) else 1)
PY
}
tcl() { printf 'source %s/tcl/layout.tcl\n%s\n' "$here" "$1" | tclsh 2>&1; }

# -- in tclsh ----------------------------------------------------------------------------------------------
cat > "$work/paths.tcl" <<'TCL'
proc bits {n} { if {$n eq {M5[1:0]}} { return {M5[1] M5[0]} }; return [list $n] }
puts [join [lindex [xschem_tools::layout::paths_of {.x2[1].} {M1 nmos {M5[1:0]} nmos l1 label p1 ipin} bits] 0]]
TCL
check "paths: hierarchy prefix, vector bits, labels and pins left out" \
  "[ \"\$(tcl \"source $work/paths.tcl\")\" = 'x2[1]/M1 x2[1]/M5[1] x2[1]/M5[0]' ]"
check "paths: a name with . is not sent" \
  "[ \"\$(tcl 'puts [lindex [xschem_tools::layout::paths_of . {a.b nmos M2 nmos} {apply {n {return \$n}}}] 1]')\" = a.b ]"
for code in not_linked ambiguous busy failed; do
  check "error $code is described" \
    "tcl 'puts [lindex [xschem_tools::layout::describe Show ok {type error code $code message m}] 1]' | grep -q '^Show: '"
done
check "an ack for an unsaved layout (file null)" \
  "[ \"\$(tcl 'puts [lindex [xschem_tools::layout::describe Show ok {type ack found M1 missing {} layout {file null cell top}}] 1]')\" = 'Show: 1 shown in top.' ]"

port=$(free_port); mock "$port" "$work/log" --known 'M1,M5[1],x2[1]'
tcl "set env(KT_LAYOUT_PORT) $port
     proc done {args} { set ::fin 1 }
     foreach line [list [xschem_tools::layout::message ping] \
         [xschem_tools::layout::message select_instances schematic /a/top.sch instances {M1 {x2[1]/M1}}] \
         [xschem_tools::layout::message select_instances schematic /a/top.sch instances {}] \
         [xschem_tools::layout::message push_to_layout schematic /a/top.sch]] {
       xschem_tools::layout::request \$line done; vwait ::fin }" >/dev/null
check "every request passes contract/messages.schema.json, one line each" \
  "logq '$work/log' 'len(entries) == 4 and all(e[\"valid\"] and e[\"one_line\"] for e in entries)'"
check "the requests' version is the vendored contract's" \
  "logq '$work/log' 'all(e[\"message\"][\"version\"] == open(\"$here/contract/VERSION\").read().strip() for e in entries)'"
check "each request has its own id" "logq '$work/log' 'len({e[\"message\"][\"id\"] for e in entries}) == 4'"

if ! command -v xschem >/dev/null || ! command -v xvfb-run >/dev/null; then echo "skip xschem parts"; exit $fail; fi
# -- in xschem ---------------------------------------------------------------------------------------------
proj=$work/proj; mkdir "$proj"
cp "$fix"/sch/inv.sch "$fix"/sch/inv.sym "$here/tests/probe/top.sch" "$proj/"
printf 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc\nappend XSCHEM_LIBRARY_PATH :[pwd]\n' > "$proj/xschemrc"
XSCHEM_TOOLS=$here "$here/scripts/hook-xschemrc.sh" "$proj/xschemrc" >/dev/null
export PDK=sky130A PDK_ROOT=${PDK_ROOT:-/foss/pdks} XSCHEM_TOOLS=$here
: > "$work/glog"; port=$(free_port); mock "$port" "$work/glog" --known 'M1,M5[1],x2[1]'
silent=$(free_port); mock "$silent" "$work/slog" --mode silent
dead=$(free_port)
(cd "$proj" && KT_LAYOUT_PORT=$port SILENT_PORT=$silent DEAD_PORT=$dead OUT=$work/out timeout 120 \
   xvfb-run -a -s "-screen 0 1600x1000x24" xschem -q \
   --command "if {[catch {source $here/tests/tcl/layout_gui.tcl} e]} {puts \$out \"FAIL script: \$e\"; close \$out; exit}" \
   top.sch >"$work/gui.log" 2>&1)
grep -v '^SENT' "$work/out"; grep -q '^FAIL' "$work/out" && fail=1
top=$(cd "$proj" && pwd -P)/top.sch
check "xschem's requests pass the schema" "logq '$work/glog' 'entries and all(e[\"valid\"] for e in entries)'"
check "show at the top: M1, both bits of M5 and x2, no label or pin" \
  "logq '$work/glog' 'any(e[\"message\"][\"type\"] == \"select_instances\" and e[\"message\"][\"instances\"] == [\"M1\", \"M5[1]\", \"M5[0]\", \"x2[1]\", \"x2[0]\"] for e in entries)'"
check "show inside x2[1]: the path from the top, x2[1]/M1" \
  "logq '$work/glog' 'any(e[\"message\"][\"type\"] == \"select_instances\" and e[\"message\"][\"instances\"] == [\"x2[1]/M1\"] for e in entries)'"
check "schematic is the top schematic's absolute path, also from inside x2[1]" \
  "logq '$work/glog' 'all(e[\"message\"][\"schematic\"] == \"$top\" for e in entries if \"schematic\" in e[\"message\"])'"
check "one push_to_layout (none from inside, none from the testbench)" \
  "logq '$work/glog' 'sum(e[\"message\"][\"type\"] == \"push_to_layout\" for e in entries) == 1'"

# KLayout -> xschem: xschem's server still answers klayout-tools' commands with the add-on loaded (no -q:
# it makes xschem quit after startup)
xport=$(free_port)
(cd "$proj" && KT_XSCHEM_PORT=$xport timeout 60 xvfb-run -a xschem --command "after 50000 exit" top.sch \
   >"$work/srv.log" 2>&1) & pids+=($!)
ask() { python3 - "$xport" "$1" <<'PY'
import socket, sys, time
for _ in range(100):
    try:
        s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=2); break
    except OSError:
        time.sleep(0.2)
s.sendall(sys.argv[2].encode() + b"\n"); s.shutdown(socket.SHUT_WR)
data = b""
while chunk := s.recv(65536): data += chunk
print(data.decode().replace("\r\n", "\n"), end="")   # xschem answers with CRLF
PY
}
check "xschem listens on KT_XSCHEM_PORT: select instance M1 answers 1" "[ \"\$(ask 'xschem select instance {M1}')\" = 1 ]"
poll='set o [xschem get sch_path]; append o "\n#h\t" [xschem list_hilights ,]; foreach i [xschem selected_set] {append o "\n" $i "\t" [xschem getprop instance $i lab]}; set o'
check "Follow xschem selection's query answers as before (path, #h line, M1)" \
  "ask \"\$poll\" | python3 -c 'import sys; l = sys.stdin.read().split(\"\\n\"); sys.exit(not (l[0] == \".\" and l[1].startswith(\"#h\\t\") and l[2] == \"M1\\t\"))'"
check "the add-on prints nothing into server answers" "[ \"\$(ask 'xschem unselect_all; xschem select instance {M5[1:0]}')\" = 1 ]"
exit $fail
