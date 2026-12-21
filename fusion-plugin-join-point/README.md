# fusion-plugin: a Fuse type passed to a join point is not fused

This was recorded on 2026-12-11 in `docs/Developer/upstream-issues.md` of
streamly (commit 2ab6a5685, branch `staging-fixes`) and moved here. The
repro below uses `foldUnfoldTreeWith` from streamly-core, which was added in
streamly commit 530ca376f. It needs a streamly-core in which
`foldUnfoldTreeWith` calls the inject function of the unfold before the loop
over the children, for example streamly master at 06c98b0af. Since streamly
commit c806a78de, `foldUnfoldTreeWith` calls inject in the first step of the
children, which avoids this case. The repro has not been run again since it
was recorded. A report to fusion-plugin needs a repro without streamly.

* Package: fusion-plugin 0.2.8, git commit `ce7d4a70e4b7`, with GHC 9.10.3.
* Upstream issue: not reported yet.
* Workaround: in streamly, `foldUnfoldTreeWith` calls inject inside the loop
  since commit c806a78de. In user code, marking the function that computes
  the argument of the unfold `NOINLINE` avoids the allocation.

When the argument of an unfold is computed by a `case` with more than one
branch, GHC builds the initial state of the unfold in each branch and passes
it to a join point that contains the loop over the unfold. The join point is
too large to be inlined into the branches, and SpecConstr does not specialize
a non-recursive join point, so the state is allocated for every call. The
state type, `EnumToState`, is annotated with `Fuse`. The final check of the
plugin reports the constructor as constructed in the join point and its
caller and scrutinized in the loop, but the plugin does not inline the join
point.

Possible change: inline a join point when a call passes it a constructor of a
type annotated with `Fuse`.

Repro, the size of a tree with two paths from the root:

```haskell
import qualified Streamly.Internal.Data.Fold as Fold
import qualified Streamly.Internal.Data.Stream as Stream
import qualified Streamly.Internal.Data.Unfold as Unfold

{-# INLINE range #-}
range :: Int -> (Int, Int)
range 0 = (1, 2)
range n = (n + 2, n + 2)

{-# NOINLINE size #-}
size :: Int -> IO Int
size n =
    Stream.foldUnfoldTreeWith
        (\x -> if x < n then Just x else Nothing)
        (Unfold.lmap range Unfold.enumerateFromToNum)
        (\_ results -> (+ 1) <$> Stream.fold Fold.sum results)
        0
```

Compiled with `-O2 -fdicts-strict -fspec-constr-recursive=16
-fmax-worker-args=16 -fplugin Fusion.Plugin`, `size 100000` allocated 11.4 MB.
With `range` marked `NOINLINE` it allocated 2.5 MB, and the plugin reported
nothing. With `range` marked `INLINE`, `-fplugin-opt=Fusion.Plugin:verbose=2`
reports, with the unique suffixes of the names removed:

```
In $wsize binders ["$sgo"] SCRUTINIZE data types annotated with Fuse
$wsize/$wgo/$j/$sgo: EnumToInit :: Streamly.Internal.Data.Producer.EnumToState
In $wsize binders ["$j","$wgo"] CONSTRUCT data types annotated with Fuse
$wsize/$wgo/$j: ipv1 :: Streamly.Internal.Data.Producer.EnumToState
$wsize/$wgo: lvl :: Streamly.Internal.Data.Producer.EnumToState
```

The repro uses `foldUnfoldTreeWith` from streamly-core. A report to
fusion-plugin needs a repro without streamly.
