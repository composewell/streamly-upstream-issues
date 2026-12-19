#!/bin/sh
# Build BfsLambda.hs with the linear and the graph register allocator, using
# the streamly-core of the tree-fusion-bench project. Usage: build.sh
set -e
here=$(dirname "$(readlink -f "$0")")
proj=/w/harendra/github/streamly-tree-fusion/tree-fusion-bench
export TMPDIR=$here/tmp
mkdir -p "$TMPDIR"
cd "$proj"
cabal build streamly-core 2>&1 | grep -iE "error" -A5 || true
for alloc in linear graph; do
    flags=""
    [ $alloc = graph ] && flags=-fregs-graph
    out=$here/$alloc
    rm -rf "$out"; mkdir -p "$out"
    cabal exec -- ghc -O2 $flags -fdicts-strict -fspec-constr-recursive=16 \
        -fmax-worker-args=16 -opta-Wa,-mbranches-within-32B-boundaries \
        -fplugin=Fusion.Plugin -XGHC2024 -rtsopts -fforce-recomp \
        -ddump-simpl -ddump-asm -ddump-to-file -dsuppress-all \
        -dsuppress-uniques -dno-typeable-binds -dumpdir "$out/" \
        -outputdir "$out" -o "$out/bfs-lambda" "$here/BfsLambda.hs" \
        +RTS -M1200m -RTS > "$out/ghc.log" 2>&1 \
        || { cat "$out/ghc.log"; exit 1; }
    mv -f "$here"/*.dump-* "$out/"
done
