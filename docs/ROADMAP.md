# PureScript Python Backend: Roadmap

## Status Summary

### Day 1 Complete ✓
- CoreFn → Python code generation
- Stack-safe tail recursion via optimizer directives (50K+ elements)
- Native `Control.Monad.Asyncio` for async/await
- Core library FFI (arrays, effects, refs, ST, foldable, traversable)
- FFI signature canary for compile-time verification
- Flask server demo, UMAP embedding explorer demo

---

## Practical Priorities

### ESSENTIAL (blocking real use)

| Priority | Feature | Why |
|----------|---------|-----|
| **E1** | Error messages with source locations | Currently runtime errors reference generated Python, not PureScript source |
| ~~**E2**~~ | ~~JSON support (`purescript-argonaut`)~~ | Done 2026-11-29: `argonaut-core` and `foreign-object` shims, ADR-0005 |
| **E3** | String library (`purescript-strings`) | Basic string manipulation |
| **E4** | HTTP client (sync + async) | Network requests are table stakes |
| **E5** | Testing framework | `purescript-spec` or similar |
| **E6** | User documentation | "Getting Started" guide |

### LOW-HANGING FRUIT (easy wins)

| Priority | Feature | Why |
|----------|---------|-----|
| **L1** | File system FFI (`pathlib`) | Read/write files |
| **L2** | DateTime FFI | Timestamps, formatting |
| **L3** | Regex FFI (`re`) | Text processing |
| **L4** | Environment variables | Configuration |
| **L5** | Python type stubs (`.pyi`) | IDE autocompletion |
| **L6** | Logging FFI | Debug output |

### KILLER FEATURES (unique value)

| Priority | Feature | Unique Value |
|----------|---------|--------------|
| **K1** | **Type-safe Pandas** | DataFrames with row types - catches column errors at compile time |
| **K2** | **Type-safe NumPy** | NDArrays with shape/dtype in types |
| **K3** | **Jupyter integration** | Type-checked notebook cells |
| **K4** | **Servant-style web framework** | Type-safe REST APIs generating FastAPI/Flask |
| **K5** | **ML pipeline types** | scikit-learn/PyTorch with typed fit/predict |
| **K6** | **FFI generator from `.pyi`** | Auto-generate bindings from Python type stubs |

### Why These Killer Features?

**Type-safe Pandas** example:
```purescript
type UserRow = ( name :: String, age :: Int, email :: String )

users :: DataFrame UserRow
users = loadCSV "users.csv"

-- Compile error: "address" not in UserRow
bad = users # select (SProxy :: _ "address")

-- Type-safe: returns Array String
good = users # column (SProxy :: _ "name")
```

This catches errors that Python/mypy miss because DataFrame columns are typically untyped.

**Servant-style API** example:
```purescript
type API =
       "users" :> Get (Array User)
  :<|> "users" :> Capture "id" Int :> Get User
  :<|> "users" :> ReqBody User :> Post User

-- Type-checked server implementation
server :: Server API
server = listUsers :<|> getUser :<|> createUser

-- Generates FastAPI with automatic validation
```

---

## What Makes PureScript-Python Unique

| Feature | Python + mypy | Haskell | PureScript-Python |
|---------|---------------|---------|-------------------|
| Full type inference | Partial | ✓ | ✓ |
| ADTs + exhaustive matching | ✗ | ✓ | ✓ |
| Effect tracking | ✗ | ✓ | ✓ |
| Row polymorphism | ✗ | Extension | ✓ Native |
| Type classes | Protocol (limited) | ✓ | ✓ |
| Python ecosystem | ✓ Native | FFI pain | ✓ Native |
| Async/await | ✓ | Awkward | ✓ `Asyncio` |
| Data science libs | ✓ | Poor | ✓ |

**Sweet spot**: Type-safe orchestration of Python's data science ecosystem.

---

## Technical Roadmap

This document outlines the performance considerations, FFI improvements, and future direction for the PureScript-Python backend.

## Vision: The Language Stack

The sweet spot for PureScript-Python is as a **type-safe orchestration layer** over Python's rich ecosystem:

