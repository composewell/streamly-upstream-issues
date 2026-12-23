{-# LANGUAGE BangPatterns #-}
-- | Print the shortest time and the allocation of interleaveSum for 2, 3 and
-- 1000 streams, with about a million elements in total.
module Main (main) where

import Control.Monad (forM_, replicateM)
import System.CPUTime (getCPUTime)
import System.Mem (getAllocationCounter)

import Depth (interleaveSum, nesting)

main :: IO ()
main = forM_ [2, 3, 1000] $ \k -> do
    -- The number of elements is k * n ^ nesting.
    let total = 1000000 / fromIntegral k :: Double
        n = round (total ** (1 / fromIntegral nesting))
    rs <- replicateM 11 (run k n)
    let ms = fromIntegral (minimum [t | (t, _, _) <- rs]) / 1e9 :: Double
        mb = minimum [a | (_, a, _) <- rs] `div` 1000000
    putStrLn $ show k ++ " streams: " ++ show ms ++ " ms, "
        ++ show mb ++ " MB allocated, sum "
        ++ show (maximum [r | (_, _, r) <- rs])

    where

    run k n = do
        a0 <- getAllocationCounter
        t0 <- getCPUTime
        !r <- interleaveSum k n
        t1 <- getCPUTime
        a1 <- getAllocationCounter
        return (t1 - t0, a0 - a1, r)
