#!/usr/bin/env bash
# Compile Repro.hs for each CASE and print the size of the program (terms)
# before liberate case (pre-lc), before and after SpecConstr (pre-sc,
# post-sc) and in the final Core, the number of
# SpecConstr specializations created and left in the final Core, and the
# allocation and maximum residency of the compiler.
#
# With RUN=N, also link Main.hs and run the folds with the argument N; the
# output is in build/<ghc>-<case>/run.txt.
#
# Usage: ./repro-run.sh [extra ghc options]
# Environment: GHCS (default "ghc-9.14.1"), CASES (default "1 2 3 4 5"), RUN.

set -e
cd "$(dirname "$0")"
GHCS=${GHCS:-ghc-9.14.1}
CASES=${CASES:-"1 2 3 4 5"}
# The options streamly-core is built with.
OPTS="-O2 -fdicts-strict -fspec-constr-recursive=16 -fmax-worker-args=16"
DUMPS="-dshow-passes -ddump-spec-constr -ddump-simpl -ddump-to-file"
FMT="%-11s %-4s %7s %7s %7s %7s %6s %5s %8s %9s\n"

# Number of distinct specializations named in a dump.
names() {
    grep -o '\$s[$a-zA-Z0-9_]*' "$1" | sort -u | wc -l
}

# A number from the +RTS -s output, in MB.
rts_mb() {
    awk -v pat="$2" '$0 ~ pat {gsub(",", "", $1); printf "%d", $1 / 1e6}' \
        "$1"
}

printf "$FMT" ghc case pre-lc pre-sc post-sc final specs kept alloc-MB \
    maxres-MB
for ghc in $GHCS; do
  for c in $CASES; do
    out=build/$ghc-$c
    rm -rf "$out"; mkdir -p "$out"
    "$ghc" $OPTS -DCASE="$c" -fforce-recomp -c Repro.hs \
        -odir "$out" -hidir "$out" $DUMPS -dumpdir "$out/" "$@" \
        +RTS -M600M -s"$out/rts.txt" -RTS 2> "$out/passes.txt"
    read -r prelc before after final < <(python3 -I sizes.py "$out/passes.txt")
    printf "$FMT" "$ghc" "$c" "$prelc" "$before" "$after" "$final" \
        "$(names "$out"/Repro.dump-spec-constr)" \
        "$(names "$out"/Repro.dump-simpl)" \
        "$(rts_mb "$out/rts.txt" "bytes allocated in the heap")" \
        "$(rts_mb "$out/rts.txt" "bytes maximum residency")"
    if [ -n "$RUN" ]; then
        "$ghc" -O2 -c Main.hs -odir "$out" -hidir "$out" -i"$out" \
            -fforce-recomp
        "$ghc" "$out/Repro.o" "$out/Main.o" -o "$out/main" > /dev/null
        "$out/main" "$RUN" > "$out/run.txt"
        sed "s/^/    /" "$out/run.txt"
    fi
  done
done
