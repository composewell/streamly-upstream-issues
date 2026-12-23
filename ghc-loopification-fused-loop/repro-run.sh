#!/usr/bin/env bash
# Usage: [GHCS="ghc-9.10.3 ghc-9.14.1"] ./repro-run.sh [extra ghc flags]
#
# Builds two variants of Demo.hs and of the Fusion program with each compiler
# in GHCS. Prints the number of loops named "go" or "loop" that write to the
# array and are functions or join points, and the time per run of 100,000
# elements. The Core is in build/<version>-<program>-<variant>/.
set -e
here=$(dirname "$(readlink -f "$0")")
base=$here/build
GHCS=${GHCS:-ghc-9.10.3 ghc-9.14.1}
# Keep GHC temporary files inside build/
export TMPDIR=$base/tmp
mkdir -p "$TMPDIR"
# Control the placement of loops and branches, it changes the times a lot.
FLAGS="-O2 -fproc-alignment=64 -opta-Wa,-mbranches-within-32B-boundaries"
cd "$here"
for ghc in $GHCS; do
    ver=$("$ghc" --numeric-version)
    for t in Demo:PLAIN Demo:LOOPIFIED FusionMain:START_MODIFY \
             FusionMain:START_READ; do
        prog=${t%%:*}; variant=${t#*:}
        out=$base/$ver-$prog-$variant
        mkdir -p "$out"
        "$ghc" $FLAGS -D"$variant" "$@" -fforce-recomp -ddump-simpl \
            -ddump-to-file -dsuppress-all -dsuppress-uniques \
            -outputdir "$out" -o "$out/run" "$prog.hs" \
            +RTS -M500M -RTS > "$out/ghc.log" 2>&1 \
            || { cat "$out/ghc.log"; exit 1; }
        # The nearest letrec or joinrec above a write is its loop
        forms=$(awk '/letrec [{]/ {k = "f"} /joinrec [{]/ {k = "j"}
            /write(Int|Word8)Array/ && k {c[k]++; k = ""}
            END {printf "functions=%d joins=%d", c["f"], c["j"]}' \
            "$out/$prog.dump-simpl")
        printf '%-7s %-24s %-22s %s\n' \
            "$ver" "$prog $variant" "$forms" "$("$out/run" 3000 100000)"
    done
done
