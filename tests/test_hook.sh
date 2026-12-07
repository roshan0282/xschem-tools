#!/usr/bin/env bash
# hook-xschemrc.sh against contract/fixtures/xschemrc, and the hooked rc loading the snippet in xschem.
#   tests/test_hook.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fix=$here/contract/fixtures/xschemrc
hook=$here/scripts/hook-xschemrc.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

check "the script's block is the contract's" \
  "diff <(sed -n \"/^  cat <<'BLOCK'\$/,/^BLOCK\$/p\" '$hook' | sed '1d;\$d') '$fix/hook-block.txt' >/dev/null"

cp "$fix/unhooked/xschemrc" "$work/xschemrc"
"$hook" "$work/xschemrc" >/dev/null
check "unhooked becomes hooked" "cmp -s '$work/xschemrc' '$fix/hooked/xschemrc'"
check "one backup, equal to the original" \
  "[ \$(ls '$work' | grep -c '^xschemrc\.bak\.') -eq 1 ] && cmp -s '$work'/xschemrc.bak.* '$fix/unhooked/xschemrc'"
"$hook" "$work/xschemrc" >/dev/null
check "a second run changes nothing and backs up nothing" \
  "cmp -s '$work/xschemrc' '$fix/hooked/xschemrc' && [ \$(ls '$work' | grep -c '^xschemrc\.bak\.') -eq 1 ]"

cp "$fix/hooked-before-pdk/xschemrc" "$work/early"
"$hook" "$work/early" >/dev/null
check "an rc hooked anywhere is left alone" "cmp -s '$work/early' '$fix/hooked-before-pdk/xschemrc'"

printf 'set a 1' > "$work/nonl"
"$hook" "$work/nonl" >/dev/null
check "a last line without a newline is ended first" \
  "[ \"\$(head -2 '$work/nonl')\" = 'set a 1' ] && [ \"\$(sed -n 3p '$work/nonl')\" = '# >>> xschem-tools >>>' ]"

"$hook" "$work/missing" >/dev/null 2>&1
check "a missing file is an error and is not created" "[ \$? -eq 1 ] && [ ! -e '$work/missing' ]"

"$hook" --create "$work/created" >/dev/null
check "--create writes the created fixture, without a backup" \
  "cmp -s '$work/created' '$fix/created/xschemrc' && [ \$(ls '$work' | grep -c '^created\.bak\.') -eq 0 ]"
cp "$fix/unhooked/xschemrc" "$work/existing"
"$hook" --create "$work/existing" >/dev/null
check "--create on an existing rc only appends" "cmp -s '$work/existing' '$fix/hooked/xschemrc'"
"$hook" --create "$work/nodir/xschemrc" >/dev/null 2>&1
check "--create does not make folders" "[ \$? -eq 1 ] && [ ! -e '$work/nodir' ]"
cp "$fix/unhooked/xschemrc" "$work/hint"
check "a backup comes with the .gitignore hint" "'$hook' '$work/hint' | grep -q '.gitignore'"

if command -v xschem >/dev/null; then
  mkdir "$work/proj"
  printf 'append XSCHEM_LIBRARY_PATH :.\n' > "$work/proj/xschemrc"
  "$hook" "$work/proj/xschemrc" >/dev/null
  cat > "$work/probe.tcl" <<'TCL'
source $::env(XSCHEM_TOOLS)/xschemrc.snippet
set f [open $::env(OUT) w]
puts $f "$::xschem_tools_loaded $::xschem_listen_port [llength [lsearch -all $::tcl_files *xschem_tools.tcl]]"
close $f
TCL
  (cd "$work/proj" && XSCHEM_TOOLS=$here OUT=$work/out KT_XSCHEM_PORT=2077 timeout 30 \
     xschem -q -x --script "$work/probe.tcl" >/dev/null 2>&1)
  check "xschem: the hooked rc loads the snippet once, port from KT_XSCHEM_PORT" "[ \"\$(cat '$work/out' 2>/dev/null)\" = '1 2077 1' ]"
else
  echo "skip xschem: not installed"
fi
exit $fail
