{-# LANGUAGE BangPatterns #-}

-- The join points goA and goB call each other with their arguments in a
-- different order. With the linear register allocator, the hot loop moves
-- the arguments between registers in a cycle at both jumps, and each cycle
-- goes through a stack slot. With -fregs-graph the loop has no stack slot.

import System.Environment (getArgs)

data L = Nil | Cons !Int L

{-# NOINLINE run #-}
run :: Int -> L -> Int -> (L, Int)
run !limit !xs0 !a0 =
    -- The goB entry is not taken at run time (a0 = 0); it determines the
    -- registers that the allocator assigns to the arguments of goB.
    if a0 > 100 then goB a0 xs0 0 else goA xs0 Nil 0 a0

    where

    -- Without NOINLINE GHC inlines goA into goB and the loop has one join
    -- point.
    {-# NOINLINE goA #-}
    goA xs r !a !n =
        case r of
            Nil -> goB a xs n
            Cons y ys -> goA xs ys (a + y) n

    -- The hot path: a1 < limit, then goA with r = Nil, then goB again.
    goB !a xs !n =
        let a1 = a + 2
         in if a1 < limit
            then goA xs Nil a1 (n + 1)
            else case xs of
                Nil -> (xs, n)
                Cons y ys -> goB y ys n

main :: IO ()
main = do
    [s] <- getArgs
    case run (read s) (Cons 1 Nil) 0 of
        (_, n) -> print n
