# Pythia — purescript-python (`purepy`)

A PureScript backend that compiles to Python. **Pythia** — the oracle —
is the Python member of the polyglot-PureScript backends family,
alongside [Jurist](../purescript-julia/) (PureScript → Julia, *the
judge*) and [Gnomon](../purescript-go/) (PureScript → Go, *the
indicator*). The three share the same architecture, the same ADR
discipline, the same differential-conformance method, and (deliberately)
the same test corpus.

Rebooted 2026-06-11 on the Jurist skeleton — see
[`docs/design-decisions/`](docs/design-decisions/) for why and how, and
[`docs/python-shaped-libraries.md`](docs/python-shaped-libraries.md) for
what the backend is *for* (the design direction: typed faces on Python's
staging engines — numpy, sympy/scipy, DuckDB — and the Python column of
the family's verb matrix).

## Status

**Held to the JavaScript backend on a shared corpus.** Run the gate for the
figure (`bin/conformance.sh`, with the `purs` named in `bin/purs-pin`); do not
quote one from here, because it moves with the corpus. On 22 December 2026,
under purs 0.15.17: 1047 of 1075 tests byte-identical, 28 ledgered divergences
with both values checked, none failing, and 1046 and 29 on the optimizer lane
(conformance kit `e668a79`).

**Held to a library's own table as well.** Glassbox's unmodified core,
compiled by `purepy`, regenerates every one of Glassbox's committed
conformance vector files byte for byte as Node wrote them
(`examples/glassbox`, a lane of the gate;
[ADR-0005](docs/design-decisions/0005-foreign-object-and-json.md)).

The corpus is not ours alone. It, JavaScript's answers and the judge are in the
[conformance kit](https://github.com/afcondon/purescript-backend-conformance),
which Jurist takes too, each at the commit in its own `bin/kit-pin`.

What the corpus vouches for is narrower than "conformant" suggests. Two
independent reviews in November 2026 (`docs/reviews/`) wrote small legal
programs that gave wrong answers or crashed, none of them in the corpus;
`docs/reviews/TRIAGE-2026-11-29.md` lists them and what was done.

The ledger (`test-suite/divergences.json`) has eight causes:

- `INT32-WRAP` — JS wraps every Int operation to int32 (`|0`); Python ints
  are arbitrary precision. The JS values are the overflowed ones.
- `ASTRAL` — JS counts UTF-16 code units; Python strings are
  codepoint sequences. Identical for BMP text. (Full background:
  `docs/UTF16-STRING-AUDIT.md`.)
- `STACK` — one entry: JS captures a stack when an `Error` is constructed;
  Python has one only once an exception is raised.
- `RECORD-ORDER` — one entry: the key order of a record seen as a
  `Foreign.Object` after a record update (ADR-0005).
- `INHERITED-NAME` — JS finds `"toString"` and its like in every
  `Foreign.Object`, because they are inherited; here an object has only its
  own keys (ADR-0005).
- `NULL-STOP` — a `Foreign.Object.foldMaybe` whose accumulator becomes `null`
  stops there on JS and loses the null; here it runs on (ADR-0005).
- `COLLATION` — `localeCompare` is ICU's collation in V8 and code point order
  here.
- `NAN-ORD-SPECIALISED` — one entry, on the optimizer lane only: a NaN
  compared through an `Ord` dictionary that the optimizer has resolved.

### And against the compiler's own test suite

That corpus is one **we wrote**, so it can only prove parity on cases someone
thought of. `purescript/purescript`'s `tests/purs/passing` is the suite the
compiler team wrote to *define the language*:

```
341/347 = 98.3%   tests/purs/passing @ v0.15.15   purepy      (the oracle)
343/347 = 98.8%   tests/purs/passing @ v0.15.15   backend-py  (ADR-0003)
```

Most of the remaining causes are common to more than one backend — the failures
are in the shared model, not in this lowering. Full analysis:
`docs/kb/reference/purs-corpus-b4-results.md` in the `docs` repo.

The headline from first contact was **`CODEGEN_ERR` = 0**: across 364 tests
probing rank-N types, functional dependencies, instance chains, `Coercible`
and typelevel symbols, nothing made the code generator refuse or crash.

## Two implementations, on purpose

There are **two backends in this repo** — see
[ADR-0003](docs/design-decisions/0003-two-implementations.md). `purepy`
(`src/`, Haskell, raw CoreFn) is the correctness **oracle**; `backend-py/`
(PureScript) consumes `purescript-backend-optimizer`'s IR and gets its TCO,
inlining and dead-code elimination rather than re-deriving them. Correctness
claims rest on the oracle, and the method is that both lanes run the same
corpus against the same JavaScript reference.

They **share one runtime and one set of foreign shims**: `backend-py` emits
module bodies only, and copies in `purepy`'s `_purepy_runtime.py` and
`<Module>_foreign.py` unmodified. Gnomon kept two Go runtimes and they silently
diverged by two symbols; here a fork is structurally unavailable.

## How it works

`purepy` is a from-scratch CoreFn → Python code generator (Haskell). It
consumes the CoreFn JSON that `purs` emits and writes one Python module
per PureScript module, plus a small runtime (`_purepy_runtime.py`) and
built-in FFI shims for the core libraries. There is no loader: Python's
own imports resolve dependency order.

Representation (see ADR-0002): ADTs are tag-tuples (`("Just", x)`),
records are dicts, functions are curried unary closures, effects are
zero-argument thunks, and every lambda is hoisted to a module-level
`def` with its free variables passed explicitly — CPython caps paren
nesting, so continuation depth must become flat sibling defs. Bindings
whose self-references are all saturated tail calls compile to dispatch
loops (stack-safe without `MonadRec`).

## Usage

```bash
# Build the compiler
stack build

# In a spago project: emit CoreFn alongside JS
spago build --purs-args "--codegen corefn"   # or drive purs directly

# Generate Python
stack exec purepy -- output output-py

# Run (__main__.py is generated when a Main module exists)
python3 output-py
```

User FFI: put the Python foreign beside its `.purs` file, as `Foo.py` next
to `Foo.purs`, the way purs finds `Foo.js`. A library's foreign then travels
with the library. `ffi-py/<Module_Name>_foreign.py` at the project root is the
older layout: it still works as a fallback, and is where helper files go.
User files win over the built-in shims, core modules included
([ADR-0006](docs/design-decisions/0006-foreign-file-beside-the-module.md)).
Define the mangled foreign names (the generated module imports them by name,
which doubles as an import-time signature canary). If `Main` reaches a module
whose foreign file is in neither place and is not built in, `purepy` says where
it looked and exits with status 1. Run it in the directory `purs` ran in.

## Conformance

```bash
python3 "$(bin/kit)/judge/run.py" --adapter test-suite/adapter.toml
```

`bin/kit` fetches the conformance kit at the commit in `bin/kit-pin`. Its judge
builds and runs the corpus as `test-suite/adapter.toml` says, on both lanes
(`--lane purepy` for one, `--skip-build` to reuse the build), and holds the
result to our ledger.

## Repository layout

- `src/`, `app/` — the compiler (Haskell; purejl-skeleton architecture)
- `backend-py/` — the optimizer-consumer lane (PureScript; ADR-0003)
- `test-suite/` — the conformance kit's adapter, and our divergence ledger
- `conformance/foreign-files/` — the lane that holds where foreigns are found
- `docs/design-decisions/` — ADRs (family format)
- `docs/` — design direction + carried-over analyses (UTF-16 audit,
  tailrec notes, Aff/asyncio design)
  (The first incarnation's two compiler implementations were retired to
  git history per ADR-0001 — see the `attic/` removal commit. Its
  remaining artifacts, `test-project/` and `bundle/`, followed on
  2026-08-03: `test-project` path-depended on a
  `../../visualisation libraries/purescript-psd3-selection` that no
  longer exists, so it had not built since the reboot and was in no
  live lane. PSD3 was the predecessor of Hylograph; nothing current
  depends on it.)
