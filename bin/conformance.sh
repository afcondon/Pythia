#!/usr/bin/env bash
# Conformance lane for Pythia (purepy) — the mechanical gate for any change to
# the code generator or the foreign catalogue. Mirrors the sibling Jurist
# backend's bin/conformance.sh, whose absence here was recorded as a gap in
# docs/kb/architecture/backend-exhibit-lessons.md.
#
# Pythia has TWO implementations (ADR-0003), and the lanes below answer
# different questions:
#
#   1. The DIFFERENTIAL suite — the same FFI-free source on JS and Python,
#      diffed byte-for-byte, through the ORACLE (`purepy`). Answers "does this
#      mean the same thing on both runtimes?", and is what any correctness
#      claim rests on.
#   2. The COMPANION-LIBRARY laws — single-runtime property assertions for
#      Python.Kwargs and whatever joins it. Lane 1 structurally CANNOT cover
#      these: a companion library has no JavaScript counterpart to diff
#      against, so without lane 2 "we have a conformance suite" would imply a
#      coverage it does not have.
#   3. The OPTIMIZER lane — backend-py/ consuming
#      purescript-backend-optimizer's IR. Same corpus, different path through
#      the compiler.
#   5. GLASSBOX — a library's own conformance table (examples/glassbox):
#      Glassbox's unmodified core, compiled by the oracle, must regenerate
#      the vectors Node generated, byte for byte.
#   6. FOREIGN FILES — where a user's or a library's own Python foreign is
#      found (conformance/foreign-files, ADR-0006). The corpus is FFI-free, so
#      lane 1 only ever reaches the built-in shims.
#   4. The NO-FORK check — backend-py must not carry its own copy of the
#      runtime or of any foreign shim. Gnomon kept two Go runtimes, they
#      diverged by two symbols, and only a red CI found it; the cheap gate is
#      to assert the second copy does not exist.
#
# Neither lane sees the third axis — whether a library needs a foreign this
# backend does not supply. That is the portability index
# (../purescript-julia/bin/portability-index.py).
#
# Prereqs on PATH: stack, purs, spago, node, git, python3.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# The corpus, the reference and the judge are the conformance kit's, at the
# commit in bin/kit-pin. Without it there is no gate, so no kit is a failure
# and not a NOT RUN.
echo "==> the conformance kit (bin/kit)"
kit="$(bin/kit)"

# The judge first. A hole in it makes every lane below green for nothing, and
# this needs no compiler and takes a moment.
echo "==> the judge's own negative controls"
python3 "$kit/judge/test_judge.py"

# CoreFn is whatever `purs` emits, and so was the kit's JavaScript reference,
# so the compiler's version is part of the gate. purs 0.15.17 changed what `zshr` compiles to, and for a
# week this gate was green in CI (0.15.15, from npm) and red in the repo's own
# dev shell (0.15.17, from Nix) with nothing in the repo saying which was
# meant. bin/purs-pin says. Any other compiler is not the gate this repo
# vouches for, so nothing is run and nothing is reported green.
purs_pin="$(head -1 bin/purs-pin)"
purs_have="$(purs --version 2>/dev/null | awk '{print $1}')"
if [[ "$purs_have" != "$purs_pin" ]]; then
  echo "NOT RUN — purs on PATH is ${purs_have:-missing}, and the gate is defined for $purs_pin (bin/purs-pin)."
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
    echo "::error title=Conformance NOT RUN::purs ${purs_have:-missing} is not the pinned $purs_pin."
  fi
  exit 1
fi

not_run=()

echo "==> building purepy (stack)"
stack build

echo "==> companion-library laws (companion/laws)"
out="$(./companion/laws/run.sh)"
grep -q "ALL LAWS HOLD" <<<"$out" \
  || { echo "$out"; echo "::error::companion-library laws failed"; exit 1; }
echo "    $(grep -c '^ok   ' <<<"$out") laws hold"

# The optimizer is a sibling checkout, PINNED to the commit in
# bin/optimizer-pin. Unpinned, upstream b8d96a9 (2026-07-24) changed an API
# backend-py uses and the lane broke without anyone changing this repo
# (review X7). A checkout at any other commit is not the lane this repo
# vouches for, so it is NOT RUN, with the reason, rather than run and trusted.
# CI checks out exactly the pin, so the lane runs there.
opt_pin="$(head -1 bin/optimizer-pin)"
opt_dir=../purescript-backend-optimizer
opt_why=""
if [[ ! -d "$opt_dir" ]]; then
  opt_why="$opt_dir is not checked out beside this repo"
