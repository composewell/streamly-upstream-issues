#!/usr/bin/env bash
# Compile Repro.hs with each GHC in GHCS, with NoMonoLocalBinds and with
# MonoLocalBinds, and print the pragma info of the local go in the unfolding
# of sumTo and sumToSig from the interface file.
GHCS=${GHCS:-"ghc-9.10.3 ghc-9.14.1"}
for g in $GHCS
do
  for ext in NoMonoLocalBinds MonoLocalBinds
  do
    d=build/$g-$ext
    mkdir -p $d
    $g -O2 -X$ext -c Repro.hs -odir $d -hidir $d > $d/ghc.log 2>&1 ||
      { echo "$g $ext: compile failed"; continue; }
    $g --show-iface $d/Repro.hi > $d/iface.txt 2>&1
    awk -v g="$g" -v e="$ext" '
      /^  sumTo(Sig)? ::/ { top = $1 }
      / go ::/ { want = 1; next }
      want && /\[/ { want = 0
                 printf "%s %-16s %-8s go: %s\n", g, e, top,
                   ($0 ~ /Inline/ ? "INLINE kept" : "INLINE lost") }' \
      $d/iface.txt
  done
done
