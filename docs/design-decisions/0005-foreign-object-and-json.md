# 0005. A `Foreign.Object` is a `dict`, listed in JavaScript's order; JSON is the backend's own printer over `json.loads`

- Status: Accepted
- Date: 2026-11-29
- Extends: [0002](0002-expression-emission-lambda-lifting.md) (records and
  dictionaries are `dict`; this adds nothing to the representation).
- Cross-backend: Jurist ADR-0011 is the same decision for Julia, made on
  19 November 2026, and is the model for this one. Gnomon supplies the same
  shims with a known key-order divergence.

## Context

Glassbox (`purescript-glassbox`) is a state machine as a data artifact: a
JSON file, a pure runtime, and a claim that any runtime answers the same
events the same way. Its core has no foreign imports of its own. To compile
it, `purepy` lacked the foreign modules of two registry packages:

- `foreign-object`: `Foreign.Object`, `Foreign.Object.ST`,
  `Foreign.Object.ST.Unsafe`, `Foreign.Object.Unsafe`;
- `argonaut-core`: `Data.Argonaut.Core`, `Data.Argonaut.Parser`.

These are standard-library surface, so they belong in the backend.

The hard part on Julia was order: a JS object enumerates its keys in a
defined order, and `keys`, `values`, `toUnfoldable`, `fold` and
`JSON.stringify` all show it. Julia's `Dict` has no order, so Jurist added a
runtime type. Python's `dict` keeps insertion order, keeps a key's place
when it is assigned again, and puts a deleted and re-added key last. That is
what a JS object does for string keys. The brief for this work said the
match "may make the key-order question easier or may hide a difference", and
asked for it to be settled by the vectors and not by argument.

## Decision

1. **A `Foreign.Object a` is a plain `dict`.** No new runtime type. A JSON
   object is the same `dict`, and so is a record, which is what
   `Foreign.Object.fromHomogeneous` (a coercion) needs.
2. **Every listing goes through one function, `_object_keys`**, in
   `_purepy_runtime.py`. It returns the keys as JavaScript enumerates them:
   keys that are array indices (`"0"`, `"7"`, `"42"`: an integer below
   2³² − 1 written with no leading zero) first, ascending numerically, then
   every other key in insertion order. This is the one rule a `dict` lacks.
   An object with no key that starts with a digit costs one pass and no
   sort.
3. **A `Json` is the native value**, as on JS: `None`, `bool`, `float`,
   `str`, `list`, `dict`. `fromNumber` and its siblings are the identity.
4. **`stringify` and `stringifyWithIndent` are the shim's own printer**,
   about fifty lines, reproducing `JSON.stringify`: numbers through the
   runtime's `_js_number_string`, `-0` as `0`, non-finite numbers as `null`,
   the short string escapes and `\u00xx` for the other control characters, a
   lone surrogate as `\udxxx`, an indent clamped to ten spaces, `[]` and `{}`
   kept closed. `json.dumps` is not used: it formats numbers as Python does.
5. **The parser is `json.loads`**, with every number read as a double
   (`parse_int=float`) and the three constants Python allows beyond RFC 8259
   (`NaN`, `Infinity`, `-Infinity`) refused. A repeated key keeps its first
   place and its last value in both.
6. **Both lanes use these shims unmodified** ([0003](0003-two-implementations.md)).

## What holds it