```
┌─────────────────────────────────────────────────────────────────┐
│  PureScript                                                     │
│  • Business logic with full type safety                         │
│  • Composable abstractions (monads, applicatives, etc.)         │
│  • Correct error handling (Maybe, Either, Aff)                  │
│  • Property-based testing, refinement types                     │
├─────────────────────────────────────────────────────────────────┤
│  Thin FFI Layer                                                 │
│  • Auto-generated wrappers for Python libraries                 │
│  • Uncurried functions for natural Python interop               │
│  • Type-safe bindings with minimal overhead                     │
├─────────────────────────────────────────────────────────────────┤
│  Python Ecosystem                                               │
│  • NumPy, Pandas, Polars (data manipulation)                    │
│  • PyTorch, TensorFlow, JAX (machine learning)                  │
│  • Matplotlib, Plotly (visualization)                           │
│  • FastAPI, Django (web frameworks)                             │
│  • SQLAlchemy, asyncpg (databases)                              │
│  └── Already optimized C/Fortran/CUDA under the hood            │
└─────────────────────────────────────────────────────────────────┘
```

### Mixed Codebases

In practice, teams may have both PureScript and Python developers working together:

```
project/
├── src/                    # PureScript source
│   ├── Core/               # Business logic, types, validation
│   ├── Pipeline/           # Data pipeline orchestration
│   └── API/                # Type-safe API definitions
├── python/                 # Native Python code
│   ├── models/             # ML model implementations
│   ├── notebooks/          # Jupyter exploration
│   └── scripts/            # Ad-hoc tooling
├── output-py/              # Generated Python (gitignored)
└── app/                    # Combined application
    └── main.py             # Entry point, imports both
```

Python developers can:
- Work in familiar Python for exploratory/ML code
- Import and use PureScript-generated modules
- Benefit from PureScript's type safety at boundaries

PureScript developers can:
- Write core logic with full type safety
- Call into Python libraries via FFI
- Trust that the generated code integrates seamlessly

---

## Current Limitations

### Performance Overhead

| Issue | Description | Impact |
|-------|-------------|--------|
| **Currying** | Every multi-arg function creates nested lambdas | Memory allocation, call overhead |
| **Thunks** | Lazy initialization for recursive bindings | Indirection on every access |
| **Pattern matching** | Nested conditional expressions | Sequential evaluation |
| **Dictionary passing** | Typeclass instances as explicit arguments | Extra function arguments |
| ~~**No TCO**~~ | ✅ SOLVED: `tailRec` uses while-loop trampoline | Tested with 50K+ elements |

### FFI Ergonomics

| Issue | Description |
|-------|-------------|
| **Manual currying** | Python functions must be manually curried to match PureScript signatures |
| **Effect wrapping** | Effect-returning functions need explicit thunk wrappers |
| ~~**No type checking**~~ | ✅ SOLVED: FFI canary module catches signature drift at compile time |
| **Boilerplate** | Large libraries require extensive manual wrapper code |

---

## Optimization Roadmap

### Phase 1: Compiler Improvements (Immediate)

#### 1.1 Uncurrying

Detect saturated function applications and generate direct calls:

```python
# BEFORE: Curried (current)
f = lambda x: lambda y: lambda z: x + y + z
result = f(1)(2)(3)  # 3 function calls, 2 intermediate lambdas

# AFTER: Uncurried (optimized)
def f(x, y, z):
    return x + y + z
result = f(1, 2, 3)  # 1 function call, no intermediates
```

**Implementation approach:**
- Track function arity from Abs chains in CoreFn
- Detect fully-saturated App chains
- Generate uncurried definitions and calls
- Fall back to curried for partial application

**Expected impact:** 2-3x speedup for function-heavy code

#### 1.2 Smart Rec Detection

Only use lazy thunks for actually-recursive binding groups:

```python
# BEFORE: All Rec groups use thunks
_lazy_x = _runtime_lazy("x", "Module", lambda: some_expr)
_lazy_y = _runtime_lazy("y", "Module", lambda: other_expr)
x = _lazy_x()
y = _lazy_y()

# AFTER: Non-recursive Rec groups use direct assignment
x = some_expr
y = other_expr

# Only actually recursive groups use thunks
_lazy_a = _runtime_lazy("a", "Module", lambda: ... _lazy_b() ...)
_lazy_b = _runtime_lazy("b", "Module", lambda: ... _lazy_a() ...)
a = _lazy_a()
b = _lazy_b()
```

**Implementation approach:**
- Build dependency graph within Rec group
- Detect strongly-connected components
- Only wrap truly recursive components in thunks

**Expected impact:** Reduced overhead for most bindings

#### 1.3 Inlining

Inline small, frequently-used functions:

```python
# BEFORE
identity = lambda x: x
const = lambda a: lambda b: a
result = identity(const(1)(2))

# AFTER (inlined)
result = 1
```

