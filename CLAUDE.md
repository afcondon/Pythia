# CLAUDE.md — Pythia (PureScript → Python, `purepy`)

Guidance for agents working in this repo. Read the family section once. It
is the same in both backend repos, and it carries the intent that the
rest of the design follows from. The part after it is specific to Pythia.

Pythia was rebooted in June 2026 on Jurist's skeleton
([ADR-0001](docs/design-decisions/0001-reboot-as-jurist-sibling.md)), so
Jurist's ADRs are the fuller treatment of most shared decisions.

<!-- FAMILY SECTION: identical in Jurist and Pythia. Edit both together. -->

## What this family is for

Jurist (Julia) and Pythia (Python) are full backends for the PureScript
language, peers of the JavaScript backend, built on one shared architecture.
(Gnomon, for Go, was the third until December 2026. It is retired in favour
of googoo, another author's Go backend, and its repo is not held to this
section.) They exist for one claim:

> **One typed model of your state, checked once, running wherever the
> computation belongs.**

That claim has two halves, and they differ in how well they are established:

1. **Assurance.** The ADTs, records and types you write mean the same thing
   on every backend you target. "Make illegal states unrepresentable" then
   holds across a multi-language computation, not just within one runtime.
   PureScript is the consistent typed layer above the runtimes. It is chosen
   as a satisfice, not out of purity. This half is what the conformance
   harness exists to prove, and it is the load-bearing half.
2. **Reach.** Each runtime has things the others lack. Julia has symbolic
   computation and ModelingToolkit, and real shared-memory threading. Python
   has gravity: numpy, scipy, pandapower, DuckDB. A computation should run
   where it is most cleanly expressed, as mathematicians move a problem into
   the representation where it is easiest to solve. That analogy is the
   motivation, not the argument: the argument stands without it.

