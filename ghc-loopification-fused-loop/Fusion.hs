{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE CPP #-}
{-# LANGUAGE ExistentialQuantification #-}
{-# LANGUAGE MagicHash #-}
{-# LANGUAGE MonoLocalBinds #-}
{-# LANGUAGE UnboxedTuples #-}
-- | A minimal stream fusion library, with a fold that writes to an array.
module Fusion where

import GHC.Exts
import GHC.IO (IO(..))
import Control.Monad.IO.Class (MonadIO(..))

data Step s a = Yield a s | Stop
data Stream m a = forall s. Stream (s -> m (Step s a)) s

data FStep s b = Partial !s | Done !b
data Fold m a b =
    forall s. Fold (s -> a -> m (FStep s b)) (m (FStep s b)) (s -> m b)

-- Two constructors, so that GHC does not return the result unboxed.
data Arr = Empty | Arr (MutableByteArray# RealWorld) Int#
data T2 s = T2 !Int !s

{-# INLINE [1] unfoldr #-}
unfoldr :: Monad m => (s -> Maybe (a, s)) -> s -> Stream m a
unfoldr f = Stream step
    where
    {-# INLINE [0] step #-}
    step s = return $ case f s of
        Just (a, s1) -> Yield a s1
        Nothing -> Stop

-- The loop "go" becomes a join point only if START_READ is defined.
{-# INLINE [1] fold #-}
fold :: Monad m => Fold m a b -> Stream m a -> m b
fold (Fold fstep begin final) (Stream step state) = do
    res <- begin
    case res of
        Partial fs -> go fs state
        Done b -> return b
    where
    go !fs st = do
        r <- step st
        case r of
            Yield x s -> do
                res <- fstep fs x
                case res of
                    Done b -> return b
                    Partial fs1 -> go fs1 s
            Stop -> final fs

-- An allocation with two branches.
{-# INLINE new #-}
new :: Int -> IO Arr
new n
    | bytes > 3276 = IO $ \s ->
        case newPinnedByteArray# b s of (# s1, a #) -> (# s1, Arr a 0# #)
    | otherwise = IO $ \s ->
        case newByteArray# b s of (# s1, a #) -> (# s1, Arr a 0# #)
    where
    !bytes@(I# b) = n * 8

{-# INLINE newM #-}
newM :: MonadIO m => Int -> m Arr
newM n = liftIO (new n)

{-# INLINE [1] unsafeWrite #-}
unsafeWrite :: MonadIO m => (Int -> m Arr) -> Int -> Fold m Int Arr
unsafeWrite alloc n = Fold step (Partial <$> alloc (max n 0)) return
    where
    step Empty _ = return (Done Empty)
    step (Arr a i) (I# x) = liftIO $ IO $ \s ->
        case writeWord8ArrayAsInt# a i x s of
            s1 -> (# s1, Partial (Arr a (i +# 8#)) #)

{-# INLINE takeF #-}
takeF :: Monad m => Int -> Fold m a b -> Fold m a b
takeF n (Fold fstep begin final) = Fold step (begin >>= next (-1)) done
    where
    {-# INLINE next #-}
    next i res = case res of
        Partial s
            | i + 1 < n -> return (Partial (T2 (i + 1) s))
            | otherwise -> Done <$> final s
        Done b -> return (Done b)
    step (T2 i r) a = fstep r a >>= next i
    done (T2 _ r) = final r

{-# INLINE [1] write #-}
write :: Int -> Fold IO Int Arr
write n = takeF n (unsafeWrite newM n)
