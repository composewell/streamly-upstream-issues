# GHC 9.14.1: fold step not inlined, fold state boxed on every input

`Repro.hs` depends only on `base`. It folds a stream of 100,000 `Int`s with
a fold built from `ifThen`, `rmapM` and a ring-buffer fold. The ring fold
step keeps a byte counter that saturates at the ring size. Built with
`ghc -O2`, GHC 9.10.3 compiles the fold to a loop that does not allocate.
GHC 9.14.1 allocates 80 bytes per input when the counter is saturated with
an `if`-`then`-`else`, and allocates nothing when it is saturated with `min`.

## Reproducing

```
./repro-run.sh
```

The script builds `Repro.hs` with `ghc-9.10.3` and `ghc-9.14.1` from `PATH`,
or with the compilers named by `GHC_OLD` and `GHC_NEW`. It builds each
compiler both with and without `-DSATURATE_MIN`, then runs the fold 50 times
and prints the bytes allocated per run:

```
9.10.3   IF_ELSE       allocated bytes per run: 0
9.10.3   SATURATE_MIN  allocated bytes per run: 0
9.14.1   IF_ELSE       allocated bytes per run: 8021548
9.14.1   SATURATE_MIN  allocated bytes per run: 0
```

The two variants differ only in one line of the `step` function in `ringOf`:

```haskell
-- IF_ELSE: 80 bytes per input with GHC 9.14.1
let offset1 = if offset < rSize then offset + 8 else offset
-- SATURATE_MIN: no allocation
let offset1 = min (offset + 8) rSize
```

## Core

The script writes the Core of each build to
`build/<version>-<variant>/Repro.dump-simpl`.

In the 9.14.1 `IF_ELSE` build the fold step is a separate top-level worker,
`$wfstep`. The loop in `$wlastOf1` calls `$wfstep` on every input. Each call
receives the state boxed as `Right' (Tuple3' mba (I# rh) (I# offset))` and
returns it boxed in `Partial`. That is 10 words, or 80 bytes, per input.

In the other three builds the step is inlined into the loop and the state is
passed unboxed.

## Observations

- Without `MonoLocalBinds` neither variant allocates. `TypeFamilies` also
  turns on `MonoLocalBinds`, and has the same effect.
- `-fno-full-laziness` does not change the result.
- Without `ifThen` or without `rmapM`, the 9.14.1 `IF_ELSE` build no longer
  shows the difference from `SATURATE_MIN`.

## Origin

This was found in [streamly](https://github.com/composewell/streamly), where
`Array.createOfLast 1` went from 0 to 8 MB of allocation per 100,000 inputs,
and ran 4-5 times slower, on GHC 9.14.1. See
[composewell/streamly#3259](https://github.com/composewell/streamly/pull/3259).
Streamly now uses the `min` form.
