{-# LANGUAGE OverloadedStrings #-}
{-# OPTIONS_GHC -Wno-unrecognised-pragmas #-}
{-|

How @hledger import@ (and any reader called with @new_=True@, eg @print --new@)
recognises the transactions it has seen before, so as to read only the new ones.
For each input file this uses the method selected by the file's CSV @dedup@ rule
(see 'DedupMethod'), and a hidden state file in the input file's directory:

- overlap detection (the default): @.latest.F@ holds the latest transaction date
  seen in file @F@ on the previous read, repeated once for each transaction on that date.

- deduplication: @.seen.F@ holds the date and key of each transaction seen in @F@,
  one per line. A key seen N times is listed N times.

- none: no state file is used, and all transactions are new.

A state file is written after a successful import, and read on the next one.
Saving one state file deletes the other, so a file switching between methods
needs no attention.

These helpers live in their own module so both the high-level reader
('Hledger.Read') and the low-level CSV rules reader ('Hledger.Read.RulesReader')
can use them without a module-graph cycle.

-}

module Hledger.Read.ImportState (
  LatestDates,
  SeenKey,
  ImportState(..),
  latestDates,
  latestDatesFileFor,
  seenKeysFileFor,
  previousLatestDates,
  previousSeenKeys,
  saveLatestDates,
  saveImportState,
  saveImportStates,
  journalFilterSinceLatestDates,
  journalFilterSeenKeys,
  journalFilterNew,
  dedupKeyTagName,
) where

import Control.Monad (forM, unless, when)
import Control.Monad.Except (ExceptT, liftEither)
import Control.Monad.IO.Class (liftIO)
import Data.List (group, mapAccumL, sort, sortBy)
import Data.Map.Strict qualified as M
import Data.Maybe (catMaybes, fromMaybe)
import Data.Ord (comparing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Data.Time (Day)
import Safe (headDef)
import System.Directory (doesFileExist, removeFile)
import System.FilePath (splitFileName, (</>), (<.>))
import Text.Printf (printf)

import Hledger.Data.Dates (parsedate, showDate)
import Hledger.Data.Types (DedupMethod(..), Journal(..), TagName, Transaction(..))
import Hledger.Utils (error', readFileStrictly)

-- | One or more dates of the same kind, eg the latest transaction date(s) read from a file.
type LatestDates = [Day]

-- | The date and dedup key of a transaction seen in an input file.
type SeenKey = (Day, Text)

-- | What an input file's new-transaction detection should remember for next time,
-- after a successful import: the state to save, for the method selected by its dedup rule.
data ImportState
  = LatestDatesState FilePath LatestDates  -- ^ overlap detection: the latest dates, for @.latest.F@
  | SeenKeysState FilePath [SeenKey]       -- ^ deduplication: all keys seen, for @.seen.F@
  | NoImportState FilePath                 -- ^ no detection: nothing to save
  | FailedSourceState FilePath             -- ^ the file's data command failed: nothing to save
  deriving Show

-- | Get all instances of the latest date in an unsorted list of dates.
-- Ie, if the latest date appears once, return it in a one-element list,
-- if it appears three times (anywhere), return three of it.
latestDates :: [Day] -> LatestDates
latestDates = {-# HLINT ignore "Avoid reverse" #-}
  headDef [] . take 1 . group . reverse . sort

-- | Where to save latest transaction dates for the given file path: @.latest.FILE@
-- in @FILE@'s directory.
latestDatesFileFor :: FilePath -> FilePath
latestDatesFileFor f = dir </> ".latest" <.> fname
  where
    (dir, fname) = splitFileName f

-- | Save the given latest date(s) seen in the given data FILE,
-- in a hidden file named @.latest.FILE@, creating it if needed.
-- Unless no latest dates are provided, in which case do nothing.
saveLatestDates :: LatestDates -> FilePath -> IO ()
saveLatestDates dates f = when (not $ null dates) $
  T.writeFile (latestDatesFileFor f) $ T.unlines $ map showDate dates

-- | Where to save the dedup keys seen in the given file path: @.seen.FILE@
-- in @FILE@'s directory.
seenKeysFileFor :: FilePath -> FilePath
seenKeysFileFor f = dir </> ".seen" <.> fname
  where
    (dir, fname) = splitFileName f

-- | Save an input file's state for next time, in its @.latest@ or @.seen@ file,
-- and delete the other one if it exists, since the file's method may have changed.
-- Latest dates are saved only if there are some, as in 'saveLatestDates'.
saveImportState :: ImportState -> IO ()
saveImportState (LatestDatesState f ds) = unless (null ds) $ do
  saveLatestDates ds f
  removeFileIfExists $ seenKeysFileFor f
saveImportState (SeenKeysState f ks) = do
  T.writeFile (seenKeysFileFor f) $ T.unlines [showDate d <> " " <> k | (d, k) <- ks]
  removeFileIfExists $ latestDatesFileFor f
saveImportState (NoImportState _) = return ()
saveImportState (FailedSourceState _) = return ()

-- | Save each input file's state.
saveImportStates :: [ImportState] -> IO ()
saveImportStates = mapM_ saveImportState

removeFileIfExists :: FilePath -> IO ()
removeFileIfExists f = doesFileExist f >>= flip when (removeFile f)

-- | What were the latest transaction dates seen the last time this
-- journal file was read ? If there were multiple transactions on the
-- latest date, that number of dates is returned, otherwise just one.
-- Or none if no transactions were read, or if latest dates info is not
-- available for this file.
previousLatestDates :: FilePath -> IO LatestDates
previousLatestDates f = do
  let latestfile = latestDatesFileFor f
  exists <- doesFileExist latestfile
  t <- if exists then readFileStrictly latestfile else return T.empty
  let nls = zip [1::Int ..] $ T.lines t
  fmap catMaybes $ forM nls $ \(n,l) -> do
    let s = T.unpack $ T.strip l
    case (s, parsedate s) of
      ("", _)       -> return Nothing
      (_,  Nothing) -> error' (printf "%s:%d: invalid date: \"%s\"" latestfile n s)
      (_,  Just d)  -> return $ Just d

-- | The dates and keys previously seen in this file, from its @.seen.FILE@,
-- or Nothing if there is no such file. Each line is a date, a space, and the key.
-- Blank lines are ignored.
previousSeenKeys :: FilePath -> ExceptT String IO (Maybe [SeenKey])
previousSeenKeys f = do
  let seenfile = seenKeysFileFor f
  exists <- liftIO $ doesFileExist seenfile
  if not exists then return Nothing else do
    t <- liftIO $ readFileStrictly seenfile
    fmap (Just . catMaybes) $ liftEither $ mapM (parseline seenfile) $ zip [1::Int ..] $ T.lines t
  where
    parseline seenfile (n, l) =
      case (T.strip l, parsedate $ T.unpack d) of
        ("", _)                        -> Right Nothing
        (_, Just day) | not $ T.null k -> Right $ Just (day, k)
        _ -> Left $ printf "%s:%d: invalid line, should be a date, a space, and a key: \"%s\"" seenfile n (T.strip l)
      where
        (d, rest) = T.break (== ' ') $ T.strip l
        k = T.strip rest

-- | A transaction's dedup key, from its hidden _uid tag (or empty if it has none).
transactionKey :: Transaction -> Text
transactionKey = fromMaybe "" . lookup dedupKeyTagName . ttags

-- | Given the dates and keys previously seen in an input file,
-- remove the transactions which were seen before from the journal read from it.
-- A transaction is new if its key's occurrence in the journal (counting in
-- transaction order) is a later one than the number of times the key was seen,
-- so that duplicate records are imported once for each occurrence.
-- Also returns all keys now seen: the previous ones, then the new transactions'.
journalFilterSeenKeys :: [SeenKey] -> Journal -> (Journal, [SeenKey])
journalFilterSeenKeys seen j = (j{jtxns=newts}, seen <> [(tdate t, transactionKey t) | t <- newts])
  where
    seencounts = M.fromListWith (+) [(k, 1::Int) | (_, k) <- seen]
    newts = catMaybes $ snd $ mapAccumL isnew M.empty $ jtxns j
    isnew counts t = (M.insert k n counts, if n > M.findWithDefault 0 k seencounts then Just t else Nothing)
      where
        k = transactionKey t
        n = M.findWithDefault 0 k counts + 1

-- | Remove the transactions which were seen when this input file was read previously,
-- using the method selected by its dedup rule (see 'DedupMethod') and its state file.
-- Also returns the state to save for next time, after a successful import.
-- When the file's method has changed, this uses the other method's state file, once:
--
-- - overlap detection, with only a @.seen@ file: its latest date, and the number of
--   keys seen on that date, are used as the latest dates.
--
-- - deduplication, with only a @.latest@ file: the latest dates are used to filter,
--   and all transactions in the data are recorded as seen.
journalFilterNew :: FilePath -> Journal -> ExceptT String IO (Journal, ImportState)
journalFilterNew f j
  -- There is no data, so keep any previous state, unchanged.
  | jsourcefailed j = return (j, FailedSourceState f)
  | otherwise = case jparsededup j of
  DedupNone -> return (j, NoImportState f)
  DedupByDate -> do
    latest <- liftIO $ previousLatestDates f
    ds0 <- if not $ null latest then return latest else
      maybe [] (latestDates . map fst) <$> previousSeenKeys f
    let (j', ds) = journalFilterSinceLatestDates ds0 j
    -- If there were no transactions on or after the latest date, keep the previous latest dates.
    return (j', LatestDatesState f $ if null ds then ds0 else ds)
  DedupByKey -> do
    mseen <- previousSeenKeys f
    case mseen of
      Just seen -> let (j', seen') = journalFilterSeenKeys seen j in return (j', SeenKeysState f seen')
      Nothing -> do
        ds <- liftIO $ previousLatestDates f
        let (j', _) = journalFilterSinceLatestDates ds j
        return (j', SeenKeysState f [(tdate t, transactionKey t) | t <- jtxns j])

-- | Given zero or more latest dates (all the same, representing the
-- latest previously seen transaction date, and how many transactions
-- were seen on that date), remove transactions with earlier dates
-- from the journal, and the same number of transactions on the
-- latest date, if any, leaving only transactions that we can assume
-- are newer. Also returns the new latest dates of the new journal.
journalFilterSinceLatestDates :: LatestDates -> Journal -> (Journal, LatestDates)
journalFilterSinceLatestDates [] j       = (j,  latestDates $ map tdate $ jtxns j)
journalFilterSinceLatestDates ds@(d:_) j = (j', ds')
  where
    samedateorlaterts     = filter ((>= d).tdate) $ jtxns j
    (samedatets, laterts) = span ((== d).tdate) $ sortBy (comparing tdate) samedateorlaterts
    newsamedatets         = drop (length ds) samedatets
    j'                    = j{jtxns=newsamedatets++laterts}
    ds'                   = latestDates $ map tdate $ samedatets++laterts

-- | The hidden tag in which the CSV rules reader gives each transaction's key for deduplication.
dedupKeyTagName :: TagName
dedupKeyTagName = "_uid"
