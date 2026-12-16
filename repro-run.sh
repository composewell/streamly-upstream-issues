#!/usr/bin/env bash
# Usage: ./repro-run.sh [ghc ...]
#
# Builds Repro.hs with each compiler given (default: ghc on PATH), once with
# the default linear register allocator and once with -fregs-graph. Prints
# the mutator time of 2 * 10^8 loop iterations and the number of
# instructions in the loop that access the C stack (%rsp). The Core and the
# assembly of each build are written to build/<version>-<allocator>/.
set -e
here=$(dirname "$(readlink -f "$0")")
src=$here/Repro.hs
base=$here/build
[ $# -eq 0 ] && set -- ghc
# Keep GHC temporary files inside build/
export TMPDIR=$base/tmp
mkdir -p "$TMPDIR"
for ghc in "$@"; do
    ver=$("$ghc" --numeric-version)
    for alloc in linear graph; do
        flags=""
        [ $alloc = graph ] && flags=-fregs-graph
        out=$base/$ver-$alloc
        mkdir -p "$out"
        # Align jumps to avoid the Skylake/Cascade Lake JCC erratum penalty,
        # which otherwise makes the time depend on the code addresses.
        "$ghc" -O2 $flags -opta-Wa,-mbranches-within-32B-boundaries \
            -rtsopts -fforce-recomp \
            -ddump-simpl -ddump-asm -ddump-to-file -dsuppress-all \
            -dsuppress-uniques -outputdir "$out" -o "$out/repro" "$src" \
            +RTS -M1g -RTS > "$out/ghc.log" 2>&1 \
            || { cat "$out/ghc.log"; exit 1; }
        mv -f "$here"/*.dump-* "$out/" 2>/dev/null || true
        mut=$("$out/repro" 400000000 +RTS -s -RTS 2>&1 \
            | awk '/MUT/ {print $3; exit}')
        # $wrun contains the whole loop; it accesses %rsp only in the
        # register moves between the join points.
        rsp=$(awk '/^\$wrun_info:/ {p=1} p && /\.size/ {exit} p' \
            "$out/Repro.dump-asm" | grep -c '(%rsp)' || true)
        printf '%-8s %-7s MUT %s, %%rsp accesses in $wrun: %s\n' \
            "$ver" "$alloc" "$mut" "$rsp"
    done
done
