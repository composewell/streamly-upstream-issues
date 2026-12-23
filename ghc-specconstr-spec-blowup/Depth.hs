-- A fold over interleaved streams, modelled on streamly's altBfsUnfoldEach.
-- The loop keeps the states of the inner streams that are not running in two
-- stacks. The macros LIST, NOSPEC and HAND select the type of the stack, and
-- the macro NEST (1, 2 or 3) is the number of nested interleavings, see
-- "A depth limit for one field" in README.md.
{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE CPP #-}
module Depth (interleaveSum, nesting) where

import GHC.Exts (SPEC(..))
#ifndef LIST
import GHC.Exts (SpecConstrAnnotation(..))
#endif

#ifndef NEST
#define NEST 1
#endif

------------------------------------------------------------------------------
-- The stack of inner states
------------------------------------------------------------------------------

#ifndef LIST
{-# ANN type NoSpec NoSpecConstr #-}
newtype NoSpec a = NoSpec a
#endif

{-# INLINE empty #-}
{-# INLINE push #-}
{-# INLINE pop #-}
empty :: Stack a
push :: a -> Stack a -> Stack a
pop :: Stack a -> Maybe (a, Stack a)

#if defined(LIST)
type Stack a = [a]

empty = []

push = (:)

pop [] = Nothing
pop (x : xs) = Just (x, xs)
#elif defined(NOSPEC)
type Stack a = NoSpec [a]

empty = NoSpec []

push x (NoSpec xs) = NoSpec (x : xs)

pop (NoSpec []) = Nothing
pop (NoSpec (x : xs)) = Just (x, NoSpec xs)
#else
-- SpecConstr can specialize the loop for stacks of up to one element. The list
-- in More is never empty.
data Stack a = Nil | One a | More a (NoSpec [a])

empty = Nil

push x Nil = One x
push x (One y) = More x (NoSpec [y])
push x (More y (NoSpec ys)) = More x (NoSpec (y : ys))

pop Nil = Nothing
pop (One x) = Just (x, Nil)
pop (More x (NoSpec xs)) =
    case xs of
        [] -> Just (x, Nil)
        [y] -> Just (x, One y)
        y : ys -> Just (x, More y (NoSpec ys))
#endif

------------------------------------------------------------------------------
-- Interleaved enumerations
------------------------------------------------------------------------------

data Step s a = Yield a s | Skip s | Stop

data Enum' = Init Int Int | Next !Int !Int | End

{-# INLINE enumStep #-}
enumStep :: Enum' -> Step Enum' Int
enumStep (Init from to)
    | from > to = Stop
    | from == to = Yield from End
    | otherwise = Skip (Next from (to - 1))
enumStep (Next x toMinus)
    | x <= toMinus = Yield x (Next (x + 1) toMinus)
    | otherwise = Yield x End
enumStep End = Stop

data State o i =
      Outer o (Stack i)
    | Inner o i (Stack i)
    -- The streams yet to run in this round, and those that have run.
    | Drain i (Stack i) (Stack i)

-- | The step of the interleaved streams, from the step of the outer stream,
-- the function that starts an inner stream, and the step of the inner streams.
{-# INLINE interleave #-}
interleave ::
    (o -> Step o a) -> (a -> i) -> (i -> Step i b)
    -> State o i -> Step (State o i) b
interleave ostep inject _ (Outer o ls) =
    case ostep o of
        Yield a o1 -> Skip (Inner o1 (inject a) ls)
        Skip o1 -> Skip (Outer o1 ls)
        Stop ->
            case pop ls of
                Nothing -> Stop
                Just (i, ls1) -> Skip (Drain i ls1 empty)
interleave _ _ istep (Inner o i ls) =
    case istep i of
        Yield x s -> Yield x (Outer o (push s ls))
        Skip s -> Skip (Inner o s ls)
        Stop -> Skip (Outer o ls)
interleave _ _ istep (Drain i ls rs) =
    case istep i of
        Yield x s ->
            Yield x $
                case pop ls of
                    Just (l, ls1) -> Drain l ls1 (push s rs)
                    Nothing -> Drain s rs empty
        Skip s -> Skip (Drain s ls rs)
        Stop ->
            case pop ls of
                Just (l, ls1) -> Skip (Drain l ls1 rs)
                Nothing ->
                    case pop rs of
                        Just (l, rs1) -> Skip (Drain l rs1 empty)
                        Nothing -> Stop

------------------------------------------------------------------------------
-- The nesting
------------------------------------------------------------------------------

-- | An enumeration that also carries the element of the outer stream.
data Carry a = Carry a Enum'

{-# INLINE carryStep #-}
carryStep :: Carry a -> Step (Carry a) (a, Int)
carryStep (Carry a e) =
    case enumStep e of
        Yield x e1 -> Yield (a, x) (Carry a e1)
        Skip e1 -> Skip (Carry a e1)
        Stop -> Stop

-- | Pair each element of a stream with the numbers from 1 to n, and interleave
-- the streams of pairs. With nested uses, the elements are nested pairs, as in
-- a search for the solutions of an equation.
{-# INLINE expand #-}
expand ::
    Int -> (o -> Step o a)
    -> State o (Carry a) -> Step (State o (Carry a)) (a, Int)
expand n ostep = interleave ostep (\a -> Carry a (Init 1 n)) carryStep

#if NEST == 1
type Elem = (Int, Int)
type Nested = State Enum' (Carry Int)

{-# INLINE start #-}
start :: Enum' -> Nested
start o = Outer o empty

{-# INLINE step #-}
step :: Int -> Nested -> Step Nested Elem
step n = expand n enumStep

{-# INLINE total #-}
total :: Elem -> Int
total (a, b) = a + b
#elif NEST == 2
type Elem = ((Int, Int), Int)
type Nested = State (State Enum' (Carry Int)) (Carry (Int, Int))

{-# INLINE start #-}
start :: Enum' -> Nested
start o = Outer (Outer o empty) empty

{-# INLINE step #-}
step :: Int -> Nested -> Step Nested Elem
step n = expand n (expand n enumStep)

{-# INLINE total #-}
total :: Elem -> Int
total ((a, b), c) = a + b + c
#else
type Elem = (((Int, Int), Int), Int)
type Nested =
    State
        (State (State Enum' (Carry Int)) (Carry (Int, Int)))
        (Carry ((Int, Int), Int))

{-# INLINE start #-}
start :: Enum' -> Nested
start o = Outer (Outer (Outer o empty) empty) empty

{-# INLINE step #-}
step :: Int -> Nested -> Step Nested Elem
step n = expand n (expand n (expand n enumStep))

{-# INLINE total #-}
total :: Elem -> Int
total (((a, b), c), d) = a + b + c + d
#endif

-- | The number of nested uses of 'interleave'.
nesting :: Int
nesting = NEST

-- | The sum of all the numbers in the interleaved pairs. Start with the
-- numbers from 1 to k, and 'expand' them as many times as 'nesting'.
{-# NOINLINE interleaveSum #-}
interleaveSum :: Int -> Int -> IO Int
interleaveSum k n = go SPEC 0 (start (Init 1 k))

    where

    go :: SPEC -> Int -> Nested -> IO Int
    go !_ !acc st =
        case step n st of
            Yield x s -> go SPEC (acc + total x) s
            Skip s -> go SPEC acc s
            Stop -> return acc
