#!/usr/bin/env bash
# build-purepy.sh KIT OUT: the corpus to CoreFn, and the CoreFn to Python.
set -euo pipefail
stack_yaml="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/stack.yaml"
"$1/corpus/compile.py" --codegen corefn --output "$2/output"
cd "$2"
stack exec --stack-yaml "$stack_yaml" purepy -- output output-py > purepy.log 2>&1 \
  || { tail -20 purepy.log >&2; exit 1; }
{ grep Warning purepy.log || true; } >&2
