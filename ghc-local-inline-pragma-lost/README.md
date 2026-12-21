# GHC: the INLINE pragma of a local function is lost in an unfolding

When a module uses `NoMonoLocalBinds`, the default with `Haskell2010`, GHC
infers a generalized type for a local function without a type signature. If
that function has an `INLINE` pragma and is part of the stable unfolding of
an `INLINE` function, the pragma is missing from the unfolding in the
interface file. A module that inlines the outer function gets the local
function without its pragma, and compiles it differently from the module
that defines it.

`Repro.hs` defines `sumTo`, with a local `go` marked `INLINE` and no type
signature, and `sumToSig`, the same with a type signature on `go`.
`repro-run.sh` compiles it with each GHC in `GHCS` (default `ghc-9.10.3
ghc-9.14.1`) with `-O2`, once with `-XNoMonoLocalBinds` and once with
`-XMonoLocalBinds`, and prints whether the `Inline` info of `go` is in the
unfolding shown by `ghc --show-iface`:

| GHC | Extension | `sumTo` (no signature) | `sumToSig` |
|---|---|---|---|
| 9.0.1, 9.10.3, 9.14.1 | `NoMonoLocalBinds` | lost | kept |
| 9.0.1, 9.10.3, 9.14.1 | `MonoLocalBinds` | kept | kept |

## Effect in streamly

streamly-core is compiled with `Haskell2010`, so the loops of most of its
combinators lose their `INLINE go` pragmas in the code that users compile.
In `Stream.fold` of streamly-core 0.4.0 (development), defined as a direct
loop `go`, the loop is compiled without its pragma in the importing module.
In the `Stream.Nesting.LogicUnfold` module of the `Data.Stream` benchmark
(GHC 9.14.1, one-shot compile of the module), SpecConstr then produces
610,873 terms and the module takes 112 GB of allocation; with the pragma
kept, 205,682 terms and 32 GB. The build of the benchmark exceeds its heap
limit without the pragma.

A type signature on the local function keeps the pragma. It is not known
yet whether keeping the pragmas is faster at run time; streamly-core keeps
`NoMonoLocalBinds` in modules with `TypeFamilies` because `MonoLocalBinds`
made some benchmarks slower.