**Candidates for inlining:**
- `identity`, `const`, `flip`
- Dictionary accessors (`dict["field"]`)
- Newtype constructors/destructors
- Single-use local bindings

#### 1.4 Dead Code Elimination

Remove unused bindings from generated output:

- Track which exports are actually used
- Remove unused local bindings
- Remove unused imports

### Phase 2: FFI Improvements (Short-term)

#### 2.1 Stub Generation

Generate `_foreign.py` templates from PureScript foreign declarations:

```purescript
-- src/MyModule.purs
module MyModule where

foreign import readFile :: FilePath -> Effect String
foreign import writeFile :: FilePath -> String -> Effect Unit
foreign import processData :: Array Number -> Number
```

Generated stub:
```python
# output-py/my_module_foreign.py
# AUTO-GENERATED from MyModule foreign imports
# Implement the functions below

def readFile(path):
    """FilePath -> Effect String"""
    def effect():
        # TODO: Implement
        raise NotImplementedError("readFile")
    return effect

def writeFile(path):
    """FilePath -> String -> Effect Unit"""
    def inner(content):
        def effect():
            # TODO: Implement
            raise NotImplementedError("writeFile")
        return effect
    return inner

def processData(arr):
    """Array Number -> Number"""
    # TODO: Implement
    raise NotImplementedError("processData")
```

#### 2.2 Uncurried FFI

Support `EffectFnN` and `FnN` types for natural Python interop:

```purescript
-- PureScript
foreign import readFileSync :: EffectFn1 FilePath String
foreign import addThree :: Fn3 Int Int Int Int
```

```python
# Python - no currying needed!
def readFileSync(path):
    with open(path) as f:
        return f.read()

def addThree(a, b, c):
    return a + b + c
```

The compiler generates currying wrappers only when needed:
```python
# Generated wrapper for partial application
def readFileSync_curried(path):
    return lambda: readFileSync(path)
```

#### 2.3 Library Binding Generator

For major Python libraries, generate PureScript bindings from type stubs:

```bash
purepy-bindgen numpy --output src/Python/NumPy.purs
```

Generates:
```purescript
module Python.NumPy where

foreign import data NDArray :: Type -> Type

foreign import zeros :: Array Int -> Effect (NDArray Number)
foreign import dot :: NDArray Number -> NDArray Number -> Effect (NDArray Number)
-- etc.
```

### Phase 3: Python-Specific Optimizations (Medium-term)

#### 3.1 Python 3.10+ Match Statements

For top-level case expressions, generate native match:

```python
# BEFORE: Conditional expression
def show_ordering(v):
    return (lambda __v__:
        ("LT" if __v__[0] == "LT" else
            ("GT" if __v__[0] == "GT" else
                ("EQ" if __v__[0] == "EQ" else None))))(v)

# AFTER: Match statement
def show_ordering(v):
    match v:
        case ("LT",): return "LT"
        case ("GT",): return "GT"
        case ("EQ",): return "EQ"
```

**Challenge:** `match` is a statement, not expression. Requires restructuring code generation for case expressions that aren't in expression position.

#### 3.2 Type Hints Generation

Generate Python type annotations for better tooling and mypyc compatibility:

```python
from typing import Callable, TypeVar, Generic

A = TypeVar('A')
B = TypeVar('B')

def map_(f: Callable[[A], B]) -> Callable[[list[A]], list[B]]:
    def inner(xs: list[A]) -> list[B]:
        return [f(x) for x in xs]
    return inner
```

**Benefits:**
- IDE autocompletion in Python editors
- Runtime type checking with `beartype` or `typeguard`
- Compilation to C with mypyc

#### 3.3 ADT Representation with `__slots__`

Use classes with `__slots__` instead of tuples for ADTs:

```python
# BEFORE: Tuple representation
Just = lambda a: ("Just", a)
Nothing = ("Nothing",)

# AFTER: Class with __slots__
class Just:
    __slots__ = ('value',)
    __match_args__ = ('value',)
    def __init__(self, value):
        self.value = value

class Nothing:
    __slots__ = ()
    __match_args__ = ()
    _instance = None
    def __new__(cls):
        if cls._instance is None:
            cls._instance = super().__new__(cls)
        return cls._instance
```

**Benefits:**
- Lower memory usage
- Better match statement integration
- Clearer error messages

### Phase 4: Alternative Execution (Long-term)

#### 4.1 Cython Backend