elif [[ "$(git -C "$opt_dir" rev-parse HEAD)" != "$opt_pin" ]]; then
  opt_why="$opt_dir is at $(git -C "$opt_dir" rev-parse --short HEAD), not the pinned ${opt_pin:0:7} (bin/optimizer-pin)"
fi
lanes=(--lane purepy)
if [[ -z "$opt_why" ]]; then
  lanes+=(--lane backend-py)
fi

# Both lanes are in test-suite/adapter.toml; the ledger is ours, beside it.
echo "==> differential suite: the kit's corpus, on both lanes (test-suite)"
python3 "$kit/judge/run.py" --adapter test-suite/adapter.toml "${lanes[@]}"

if [[ -n "$opt_why" ]]; then
  not_run+=("the optimizer lane")
  echo "    backend-py NOT RUN — $opt_why."
  echo "    To run it: git -C $opt_dir checkout $opt_pin (see backend-py/README.md)."
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
    echo "::warning title=Optimizer lane NOT RUN::backend-py was not tested: $opt_why. Nothing here vouches for the optimizer lane."
  fi
fi

echo "==> foreign files: beside the module, in ffi-py/, in a library, missing (conformance/foreign-files)"
# Through the optimizer lane as well, wherever that lane ran just above.
if [[ -z "$opt_why" ]]; then
  conformance/foreign-files/run.py --backend-py
else
  conformance/foreign-files/run.py
  not_run+=("the foreign files through the optimizer lane")
fi

echo "==> no-fork check: backend-py owns no runtime and no foreign shims"
strays="$(find backend-py -name '_purepy_runtime.py' -o -name '*_foreign.py' 2>/dev/null || true)"
if [[ -n "$strays" ]]; then
  echo "$strays"
  echo "::error::backend-py must consume the oracle lane's runtime and shims, not carry copies (ADR-0003)"
  exit 1
fi
echo "    none, as required"

echo "==> Glassbox's conformance vectors, regenerated on Python (examples/glassbox)"
# A real library's own claim, not a test we wrote: Glassbox's unmodified core
# is compiled by purepy and must regenerate every committed vector file byte
# for byte as Node wrote it. The code comes from the registry and the vectors
# from Glassbox's repository at the same version's tag, so this needs git, and
# the network the first time. See ADR-0005.
glassbox=0
examples/glassbox/run.sh | tail -n 12 || glassbox="${PIPESTATUS[0]}"
case "$glassbox" in
  0) ;;
  77) not_run+=("Glassbox's vectors") ;;   # run.sh has said why
  *) echo "::error::Glassbox's conformance vectors failed"; exit 1 ;;
esac

echo "==> performance canary (perf)"
# Gates on CHECKSUMS — the shapes must compute the same answers on both
# backends, and a benchmark that is quietly wrong is how a perf suite stays
# green while what it measures rots.
#
# Timing drift gates too (--gate-drift), wherever this machine has its own
# baseline (perf/baselines/<machine>.json). Where it has none, which includes
# every CI runner, run_perf.py says the drift gate was NOT RUN, in the log and
# as an annotation; checksums gate everywhere. The canary also runs the
# backend-py lane when the optimizer is checked out, and says NOT RUN when
# it is not.
#
# The drift gate did not gate when the lane was built. What changed is not
# the per-shape tolerance, which is still 2.0x, but the POPULATION it applies
# to. Six back-to-back runs of all three backends on an
# idle machine (2026-08-01) put the worst run-to-run spread over ALL measured
# rows at 5.74x — a 2.0x gate over that would have fired on noise nearly every
# run. Restricted to rows the runner marks as gated — largest n of each shape,
# and only above an absolute floor where the timing carries information — the
# worst spread was 1.69x and the median 1.10x. See CALIBRATION,
# GATE_MIN_STEADY_US and TOLERANCE in run_perf.py.
(
  cd perf
  python3 run_perf.py --gate-drift
)

# GREEN is said only of what ran. A lane that was NOT RUN is named beside it,
# so that the last line of the log cannot be read as vouching for it.
if (( ${#not_run[@]} )); then
  echo "==> conformance: the lanes that ran are GREEN; NOT RUN: $(IFS=,; echo "${not_run[*]}")"
else
  echo "==> conformance lane GREEN"
fi
