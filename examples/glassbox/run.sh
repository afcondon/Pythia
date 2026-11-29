#!/usr/bin/env bash
# Glassbox on Python: compile Glassbox's unmodified core with purepy,
# regenerate the conformance vectors for every machine in the pinned
# checkout, and compare each file with the one committed there, which Node
# generated. Byte for byte, no tolerance: it is all text and integers.
#
# Usage: ./run.sh [--skip-build]     (run inside the repo's Nix shell)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
cd "$HERE"

if [[ "${1:-}" != "--skip-build" ]]; then
  spago build
  stack exec --stack-yaml "$ROOT/stack.yaml" purepy -- output output-py >/dev/null
fi

# The checkout spago fetched at the commit pinned in spago.yaml.
pin="$(awk '/^ *ref:/ {print $2}' spago.yaml)"
checkout=".spago/p/glassbox/$pin"
[[ -d "$checkout/conformance/vectors" ]] \
  || { echo "NOT RUN — no Glassbox checkout at $checkout (run without --skip-build)."; exit 1; }

rm -rf vectors && mkdir vectors
python3 output-py "$checkout/core/machines" vectors >/dev/null

# Both directions: every committed file must be regenerated identically, and
# nothing may be generated that is not committed.
bad=0; same=0
for f in "$checkout"/conformance/vectors/*.json; do
  n="$(basename "$f")"
  if [[ ! -f "vectors/$n" ]]; then echo "MISSING    $n"; bad=$((bad + 1))
  elif cmp -s "$f" "vectors/$n"; then echo "identical  $n"; same=$((same + 1))
  else echo "DIFFERENT  $n"; bad=$((bad + 1)); fi
done
for f in vectors/*.json; do
  n="$(basename "$f")"
  [[ -f "$checkout/conformance/vectors/$n" ]] || { echo "UNEXPECTED $n"; bad=$((bad + 1)); }
done

echo "$same vector files byte-identical to Node's, $bad not (Glassbox ${pin:0:7})"
[[ "$bad" -eq 0 && "$same" -gt 0 ]]
