# Upstream issue reproducers for streamly

Each directory reproduces one problem in an upstream package (mostly GHC)
that affects streamly, without depending on streamly where possible. Its
`README.md` describes the problem, how to reproduce it and the results.

| Directory | Problem |
|---|---|
| `ghc-9.14-fold-inline-regression` | GHC 9.14.1 does not inline a fold step and boxes its state |
| `ghc-regalloc-cyclic-move` | The linear register allocator moves cyclic register shuffles at join points through a stack slot |
| `ghc-liberate-case-blowup` | Liberate case copies of a fold loop multiply the work of SpecConstr |
| `ghc-specconstr-spec-blowup` | With `SPEC`, SpecConstr multiplies fused loops over nested streams; GHC 9.14.1 also copies one with liberate case. Also a request to keep `NoSpecConstr` |
| `fusion-plugin-join-point` | fusion-plugin does not fuse a `Fuse` type passed to a join point |
| `ghc-local-inline-pragma-lost` | The INLINE pragma of a recursive local function without a signature is lost in an unfolding |
| `ghc-loopification-fused-loop` | A loop whose self-calls are all tail calls stays a function, which is slower than a join point (GHC #14068) |

streamly records these issues in `docs/Developer/upstream-issues.md`.