Generate `.pyx` files for C-level performance:

```cython
# Generated .pyx file
cdef class Just:
    cdef public object value
    def __init__(self, value):
        self.value = value

cpdef int add(int x, int y):
    return x + y
```

**Use case:** Performance-critical inner loops

#### 4.2 PyPy Compatibility

Ensure generated code JITs efficiently on PyPy:

- Avoid `eval`/`exec`
- Use simple, predictable patterns
- Prefer iteration over recursion
- Avoid excessive lambda creation in hot paths

**Expected impact:** 5-50x speedup with zero code changes

#### 4.3 Numba Integration

For numeric code, support Numba JIT:

```python
import numba

@numba.jit(nopython=True)
def hot_numeric_function(arr):
    result = 0.0
    for x in arr:
        result += x * x
    return result
```

**Use case:** NumPy-based numerical computing

#### 4.4 mypyc Compilation

With type hints, compile to C extensions:

```bash
# Compile generated Python to C extensions
mypyc output-py/data_*.py output-py/control_*.py

# Results in .so files that Python imports transparently
```

**Expected impact:** 2-10x speedup for type-annotated code

---

## Benchmark Results

### Baseline Measurements

Comparing hand-written Python to PureScript-generated Python:

| Benchmark | Hand-written Python | PureScript-Python | Overhead |
|-----------|---------------------|-------------------|----------|
| `fib(30)` | 121ms | 2714ms | **22.4x** |
| `tree sum (depth 15)` | 19ms | 61ms | **3.2x** |
| `apply inc 100x` | 0.01ms | 0.20ms | **20x** |
| `sumTo 100` | 0.01ms | 0.18ms | **18x** |

### Analysis

The overhead comes from several sources:

1. **Currying** - Every function application like `fib(n-1)` becomes `((sub)(n))(1)` → multiple lambda calls
2. **Type class dictionaries** - Arithmetic via `add`, `sub` from `Data.Semiring`/`Data.Ring` dictionaries
3. **Lazy thunks** - Recursive functions like `fib` use `_lazy_fib()` indirection
4. **Pattern matching** - Guards generate nested conditional expressions

The tree benchmark has lower overhead (3.2x) because:
- Tree construction/traversal is dominated by object allocation
- Less arithmetic dictionary lookups
- Simpler pattern matching (just ADT constructors)

### Recursion Limit ✅ SOLVED

~~Python's default recursion limit (~1000) severely limits tail-recursive code.~~

**Solution implemented:**
- Optimizer directive `Control.Monad.Rec.Class.tailRec never` prevents inlining
- Runtime provides while-loop trampoline implementation
- Tested with 50,000+ element BST operations - no stack overflow
- See `docs/TAILREC-INLINING-ISSUE.md` for details

### Profiling

Use Python's built-in profiling:

```bash
python -m cProfile -s cumtime output-py/main.py
```

Key metrics:
- Total runtime
- Function call count
- Time per function
- Memory allocation

---

## purescript-backend-optimizer Integration ✅ DONE

