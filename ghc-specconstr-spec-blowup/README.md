# SpecConstr with SPEC multiplies fused loops over nested streams

`Repro.hs` depends only on `base`. It defines a small stream fusion library
modelled on streamly: streams and unfolds with step functions, `cross`,
`fairCross` and `interleave` of unfolds, `fairUnfoldEach`, `mapM`,
`catMaybes`, and `fold`, whose loop `go` takes a `SPEC` argument. The folds
search the product of two interleaved enumerations for a pair that
satisfies a condition on `maxVal`, the argument of the fold, as the
`equations` benchmarks of streamly do.

There are two problems:

1. With `SPEC`, SpecConstr makes the program of each fold over nested
   streams 6 to 17 times larger than without `SPEC`, with GHC 9.10.3 and
   9.14.1. The extra specializations make some folds with `cross` faster,
   but they do not make the folds with fair interleaving faster.
2. With GHC 9.14.1, in the fold with `cross` of two enumerations (case 1),
   liberate case copies the loop and SpecConstr then specializes each copy.
   After SpecConstr, the program is about 100 times larger than with GHC
   9.10.3.

In the `equations` benchmarks of streamly, problem 1 makes the module
`Stream.Nesting.LogicUnfold` need 342 MB to compile with GHC 9.14.1. There,
liberate case does not change the program, and SpecConstr makes it 10 to
20 times larger.

## Reproducing

```
GHCS="ghc-9.10.3 ghc-9.14.1" RUN=1000 ./repro-run.sh
GHCS="ghc-9.10.3 ghc-9.14.1" RUN=1000 ./repro-run.sh -DNOSPEC
```

Any further arguments of `repro-run.sh` are passed to GHC. `GHCS` lists the
compilers, and `CASES` the cases to build:

| Case | Folds in the module |
|---|---|
| 1 | `cross` of two enumerations |
| 2 | `cross` of two interleaved enumerations |
| 3 | `fairCross` of two interleaved enumerations |
| 4 | case 2, and two folds with `fairCross` |
| 5 | `fairUnfoldEach` of an interleaved unfold over interleaved streams |

The script compiles `Repro.hs` with the flags of streamly, `-O2
-fdicts-strict -fspec-constr-recursive=16 -fmax-worker-args=16`. It prints
the size of the program in terms before liberate case, before and after
SpecConstr, and in the final Core, the number of specializations that
SpecConstr creates and that remain in the final Core, and the allocation and
maximum residency of GHC. With `RUN=N` it also links `Main.hs`, runs each
fold 5 times with the argument `N`, and prints the shortest time. The dumps
are in `build/<ghc>-<case>/`.

`-DNOSPEC` makes the loop take `()` instead of `SPEC`, and `-DSTRICT` adds a
bang to the argument `maxVal` of `bench1`.

## Results

Size after SpecConstr in terms, maximum residency of GHC, and the time of
the fold with `N = 1000`:

| Case | 9.10.3, `SPEC` | 9.10.3, no `SPEC` | 9.14.1, `SPEC` | 9.14.1, no `SPEC` |
|---|---|---|---|---|
| 1 | 2,270, 13 MB, 5.6 ms | 1,733, 13 MB, 10.8 ms | 235,009, 129 MB, 7.6 ms | 40,877, 33 MB, 7.5 ms |
| 2 | 26,851, 38 MB, 39 ms | 2,664, 14 MB, 55 ms | 44,525, 46 MB, 45 ms | 2,666, 13 MB, 52 ms |
| 3 | 19,503, 32 MB, 122 ms | 3,327, 13 MB, 119 ms | 43,056, 65 MB, 149 ms | 6,168, 14 MB, 163 ms |
| 4 | 64,067, 51 MB | 7,528, 20 MB | 128,869, 90 MB | 13,234, 19 MB |
| 5 | 29,259, 40 MB, 126 ms | 3,592, 15 MB, 118 ms | 41,160, 64 MB, 143 ms | 5,052, 15 MB, 110 ms |

