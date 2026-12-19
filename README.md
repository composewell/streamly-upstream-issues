# NCG linear register allocator: cyclic register moves go through a stack slot

`Repro.hs` depends only on `base`. Its function `run` is a loop made of two
join points, `goA` and `goB`, that jump to each other. Built with `ghc -O2`
on x86-64, the linear register allocator (the default) assigns the
arguments of the two join points to registers that differ by a cycle, for
example `rax` and `rdi` swapped. At each of the two jumps the generated
code stores one register to a stack slot, moves the other, and loads the
stored value back, although other registers are free. With `-fregs-graph`
the loop has no stack slot.

The same happens with GHC 9.10.3 and GHC 9.14.1, and the code that does it
is unchanged in GHC HEAD (checked 2026-09).

## Reproducing

```
./repro-run.sh ghc ghc-9.14.1
```

The script builds `Repro.hs` with each compiler given, with the default
allocator and with `-fregs-graph`, and with
`-opta-Wa,-mbranches-within-32B-boundaries` (see Timing below). It prints
the mutator time of 2 * 10^8 iterations and the number of instructions in `$wrun` that access `%rsp`;
`$wrun` contains the whole loop. The Core and the assembly of each build are
written to `build/<version>-<allocator>/`.

```
9.10.3   linear  MUT 0.654s, %rsp accesses in $wrun: 4
9.10.3   graph   MUT 0.386s, %rsp accesses in $wrun: 0
9.14.1   linear  MUT 0.798s, %rsp accesses in $wrun: 4
9.14.1   graph   MUT 0.399s, %rsp accesses in $wrun: 0
```

## The loop

The Core of the loop (GHC 9.10.3; 9.14.1 is the same):

```
joinrec {
  $wgoA xs r ww2 ww3
    = case r of {
        Nil -> jump $wgoB ww2 xs ww3;
        Cons bx ys -> jump $wgoA xs ys (+# ww2 bx) ww3
      };
  $wgoB ww2 xs ww3
    = let { a1 = +# ww2 2# } in
      case <# a1 ww of {
        __DEFAULT -> case xs of { ... };
        1# -> jump $wgoA xs Nil a1 (+# ww3 1#)
      }; }
```

The instructions executed on every iteration, with the linear allocator
(GHC 9.14.1; 9.10.3 emits the same instructions at other addresses). They
are the instructions that callgrind counts 2 * 10^6 times on 2 * 10^6
iterations:

```
goA:  mov    %rbx,%rcx              # r: test the tag for Nil
      and    $0x7,%ecx
      cmp    $0x1,%rcx
      je     goA_nil
goB:  lea    0x2(%rdi),%rbx         # a1 = a + 2
      cmp    %r14,%rbx              # a1 < limit
      jl     goB_loop
goA_nil:                            # jump to goB: swap rax and rdi
      mov    %rax,0x40(%rsp)
      mov    %rdi,%rax
      mov    0x40(%rsp),%rdi
      jmp    goB
goB_loop:                           # jump to goA
      lea    0x1(%rax),%rdi         # n + 1
      lea    Nil_closure+1,%rax
      mov    %rax,0x48(%rsp)        # rotate: Nil to rbx, a1 to rax
      mov    %rbx,%rax
      mov    0x48(%rsp),%rbx
      jmp    goA
```

With `-fregs-graph` (GHC 9.10.3):

```
goB:  add    $0x2,%rdi
      cmp    %r14,%rdi
      jl     goB_loop
goB_loop:
      inc    %rcx
      lea    Nil_closure+1,%rax
      jmp    goA
goA:  mov    %rax,%rbx
      and    $0x7,%ebx
      cmp    $0x1,%rbx
      je     goB
```

In the linear build the value `a` passes through `0x40(%rsp)` on every
iteration: `rax` at the entry of `goA`, `rdi` in `goB`, `rbx` after the add
and `rax` again. Each iteration therefore waits for a store-to-load forward.

## Cause

`handleComponent` in `GHC.CmmToAsm.Reg.Linear.JoinToTargets` generates the
fixup code at a jump to a block whose register assignment is already
fixed. For a cyclic set of moves it spills one source register to its
spill slot and reloads it into the destination after the other moves:

```haskell
-- Handle some cyclic moves.
--      This can happen if we have two regs that need to be swapped.
--      ...
--      To avoid needing temp register, we just spill all the source regs, then
--      reaload them into their destination regs.
```

A cycle of register moves could be broken with a free register, or with
`xchg` on x86, without a memory access.