The backend **already uses** [purescript-backend-optimizer](https://github.com/aristanetworks/purescript-backend-optimizer), the optimization toolkit used by `purs-backend-es` and `purescript-backend-erl`.

### What We Get (already working)

- **Aggressive inlining** - Subsumes existing PureScript compiler optimizations
- **Uncurrying** - Tracks function arities across modules
- **Pattern matching optimization** - Eliminates redundant tests
- **Directive system** - Used for `tailRec never` to prevent inlining
- **Lighter data encoding** - Plain objects with string/int tags

### Custom Python Optimizations Added

- **Stack-safe tailRec** - While-loop trampoline via directive + runtime FFI
- **Asyncio monad** - Native Python async/await
- **FFI canary** - Compile-time signature verification

### Remaining Optimization Opportunities

| Approach | Effort | Benefit |
|----------|--------|---------|
| **Rewrite backend in PureScript** | High | Full optimizer access, like `purescript-backend-erl` |
| **Port key optimizations to Haskell** | Medium | Most important optimizations only |
| **Keep Haskell, simpler optimizations** | Low | Smart Rec detection, basic inlining |

The `purescript-backend-erl` approach (PureScript backend using optimizer as library) achieves **30-40% speedup**. This is the recommended long-term direction.

### Current Approach

Our Haskell-based backend implements simpler optimizations directly:
- Smart Rec detection (only thunk truly recursive bindings)
- Basic pattern matching (conditional expressions)
- FFI integration

For full uncurrying with cross-module arity tracking, a PureScript rewrite is recommended.

---

## Implementation Priority

### Immediate (This Session)

1. **Benchmarking suite** - Establish baseline measurements ✓
2. **Smart Rec detection** - Only thunk truly recursive bindings
3. **FFI stub generator** - Improve developer experience
4. **Document optimizer integration path**

### Short-term (Next Few Sessions)

5. Type hints generation
6. Uncurried FFI (`FnN`, `EffectFnN`)
7. Inlining pass
8. Dead code elimination

### Medium-term

9. Python 3.10 match statements
10. `__slots__` ADT representation
11. Library binding generator
12. PyPy compatibility testing

### Long-term / Exploratory

13. Cython backend
14. Numba integration
15. mypyc compilation
16. purescript-backend-optimizer integration

---

## Lessons from the Racket Backend Port Report

*Added 2026-02-24, based on cross-backend analysis of purerl, purescm/purekt, purepy, and .NET feasibility.*

A detailed study of all PureScript alternative backends surfaced several lessons that apply directly to purepy's roadmap. See the full comparison document at `afc-work/docs/kb/research/purescript-alternative-backends-comparison.md`.

### Key Takeaways

#### 1. Cross-Backend Testing as Standard Practice

The Racket port report demonstrated that running the same PureScript code on both the JS reference backend and the alternative backend, then diffing stdout, catches semantic divergences that unit tests miss. We now have:

- **`test-project/src/Test/CrossBackend/`** — Five PureScript test modules (Strings, Numbers, ADTs, Effects, Arrays) printing structured `TEST <name>: <value>` lines
- **`test-project/cross_backend_test.py`** — Orchestrator that runs each module via `node` and `python3`, diffs output, flags divergences as known or unexpected, produces JSONL results

This should be run as part of any FFI change.

#### 2. Dependency-Wave FFI Expansion

Rather than implementing FFI modules ad hoc, the Racket report's wave-ordered approach is more disciplined:

```
Wave 1: prelude, effect, console         ← done
Wave 2: maybe, either, tuples            ← done (pure PureScript)
Wave 3: arrays, strings, foldable        ← done
Wave 4: refs, st, exceptions             ← done
Wave 5: json, regex, http                ← next
```

Each wave should be tested with cross-backend tests before starting the next.

#### 3. String Semantics: UTF-16 Divergence

The `Data.String.CodeUnits` module operates on UTF-16 code units (matching JavaScript). Python strings are Unicode code points. This causes silent divergences for non-BMP characters (emoji, CJK Extension B, etc.).

Full analysis in `docs/UTF16-STRING-AUDIT.md`. Current decision: accept divergence and document it. Fix incrementally if users report issues.

#### 4. ADT Representation: Future Upgrade Path

The Racket report and purerl both use more structured ADT representations than purepy's current tuples. A future upgrade path:

```python
# Current: tuples
Just = lambda a: ("Just", a)

# Future: __slots__ classes with __match_args__ (Python 3.10+)
class Just:
    __slots__ = ('value',)
    __match_args__ = ('value',)
    def __init__(self, value):
        self.value = value
```

This requires benchmarks (now available via `bench/cross_backend_bench.py`) for before/after measurement.

#### 5. Platform-Native Async is Correct

Every alternative backend that has gotten far enough to need async has built a platform-native async monad rather than porting Aff. Our `Control.Monad.Asyncio` approach (wrapping Python's native asyncio) is validated by this pattern.

### Cross-Backend Benchmark Infrastructure

The new `bench/cross_backend_bench.py` extends the existing harness to:
- Run benchmarks on both JS (node) and Python
- Compare against hand-written Python equivalents
- Emit JSONL for tracking over time
- Output comparison table with Py/JS ratio

---

## References

- [purescript-backend-optimizer](https://github.com/aristanetworks/purescript-backend-optimizer) - Common optimization infrastructure
- [mypyc](https://mypyc.readthedocs.io/) - Compile type-annotated Python to C
- [Cython](https://cython.org/) - C extensions for Python
- [Numba](https://numba.pydata.org/) - JIT compiler for numeric Python
- [PyPy](https://www.pypy.org/) - Fast Python implementation with JIT
- [Cross-Backend Comparison](../../afc-work/docs/kb/research/purescript-alternative-backends-comparison.md) - Full backend comparison document
- [UTF-16 String Audit](UTF16-STRING-AUDIT.md) - String semantics divergence analysis
