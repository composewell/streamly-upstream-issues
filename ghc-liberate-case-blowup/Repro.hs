-- Compiling this module with -O2 takes about twice the memory of -O2
-- -fno-liberate-case, and the Core after SpecConstr is several times larger.
-- The fold step is inlined into the fold loop, and the step evaluates lazy
-- values computed from the pattern, which are free variables of the loop.
-- Liberate case copies the loop, and the inner loops of the step in each
-- copy, so that these values are evaluated outside the loop. SpecConstr then
-- specializes every copy for every state constructor.

{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE ExistentialQuantification #-}

module Main (main) where

import Control.Monad (unless)
import Data.Bits (shiftL, shiftR, (.&.), (.|.))
import Data.Word (Word8)
import GHC.Exts (SPEC(..))

-------------------------------------------------------------------------------
-- Stream and Fold types
-------------------------------------------------------------------------------

data Step s a = Yield a s | Skip s | Stop

data Stream m a = forall s. Stream (s -> m (Step s a)) s

data FoldStep s b = Partial !s | Done !b

data Fold m a b =
    forall s. Fold (s -> a -> m (FoldStep s b)) (m (FoldStep s b)) (s -> m b)

{-# INLINE fromList #-}
fromList :: Monad m => [a] -> Stream m a
fromList = Stream step

    where

    step (x:xs) = return $ Yield x xs
    step [] = return Stop

{-# INLINE toList #-}
toList :: Monad m => Fold m a [a]
toList =
    Fold
        (\acc x -> return $ Partial (acc . (x :)))
        (return $ Partial id)
        (\acc -> return $ acc [])

-- The step of the fold is used once, in go, so GHC inlines it into the loop.
-- SPEC makes SpecConstr specialize go for every call pattern.
{-# INLINE [1] fold #-}
fold :: Monad m => Fold m a b -> Stream m a -> m b
fold (Fold fstep begin final) (Stream step state) = do
    res <- begin
    case res of
        Partial fs -> go SPEC fs state
        Done fb -> return fb

    where

    {-# INLINE go #-}
    go !_ !fs st = do
        r <- step st
        case r of
            Yield x s -> do
                res <- fstep fs x
                case res of
                    Done b -> return b
                    Partial fs1 -> go SPEC fs1 s
            Skip s -> go SPEC fs s
            Stop -> final fs

-------------------------------------------------------------------------------
-- A fold with several state constructors and lazy values computed from a
-- pattern
-------------------------------------------------------------------------------

data SeqState acc =
      SeqEmpty !acc
    | SeqSingle !acc !Word8
    | SeqWord !acc !Int !Word
    | SeqWordLoop !acc !Word
    | SeqList !acc !Int ![Word8]
    | SeqListLoop !acc ![Word8]

-- Take elements until the stream ends with the pattern, drop the pattern.
{-# INLINE takeEndBySeq_ #-}
takeEndBySeq_ :: Monad m => [Word8] -> Fold m Word8 b -> Fold m Word8 b
takeEndBySeq_ pat (Fold fstep finitial ffinal) = Fold step initial final

    where

    -- Lazy values computed from the pattern. The step evaluates them, so
    -- they are free variables of the fold loop.
    patLen = length pat
    maxOffset = patLen - 1
    wordMask = (1 `shiftL` (8 * patLen)) - 1 :: Word
    wordPat =
        wordMask .&. foldl (\w x -> w `shiftL` 8 .|. fromIntegral x) 0 pat
    revPat = reverse pat
    patHash = foldl (\h x -> h * 31 + fromIntegral x) 0 revPat :: Int

    -- An inner loop that compares the buffer with the pattern.
    matches buf =
        foldl (\h x -> h * 31 + fromIntegral x) 0 buf == patHash
            && go buf revPat

        where

        go (x:xs) (y:ys) = x == y && go xs ys
        go [] [] = True
        go _ _ = False

    initial = do
        res <- finitial
        return $ case res of
            Partial acc
                | patLen == 0 -> Partial $ SeqEmpty acc
                | patLen == 1 -> Partial $ SeqSingle acc (head pat)
                | patLen <= 8 -> Partial $ SeqWord acc 0 0
                | otherwise -> Partial $ SeqList acc 0 []
            Done b -> Done b

    feed s x k = do
        res <- fstep s x
        case res of
            Partial s1 -> return $ Partial (k s1)
            Done b -> return $ Done b

    -- Feed the oldest buffered element of the word to the inner fold.
    oldest wrd = fromIntegral (wrd `shiftR` (8 * maxOffset)) :: Word8

    step (SeqEmpty s) x = feed s x SeqEmpty
    step (SeqSingle s p) x
        | x == p = Done <$> ffinal s
        | otherwise = feed s x (`SeqSingle` p)
    step (SeqWord s n wrd) x = do
        let wrd1 = (wrd `shiftL` 8) .|. fromIntegral x
        if n < maxOffset
        then return $ Partial $ SeqWord s (n + 1) wrd1
        else if wrd1 .&. wordMask == wordPat
        then Done <$> ffinal s
        else return $ Partial $ SeqWordLoop s wrd1
    step (SeqWordLoop s wrd) x = do
        let wrd1 = (wrd `shiftL` 8) .|. fromIntegral x
        res <- fstep s (oldest wrd)
        case res of
            Partial s1
                | wrd1 .&. wordMask == wordPat -> Done <$> ffinal s1
                | otherwise -> return $ Partial $ SeqWordLoop s1 wrd1
            Done b -> return $ Done b
    step (SeqList s n buf) x = do
        let buf1 = x : buf
        if n < maxOffset
        then return $ Partial $ SeqList s (n + 1) buf1
        else if matches buf1
        then Done <$> ffinal s
        else return $ Partial $ SeqListLoop s buf1
    step (SeqListLoop s buf) x = do
        let buf1 = x : init buf
        res <- fstep s (last buf)
        case res of
            Partial s1
                | matches buf1 -> Done <$> ffinal s1
                | otherwise -> return $ Partial $ SeqListLoop s1 buf1
            Done b -> return $ Done b

    -- Feed the buffered elements to the inner fold at the end of the input.
    flush s [] = ffinal s
    flush s (x:xs) = do
        res <- fstep s x
        case res of
            Partial s1 -> flush s1 xs
            Done b -> return b

    final (SeqEmpty s) = ffinal s
    final (SeqSingle s _) = ffinal s
    final (SeqWord s n wrd) =
        flush s [fromIntegral (wrd `shiftR` (8 * i)) | i <- [n, n - 1 .. 0]]
    final (SeqWordLoop s wrd) =
        flush s
            [ fromIntegral (wrd `shiftR` (8 * i))
            | i <- [maxOffset, maxOffset - 1 .. 0]
            ]
    final (SeqList s _ buf) = flush s (reverse buf)
    final (SeqListLoop s buf) = flush s (reverse buf)

-------------------------------------------------------------------------------
-- Several folds with constant patterns in one function
-------------------------------------------------------------------------------

-- Stands for building an array from a list. GHC does not evaluate it at
-- compile time, so the values computed from the pattern stay thunks.
{-# NOINLINE pattern #-}
pattern :: [Word8] -> [Word8]
pattern = id

check :: [Word8] -> [Word8] -> IO ()
check r expected = unless (r == expected) $ error (show (r, expected))

-- The patterns depend on the argument, so the values computed from them are
-- local thunks, free variables of the fold loop.
{-# NOINLINE tests #-}
tests :: Word8 -> IO ()
tests k = do
    r1 <- fold (takeEndBySeq_ (pattern [k, 2]) toList)
        (fromList [255, 3, 4])
    check r1 [255, 3, 4]
    r2 <- fold (takeEndBySeq_ (pattern [k, 2]) toList)
        (fromList [255, 128, 127, 1, 2, 5])
    check r2 [255, 128, 127]
    r3 <- fold (takeEndBySeq_ (pattern [k + 6, 8]) toList)
        (fromList [200, 255, 7, 8, 5])
    check r3 [200, 255]
    r4 <- fold (takeEndBySeq_ (pattern [k, 2, 3]) toList)
        (fromList [9, 1, 2, 3])
    check r4 [9]
    r5 <- fold (takeEndBySeq_ (pattern [k, 5]) toList) (fromList [4, 1, 5, 6])
    check r5 [4]
    r6 <- fold (takeEndBySeq_ (pattern [k, 7]) toList) (fromList [3, 1, 7])
    check r6 [3]

main :: IO ()
main = tests 1