- **The corpus.** `Test.ForeignObjects` (50 tests) and `Test.Json` (79), on
  both lanes, line for line against JavaScript. The first is Jurist's module
  with nine tests added here: the mutable object (`Foreign.Object.ST`, which
  Jurist's tests reach only through `insert` and `delete`), `unsafeIndex`,
  `foldMaybe` stopping early, and a record seen as an object.
- **Glassbox's own vectors**, as a lane of the gate (`examples/glassbox`):
  Glassbox's unmodified core regenerates all eight committed vector files
  byte for byte as Node wrote them (Glassbox `31150a4`, 29 November 2026).
- **A fuzz against Node, run once by hand and not gated.** 5,595 documents,
  valid and deliberately broken (number forms, escapes, surrogates, index
  keys, `__proto__`, stray whitespace, 3,000 nested arrays): the parser
  accepted exactly the 4,474 that `JSON.parse` accepts, and the compact
  text, the indented text and the key order of every one were identical.
  The generator is not in the repository; the claim is of that day's run.

## What the vectors settled

The question the brief asked has an answer in two parts.

- **For objects, a `dict` is enough once index keys are handled.** Nothing
  was hidden. Sorting the keys would not have passed: re-encoding a
  generated vector file with sorted keys does not give the committed text.
- **For records, a difference was hiding, and it is now in the ledger.**
  A record literal keeps the order its fields were written in on both
  sides, so `fromHomogeneous { zebra: 1, apple: 2 }` lists `zebra` first
  here as on JS. Jurist sorts them (its ADR-0011), so this is a case where
  Python does better. But after a record **update** the compiler's JS
  rebuilds the record as the unchanged fields in the order CoreFn lists
  them, then the updated ones; `purepy` emits `{**r, "apple": 9}`, which
  keeps the original order. The two differ, and only `fromHomogeneous` or a
  foreign function can see it. Ledgered as `RECORD-ORDER`, with both values.

## What does not match JavaScript, deliberately

- **Field order after a record update**, as above. CoreFn carries the list
  of copied fields, so the oracle lane could reproduce JS; the optimizer's
  IR does not carry it, so the two lanes would then disagree with each
  other about something no program should rely on. Left as it is.
- **`k in m` on JS also sees inherited properties**, so
  `Foreign.Object.member "toString" empty` is `true` there. Here it is
  `false`. A JS accident, not reproduced (as in Jurist).
- **A fold that may stop early** (`_foldSCObject`) marks "stop" with `null`
  on JS. Unit and a JSON `null` are both `None` here, so a private sentinel
  marks it. A fold whose accumulator is a JSON `null` runs to the end here,
  where on JS it stops at once.
- **`unsafeIndex` on a missing key** answers `None`, which is what JS's
  `undefined` is here.
- **Parse error messages are Python's.** V8 and JavaScriptCore do not agree
  with each other either. The corpus tests that a bad document is rejected
  and never prints why.
- **Strings compare by code point**, as everywhere in this backend
  (`ASTRAL`). `Data.Argonaut.Core`'s ordering of two JSON strings, and of
  two objects' keys, therefore differs from JS only when one side has a
  character above U+FFFF and the other has one in U+E000 to U+FFFF.
- **Very deep documents.** `json.loads` raises `RecursionError` at CPython's
  recursion limit and the parser reports failure; the printer is recursive
  and will raise at about the same depth. V8's limits are elsewhere. 3,000
  levels agree.

  > **Note (2026-12-22):** two of these were stated here and reached by no
  > test. `Test.ReferenceEdges`, shared with Jurist, now reaches both on both
  > lanes: inherited names (ledger cause `INHERITED-NAME`), which also show in
  > `fromFoldableWith`, and a fold whose accumulator becomes null
  > (`NULL-STOP`), which needs only `Data.Nullable` and no JSON.
- **The strictness of the parser is CPython's C scanner's.** The pure-Python
  fallback that `json` uses when the accelerator is missing accepts a few
  malformed `\u` escapes. CPython ships the accelerator; PyPy would need
  this checked again.

## Consequences

- Glassbox's core runs on Python unmodified, in about half a second for all
  eight machines.
- `argonaut-core` and `foreign-object` are provided, and so `codec-argonaut`
  and whatever stands on them. The Grid Explorer and the Embedding Explorer
  can replace their hand-written JSON walkers with one codec value shared by
  API and page.
- Pythia's corpus again has every module Jurist's has.
- A `Foreign.Object` and a record are indistinguishable at run time. Nothing
  here needs to tell them apart; a future shim that does cannot.
- `_object_keys` is in the runtime, so it is one more name a foreign file
  may import and must not redefine.

## Alternatives considered

- **A runtime class for objects, as Jurist's `PSObject`.** Rejected: on
  Python it would buy nothing the `dict` does not already give, it would
  make a record and an object different things (so `fromHomogeneous` would
  have to copy), and every Python library that takes a `dict` would need a
  conversion at the seam.
- **Keeping index keys sorted at insertion**, so that listing is free.
  Rejected: it puts the cost on every write to make a rare case cheap, and
  `json.loads` builds its `dict` without asking us.
- **A parser written in the shim, as Jurist's.** Jurist had to, because
  Julia's standard library has no JSON. Python's has one, it is the same
  grammar, and the fuzz found no document on which it and `JSON.parse`
  disagree once the constants are refused.
- **`json.dumps` for printing.** Rejected: it writes `1.0` for `1` and
  `1e-07` for `1e-7`, leaves a lone surrogate raw, and has no index-key
  rule.
