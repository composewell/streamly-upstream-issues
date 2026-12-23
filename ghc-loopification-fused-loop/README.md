# A self-tail-recursive fused loop is a function instead of a join point

A loop whose self-calls are all tail calls stays a `letrec` function when it
is called from outside in a position that is not a tail call. The function
form is slower. When the exits of the loop allocate, the heap check is at
the entry of the function, so it runs for every element, and the free
variables are read from the closure for every element. The allocation does
not change, so a benchmark report that compares only allocations does not
show the difference.

GHC [#14068](https://gitlab.haskell.org/ghc/ghc/-/issues/14068)
(Loopification using join points) asks for the transformation that would
avoid this cost, with a draft merge request
[!9089](https://gitlab.haskell.org/ghc/ghc/-/merge_requests/9089).
`comment.txt` is the draft of a comment on that issue. It is not posted yet.

Related issues:

* [#27148](https://gitlab.haskell.org/ghc/ghc/-/issues/27148): a loop in a
  sorting function is not made a join point.
* [#26422](https://gitlab.haskell.org/ghc/ghc/-/issues/26422): a call under a
  newtype cast is not considered a tail call.

## Reproducing

```
GHCS="ghc-9.10.3 ghc-9.14.1" ./repro-run.sh
```

The programs depend only on `base`. For each one, the script prints how many
of the loops that write to the array are functions and how many are join
points, and the time for one run over 100,000 elements. The times need a
machine that is not busy. The script controls the placement of loops and
branches, because without that the same loop takes up to twice as long in
some builds.

| Program | Variant | Loops | GHC 9.10.3 | GHC 9.14.1 |
|---|---|---|---|---|
| `Demo.hs` | `PLAIN` | function | 86 us | 87 us |
| `Demo.hs` | `LOOPIFIED` | join points | 57 us | 79 us |
| `FusionMain.hs` | `START_MODIFY` | functions | 114 us | 113 us |
| `FusionMain.hs` | `START_READ` | join points | 102 us | 102 us |

`Demo.hs` shows the cost of the function form. It has one loop that is
called from two places. In the `LOOPIFIED` variant the self-recursion is
written by hand as a local loop inside the function.

`FusionMain.hs` with `Fusion.hs`, a small stream fusion library, shows that
the form of the loop depends on small details. The two variants differ only
in how the start value of the stream is obtained, with `atomicModifyIORef'`
or with `readIORef`.

## What happens

1. The simplifier inlines `fold`, which defines the local loop `go`, in a
   `case` that uses the result. The call becomes `case (go fs st |> co) s of
   K`. In the same iteration, GHC pushes the continuation `K` onto this
   call. At this point `go` returns an `IO` action and is not yet
   eta-expanded, so it is not a join point.
2. The allocation of the array has a pinned and an unpinned branch. GHC
   copies the call of `go` into both, so `go` has two calls that are not
   tail calls.
3. In the `START_READ` variant, liberate case copies the loop to each call
   site, and each copy then becomes a join point. In the `START_MODIFY`
   variant this does not happen.

If GHC turned the self-recursion into a `joinrec` inside `go`, the heap
check and the reads of the free variables would be needed once for each call
of `go`. This was not tested with a GHC that has the merge request.

## Effect in streamly

With `MonoLocalBinds` enabled in streamly-core
([PR 3307](https://github.com/composewell/streamly/pull/3307)) and GHC
9.14.1, the loop of `Stream.fold (MutArray.createOf n)` in the
`Data.MutArray` benchmark is a function, and it takes 121 us instead of 71
us for 100,000 elements. `scanl'`, `scanl1'` and `map` of the same benchmark,
which create an array first, are also slower.

The form of the loop also depends on the wrappers around the fold. A wrapper
of `createWithOf emptyOf` marked `INLINE` gives a join point, and the same
wrapper marked `INLINE [1]` gives a function.

GHC 9.10.3 shows the same: with `MonoLocalBinds`, `createOf` takes 123 us
with the inlined allocation and 70 us with the workaround below.

The workaround in streamly is to mark the allocation function
`MutByteArray.new` `INLINE [0]` instead of `INLINE`, so that its two branches
are visible only in the last phase. With GHC 9.10.3, all the `createOf`
benchmarks then take about 70 us. With GHC 9.14.1 they take the same time as
before `MonoLocalBinds`, except `createOf . intFromTo`, which takes 105 us
instead of 80 us. This does not work for all programs. In a variant of
`Fusion.hs` with `INLINE [0]` on its allocation function, the loop is a join
point with GHC 9.14.1, but it is a function with GHC 9.10.3.

`NOINLINE` was also tried. With GHC 9.14.1 it makes all these benchmarks as
fast as before, also with an `INLINE [1]` wrapper. However, creating arrays of
one element each takes 16 to 20 percent longer.
