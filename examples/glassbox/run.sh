#!/usr/bin/env bash
# Glassbox on Python: compile Glassbox's unmodified core with purepy,
# regenerate the conformance vectors for every machine in Glassbox's
# repository, and compare each file with the one committed there, which Node
# generated. Byte for byte, no tolerance: it is all text and integers.
#
# The core comes from the registry, and a registry package carries only code.
# The machines and the vectors come from Glassbox's repository, at the tag of
# the version spago.lock resolved, so the data is always of the same version
# as the core and there is no second pin to move.
#
# Usage: ./run.sh [--skip-build]     (run inside the repo's Nix shell)
#
# Exit status: 0 when every file is identical; 77 for NOT RUN, which is only
# when git is absent; anything else is a failure.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
REPOSITORY="https://github.com/afcondon/purescript-glassbox.git"
cd "$HERE"

failed() { echo "FAILED — $1"; exit 1; }

command -v git >/dev/null \
  || { echo "NOT RUN — git is not on PATH, and Glassbox's data is in its repository."; exit 77; }

if [[ "${1:-}" != "--skip-build" ]]; then
  spago build
  stack exec --stack-yaml "$ROOT/stack.yaml" purepy -- output output-py >/dev/null
fi

# The registry version of Glassbox that this example was built with.
version="$(python3 - <<'PY'
import json, sys
try:
    packages = json.load(open("spago.lock"))["packages"]
except FileNotFoundError:
    sys.exit("spago.lock is missing")
entry = packages.get("glassbox")
if entry is None:
    sys.exit("spago.lock resolves no package `glassbox`")
if entry.get("type") != "registry" or not entry.get("version"):
    sys.exit(f"spago.lock takes `glassbox` as {entry.get('type')!r}, not as a registry version")
print(entry["version"])
PY
)" || failed "no version of Glassbox to take the data from (the reason is above)."
tag="v$version"

# Kept inside .spago/ because spago takes any spago.yaml it finds below the
# example for a member of the workspace, and .spago/ is where it does not look.
checkout="$HERE/.spago/demo-sources/glassbox-$tag"

# An existing clone is used again only if it is at the tag and untouched. The
# top-level check matters: in a directory that is not itself a clone, git
# would answer for the repository around it.
usable() {
  local at_tag
  at_tag="$(git -C "$checkout" rev-parse --verify --quiet "refs/tags/$tag^{commit}" 2>/dev/null)" || return 1
  [[ "$(git -C "$checkout" rev-parse --show-toplevel)" == "$(cd "$checkout" && pwd -P)" ]] || return 1
  [[ "$(git -C "$checkout" remote get-url origin 2>/dev/null)" == "$REPOSITORY" ]] || return 1
  [[ "$(git -C "$checkout" rev-parse HEAD)" == "$at_tag" ]] || return 1
  local changes
  changes="$(git -C "$checkout" status --porcelain --ignored)" && [[ -z "$changes" ]]
}

# No fallback to a branch: data from any other commit is not what the claim is
# about. `clone --branch` would take a branch of that name too, so ask for the
# tag itself.
if ! usable; then
  rm -rf "$checkout"
  mkdir -p "$checkout"
  { git init --quiet "$checkout" \
    && git -C "$checkout" remote add origin "$REPOSITORY" \
    && git -C "$checkout" fetch --quiet --depth 1 origin "refs/tags/$tag:refs/tags/$tag" \
    && git -C "$checkout" -c advice.detachedHead=false checkout --quiet "refs/tags/$tag"
  } || failed "could not fetch $tag of $REPOSITORY."
fi

rm -rf vectors && mkdir vectors
python3 output-py "$checkout/machines" vectors >/dev/null

# Both directions: every committed file must be regenerated identically, and
# nothing may be generated that is not committed.
shopt -s nullglob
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

echo "$same vector files byte-identical to Node's, $bad not (Glassbox $tag, the version in spago.lock)"
[[ "$bad" -eq 0 && "$same" -gt 0 ]]
