#!/usr/bin/env bash
# Append xschem-tools' hook block to xschemrc files (contract/environment.md, rule 1 and "Installing").
#   scripts/hook-xschemrc.sh [--create] [path ...]      default path: ./xschemrc
# Never rewrites a file. Appends the block only when its start marker is not there yet, after copying the
# file to <file>.bak.<YYYYmmdd-HHMMSS>. A missing file is an error unless --create is given: a new ./xschemrc
# makes xschem in that folder stop reading ~/.xschem/xschemrc, so it is created with the PDK source line.
# Never point it at the system or a PDK rc.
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
create=0
if [ "${1:-}" = "--create" ]; then create=1; shift; fi
[ $# -gt 0 ] || set -- ./xschemrc
status=0
for f in "$@"; do
  if [ ! -e "$f" ]; then
    if [ $create -eq 0 ]; then
      echo "hook-xschemrc: no file $f. Run with --create to make a project rc (xschem started in its folder" >&2
      echo "  then reads it instead of ~/.xschem/xschemrc)." >&2
      status=1; continue
    fi
    if [ ! -d "$(dirname "$f")" ]; then
      echo "hook-xschemrc: no folder $(dirname "$f") for $f" >&2
      status=1; continue
    fi
    {
      echo "# Project xschemrc created by xschem-tools/scripts/hook-xschemrc.sh --create."
      echo "# xschem started in this folder reads this file instead of ~/.xschem/xschemrc."
      echo 'source $env(PDK_ROOT)/$env(PDK)/libs.tech/xschem/xschemrc'
      echo
      block
    } > "$f"
    echo "hook-xschemrc: created $f (PDK setup + hook block). xschem started in $(dirname "$f")"
    echo "  now reads it instead of ~/.xschem/xschemrc."
    continue
  fi
  if [ ! -f "$f" ]; then
    echo "hook-xschemrc: $f is not a regular file" >&2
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
  echo "  The backup is not tracked by anything: add '*.bak.*' to the project's .gitignore, delete it when happy."
done
exit $status
