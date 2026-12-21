#!/usr/bin/env bash
# Usage: ./repro-run.sh [extra ghc flags]
#
# Builds Repro.hs with two GHC versions, with and without -DSATURATE_MIN, and
# prints the bytes allocated per run of the fold loop. The compilers are taken
# from GHC_OLD and GHC_NEW, by default ghc-9.10.3 and ghc-9.14.1 on PATH. The
# Core of each build is written to build/<version>-<variant>/Repro.dump-simpl.
set -e
here=$(dirname "$(readlink -f "$0")")
src=$here/Repro.hs
base=$here/build
GHC_OLD=${GHC_OLD:-ghc-9.10.3}
GHC_NEW=${GHC_NEW:-ghc-9.14.1}
# Keep GHC temporary files inside build/
export TMPDIR=$base/tmp
mkdir -p "$TMPDIR"
for ghc in "$GHC_OLD" "$GHC_NEW"; do
    ver=$("$ghc" --numeric-version)
    for variant in IF_ELSE SATURATE_MIN; do
        out=$base/$ver-$variant
        mkdir -p "$out"
        "$ghc" -O2 -D$variant "$@" -rtsopts -fforce-recomp \
            -ddump-simpl -ddump-to-file -dsuppress-all \
            -outputdir "$out" -o "$out/repro" "$src" \
            > "$out/ghc.log" 2>&1 || { cat "$out/ghc.log"; exit 1; }
        mv -f "$here"/*.dump-simpl "$out/" 2>/dev/null || true
        printf '%-8s %-13s ' "$ver" "$variant"
        "$out/repro" 50 +RTS -T -RTS
    done
done
