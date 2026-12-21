-- The INLINE pragma of the local function go is missing from the unfolding
-- of sumTo in the interface file when the module uses NoMonoLocalBinds (the
-- default with Haskell2010) and go has no type signature.
{-# LANGUAGE BangPatterns #-}
module Repro (sumTo, sumToSig) where

{-# INLINE sumTo #-}
sumTo :: (Int -> Int) -> Int -> Int
sumTo f n = go 0 0

    where

    {-# INLINE go #-}
    go !acc !i
        | i > n = acc
        | otherwise = go (acc + f i) (i + 1)

-- The same with a type signature on go: the pragma is kept.
{-# INLINE sumToSig #-}
sumToSig :: (Int -> Int) -> Int -> Int
sumToSig f n = go 0 0

    where

    {-# INLINE go #-}
    go :: Int -> Int -> Int
    go !acc !i
        | i > n = acc
        | otherwise = go (acc + f i) (i + 1)