Without SpecConstr (`-fno-spec-constr`), GHC 9.14.1 compiles case 2 to
2,184 terms, and with `N = 300` the fold takes 11 ms instead of 7 ms with
SpecConstr and `SPEC`. So SpecConstr without `SPEC` makes the fold faster,
and `SPEC` adds most of the code.

## Problem 1: SPEC

With `SPEC`, SpecConstr does not apply the limits `-fspec-constr-count` and
`-fspec-constr-threshold`. In cases 2 to 5, it creates 86 to 660
specializations of the loop, and most of them remain in the final program,
for example 154 of 164 in case 2 with GHC 9.14.1. Each specialization is a
copy of the fused loop, which contains the steps of all the nested streams.

With GHC 9.14.1, `-fspec-constr-recursive=3` reduces case 2 to 6,286 terms,
but not case 5 (32,928 terms). `-fmax-forced-spec-args=6` reduces cases 2
to 5 to about the size without `SPEC`. However, with 8 most of the
specializations remain, so the value that works depends on the number of
arguments of the loop.

A limit on the number of specializations that also applies with `SPEC`
would keep the size of these programs proportional to the size of the loop.

## A depth limit for one field

`Depth.hs` shows why a limit on one field of the state is useful. It is a fold
over interleaved streams, modelled on `altBfsUnfoldEach` of streamly. The state
of the loop has two stacks with the states of the inner streams that are not
running. The macro selects the type of the stacks:

| Macro | Stack |
|---|---|
| `LIST` | a list |
| `NOSPEC` | a list in a newtype annotated with `NoSpecConstr` |
| `HAND` | a type with separate constructors for zero and one element, and a `NoSpecConstr` list for the rest |

Each inner stream pairs an element of the outer stream with the numbers from 1
to n. The macro `NEST` is the number of nested uses, so with 2 or 3 the outer
stream is itself interleaved.

```
./depth-run.sh
NESTS="1 2 3" ./depth-run.sh
STACKS=LIST ./depth-run.sh -fspec-constr-recursive=3
```

The script uses `-funfolding-use-threshold=2000`, which here has the effect of
fusion-plugin, and limits the heap of the compiler to 600 MB. These are the
compile time and the size of the program after SpecConstr with GHC 9.14.1:

| Stack | One use | Nested twice | Nested three times |
|---|---|---|---|
| `LIST` | 23 s, 85,156 terms | 59 s, 131,621 terms | heap overflow |
| `NOSPEC` | < 1 s, 1,504 terms | < 1 s, 2,056 terms | < 1 s, 2,656 terms |
| `HAND` | 1 s, 9,838 terms | 3 s, 13,934 terms | 3 s, 18,356 terms |

These are the times of a fold of a million elements in total, with one use:

| Stack | 2 streams | 3 streams | 1000 streams |
|---|---|---|---|
| `LIST` | 1.4 ms, 0 MB | 1.0 ms, 0 MB | 12.5 ms, 104 MB |
| `LIST`, `-fspec-constr-recursive=3` | 9.6 ms, 92 MB | 9.8 ms, 96 MB | 12.5 ms, 104 MB |
| `NOSPEC` | 6.6 ms, 44 MB | 7.7 ms, 53 MB | 11.7 ms, 71 MB |
| `HAND` | 1.3 ms, 0 MB | 4.6 ms, 29 MB | 15.4 ms, 87 MB |

* With `LIST`, SpecConstr copies the loop for each pair of stack lengths that
  it finds. The copies make the folds of two and three streams fast, but they
  do not help with 1000 streams.
* `-fspec-constr-recursive` applies to the whole loop, so a smaller value also
  removes the copies that make the fold of two streams fast.
