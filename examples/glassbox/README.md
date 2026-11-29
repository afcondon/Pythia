# Glassbox on Python

[Glassbox](https://github.com/afcondon/purescript-glassbox) is a state
machine as a data artifact: a JSON file, a pure runtime, and one claim.

> Given the same sequence of input events, the artifact reaches the same
> state, emits the same effects in the same order, and refuses with the same
> tag.

Glassbox makes that checkable by enumerating every (state × event ×
guard-assignment) a machine admits and writing down what its runtime
answers: the conformance vectors, committed in its repo and generated on
Node.

This example compiles Glassbox's **unmodified** core to Python with
`purepy`, regenerates the vectors for every machine, and compares each file
with the committed one. They must be byte-identical.

```bash
./run.sh          # inside the repo's Nix shell; also a lane of bin/conformance.sh
```

On 29 November 2026, at Glassbox `31150a4`: eight machines, eight files,
all identical. The run takes about half a second.

## What is whose

- **Glassbox's core** (`Glassbox.Codec.JSON`, `Glassbox.Run`,
  `Glassbox.Conformance`): the decoder, the runtime and the table. All
  PureScript, no foreign imports, taken from the public repo at the commit
  pinned in `spago.yaml`. The same checkout supplies the machines and the
  vectors the run is compared with.
- **`src/Main.purs`**: reads each machine, calls `suiteFor` and
  `printSuite`, writes the result. Twenty lines.
- **`ffi-py/Main_foreign.py`**: this program's only foreign code: list a
  directory, read a file, write a file, read `sys.argv`. Four library
  calls, no logic.
- **The backend**: `Foreign.Object` and `Data.Argonaut.*`, which Glassbox's
  codec stands on, are supplied by `purepy` itself
  ([ADR-0005](../../docs/design-decisions/0005-foreign-object-and-json.md)).
  They were missing until this example asked for them.

## What this shows, and what it does not

It shows the assurance half of the family's claim on a real library: one
typed model, and the same answers on a second runtime, to the byte, for
every case the model admits. Jurist shows the same for Julia
(`purescript-julia/examples/glassbox`).

It does not show a reason to run a state machine on Python. By the family's
own test this is a "stay on JS" computation. The reason comes when the
machines sit in the same process as a library only Python has: protection
devices around pandapower's power flow, in the Grid Explorer. That is a
different example, and it is the one this makes possible.

`run.sh` and the gate run the oracle lane. The optimizer lane (`backend-py`)
was run over the same program by hand on 29 November 2026 and also gave
eight identical files; nothing gates that.
