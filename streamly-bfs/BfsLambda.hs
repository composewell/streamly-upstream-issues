-- The chunked unboxed BFS of streamly's LargeTree on the lambda tree of the
-- benchmarks: the root has the children 1 and 2, and node n > 0 has the
-- single child n + 2 if n < size. Run as: bfs-lambda <chunked|realloc> size
module Main (main) where

import Control.Monad (when)
import System.Environment (getArgs)

import qualified Streamly.Internal.Data.Fold as Fold
import qualified Streamly.Internal.Data.Stream as Stream
import qualified Streamly.Internal.Data.Unfold as Unfold

{-# NOINLINE consume #-}
consume :: Int -> IO ()
consume x =
    when (x == minBound) $ errorWithoutStackTrace "consume: unexpected sum"

{-# NOINLINE runChunked #-}
runChunked :: Int -> IO ()
runChunked size =
    Stream.fold (Fold.foldl' (+) 0)
        (Stream.bfsUnfoldIterateUnbox seed unf (Stream.fromPure 0))
        >>= consume

    where

    seed n = if n < size then Just n else Nothing
    range 0 = (1, 2)
    range n = (n + 2, n + 2)
    unf = Unfold.lmap range Unfold.enumerateFromToNum

{-# NOINLINE runRealloc #-}
runRealloc :: Int -> IO ()
runRealloc size =
    Stream.fold (Fold.foldl' (+) 0)
        (Stream.bfsUnfoldIterateUnboxRealloc seed unf (Stream.fromPure 0))
        >>= consume

    where

    seed n = if n < size then Just n else Nothing
    range 0 = (1, 2)
    range n = (n + 2, n + 2)
    unf = Unfold.lmap range Unfold.enumerateFromToNum

main :: IO ()
main = do
    [which, n] <- getArgs
    let size = read n
        run = if which == "chunked" then runChunked else runRealloc
    mapM_ (const (run size)) [1 .. 20 :: Int]
