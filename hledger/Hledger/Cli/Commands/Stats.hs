{-|

Print some statistics for the journal.

-}

{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE RecordWildCards #-}

module Hledger.Cli.Commands.Stats (
  statsmode
 ,stats
)
where

import Control.Exception (evaluate)
import Data.Default (def)
import Data.List (intercalate, sort)
import Data.Maybe (fromMaybe, isNothing)
import Data.HashSet qualified as HS
import Data.Text qualified as T
import Data.Text.Foreign qualified as TF
import Data.Text.Lazy qualified as TL
import Data.Time.Calendar (Day, addDays, diffDays)
import Data.Time.Clock.POSIX (getPOSIXTime)
import GHC.Stats
import System.Console.CmdArgs.Explicit hiding (Group)
import System.FilePath (takeFileName)
import System.Mem (performMajorGC)
import Text.Printf (printf)
import Text.Tabular.AsciiWide

import Hledger
import Hledger.Cli.CliOptions
import Hledger.Cli.GitInfo (gitInfo)
import Hledger.Cli.Utils (writeOutputWithTitle, warnIfLargeMultiPeriodReport)
import Hledger.Cli.Version (packageversion, versionStringWith)


statsmode = hledgerCommandMode
  $(embedFileRelative "Hledger/Cli/Commands/Stats.txt")
  [ flagNone ["oneline","q"] (setboolopt "oneline") "show a single line of output"
      -- Cli.hs converts -1 to --depth=1, no point giving it another name here
  , flagNone ["verbose","v"] (setboolopt "verbose") "show more detailed output"
  ,flagReq  ["output-file","o"] (\s opts -> Right $ setopt "output-file" s opts) "FILE" "write output to FILE."
  ]
  cligeneralflagsgroups1
  hiddenflags
  ([], Just $ argsFlag "[QUERY]")

-- like Register.summarisePostings
-- | Print various statistics for the journal.
stats :: CliOpts -> Journal -> IO ()
stats opts@CliOpts{rawopts_=rawopts, reportspec_=rspec, progstarttime_} j = do
  warnIfLargeMultiPeriodReport rspec j
  -- the first lines - general journal stats for one or more periods
  let
    today = _rsDay rspec
    oneline = boolopt "oneline" rawopts
    verbose = boolopt "verbose" rawopts
    q = _rsQuery rspec
    l = ledgerFromJournal q j
    intervalspans = snd $ reportSpanBothDates j rspec
    ismultiperiod = length intervalspans > 1
    periods = maybeDayPartitionToDateSpans intervalspans
    -- The span for counting each period's market prices: the period, but open-ended
    -- at the start of the first and the end of the last where the requested span is,
    -- so that all prices are counted when no period is requested.
    DateSpan reqstart reqend = queryDateSpan' q
    lastperiod = length periods - 1
    pricespan i (DateSpan s e) = DateSpan (if i == 0 && isNothing reqstart then Nothing else s)
                                          (if i == lastperiod && isNothing reqend then Nothing else e)
    (txts, tnums) = unzip $ zipWith (\i spn -> showLedgerStats verbose l today spn (pricespan i spn)) [0 :: Int ..] periods
    out1 = if oneline then "" else (if ismultiperiod then id else init) $ unlines txts
  -- Ensure the stats have been computed (even when not printed, in one-line mode),
  -- so that the run time measured below includes computing them.
  tnum <- evaluate $ sum tnums
  _ <- evaluate $ length out1

  -- the last line - overall performance stats, with memory info if available,
  -- in human-friendly or machine-friendly format
  -- normal:
  --  Runtime stats       : 0.14 s elapsed, 7606 txns/s, 1.2 MB/s
  --  Runtime stats       : 0.14 s elapsed, 7606 txns/s, 1.2 MB/s, 18 MB used
  -- oneline:
  --  SHORTVERSION(<SPC><TAB>VALUE[<SPC>DESC])+
  --  1.50.99<SPC><TAB>hledger 1.50.99-g0835a2485-20251119, mac-aarch64<SPC><TAB>2025.journal<SPC><TAB>1.99 s elapsed<SPC><TAB>524 txns/s<SPC><TAB>2.1 MB/s
  --  1.50.99<SPC><TAB>hledger 1.50.99-g0835a2485-20251119, mac-aarch64<SPC><TAB>2025.journal<SPC><TAB>1.99 s elapsed<SPC><TAB>524 txns/s<SPC><TAB>2.1 MB/s<SPC><TAB>2172 MB used
  -- 
  -- MB/s is the size of all the files read, per second; unlike txns/s, it depends little on what they contain.
  -- MB used is the most memory the program held from the operating system at once, which is close to its peak
  -- memory use as seen by the system. (The peak live data, max_live_bytes, is usually around half of that,
  -- because of the garbage collector's working space; developers can see it with +RTS -s.)
  rtsstats <- getRTSStatsEnabled
  maxinusemb <- if rtsstats
  then do
    -- do one last garbage collection; probably little effect, hopefully little wasted time
    performMajorGC
    RTSStats{..} <- getRTSStats
    return $ toMegabytes max_mem_in_use_bytes
  else
    return 0
  -- Measure the run time as late as possible, so that it includes reading the journal,
  -- computing the stats above, and the memory measurement; only writing the output
  -- and exiting are left out, so it should agree closely with `time hledger stats`.
  t <- getPOSIXTime
  let
    (label, sep)
      | oneline   = (lstrip $ versionStringWith gitInfo False "" packageversion <> "\t", "\t")
      | otherwise = (printf "%-*s: " labelwidth ("Runtime stats" :: String), ", ")
    dt = t - progstarttime_
    inputmb = toMegabytes $ sum [TF.lengthWord8 jftext | JournalFile{jftext} <- jfiles j]
    ss =
      [ takeFileName $ journalFilePath j | oneline ]
      <> [
       printf "%.2f s elapsed" (realToFrac dt :: Float)
      ,printf "%.0f txns/s" (fromIntegral tnum / realToFrac dt :: Float)
      ,printf "%.1f MB/s" (inputmb / realToFrac dt)
      ]
      <> if rtsstats then [
       printf "%0.0f MB used" maxinusemb
      ]
      else [
       "(add +RTS -T -RTS for more)"
      ]
    out2 = label <> intercalate sep ss <> "\n"
    tabstops = intercalate (replicate 7 ' ') (replicate 21 ".") <> "\n"

  -- write all of the output at once, so that eg -o FILE gets all of it
  writeOutputWithTitle opts $ T.pack $
    out1
    <> (if oneline && debugLevel>0 then tabstops else "")
    <> (if ismultiperiod then "\n" else "")
    <> out2

toMegabytes n = realToFrac n / 1000000 ::Float  -- SI preferred definition, 10^6
-- toMebibytes n = realToFrac n / 1048576 ::Float  -- traditional computing definition, 2^20

labelwidth :: Int
labelwidth = 20  -- adjust to suit labels

-- | Generate multiline stats output, possibly verbose,
-- for the given ledger and date period and current date,
-- counting the market prices in the given price span.
-- Also return the number of transactions in the period.
showLedgerStats :: Bool -> Ledger -> Day -> DateSpan -> DateSpan -> (String, Int)
showLedgerStats verbose l today spn pricespn =
    (unlines $ map (TL.unpack . renderRow def{tableBorders=False, borderSpaces=False} . showRow) stts
    ,tnum)
  where
    showRow (label, val) = Group NoLine $ map (Header . textCell TopLeft)
      [fitText (Just w) (Just w) False True label `T.append` ": ", T.pack val]
    w = labelwidth
    -- w = maximum $ map (T.length . fst) stts
    (stts, tnum) = ([
       ("Main file", path' :: String) -- ++ " (from " ++ source ++ ")")
      ,("Included files", if verbose then unlines includedpaths else show (length includedpaths))
      ,("Txns span", printf "%s to %s (%d days)" (showstart spn) (showend spn) days)
      ,("Last txn", maybe "none" show lastdate ++ showelapsed lastelapsed)
      ,("Txns", printf "%d (%0.1f per day)" tnum txnrate)
      ,("Txns last 30 days", printf "%d (%0.1f per day)" tnum30 txnrate30)
      ,("Txns last 7 days", printf "%d (%0.1f per day)" tnum7 txnrate7)
      ,("Payees/descriptions", show $ HS.size $ HS.fromList $ map tdescription ts)
      ,("Accounts", printf "%d (depth %d)" acctnum acctdepth)
      ,("Commodities",   printf "%s%s" (show $ length cs)        (if verbose then " (" <> T.intercalate ", " cs <> ")" else ""))
      ,("Base currency",  basecurrency)
      ,("Market prices", showmktprices)
    -- Txns this month     : %(monthtxns)s (last month in the same period: %(lastmonthtxns)s)
    -- Unmarked txns      : %(unmarked)s
    -- Days since reconciliation   : %(reconcileelapsed)s
    -- Days since last txn : %(recentelapsed)s
     ]
     ,tnum1)
       where
         j = ljournal l
         path' = if verbose then path else ".../" <> takeFileName path where path = journalFilePath j
         -- The guessed base currency: the journal's symbol, with its ISO
         -- 4217 code alongside when that differs, eg "$ (USD)"; or "none".
         basecurrency = case journalBaseCurrency j of
           Nothing -> "none"
           Just (sym, code) | sym == code -> T.unpack code
                            | otherwise   -> T.unpack $ sym <> " (" <> code <> ")"
         includedpaths = drop 1 $ journalFilePaths j
         ts = filter (spanContainsDate spn . tdate) $ jtxns j
         ps = concatMap tpostings ts
         -- (hash sets: faster than sorting for these unique counts)
         as = HS.toList $ HS.fromList $ map paccount ps
         cs = sort $ HS.toList $ HS.fromList $ map acommodity $ concatMap (amountsRaw . pamount) ps
         lastdate | null ts = Nothing
                  | otherwise = Just $ maximum $ map tdate ts
         lastelapsed = fmap (diffDays today) lastdate
         showelapsed Nothing = ""
         showelapsed (Just dys) = printf " (%d %s)" dys' direction
                                   where dys' = abs dys
                                         unit = if dys' == 1 then "day" else "days" :: String
                                         direction | dys >= 0 = unit ++ " ago"
                                                   | otherwise = unit ++ " from now"
         tnum1 = length ts  -- Integer would be better
         showstart (DateSpan (Just efd) _) = show $ fromEFDay efd
         showstart _ = ""
         showend (DateSpan _ (Just efd)) = show $ fromEFDay efd
         showend _ = ""
         days = fromMaybe 0 $ daysInSpan spn
         txnrate | days==0 = 0
                 | otherwise = fromIntegral tnum1 / fromIntegral days :: Double
         tnum30 = length $ filter withinlast30 ts
         withinlast30 t = d >= addDays (-30) today && (d<=today) where d = tdate t
         txnrate30 = fromIntegral tnum30 / 30 :: Double
         tnum7 = length $ filter withinlast7 ts
         withinlast7 t = d >= addDays (-7) today && (d<=today) where d = tdate t
         txnrate7 = fromIntegral tnum7 / 7 :: Double
         acctnum = length as
         acctdepth | null as = 0
                   | otherwise = maximum $ map accountNameLevel as
         -- The market prices in the price span, and the commodities they price.
         mktprices = filter (spanContainsDate pricespn . pddate) $ jpricedirectives j
         -- (Not listed with --verbose, since there could be thousands.)
         showmktprices
           | null mktprices = "0"
           | otherwise = printf "%d (%d %s)" (length mktprices) ncs
                           (if ncs == 1 then "commodity" else "commodities" :: String)
           where ncs = HS.size $ HS.fromList $ map pdcommodity mktprices