## Effect on a real program

This was found in [streamly](https://github.com/composewell/streamly), in
the tree traversal `wideDfsUnfoldIterate`. After a change that split one
state of the stream into two, its hot loop on a tree that is a long path
became two join points, as in `Repro.hs`. The loop executes 22 instructions
per node before and after the change, and does not allocate. On 2 * 10^7
nodes, with GHC 9.10.3:

| | before the change | after the change | after, `-fregs-graph` |
|---|---|---|---|
| list children | 33 ms | 52 ms | 22 ms |
| two-element unfold | 31 ms | 52 ms | 21 ms |

After the change the loop moves a value that every iteration passes on to
the next through a stack slot twice per iteration. Reordering the fields of
the new state changes the cycle from a swap to a rotation of three
registers, still through a stack slot, and does not change the time.

## A second loop in streamly: BFS with a chunked queue

`bfsUnfoldIterateUnbox`, in streamly-core at commit 5b3aeab22 of the local
branch `tree-traversal-design-docs`, is a breadth first traversal whose
queue of unboxed seeds is a chain of byte arrays. `streamly-bfs/BfsLambda.hs`
runs it on a tree of two paths, in which every node has one child, and
`streamly-bfs/build.sh` builds it with both allocators, using the
streamly-core of `streamly-tree-fusion/tree-fusion-bench`.

For every node, the loop jumps from the code that reads the next seed from
the queue back to the code of the stream of its children. At that jump the
linear allocator rotates seven loop values through a cycle of registers,
with one of them in the stack slot `0x70(%rsp)`. The instructions with the
most samples in `perf record` are in this sequence (9.10.3):

```
add    $0x2,%r9
mov    %r9,0x70(%rsp)
mov    %rax,%r9
mov    %rdi,%rax
mov    %rcx,%rdi
mov    %rbx,%rcx
mov    %rsi,%rbx
mov    %r8,%rsi
mov    0x70(%rsp),%r8
jmp    ...
```

`$wrunChunked`, which contains the whole loop, has 32 instructions that
access `%rsp` with the linear allocator and none with `-fregs-graph`. The
program takes 3.5 ns per node with the linear allocator and 2.85 ns per
node with `-fregs-graph` (minimum of 7 runs of 2 * 10^7 nodes).

In the streamly benchmark suite `Data.Stream.LargeTree` (benchmark
`bfs/unbox`, 10^6 nodes, minimum of two runs, GHC 9.10.3):

| Tree                             | default (linear) | `-fregs-graph` |
|----------------------------------|------------------|----------------|
| complete binary                  | 3.37 ms          | 2.27 ms        |
| two paths                        | 3.48 ms          | 2.35 ms        |
| path with one leaf at each node  | 4.13 ms          | 2.74 ms        |
| path with 10 leaves at each node | 1.02 ms          | 0.69 ms        |
| complete 1000-ary                | 0.67 ms          | 0.66 ms        |

On the 1000-ary tree, the loop reads a seed once for every 1000 children,
so it rarely makes the jump. With a consumer that allocates a heap object
for every element, `-fregs-graph` changes the time by 8 percent or less.

`-fregs-graph` cannot be used as a workaround. In the same build the
traversal that keeps the seeds in one array and copies the array when it is
full (`bfs/unbox-realloc-4k`) takes 1.62 ms against 0.68 ms on the 1000-ary
tree, and 1.55 ms against 0.84 ms on the path with 10 leaves at each node.
In `streamly-bfs`, the function of that traversal, `$wrunRealloc`, has 185
instructions that access `%rsp` with `-fregs-graph` against 114 with the
linear allocator.

## Timing

Minimum and median mutator time of 7 runs of 2 * 10^8 iterations, on an
idle 2-core Xeon Platinum 8259CL (Cascade Lake) VM:

| GHC | linear | `-fregs-graph` |
|---|---|---|
| 9.10.3 | 0.635 s, 0.637 s | 0.387 s, 0.393 s |
| 9.14.1 | 0.772 s, 0.780 s | 0.384 s, 0.389 s |

The linear builds are 1.65 and 2.0 times slower.

Without `-opta-Wa,-mbranches-within-32B-boundaries` the time depends on the
code addresses: builds that execute the same instructions at different
addresses took 0.39 s and 0.77 s (`-fregs-graph`), and 0.64 s and 0.90 s
(linear). On this CPU a jump that crosses or ends at a 32-byte boundary is
slow (the JCC erratum microcode update), and the assembler flag pads the
code to avoid that.
