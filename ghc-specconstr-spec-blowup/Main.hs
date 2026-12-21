-- Run each fold of Repro.hs 5 times and print the shortest time.
module Main (main) where

import Control.Monad (forM, forM_)
import GHC.Clock (getMonotonicTimeNSec)
import System.Environment (getArgs)
import Text.Printf (printf)

import Repro (bench1, bench2, bench3)

main :: IO ()
main = do
    args <- getArgs
    let n = case args of
            [x] -> read x
            _ -> 300
    forM_ [("bench1", bench1), ("bench2", bench2), ("bench3", bench3)]
        $ \(name, f) -> do
            ts <- forM [1 .. 5 :: Int] $ \_ -> do
                t0 <- getMonotonicTimeNSec
                f n
                t1 <- getMonotonicTimeNSec
                return (t1 - t0)
            printf "%s: %.2f ms\n" (name :: String)
                (fromIntegral (minimum ts) / 1e6 :: Double)
