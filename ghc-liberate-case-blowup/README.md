# Liberate case copies of a fold loop multiply the work of SpecConstr

`Repro.hs` depends only on `base`. It defines a small stream fusion library
(a `Stream` with a step function, a `Fold`, and `fold`) and a fold
`takeEndBySeq_` that takes input elements until the input ends with a
pattern. The step of `takeEndBySeq_` has six state constructors, an inner
loop that compares a buffer with the pattern, and uses lazy values computed
from the pattern. The function `tests` runs six such folds with patterns
that depend on its argument.

Compiled with `-O2`, GHC uses about twice the memory, and the Core after
SpecConstr is several times larger, than with `-O2 -fno-liberate-case`.

## Reproducing

```
GHCS="ghc-9.10.3 ghc-9.14.1" ./repro-run.sh
```

`GHCS` lists the compilers, as commands or paths, and `FLAGS` the
optimization flags (default `-O2`). For each compiler, the script builds
`Repro.hs` with and without `-fno-liberate-case`, prints the size of the
Core after SpecConstr and the maximum residency of GHC, and runs the
program, which checks its results. The output of `-dshow-passes` is in
`build/<version>-<variant>/ghc.log`.

| GHC | Flags | Liberate case | Terms after SpecConstr | GHC max residency |
|---|---|---|---|---|
| 9.0.1 | `-O2` | on | 110,355 | 121 MB |
| 9.0.1 | `-O2` | off | 17,583 | 58 MB |
| 9.10.3 | `-O2` | on | 207,689 | 92 MB |
| 9.10.3 | `-O2` | off | 27,831 | 37 MB |
| 9.14.1 | `-O2` | on | 132,512 | 61 MB |
| 9.14.1 | `-O2` | off | 26,918 | 39 MB |
| 9.10.3 | streamly flags | on | 515,399 | 199 MB |
| 9.10.3 | streamly flags | off | 80,949 | 99 MB |

The streamly flags are `-O2 -fdicts-strict -fmax-worker-args=16
-fspec-constr-recursive=16`.

With liberate case, the simplifier pass after SpecConstr reduces its output
to about a fifth, for example from 132,512 to 23,099 terms with GHC 9.14.1,
so most of the specializations are not used. Without liberate case, more
than half of the output of SpecConstr remains.

## What happens

`fold` passes its step function to its loop `go` only once, so GHC inlines
the step into `go`. The step evaluates the lazy values computed from the
pattern (`maxOffset`, `wordMask`, `wordPat`, `revPat`, `patHash`), which
are free variables of `go`. Liberate case copies `go` so that these values
are evaluated outside the loop, and in each copy it also copies the inner
loops of the step, which use the same values. SpecConstr then specializes
every copy for every state constructor that the step passes to `go`.

`go` takes a `SPEC` argument, as in streamly. Without it the result is about
the same: with GHC 9.10.3 and `-O2`, 146,419 terms and 63 MB with liberate
case, and 17,904 terms and 33 MB without it. Raising
`-fliberate-case-threshold` or `-fspec-constr-recursive` is not needed to
show the problem.

Possible changes in GHC:

* Liberate case could avoid copying a loop again in each copy of an
  enclosing loop, or count the nested copies against
  `-fliberate-case-threshold`.
* SpecConstr could avoid specializing a copy that liberate case made for a
  call pattern that the original loop already has.

## Origin

This was found in [streamly](https://github.com/composewell/streamly). A
change to `Stream.fold` made it inline the step of a fold into its loop.
After it, the module `Streamly.Test.Data.Fold.Combinators` of the streamly
tests, which runs several `takeEndBySeq_` folds in one function, needs a
maximum residency of about 250 MB with liberate case and 123 MB without it
(GHC 9.10.3), and its build exceeded the 512 MB heap limit with GHC 9.12.3.
The tests now compile that module with `-fno-liberate-case`.
