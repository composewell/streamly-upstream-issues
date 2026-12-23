#!/usr/bin/env bash
# Compile Depth.hs for each type of the stack, and print the size of the
# program (terms) before and after SpecConstr and in the final Core, and the
# maximum residency of the compiler. Then run it.
#
# Usage: ./depth-run.sh [extra ghc options]
# Environment: GHCS (default "ghc-9.14.1"),
# STACKS (default "LIST NOSPEC HAND").

cd "$(dirname "$0")"
# The options streamly-core is built with, and a larger unfolding threshold in
# place of fusion-plugin, so that the join points that take a Step are inlined.
OPTS="-O2 -fdicts-strict -fspec-constr-recursive=16 -fmax-worker-args=16
    -funfolding-use-threshold=2000"
for ghc in ${GHCS:-ghc-9.14.1}; do
  for c in ${STACKS:-LIST NOSPEC HAND}; do
    out=build/depth-$ghc-$c
    rm -rf "$out"; mkdir -p "$out"
    if ! "$ghc" $OPTS -D"$c" -fforce-recomp -c Depth.hs -odir "$out" \
        -hidir "$out" -dshow-passes "$@" \
        +RTS -M600M -s"$out/rts.txt" -RTS > /dev/null 2> "$out/passes.txt"
    then
        echo "$ghc $c: failed: $(grep -m1 -i "heap\|error" "$out/passes.txt")"
        continue
    fi
    read -r _ before after final < <(python3 -I sizes.py "$out/passes.txt")
    echo "$ghc $c: terms $before -> $after, final $final," \
        "$(awk '/maximum residency/ {gsub(",", "", $1);
            printf "%d MB", $1 / 1e6}' "$out/rts.txt")"
    "$ghc" -O2 -c DepthMain.hs -odir "$out" -hidir "$out" -i"$out" \
        -fforce-recomp > /dev/null
    "$ghc" "$out/Depth.o" "$out/Main.o" -o "$out/main" > /dev/null
    "$out/main" | sed "s/^/    /"
  done
done
