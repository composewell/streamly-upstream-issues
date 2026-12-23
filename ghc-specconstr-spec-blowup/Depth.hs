-- A fold over interleaved streams, modelled on streamly's altBfsUnfoldEach.
-- The loop keeps the states of the inner streams that are not running in two
-- stacks. The macros LIST, NOSPEC and HAND select the type of the stack, see
-- "A depth limit for one field" in README.md.
{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE CPP #-}
module Depth (interleaveSum) where

import GHC.Exts (SPEC(..))
#ifndef LIST
import GHC.Exts (SpecConstrAnnotation(..))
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

{-# INLINE step #-}
step :: Int -> State Enum' Enum' -> Step (State Enum' Enum') Int
step n (Outer o ls) =
    case enumStep o of
        Yield a o1 -> Skip (Inner o1 (Init a (a + n)) ls)
        Skip o1 -> Skip (Outer o1 ls)
        Stop ->
            case pop ls of
                Nothing -> Stop
                Just (i, ls1) -> Skip (Drain i ls1 empty)
step _ (Inner o i ls) =
    case enumStep i of
        Yield x s -> Yield x (Outer o (push s ls))
        Skip s -> Skip (Inner o s ls)
        Stop -> Skip (Outer o ls)
step _ (Drain i ls rs) =
    case enumStep i of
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

-- | The sum of k interleaved enumerations of n + 1 numbers each.
{-# NOINLINE interleaveSum #-}
interleaveSum :: Int -> Int -> IO Int
interleaveSum k n = go SPEC 0 (Outer (Init 1 k) empty)

    where

    go :: SPEC -> Int -> State Enum' Enum' -> IO Int
    go !_ !acc st =
        case step n st of
            Yield x s -> go SPEC (acc + x) s
            Skip s -> go SPEC acc s
            Stop -> return acc
