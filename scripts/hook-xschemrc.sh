#!/usr/bin/env bash
# Append xschem-tools' hook block to xschemrc files (contract/environment.md, rule 1).
#   scripts/hook-xschemrc.sh [path ...]      default: ./xschemrc
# Never rewrites a file. Appends the block only when its start marker is not there yet, after copying the
# file to <file>.bak.<YYYYmmdd-HHMMSS>. A missing file is an error: creating an ./xschemrc would hide
# ~/.xschem/xschemrc for that folder, so that is left to the user. Never point it at the system or a PDK rc.
set -euo pipefail
START='# >>> xschem-tools >>>'
block() {
  cat <<'BLOCK'
# >>> xschem-tools >>>
# Loads the xschem-tools add-on (klayout-tools docs/contracts/xschem/environment.md).
# Added by xschem-tools/scripts/hook-xschemrc.sh. Delete the whole block to unhook.
if {![info exists env(XSCHEM_TOOLS)]} {set env(XSCHEM_TOOLS) /foss/designs/xschem-tools}
if {[file readable $env(XSCHEM_TOOLS)/xschemrc.snippet]} {source $env(XSCHEM_TOOLS)/xschemrc.snippet}
# <<< xschem-tools <<<
BLOCK
}
[ $# -gt 0 ] || set -- ./xschemrc
status=0
for f in "$@"; do
  if [ ! -f "$f" ]; then
    echo "hook-xschemrc: no file $f (not created: an ./xschemrc hides ~/.xschem/xschemrc for its folder)" >&2
    status=1; continue
  fi
  if grep -qxF "$START" "$f"; then
    echo "hook-xschemrc: $f is already hooked; left as it is"
    continue
  fi
  if [ ! -w "$f" ]; then
    echo "hook-xschemrc: $f is not writable (a system or PDK rc must not be hooked)" >&2
    status=1; continue
  fi
  bak="$f.bak.$(date +%Y%m%d-%H%M%S)"
  [ ! -e "$bak" ] || bak="$bak.$$"
  cp -p "$f" "$bak"
  {
    if [ -n "$(tail -c1 "$f")" ]; then echo; fi     # end the last line first
    echo
    block
  } >> "$f"
  echo "hook-xschemrc: hooked $f (backup: $bak)"
done
exit $status
