#!/bin/bash
set -euo pipefail

# Write the release notes: BSP version (the newest v* tag on HEAD, else git
# describe) plus the HEAD of the BSP and of every repo fetched into src/.
#
# Usage: release_notes.sh [output-file]

BSPDIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SRC=${SRC:-$BSPDIR/src}
OUT=${1:-$BSPDIR/build/release_notes.txt}

g() { git -c safe.directory='*' -C "$@"; }

# A release that only moves a component branch is tagged on the same BSP
# commit as the previous one; git describe may then name the older tag.
bsp_version() {
  local v dirty=
  v=$(g "$BSPDIR" -c versionsort.suffix=- tag --points-at HEAD \
        --list 'v[0-9]*' --sort=-v:refname | head -n1)
  if [ -n "$v" ]; then
    [ -z "$(g "$BSPDIR" status --porcelain --untracked-files=no)" ] || dirty=-dirty
    echo "$v$dirty"
  else
    g "$BSPDIR" describe --tags --match 'v[0-9]*' --always --dirty
  fi
}

mkdir -p "$(dirname "$OUT")"
{
  echo "kakip-bsp $(bsp_version)"
  echo "generated $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  for d in "$BSPDIR" "$SRC"/*/; do
    [ -e "$d/.git" ] || continue
    dirty=
    [ -z "$(g "$d" status --porcelain --untracked-files=no)" ] || dirty=' (dirty)'
    printf '%-20s %s%s\n' "$(basename "$d")" "$(g "$d" rev-parse HEAD)" "$dirty"
  done
} > "$OUT"
cat "$OUT"
