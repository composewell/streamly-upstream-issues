# Upstream issue reproducers for streamly

Each directory reproduces one problem in an upstream package (mostly GHC)
that affects streamly, without depending on streamly where possible. Its
`README.md` describes the problem, how to reproduce it and the results.

| Directory | Problem |
|---|---|
| `ghc-9.14-fold-inline-regression` | GHC 9.14.1 does not inline a fold step and boxes its state |
| `ghc-regalloc-cyclic-move` | The linear register allocator moves cyclic register shuffles at join points through a stack slot |

streamly records these issues in `docs/Developer/upstream-issues.md`.
