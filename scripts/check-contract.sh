#!/usr/bin/env bash
# Fail when contract/ differs from klayout-tools' docs/contracts/xschem/ (the only editable copy).
#   scripts/check-contract.sh [path to klayout-tools' docs/contracts/xschem]
# Default: $KLAYOUT_TOOLS/docs/contracts/xschem, else /foss/designs/klayout-tools/docs/contracts/xschem.
# To update the vendored copy: rm -rf contract && cp -a <that path> contract
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
src=${1:-${KLAYOUT_TOOLS:-/foss/designs/klayout-tools}/docs/contracts/xschem}
dst=$here/contract
if [ ! -f "$src/VERSION" ]; then
  echo "check-contract: no contract at $src (pass the path to klayout-tools' docs/contracts/xschem)" >&2
  exit 2
fi
if [ ! -f "$dst/VERSION" ]; then
  echo "check-contract: no vendored contract at $dst" >&2
  exit 1
fi
if diff -r "$src" "$dst" >/dev/null; then
  echo "check-contract: contract/ matches $src (version $(cat "$dst/VERSION"))"
  exit 0
fi
echo "check-contract: contract/ ($(cat "$dst/VERSION")) differs from $src ($(cat "$src/VERSION")):" >&2
diff -r -q "$src" "$dst" >&2 || true
echo "Contract changes go to klayout-tools first; then: rm -rf $dst && cp -a $src $dst" >&2
exit 1