The layout comes from Kevin Jameson's *Multi-Platform Code Management*
(O'Reilly, 1994), with one change: his shared source still carried
per-platform `#ifdef`, and ours carries **none**. Program logic lives in one
FFI-free core, and all per-runtime variation is pushed to the FFI seam.
Write-once-run-anywhere is neither achievable nor desirable, because it would
annul the differences that make a second runtime worth having. So the rule
is: **divergence is surfaced, never concealed.**

## Rules that follow from it

**Should this be on another runtime at all?** Decide in this order:

- **Capability:** it is impossible on JS (a CAS). Proceed:
  the cost of crossing the seam is a design input, not a decision input.
- **Frontier:** the point is a foreign library. Price the seam:
  `tax ≈ 1 + prop + (fixed_µs + perNumber_ns × N/1000) / W`, where W is the
  µs of library work per crossing and N is the Numbers PureScript folds per
  crossing. Measured fixed costs are about 6.6 µs on Julia and 3.3 µs on
  Python (re-measured November 2026; it was 8.0), plus well under 1 % of
  the call. A tax over 1.05
  means the seam is too fine-grained, not that the runtime is too slow.
- **Neither:** stay on JS. Where the same source has been measured on
  another backend it was slower: hot numeric loops on Julia ran about 70×
  slower than on Node. Elsewhere it is unmeasured, and the structural
  reasons (V8's JIT; curried closures and `Effect` thunks in our output)
  point the same way. Never claim, or chase, a same-algorithm speed-up.

**The seam rule.** The FFI holds a call into a foreign library, **never your
algorithm**. A core that is FFI-free compiles under the stock JS backend too,
and that is what lets the differential harness check your logic byte for
byte. Logic that drifts into a foreign file escapes the harness.

**Descriptions across, handles back.** For library-shaped work, PureScript
builds a typed *description* (a value, an eDSL term) and crosses the seam
once. The runtime computes natively and returns *handles*, and an explicit
step materialises results back. Callbacks across the seam per inner-loop
step are the anti-pattern: slow, and opaque to the runtime's optimiser.

**Representation independence.** User and library foreigns never depend on
how this backend represents an ADT or record. The PureScript side hands in
constructors and eliminators (`fooImpl Just Nothing`), and only the
primitive contracts may be assumed. The core-library shims are the one
exception: they are co-maintained with the code generator and may encode
the representation.

**Reference semantics are flagged by name.** When code must match another
language to the bit (Haskell's 64-bit `Int`, Parsec's errors), the
divergence lives in a module named for the reference (`Haskell.Int`, one
day `Julia.Float`). That module is held to the reference by an oracle that
runs the reference itself, and it never redefines a standard name with a
different meaning.

**Coerce foreign values at the seam.** A `Number` that comes back from a
library may be `numpy.float64`, `Float32` or `BigFloat`. Normalise it where
it crosses, because the differential corpus cannot see that population.

## The harness comes first, always

The project stands or falls on consistency. The harness's job is to mark,
clearly, **what can and cannot be relied on as multi-platform code**. When a
harness fix and a performance win compete, fix the harness, then re-measure
the win through it.

- **The JavaScript backend is the reference.** The shared `Test.*` corpus
  (FFI-free) is run on this backend and compared line for line, including the
  lines that are not `TEST` results, with what it prints on stock `purs` and
  Node. A line passes if it is byte-identical, or if it matches a ledger
  entry exactly.
- **The corpus, the reference values and the judge live in the conformance
  kit**, `afcondon/purescript-backend-conformance`. Each backend takes it at
  the commit in its own `bin/kit-pin` (`bin/kit` fetches it), and
  `test-suite/adapter.toml` says how to build and run the corpus here. The
  kit serves backends that are not ours too, so nothing about this family
  goes into it.
- **The divergence ledger** is the finite, enumerated list of deliberate
  differences. From the X3 harness work on (October 2026) it is
  `test-suite/divergences.json`. Each entry records the JS value, this
  backend's value and a cause, and one judge (the kit's) serves every lane:
  - **MISMATCH** when a value, on either side, moves off its recorded one;
  - **STALE** when an entry stops being needed, whichever side moved;
  - **UNEXERCISED** when an entry's test did not run.

  All three fail the run. `ledger.py` is no longer in the backend repos: a
  change to the judge is made in the kit, with a negative control that the
  old judge gets wrong. The gate runs those controls first.

  Causes include `INT32-WRAP` (JS wraps Int to 32 bits), `ASTRAL` (UTF-16
  code units against code points) and `STACK`.
  The cause is a field, so no rule may depend on a test's name. Before X3
  the ledger was a bare list of names that passed whatever they printed.
  That is the hole X3 closed; don't reintroduce it.
- **Two implementations, on purpose.** The Haskell compiler walking raw
  CoreFn is the reference implementation, and the correctness claims rest on
  it. The PureScript implementation `backend-*/`, which consumes
  `purescript-backend-optimizer`'s IR, is the fast path. **Both lanes are
  diffed against JS**, not against each other. The Haskell side only
  supplies the runtime and shims that the optimizer lane must reuse rather
  than fork.
- **`tests/purs/passing`**, the compiler team's own suite, is a second
  corpus, because ours only covers cases someone thought of. It is run by
  hand through the sibling `purs-corpus` harness, and **nothing gates on
  it**.
- **Know what "CI is green" vouches for.** It covers the oracle lane, the
  optimizer lane (CI checks out `purescript-backend-optimizer` at the commit
  in `bin/optimizer-pin`) and the perf checksums. Runners have no machine
  baseline, so the perf drift gate shows **NOT RUN** there. Run it locally
  before claiming it.
- **A claim is whatever the gate says, and nothing more.** Our ADRs and
  READMEs have been wrong: an ADR claimed TCO the code didn't have, and a
  README claimed an `Int` wrap that didn't happen. Verify against the code
  and the gate, and fix the document when they disagree.
- **Never get to green by weakening a test**: no new name-pattern
  exemptions, no ledger entry without the JS value, no skipped lane passing
  silently. If a lane cannot run somewhere, it must print **NOT RUN** and
  say why.
- **Don't quote conformance figures from memory or from a README.** They
  move with the corpus. Run the gate and quote its output, with the kit
  commit it prints: a claim that names no commit cannot be checked.
- **Fix it in the family.** The backends share a skeleton, a corpus and a
  judge, so a bug in one is a question for the other. In October 2026 the
  same wrong `div` for negative divisors turned up in every member. In
  December 2026 each backend's extra tests found bugs in the other within
  a day: number formatting at ties in both, and reserved-word escaping and
  `Ref.modify` in Jurist. Fix the backend itself, never shim around it in a
  program that uses it.
- **A new test goes into the kit**, and is run on both backends before it is
  merged there (`KIT=/path/to/kit bin/conformance.sh`). Each backend then
  moves its pin in a change of its own, with the fix or the ledger entry the
  test asks for. A backend that fails it stays green at its old pin, with an
  issue that names the test. The kit never drops a test because a backend
  fails it.

## How we work here

- **ADR discipline** (`docs/design-decisions/`). One decision per record.
  Never delete old text: strike it through and append a dated note. A
  reversal is a new record that supersedes the old one. Only the index is
  edited by overwrite. Numbering is per repo, so name the repo when citing an
  ADR from outside it.
- **Performance claims** come from the repo's own canaries (`perf/`,
  `perf-seam/`), as before and after, with the machine named. From X3 on,
  drift is gated in four ways:
  - **per-machine baselines** in `perf/baselines/<host>-<cpu>.json`, because
    a baseline from one machine does not transfer to another;
  - a **speed index against JS**, which catches a change that moves every
    benchmark at once;
  - **`--repeat`**, with a NOISY label when runs disagree;
  - **first calls and start-up** (from October 2026): a first-call index
    against JS and start-up in ms, each with a tolerance per runtime,
    strict on Julia and loose or not gated on Python. The output
    says which numbers are not gated.

  A deliberate speed change re-records this machine's baseline
  (`--update-baseline`) in the same PR.