* `HAND` keeps the useful copies and few others, but it needs a new type with
  its own functions for each such field. In this example, each nested use adds
  about the same number of copies. In streamly, the copies multiply. With GHC
  9.10.3, two nested uses with such a type take 21 s to compile there, and three
  did not compile in 120 s. With `NoSpecConstr` on the whole list, they take
  2 s and 3 s, so streamly uses that.

`issue.txt` is the text of a GHC issue. It asks to keep `NoSpecConstr`, and
mentions a newtype `SpecDepth n a`, which would limit the specialization on one
field, as a possible extension.

## Problem 2: liberate case with GHC 9.14.1

In case 1, the fold `bench1` calls `mapM (checkPair maxVal)`, and `checkPair`
evaluates `maxVal`, the boxed `Int` argument of `bench1`.

* GHC 9.10.3 keeps `checkPair maxVal` as a local function outside the loop,
  and the loop calls it. Liberate case does not copy the loop, even with
  `-fliberate-case-threshold=10000`.
* GHC 9.14.1 inlines `checkPair maxVal` into the loop, so the loop contains
  `case maxVal of I# y -> ...`. Liberate case copies the loop so that
  `maxVal` is evaluated outside it, which makes the program 5 times larger
  (1,397 to 7,043 terms). SpecConstr then specializes each copy.

With `-fno-liberate-case`, GHC 9.14.1 compiles case 1 to 5,844 terms after
SpecConstr with 13 MB, and the fold takes 6.7 ms. A bang on `maxVal`
(`-DSTRICT`) also keeps the program small (4,731 terms). However, the fold
compiled by GHC 9.14.1 is still slower than the fold compiled by GHC 9.10.3
(5.6 ms), see "Why the fold is slower with GHC 9.14.1".

In cases 2 to 5, the loop is larger than `-fliberate-case-threshold`
(default 2000), so liberate case does not copy it. With
`-fliberate-case-threshold=10000`, GHC 9.14.1 copies the loop of case 2,
which grows from 2,184 to 16,311 terms, and SpecConstr then needs more than
the 600 MB heap limit of the script.

### Why the fold is slower with GHC 9.14.1

The inlining of `checkPair maxVal` also makes the fold of case 1 allocate.
The equations of the step function return their `Step` through a shared join
point, which holds the code that consumes the `Step`. With GHC 9.10.3, this
join point only calls `checkPair`, so it is small, and GHC inlines it and
eliminates the `Step`. With GHC 9.14.1, it contains the code of `checkPair`,
so it is too large to inline. Every element then jumps to it with a newly
allocated `Yield`.

The following table shows the time and the allocation of the fold with
`N = 1000`. The programs are compiled with
`-opta-Wa,-mbranches-within-32B-boundaries`, because the alignment of the
code changes the times on the Intel CPU that we used. So the times differ
from the table in "Results".

| Case 1 | 9.10.3 | 9.14.1 |
|---|---|---|
| flags of the script | 4.5 ms, 0.16 MB | 6.5 ms, 321 MB |
| `-funfolding-use-threshold=2000` | 2.6 ms, 0.16 MB | 2.6 ms, 0.16 MB |

With the larger threshold, GHC 9.14.1 inlines the join point, and the fold
takes the same time with both compilers. fusion-plugin 0.2.8 with `Fuse`
annotations on `Step`, `FStep` and the state types has the same effect with
GHC 9.14.1 (2.6 ms, 0.16 MB).

In case 2, the difference in time in "Results" comes from the alignment of
the code. With the alignment flag, the fold takes 39 ms with GHC 9.10.3 and
37 ms with GHC 9.14.1. It allocates with both compilers, 801 MB and
1,764 MB. With fusion-plugin and GHC 9.14.1, it takes 21 ms and allocates
0.17 MB.

The combination of liberate case and SpecConstr also multiplies a fold loop
in `../ghc-liberate-case-blowup`, with GHC 9.0.1 to 9.14.1. There the loop
evaluates lazy values computed from the arguments of the fold.
