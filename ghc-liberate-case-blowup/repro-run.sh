#!/usr/bin/env bash
# Build Repro.hs with -O2, with and without -fno-liberate-case, using each
# compiler given in GHCS (default: ghc-9.10.3 and ghc-9.14.1 from PATH, or
# plain ghc). For each build print the Core size after SpecConstr and the
# maximum residency of GHC, then run the program to check its results.

set -e

GHCS=${GHCS:-"ghc-9.10.3 ghc-9.14.1"}
FLAGS=${FLAGS:-"-O2"}

for g in $GHCS
do
  command -v "$g" > /dev/null || { echo "$g: not found, skipped"; continue; }
  v=$("$g" --numeric-version)
  for variant in default no-liberate-case
  do
    extra=
    test "$variant" = no-liberate-case && extra=-fno-liberate-case
    out=build/$v-$variant
    mkdir -p "$out"
    "$g" $FLAGS $extra -fforce-recomp -outputdir "$out" -o "$out/repro" \
      Repro.hs -dshow-passes +RTS -s -M2G -RTS > "$out/ghc.log" 2>&1
    terms=$(awk '/^Result size of SpecConstr/ {getline; print; exit}' \
      "$out/ghc.log" | grep -oE 'terms: [0-9,]+')
    res=$(grep 'maximum residency' "$out/ghc.log" | awk '{print $1}')
    "$out/repro"
    printf "%-8s %-17s after SpecConstr %-15s GHC max residency %s bytes\n" \
      "$v" "$variant" "$terms" "$res"
  done
done
