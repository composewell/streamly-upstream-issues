{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE CPP #-}
{-# LANGUAGE MagicHash #-}
{-# LANGUAGE UnboxedTuples #-}
module Main (main) where

import Data.IORef
import GHC.Exts
import GHC.IO (IO(..))
import System.CPUTime (getCPUTime)
import System.Environment (getArgs)

data Buf = Buf (MutableByteArray# RealWorld)
-- Two constructors, so that GHC does not return the result unboxed.
data Arr = Empty | Arr Buf !Int !Int

new, newPinned :: Int -> IO Buf
new (I# n) = IO $ \s ->
    case newByteArray# n s of (# s1, a #) -> (# s1, Buf a #)
newPinned (I# n) = IO $ \s ->
    case newPinnedByteArray# n s of (# s1, a #) -> (# s1, Buf a #)

poke :: Buf -> Int -> Int -> IO ()
poke (Buf a) (I# i) (I# x) =
    IO $ \s -> case writeIntArray# a i x s of s1 -> (# s1, () #)

-- Write lo, lo + 1 .. hi to an array of size n. The loop is called from two
-- places that are not tail calls, so it cannot be a join point.
{-# NOINLINE fill #-}
fill :: IORef Arr -> IORef Arr -> Int -> Int -> Int -> IO ()
fill ref1 ref2 lo hi n
    | n > 400 = do
        a <- newPinned (n * 8)
        r <- go hi n a 0 lo
        writeIORef ref1 r
    | otherwise = do
        a <- new (n * 8)
        r <- go hi n a 0 lo
        writeIORef ref2 r

    where

#ifndef LOOPIFIED
    go :: Int -> Int -> Buf -> Int -> Int -> IO Arr
    go _ _ !a !i !x | x > hi = return (if i == 0 then Empty else Arr a 0 i)
                    | otherwise = do
        poke a i x
        if i + 1 < n
        then go hi n a (i + 1) (x + 1)
        else return (Arr a 0 (i + 1))
#else
    -- The same loop, loopified by hand: the self-recursion is a local loop.
    go :: Int -> Int -> Buf -> Int -> Int -> IO Arr
    go !hi1 !n1 !a0 !i0 !x0 = loop a0 i0 x0
        where
        loop !a !i !x
            | x > hi1 = return (if i == 0 then Empty else Arr a 0 i)
            | otherwise = do
                poke a i x
                if i + 1 < n1
                then loop a (i + 1) (x + 1)
                else return (Arr a 0 (i + 1))
#endif

main :: IO ()
main = do
    [count, n] <- map read <$> getArgs
    a <- new 8
    r1 <- newIORef (Arr a 0 0)
    r2 <- newIORef (Arr a 0 0)
    t0 <- getCPUTime
    let loop :: Int -> IO ()
        loop 0 = return ()
        loop k = fill r1 r2 1 (n + 1) n >> loop (k - 1)
    loop count
    t1 <- getCPUTime
    let us = fromIntegral (t1 - t0) / 1e6 / fromIntegral count :: Double
    putStrLn $ show us ++ " us"
