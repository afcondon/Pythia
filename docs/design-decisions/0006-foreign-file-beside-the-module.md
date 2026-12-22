# 0006. A module's Python foreign sits beside its `.purs`

- Status: Accepted
- Date: 2026-12-22
- Cross-backend: the lookup order is Jurist's (its ADR-0002, "Which shim is
  used", and `copyUserForeign`), and so is the hazard recorded below.

## Context

`purepy` took user foreigns from one place: `ffi-py/*.py` in the directory it
was run in. That is always the *program's* directory. A library taken as a
dependency therefore could not carry its own Python foreign: every program
using it had to copy the file into its own `ffi-py/`. `purs` has no such
problem, because `Foo.js` sits beside `Foo.purs` and travels with it.

A foreign that nothing supplied produced a line of output among hundreds, exit
status 0, and a `ModuleNotFoundError` when the program was started.

## Decision

1. **For each module with foreign imports, the first of these that exists is
   used:**
   1. `<file>.py` beside the `.purs`, found from the source path CoreFn records:
      `src/Data/Foo.purs` takes `src/Data/Foo.py`, `src/Main.purs` takes
      `src/Main.py`;
   2. `ffi-py/<Module_Name>_foreign.py`, the older layout;
   3. the built-in shim of that module name, if there is one.
2. **`ffi-py/` is still copied whole**, because it also holds helper files that
   are no module's foreign.
3. **A foreign that nothing supplies is an error in `purepy`** when `Main`
   reaches the module: a message naming the module and both paths, on standard
   error, and exit status 1. Every generated module imports its foreign file, so
   such a program could never have started. The question is put to the sources
   and never to the output directory, which may hold a copy from an earlier
   build. With no `Main` there is no telling what a program will reach, and it is
   a warning.

`backend-py` needs no change. It imports `<Module>_foreign`, and takes those
files from `purepy`'s output ([0003](0003-two-implementations.md)).

## Hazard: a package's own `.py` replaces the backend's

The rule applies to every module, core ones included, as on Jurist. A
dependency that ships a `.py` beside a core module's source, or a program with
`Data_Unit_foreign.py` in `ffi-py/`, replaces that core shim for the whole
program. `purepy` prints the line it prints for every user foreign, and nothing
says that a built-in was replaced. The conformance claims are about the
built-in shims only.

On this backend the replacement is also **partial** for the primitives the
compiler inlines ([0004](0004-saturated-calls-and-inliner.md)). Checked on
2026-12-22 with a `Data_Semiring_foreign.py` whose `intAdd` answered 999: `a + b`
at `Int` still added, and `sum [2, 3]` was 999.

## What holds it

`conformance/foreign-files/run.py`, a lane of `bin/conformance.sh`. The program
has a JavaScript and a Python side, so each run is compared with Node: both
places, precedence, helper files, a library as a package of the same workspace
and in the installed layout (`.spago/p/<name>-<version>/src/…`), the optimizer
lane, replacement of a built-in, and the missing foreign with and without a
stale copy.

## Consequences

- A library can carry its Python foreign. That one survives publication to the
  registry is an inference from the simulated layout; none has been published.
- `purepy` must run in the directory `purs` ran in, since the recorded path is
  relative to it. It already did for `ffi-py/`. Run elsewhere, it now stops and
  says where it looked.
- **A library's foreign is one file per module.** Helper files beside it are not
  copied; only the program's own `ffi-py/` can hold those.
- **Only the file is checked, not the names in it.** A file that lacks one of
  the module's foreign names still fails when Python imports it.
- The repository's own shims stay in `ffi-py/` for now. Those that would move:
  `companion/laws` and `examples/glassbox` (`Main_foreign.py` to `src/Main.py`),
  `perf` (`Bench_Clock_foreign.py` to `src/Bench/Clock.py`) and `perf-seam`
  (`Seam_Kernel_foreign.py` and `Seam_ForeignOrigin_foreign.py` to
  `src/Seam/Kernel.py` and `src/Seam/ForeignOrigin.py`).

## Alternatives considered

- **Protecting the core shims from replacement**, or announcing it. Not done
  here: it would be a rule Jurist does not have. If it is wanted, it is wanted
  in both.
- **`Foo_foreign.py` beside `Foo.purs`.** Rejected: `Foo.py` is what `purs`'s own
  `Foo.js` and Jurist's `Foo.jl` lead a reader to expect.
- **Leaving a missing foreign a warning**, as Jurist did when this was written.
  Rejected: there is no program for which it is not a failure, only a later
  one. (Jurist took the same rule the same day; see its ADR-0002.)
