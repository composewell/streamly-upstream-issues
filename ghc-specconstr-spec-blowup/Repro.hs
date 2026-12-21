-- Folds over nested streams, modelled on streamly's Unfold.cross,
-- Unfold.fairCross, Unfold.interleave, Stream.fairUnfoldEach and
-- Stream.fold, whose loop takes a SPEC argument. SpecConstr creates many
-- specializations of the fused loops. CASE selects the folds in the module,
-- see README.md.
{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE CPP #-}
{-# LANGUAGE ExistentialQuantification #-}
module Repro (bench1, bench2, bench3) where

import GHC.Exts (SPEC(..))

-- With -DNOSPEC the loop passes () instead of SPEC.
#ifdef NOSPEC
#define SPEC_ARG ()
#else
#define SPEC_ARG SPEC
#endif
import Prelude hiding (enumFromTo, mapM)

------------------------------------------------------------------------------
-- Streams, unfolds and folds
------------------------------------------------------------------------------

data Step s a = Yield a s | Skip s | Stop

data Stream m a = forall s. Stream (s -> m (Step s a)) s

data Unfold m a b = forall s. Unfold (s -> m (Step s b)) (a -> m s)

data FStep s b = Partial s | Done b

data Fold m a b = forall s. Fold (s -> a -> m (FStep s b)) (m (FStep s b))

-- A direct loop, as streamly's Stream.fold. The loop go has no INLINE
-- pragma, which is how users get it (the pragma is lost in the unfolding).
{-# INLINE [1] fold #-}
fold :: Monad m => Fold m a b -> Stream m a -> m b
fold (Fold fstep begin) (Stream step state) = do
    res <- begin
    case res of
        Partial fs -> go SPEC_ARG fs state
        Done b -> return b

    where

    go !_ !fs st = do
        r <- step st
        case r of
            Yield x s -> do
                res <- fstep fs x
                case res of
                    Done b -> return b
                    Partial fs1 -> go SPEC_ARG fs1 s
            Skip s -> go SPEC_ARG fs s
            Stop -> return undefined

data Tuple' a b = Tuple' !a !b

-- Fold.take n Fold.drain
{-# INLINE [1] takeDrain #-}
takeDrain :: Monad m => Int -> Fold m a ()
takeDrain n = Fold step initial

    where

    initial = return $ if n <= 0 then Done () else Partial (Tuple' 0 ())

    {-# INLINE [0] step #-}
    step (Tuple' i ()) _ =
        let i1 = i + 1
         in return $ if i1 < n then Partial (Tuple' i1 ()) else Done ()

{-# INLINE [1] unfold #-}
unfold :: Monad m => Unfold m a b -> a -> Stream m b
unfold (Unfold ustep inject) seed = Stream step Nothing

    where

    {-# INLINE [0] step #-}
    step Nothing = Skip . Just <$> inject seed
    step (Just st) = do
        r <- ustep st
        return $ case r of
            Yield x s -> Yield x (Just s)
            Skip s -> Skip (Just s)
            Stop -> Stop

{-# INLINE [1] mapM #-}
mapM :: Monad m => (a -> m b) -> Stream m a -> Stream m b
mapM f (Stream step state) = Stream step1 state

    where

    {-# INLINE [0] step1 #-}
    step1 st = do
        r <- step st
        case r of
            Yield x s -> f x >>= \a -> return $ Yield a s
            Skip s -> return $ Skip s
            Stop -> return Stop

{-# INLINE [1] catMaybes #-}
catMaybes :: Monad m => Stream m (Maybe a) -> Stream m a
catMaybes (Stream step state) = Stream step1 state

    where

    {-# INLINE [0] step1 #-}
    step1 st = do
        r <- step st
        return $ case r of
            Yield (Just x) s -> Yield x s
            Yield Nothing s -> Skip s
            Skip s -> Skip s
            Stop -> Stop

------------------------------------------------------------------------------
-- Unfolds
------------------------------------------------------------------------------

data EnumToState a =
      EnumToInit a a
    | EnumToYield !a !a
    | EnumToStop

{-# INLINE [0] enumFromToStep #-}
enumFromToStep ::
    Applicative m => EnumToState Int -> m (Step (EnumToState Int) Int)
enumFromToStep (EnumToInit from to) =
    pure $
        if to <= from
        then if to < from then Stop else Yield from EnumToStop
        else
            let !next = from + 1
             in if next > to
                then Yield from EnumToStop
                else Skip $ EnumToYield from (to - 1)
enumFromToStep (EnumToYield x toMinus) =
    pure $
        if x <= toMinus
        then Yield x (EnumToYield (x + 1) toMinus)
        else Yield x EnumToStop
enumFromToStep EnumToStop = pure Stop

{-# INLINE [0] enumDownFromToStep #-}
enumDownFromToStep ::
    Applicative m => EnumToState Int -> m (Step (EnumToState Int) Int)
enumDownFromToStep (EnumToInit from to) =
    pure $
        if to >= from
        then if to > from then Stop else Yield from EnumToStop
        else
            let !toPlus = to + 1
             in if toPlus > from
                then Yield from EnumToStop
                else Skip $ EnumToYield from toPlus
enumDownFromToStep (EnumToYield x toPlus) =
    pure $
        if x >= toPlus
        then Yield x (EnumToYield (x - 1) toPlus)
        else Yield x EnumToStop
enumDownFromToStep EnumToStop = pure Stop

{-# INLINE [1] enumFromTo #-}
enumFromTo :: Monad m => Unfold m (Int, Int) Int
enumFromTo = Unfold enumFromToStep (\(from, to) -> pure (EnumToInit from to))

{-# INLINE [1] enumDownFromTo #-}
enumDownFromTo :: Monad m => Unfold m (Int, Int) Int
enumDownFromTo =
    Unfold enumDownFromToStep (\(from, to) -> pure (EnumToInit from to))

{-# INLINE [1] enumFromToS #-}
enumFromToS :: Monad m => Int -> Int -> Stream m Int
enumFromToS from to = Stream enumFromToStep (EnumToInit from to)

{-# INLINE [1] enumDownFromToS #-}
enumDownFromToS :: Monad m => Int -> Int -> Stream m Int
enumDownFromToS from to = Stream enumDownFromToStep (EnumToInit from to)

{-# INLINE [1] lmap #-}
lmap :: (a -> b) -> Unfold m b c -> Unfold m a c
lmap f (Unfold step inject) = Unfold step (inject . f)

{-# INLINE [1] carryInput #-}
carryInput :: Functor m => Unfold m a b -> Unfold m a (a, b)
carryInput (Unfold step inject) = Unfold step1 (\a -> (,) a <$> inject a)

    where

    {-# INLINE [0] step1 #-}
    step1 (a, st) = fmap f (step st)

        where

        f (Yield x s) = Yield (a, x) (a, s)
        f (Skip s) = Skip (a, s)
        f Stop = Stop

{-# INLINE [1] supply #-}
supply :: a -> Unfold m a b -> Unfold m () b
supply a (Unfold step inject) = Unfold step (\_ -> inject a)

data InterleaveState s1 s2 =
      InterleaveFirst s1 s2
    | InterleaveSecond s1 s2
    | InterleaveSecondOnly s2
    | InterleaveFirstOnly s1

{-# INLINE [0] interleaveStep #-}
interleaveStep :: Monad m =>
       (s1 -> m (Step s1 c))
    -> (s2 -> m (Step s2 c))
    -> InterleaveState s1 s2
    -> m (Step (InterleaveState s1 s2) c)
interleaveStep step1 step2 (InterleaveFirst st1 st2) = do
    r <- step1 st1
    return $ case r of
        Yield a s -> Yield a (InterleaveSecond s st2)
        Skip s -> Skip (InterleaveFirst s st2)
        Stop -> Skip (InterleaveSecondOnly st2)
interleaveStep step1 step2 (InterleaveSecond st1 st2) = do
    r <- step2 st2
    return $ case r of
        Yield a s -> Yield a (InterleaveFirst st1 s)
        Skip s -> Skip (InterleaveSecond st1 s)
        Stop -> Skip (InterleaveFirstOnly st1)
interleaveStep step1 step2 (InterleaveFirstOnly st1) = do
    r <- step1 st1
    return $ case r of
        Yield a s -> Yield a (InterleaveFirstOnly s)
        Skip s -> Skip (InterleaveFirstOnly s)
        Stop -> Stop
interleaveStep step1 step2 (InterleaveSecondOnly st2) = do
    r <- step2 st2
    return $ case r of
        Yield a s -> Yield a (InterleaveSecondOnly s)
        Skip s -> Skip (InterleaveSecondOnly s)
        Stop -> Stop

{-# INLINE [1] interleave #-}
interleave :: Monad m => Unfold m a c -> Unfold m b c -> Unfold m (a, b) c
interleave (Unfold step1 inject1) (Unfold step2 inject2) =
    Unfold (interleaveStep step1 step2) inject

    where

    inject (a, b) = do
        s1 <- inject1 a
        s2 <- inject2 b
        return (InterleaveFirst s1 s2)

data CrossState x s1 s2 b =
      CrossOuter x s1
    | CrossInner x b s1 s2

{-# INLINE [1] cross #-}
cross :: Monad m => Unfold m a b -> Unfold m a c -> Unfold m a (b, c)
cross (Unfold step1 inject1) (Unfold step2 inject2) = Unfold step inject

    where

    inject a = CrossOuter a <$> inject1 a

    {-# INLINE [0] step #-}
    step (CrossOuter seed st) = do
        r <- step1 st
        case r of
            Yield b s -> do
                s2 <- inject2 seed
                return $ Skip (CrossInner seed b s s2)
            Skip s -> return $ Skip (CrossOuter seed s)
            Stop -> return Stop
    step (CrossInner seed b os st) = do
        r <- step2 st
        return $ case r of
            Yield c s -> Yield (b, c) (CrossInner seed b os s)
            Skip s -> Skip (CrossInner seed b os s)
            Stop -> Skip (CrossOuter seed os)

data FairCrossState x s1 i =
      FairCrossInit x s1 ([i] -> [i])
    | FairCrossNext x s1 ([i] -> [i]) [i]
    | FairCrossDrain ([i] -> [i]) [i]

{-# INLINE [1] fairCross #-}
fairCross :: Monad m => Unfold m a b -> Unfold m a c -> Unfold m a (b, c)
fairCross (Unfold step1 inject1) (Unfold step2 inject2) = Unfold step inject

    where

    inject a = do
        s1 <- inject1 a
        return $ FairCrossInit a s1 id

    {-# INLINE [0] step #-}
    step (FairCrossInit seed o ls) = do
        r <- step1 o
        case r of
            Yield b o1 -> do
                i <- inject2 seed
                i `seq` return (Skip (FairCrossNext seed o1 id (ls [(b, i)])))
            Skip o1 -> return $ Skip (FairCrossInit seed o1 ls)
            Stop -> return $ Skip (FairCrossDrain id (ls []))
    step (FairCrossNext seed o ys []) = return $ Skip (FairCrossInit seed o ys)
    step (FairCrossNext seed o ys ((b, st) : ls)) = do
        r <- step2 st
        return $ case r of
            Yield c s ->
                Yield (b, c) (FairCrossNext seed o (ys . ((b, s) :)) ls)
            Skip s -> Skip (FairCrossNext seed o ys ((b, s) : ls))
            Stop -> Skip (FairCrossNext seed o ys ls)
    step (FairCrossDrain ys []) =
        return $ case ys [] of
            [] -> Stop
            xs -> Skip (FairCrossDrain id xs)
    step (FairCrossDrain ys ((b, st) : ls)) = do
        r <- step2 st
        return $ case r of
            Yield c s -> Yield (b, c) (FairCrossDrain (ys . ((b, s) :)) ls)
            Skip s -> Skip (FairCrossDrain ys ((b, s) : ls))
            Stop -> Skip (FairCrossDrain ys ls)

{-# INLINE [1] interleaveS #-}
interleaveS :: Monad m => Stream m a -> Stream m a -> Stream m a
interleaveS (Stream step1 st1) (Stream step2 st2) =
    Stream (interleaveStep step1 step2) (InterleaveFirst st1 st2)

data FairUnfoldState o i =
      FairUnfoldInit o ([i] -> [i])
    | FairUnfoldNext o ([i] -> [i]) [i]
    | FairUnfoldDrain ([i] -> [i]) [i]

{-# INLINE [1] fairUnfoldEach #-}
fairUnfoldEach :: Monad m => Unfold m a b -> Stream m a -> Stream m b
fairUnfoldEach (Unfold istep inject) (Stream ostep ost) =
    Stream step (FairUnfoldInit ost id)

    where

    {-# INLINE [0] step #-}
    step (FairUnfoldInit o ls) = do
        r <- ostep o
        case r of
            Yield a o1 -> do
                i <- inject a
                i `seq` return (Skip (FairUnfoldNext o1 id (ls [i])))
            Skip o1 -> return $ Skip (FairUnfoldInit o1 ls)
            Stop -> return $ Skip (FairUnfoldDrain id (ls []))
    step (FairUnfoldNext o ys []) = return $ Skip (FairUnfoldInit o ys)
    step (FairUnfoldNext o ys (st : ls)) = do
        r <- istep st
        return $ case r of
            Yield x s -> Yield x (FairUnfoldNext o (ys . (s :)) ls)
            Skip s -> Skip (FairUnfoldNext o ys (s : ls))
            Stop -> Skip (FairUnfoldNext o ys ls)
    step (FairUnfoldDrain ys []) =
        return $ case ys [] of
            [] -> Stop
            xs -> Skip (FairUnfoldDrain id xs)
    step (FairUnfoldDrain ys (st : ls)) = do
        r <- istep st
        return $ case r of
            Yield x s -> Yield x (FairUnfoldDrain (ys . (s :)) ls)
            Skip s -> Skip (FairUnfoldDrain ys (s : ls))
            Stop -> Skip (FairUnfoldDrain ys ls)

------------------------------------------------------------------------------
-- The folds
------------------------------------------------------------------------------

{-# INLINE checkPair #-}
checkPair :: Monad m => Int -> (Int, Int) -> m (Maybe (Maybe (Int, Int)))
checkPair maxVal (x, y)
    | x + y == 0 && x - y == 2 * maxVal = return (Just (Just (x, y)))
    | abs x > maxVal && abs y > maxVal = return (Just Nothing)
    | otherwise = return Nothing

{-# INLINE result #-}
result :: Monad m => Stream m (Maybe a) -> m ()
result = fold (takeDrain 1) . catMaybes

{-# INLINE ints #-}
ints :: Monad m => Int -> Unfold m () Int
#if CASE == 1
ints n = supply (0, n) enumFromTo
#else
ints n =
    supply ((0, n), (-1, -n)) (interleave enumFromTo enumDownFromTo)
#endif

{-# INLINE crossEqn #-}
crossEqn :: Monad m => Int -> Unfold m () Int -> m ()
crossEqn maxVal u =
    result $ mapM (checkPair maxVal) $ unfold (cross u u) ()

{-# INLINE fairCrossEqn #-}
fairCrossEqn :: Monad m => Int -> Unfold m () Int -> m ()
fairCrossEqn maxVal u =
    result $ mapM (checkPair maxVal) $ unfold (fairCross u u) ()

-- As fairUnfoldEachEqn in the streamly benchmarks.
{-# INLINE fairUnfoldEachEqn #-}
fairUnfoldEachEqn ::
    Monad m => Int -> Unfold m () Int -> Stream m Int -> m ()
fairUnfoldEachEqn maxVal input ints =
    let intu = carryInput $ lmap (const ()) input
     in result $ mapM (checkPair maxVal) $ fairUnfoldEach intu ints

{-# NOINLINE bench1 #-}
bench1 :: Int -> IO ()
-- With -DSTRICT, maxVal is evaluated before the loop.
#ifdef STRICT
#define ARG !maxVal
#else
#define ARG maxVal
#endif
#if CASE == 3
bench1 ARG = fairCrossEqn maxVal (ints maxVal)
#elif CASE == 5
bench1 ARG =
    fairUnfoldEachEqn maxVal (ints maxVal)
        (interleaveS (enumFromToS 0 maxVal)
            (enumDownFromToS (-1) (-maxVal)))
#else
bench1 ARG = crossEqn maxVal (ints maxVal)
#endif

-- In CASE 4, bench2 and bench3 are folds with fairCross, as in the Cross
-- module of the streamly benchmarks. Otherwise they do nothing.
{-# NOINLINE bench2 #-}
bench2 :: Int -> IO ()
{-# NOINLINE bench3 #-}
bench3 :: Int -> IO ()
#if CASE == 4
bench2 maxVal = fairCrossEqn maxVal (ints maxVal)
bench3 maxVal =
    fairCrossEqn maxVal (supply ((0, maxVal), (-1, -maxVal))
        (interleave enumFromTo enumDownFromTo))
#else
bench2 _ = return ()
bench3 _ = return ()
#endif
