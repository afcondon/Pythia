# Examples

## In this repository

- **[`glassbox/`](glassbox/)**: Glassbox's conformance vectors, regenerated
  by its unmodified core running on Python and compared byte for byte with
  the ones Node generated. A lane of `bin/conformance.sh`.

## In repositories of their own

Pythia's two example applications are repositories of their own since
29 November 2026, each with its API (PureScript compiled by `purepy`), its
page, its data and one command that builds it from source:

- **Grid Explorer**: N-1 contingency and cascading failure over the IEEE
  30-bus case. PureScript holds the analysis, pandapower the power flow, and a
  second implementation in plain Python checks every field.
- **Embedding Explorer**: a UMAP map of GloVe word vectors beside a
  scatterplot matrix of their leading dimensions.

Locally they sit at `purescript-hylograph-showcases/grid-explorer` and
`purescript-hylograph-showcases/embedding-explorer`.

They moved out so that each is built the way a user of Pythia would build
something: against a `purepy` that comes from elsewhere. The copy of the
Embedding Explorer that was here drew synthetic vectors
(`getDemoEmbeddings`) and is gone; the one kept reads real GloVe vectors and
refuses to start without them.