- **Read the existing docs before designing.** The big decisions (runtime
  representation, the FFI doctrine, TCO, conformance) are in the ADRs, and a
  change that reverses one needs a new ADR, not just code.
- **Words with a local meaning:**
  - *core*: the FFI-free logic.
  - *seam*: the FFI boundary.
  - *lane*: one harness run path (the oracle lane, the optimizer lane, a seam
    lane).
  - *ledger*: the divergence list.
  - *canary*: a regression guard. The performance canary measures each
    backend against its own baseline and, from X3 on, against JS. Jurist
    also has a representation canary, which pins its ADR-0001 table.
  - *oracle*: whatever a lane is checked against. That is JS for both
    implementations here, and GHC for `Haskell.*` modules. The Haskell
    implementation is also called "the oracle" in the ADRs, meaning the
    reference implementation. Pythia's nickname, "the oracle", is
    unrelated.

<!-- END FAMILY SECTION -->

## This backend: Pythia

**Why Python.** Reach, not capability: Python wins by **gravity, not
speed**. The point is typed faces on Python's staging engines: numpy,
sympy and scipy, DuckDB, and pandapower behind Grid Explorer. See
`docs/python-shaped-libraries.md`. Nothing here should be sold on speed, and
the seam is where the value is.

**Two implementations** ([ADR-0003](docs/design-decisions/0003-two-implementations.md)):
- `purepy` (`src/`, Haskell, raw CoreFn) is the oracle.
- `backend-py/` (PureScript, on backend-optimizer's IR) emits module bodies
  and copies in `purepy`'s `_purepy_runtime.py` and `<Module>_foreign.py`
  unmodified. A fork of either is a gate failure.

**Representation** ([ADR-0002](docs/design-decisions/0002-expression-emission-lambda-lifting.md)):
- **ADTs:** tag-tuples, `("Just", x)`.
- **Records and dictionaries:** `dict`.
- **`Foreign.Object` and JSON objects:** the same `dict`. Every listing of
  one goes through the runtime's `_object_keys`, which gives JavaScript's
  order (array-index keys first, then insertion order)
  ([ADR-0005](docs/design-decisions/0005-foreign-object-and-json.md)).
- **Functions:** a function value is a curried unary closure. A known-arity
  top-level function also has an n-ary `def _ps_sat_<name>`, and a call with
  enough arguments goes straight to it; `purepy` also inlines purs's JS
  inliner set (`runFnN`, primitive ops through a known dictionary,
  saturated constructors)
  ([ADR-0004](docs/design-decisions/0004-saturated-calls-and-inliner.md)).
- **`Effect`:** a zero-argument thunk.
- **Lambdas:** every lambda is hoisted to a module-level `def` with its free
  variables passed explicitly, because CPython caps paren nesting.
- **Tail calls:** self tail calls compile to a trampoline (`_tco_loop`, as
  purs's own TCO does). The runtime still calls
  `_sys.setrecursionlimit(10000)`, which changes the host interpreter's
  state; treat that as a cost, not a fix. The perf canary raises it to
  200,000.
- **Modules:** there is no loader, because Python's imports resolve
  dependency order.

**`Int` is unbounded here** (`top + 1 > top`), and the ledger records the
difference as `INT32-WRAP`. Whether to wrap it to int32 is an **open decision** for
the maintainer, so don't change it unasked.

**A separate lane for companion libraries.** Libraries with no JS
counterpart (`Python.Kwargs` and what joins it) can't be diffed, so they are
checked by single-runtime property laws. Without that lane, "we have a
conformance suite" would claim coverage it doesn't have. Any new Python-only
library needs laws there.

**FFI.**
- A user or library foreign is `Foo.py` beside `Foo.purs`, defining the
  mangled foreign names; `ffi-py/<Module_Name>_foreign.py` at the project root
  is the older layout and the fallback. Either replaces a built-in shim of the
  same module, silently
  ([ADR-0006](docs/design-decisions/0006-foreign-file-beside-the-module.md)).
  A foreign that `Main` reaches and nothing supplies stops `purepy`.
  `conformance/foreign-files/run.py` holds this.
- The generated module imports those names by name, which doubles as an
  import-time signature check.
- Coerce numpy scalars at the seam. `repr(np.float64(1e-7))` is not a float's
  repr, and it once broke number formatting.
- The core shims live as Haskell string lists, so every shim edit costs a
  GHC rebuild.

**Commands:**
- `stack build`
- `bin/conformance.sh`: the gate.
- `python3 "$(bin/kit)/judge/run.py" --adapter test-suite/adapter.toml`: the
  differential suite, both lanes. `--lane purepy` for one, `--skip-build` to
  reuse the build, a module name to run only that.
- `perf/` and `perf-seam/run_seam.py`: the canaries.

The toolchain comes from Nix via `.envrc`. Run `stack` inside that shell.
CI pins GHC 9.8.4 to match `lts-23.18`.

**Known traps:**
- A `case` with k guarded alternatives emits 2^k copies of its fall-through.
  Real output has reached 32 copies in a single 47 KB `def`.
- `__v__`, `_mk`, `_len`, `_tco_*` and `_pattern_fail` are legal PureScript
  identifiers, so user code can shadow them.
- Shims disagree with JS on edge inputs that the corpus doesn't cover:
  - `Data.Int.pow 10 400` raises `OverflowError` where JS gives 0;
  - `Number.max 1.0 NaN` gives 1.0 where JS gives NaN.

  Pythia#6 fixes both. When you touch a shim, test it against the JS foreign
  on edge inputs, and put the case in the kit's corpus so that Jurist faces
  it too.
- The optimizer lane takes `purescript-backend-optimizer` as a sibling
  checkout at the commit in `bin/optimizer-pin` (`4810dc0`; upstream
  `b8d96a9` broke the lane). At any other commit the lane prints **NOT RUN**
  rather than testing something unpinned. Move the pin in its own PR, with
  the lane green at the new commit.

