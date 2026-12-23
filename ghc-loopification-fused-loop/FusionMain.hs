{-# LANGUAGE CPP #-}
module Main (main) where

import Control.Exception (evaluate)
import System.CPUTime (getCPUTime)
import System.Environment (getArgs)
import Data.IORef
import Fusion

-- The consumer of the result: another loop, so "go" is not in a tail position
-- of the enclosing function.
{-# INLINE times #-}
times :: Int -> IO a -> IO ()
times count act = loop count
    where
    loop 0 = return ()
    loop i = do
        r <- act
        _ <- evaluate (r `seq` ())
        loop (i - 1)

{-# NOINLINE run #-}
run :: IORef Int -> Int -> Int -> IO ()
run ref count n = times count $ do
#ifdef START_READ
    lo <- readIORef ref
#else
    lo <- atomicModifyIORef' ref (\x -> (x + 1, 1))
#endif
    let next i = if i > lo + n then Nothing else Just (i, i + 1)
    fold (write n) (unfoldr next lo)

main :: IO ()
main = do
    [count, n] <- map read <$> getArgs
    ref <- newIORef 1
    t0 <- getCPUTime
    run ref count n
    t1 <- getCPUTime
    let us = fromIntegral (t1 - t0) / 1e6 / fromIntegral count :: Double
    putStrLn $ show us ++ " us"
