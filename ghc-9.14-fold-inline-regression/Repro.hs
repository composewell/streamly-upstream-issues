-- GHC 9.14.1 allocates 80 bytes per input in the fold loop of
-- lastOf1, GHC 9.10.3 allocates nothing. Build with -O2.
--
-- With -DSATURATE_MIN neither version allocates. The only difference is how
-- the offset counter in the ring fold step is saturated (see "step" in
-- ringOf). Removing MonoLocalBinds also makes the allocation go away.

{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE CPP #-}
{-# LANGUAGE MonoLocalBinds #-}
{-# LANGUAGE ExistentialQuantification #-}
{-# LANGUAGE MagicHash #-}
{-# LANGUAGE UnboxedTuples #-}

import Control.Monad (forM_, when, (>=>))
import GHC.Exts
    (Int(..), MutableByteArray#, RealWorld, newByteArray#, writeIntArray#
    , uncheckedIShiftRA#)
import GHC.IO (IO(..))
import GHC.Stats (getRTSStats, RTSStats(..))
import System.Environment (getArgs)

data Either' a b = Left' !a | Right' !b

data Tuple3' a b c = Tuple3' !a !b !c

data MutByteArray = MutByteArray (MutableByteArray# RealWorld)

data RingArray = RingArray !MutByteArray !Int !Int

data FoldStep s b = Partial !s | Done !b

data Fold m a b =
    forall s. Fold
        (s -> a -> m (FoldStep s b))
        (m (FoldStep s b))
        (s -> m b)

data StreamStep s a = Yield a s | Stop

data Stream m a = forall s. UnStream (s -> m (StreamStep s a)) s

{-# INLINE newBytes #-}
newBytes :: Int -> IO MutByteArray
newBytes (I# n) = IO $ \s ->
    case newByteArray# n s of
        (# s1, arr #) -> (# s1, MutByteArray arr #)

{-# INLINE pokeInt #-}
pokeInt :: Int -> MutByteArray -> Int -> IO ()
pokeInt (I# i) (MutByteArray arr) (I# x) = IO $ \s ->
    case writeIntArray# arr (uncheckedIShiftRA# i 3#) x s of
        s1 -> (# s1, () #)

{-# INLINE first #-}
first :: (s -> s1) -> FoldStep s b -> FoldStep s1 b
first f (Partial s) = Partial (f s)
first _ (Done b) = Done b

{-# INLINE ifThen #-}
ifThen :: Monad m => m Bool -> Fold m a b -> Fold m a b -> Fold m a b
ifThen predicate
    (Fold step1 initial1 final1)
    (Fold step2 initial2 final2)
    = Fold step initial final

    where

    initial = do
        r <- predicate
        if r
        then first Left' <$> initial1
        else first Right' <$> initial2

    step (Left' s) x = first Left' <$> step1 s x
    step (Right' s) x = first Right' <$> step2 s x

    final (Left' s) = final1 s
    final (Right' s) = final2 s

{-# INLINE fromPure #-}
fromPure :: Applicative m => b -> Fold m a b
fromPure b = Fold undefined (pure $ Done b) pure

{-# INLINE mapMStep #-}
mapMStep :: Applicative m => (a -> m b) -> FoldStep s a -> m (FoldStep s b)
mapMStep _ (Partial s) = pure (Partial s)
mapMStep f (Done b) = Done <$> f b

{-# INLINE rmapM #-}
rmapM :: Monad m => (b -> m c) -> Fold m a b -> Fold m a c
rmapM f (Fold step initial final) =
    Fold step1 initial1 (final >=> f)

    where

    initial1 = initial >>= mapMStep f
    step1 s a = step s a >>= mapMStep f

{-# INLINE ringReplace #-}
ringReplace :: RingArray -> Int -> IO RingArray
ringReplace (RingArray mba rs rh) newVal = do
    when (rs /= 0) $ pokeInt rh mba newVal
    let rh1 = rh + 8
    pure $ RingArray mba rs (if rh1 >= rs then 0 else rh1)

{-# INLINE ringOf #-}
ringOf :: Int -> Fold IO Int RingArray
ringOf n = Fold step initial extract

    where

    rSize = n * 8

    initial = do
        mba <- newBytes rSize
        return $ Partial $ Tuple3' mba 0 0

    step (Tuple3' mba rh offset) a = do
        RingArray _ _ rh1 <- ringReplace (RingArray mba rSize rh) a
#ifdef SATURATE_MIN
        let offset1 = min (offset + 8) rSize
#else
        let offset1 = if offset < rSize then offset + 8 else offset
#endif
        return $ Partial $ Tuple3' mba rh1 offset1

    extract (Tuple3' mba rh offset) = pure $ RingArray mba offset rh

{-# INLINE foldBreakEither #-}
foldBreakEither :: Monad m =>
    Fold m a b -> Stream m a -> m (Either (Fold m a b) b)
foldBreakEither (Fold fstep begin final) (UnStream step state) = do
    res <- begin
    case res of
        Partial fs -> go fs state
        Done fb -> return $! Right fb

    where

    {-# INLINE go #-}
    go !fs st = do
        r <- step st
        case r of
            Yield x s -> do
                res <- fstep fs x
                case res of
                    Done b -> return $! Right b
                    Partial fs1 -> go fs1 s
            Stop ->
                let f = Fold fstep (return $ Partial fs) final
                 in return $! Left f

{-# INLINE fold #-}
fold :: Monad m => Fold m a b -> Stream m a -> m b
fold fld strm = do
    r <- foldBreakEither fld strm
    case r of
        Right b -> return b
        Left (Fold _ initial final) -> do
            res <- initial
            case res of
                Done _ -> error "fold: unreachable state"
                Partial s -> final s

{-# INLINE lastOf #-}
lastOf :: Int -> Fold IO Int Int
lastOf n =
    ifThen (pure (n <= 0)) (fromPure 0)
        (rmapM (\(RingArray _ len _) -> pure len) (ringOf n))

-- | Ints from start to start + count.
{-# INLINE source #-}
source :: Int -> Int -> Stream IO Int
source count start = UnStream step start
    where
    step cnt =
        if cnt > start + count
        then return Stop
        else return (Yield cnt (cnt + 1))

{-# NOINLINE lastOf1 #-}
lastOf1 :: Int -> IO Int
lastOf1 n = fold (lastOf 1) (source 100000 n)

main :: IO ()
main = do
    args <- getArgs
    let iters = case args of
            [x] -> read x
            _ -> 50 :: Int
    _ <- lastOf1 0
    s0 <- getRTSStats
    forM_ [1 .. iters] $ \i -> lastOf1 i >>= \r -> r `seq` return ()
    s1 <- getRTSStats
    let alloc = allocated_bytes s1 - allocated_bytes s0
    putStrLn $ "allocated bytes per run: " ++ show (alloc `div` fromIntegral iters)
