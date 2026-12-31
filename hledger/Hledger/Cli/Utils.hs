{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE NamedFieldPuns #-}
{-|

Utilities for top-level modules and ghci. See also Hledger.Read and
Hledger.Utils.

-}

module Hledger.Cli.Utils
    (
     unsupportedOutputFormatError,
     withJournal,
     withJournalDo,
     withPossibleJournal,
     writeOutput,
     writeOutputLazyText,
     checkReportPeriods,
     checkBalanceReportSize,
     withTitle,
     writeOutputWithTitle,
     journalTransform,
     journalPrepareLotDetail,
     journalReload,
     journalCheckChange,
     journalApplyEdits,
     journalUndoEdits,
     journalSetTransactionStatus,
     journalReloadIfChanged,
     journalFileHasChanged,
     isStdinTerminal,
     openBrowserOn,
     writeFileWithBackup,
     writeFileWithBackupIfChanged,
     journalSimilarTransaction,
     postingsOrTransactionsReportAsText,
     tests_Cli_Utils,
    )
where

import Control.Exception (IOException, evaluate, try)
import Control.Monad.Except (ExceptT)
import Control.Monad.IO.Class (liftIO)
import Data.List
import Data.List.NonEmpty qualified as NE (head, toList)
import Data.Map qualified as M
import Data.Maybe
import Data.Set qualified as S
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Data.Text.Lazy qualified as TL
import Data.Text.Lazy.Builder qualified as TB
import Data.Text.Lazy.IO qualified as TL
import Data.Time (Day, fromGregorian)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Lens.Micro ((^.))
import Safe (readMay, headMay)
import System.Console.CmdArgs
import System.Directory (canonicalizePath, getDirectoryContents, copyFile, createDirectoryIfMissing, getXdgDirectory, renameFile, XdgDirectory(..))
import System.Exit
import System.FilePath ((</>), splitFileName, takeDirectory)
import System.Info (os)
import System.IO (hClose, hIsOpen, hIsTerminalDevice, openTempFile, hPutStrLn, stderr, stdin)
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readProcessWithExitCode)
import Text.Printf
import Text.Regex.TDFA ((=~))
import Web.Browser (openBrowser)

import Hledger.Cli.CliOptions
import Hledger.Cli.Anon
import Hledger.Data
import Hledger.Query (filterQuery, matchesPostingExtra, queryDepth, queryIsDateOrDate2, queryIsDepth)
import Hledger.Read
import Hledger.Reports
import Hledger.Utils
import Hledger.Write.Edit (EditError(..), FileEdit(..), Undo, applyFileEdits, entrySetStatus, transactionEdit, undoFileEdits)
import Control.Monad (when)
import Data.Functor ((<&>))

-- | Standard error message for a bad output format specified with -O/-o.
-- If it looks like a file name with a known format's extension, it suggests -o.
unsupportedOutputFormatError :: String -> String
unsupportedOutputFormatError fmt =
  "Sorry, output format \""++fmt++"\" is unrecognised or not yet supported for this kind of report."
  ++ if '.' `elem` fmt && filePathExtension fmt `elem` outputFormats
     then "\nTo write to a file named " ++ fmt ++ ", use -o (--output-file), not -O (--output-format)."
     else ""

-- | Raise an error if a report has more periods than 'generatedDataLimit'.
-- In practice that means a mistyped date in the journal or report period, making the report
-- span thousands of years, which would make hledger hang or use up all memory (#1683).
-- The periods are counted lazily, stopping at the limit, so this is quick.
-- The first argument says whether to consider secondary dates too, as the register report does.
--
-- This is called explicitly by each command that runs a multi-period report (balance, the compound
-- balance commands, register, activity, stats, roi, holdings), rather than living in the report code:
-- the report functions are pure, and raising the error in the command's IO, before the report is forced,
-- keeps it reliable. New multi-period report commands should call this (or 'checkBalanceReportSize') too.
checkReportPeriods :: Bool -> ReportSpec -> Journal -> IO ()
checkReportPeriods bothdates rspec@ReportSpec{_rsReportOpts=ropts} j =
  when (interval_ ropts /= NoInterval && lengthExceeds generatedDataLimit spans) $ error' $ printf
    ("this report has too many periods: we limit reports to %d periods.\n"
    <> "Check for a mistyped date (the report spans %s), or narrow the report period.")
    generatedDataLimit (showDateSpan $ fst $ reportSpanAndAdjust bothdates j rspec)
  where
    spans = snd $ (if bothdates then reportSpanBothDatesLazy else reportSpanLazy) j rspec

-- | Like 'checkReportPeriods', and also raise an error if a multi-period balance report
-- would have more cells (rows times periods) than 'generatedDataLimit', since each cell can need
-- about 1 KB of memory. The rows are estimated as the accounts of the postings matching the query
-- (at any date), clipped to the report's depth, plus their parent accounts.
-- Finding those needs a pass over the postings, which is skipped when the journal has too few accounts
-- to reach the limit.
checkBalanceReportSize :: ReportSpec -> Journal -> IO ()
checkBalanceReportSize rspec@ReportSpec{_rsQuery=q, _rsReportOpts=ropts} j = do
  checkReportPeriods False rspec j
  when (interval_ ropts /= NoInterval && mightExceed && nrows * nperiods > generatedDataLimit) $ error' $ printf
    ("this report is too large: we limit balance reports to %d cells (accounts x periods),\n"
    <> "and this one would have about %d accounts x %d periods.\n"
    <> "Check for a mistyped date (the report spans %s), or narrow the report,\n"
    <> "eg with a shorter period, a longer interval, a depth limit, or a query.")
    generatedDataLimit nrows nperiods (showDateSpan $ fst $ reportSpanAndAdjust False j rspec)
  where
    nperiods = length $ snd $ reportSpanLazy j rspec  -- no more than the limit, as checked above
    mightExceed = length (journalAccountNames j) * nperiods > generatedDataLimit
    nrows = length $ expandAccountNames
      [ clipOrEllipsifyAccountName depthspec $ paccount p
      | p <- journalPostings j, matchesPostingExtra (journalAccountType j) datelessq p ]
    datelessq = filterQuery (\t -> not $ queryIsDateOrDate2 t || queryIsDepth t) q
    depthspec = queryDepth $ filterQuery queryIsDepth q

-- | Parse the user's specified journal file(s) as a Journal, maybe apply some
-- transformations according to options, and run a hledger command with it.
-- Or, throw an error.
--
-- Sets 'InputOpts._journaldir' on the iopts used for this read, so CSV
-- @source@/@archive@ rules find the journal's @data/@ directory. If the
-- callback subsequently performs another 'readJournalFile' / 'readJournalFiles'
-- call (eg in the @import@ command), it should apply 'inputOptsSetJournalDir'
-- to those iopts using the loaded journal — the local @opts.inputopts_@ does
-- not yet carry @_journaldir@ at the call site here.
withJournal :: CliOpts -> (Journal -> IO a) -> IO a
withJournal opts cmd = do
  -- We kludgily read the file before parsing to grab the full text, unless
  -- it's stdin, or it doesn't exist and we are adding. We read it strictly
  -- to let the add command work.
  journalpaths <- journalFilePathFromOpts opts
  let iopts = (inputopts_ opts){_journaldir = Just (takeDirectory (NE.head journalpaths))}
  ej <- runExceptT $ journalTransform opts <$> readJournalFiles iopts (NE.toList journalpaths)
  case ej of
    Left e  -> error' e  -- PARTIAL:
    Right j -> do
      maybeWarnUnknownValuationCommodity opts j
      cmd j

-- | Warn on stderr if -X/--value requests a valuation commodity for which
-- valuation will certainly have no effect: one appearing in no P directive
-- or cost (from which conversion prices could come) and in which no
-- amounts are already denominated, and which is not a commodity alias. Also suggest a journal commodity
-- equivalent under ISO 4217 currency code normalisation, if any
-- (eg $ for USD).
maybeWarnUnknownValuationCommodity :: CliOpts -> Journal -> IO ()
maybeWarnUnknownValuationCommodity opts j =
  case valuationTypeValuationCommodity =<< value_ (_rsReportOpts $ reportspec_ opts) of
    Just c
      | c `S.notMember` journalCommoditiesFromPriceDirectives j
      , c `S.notMember` journalCommoditiesFromTransactions j
      , c `notElem` concatMap commodityAliases (jdeclaredcommodities j) ->
          warnIO $ "no conversion prices to \"" <> T.unpack c <> "\" can be found." <> suggestion c
    _ -> return ()
  where
    suggestion c = case [s | s <- S.toList (journalCommodities j), s /= c, toCurrencyCode s == toCurrencyCode c] of
      (s:_) -> " Did you mean \"" <> T.unpack s <> "\" ?"
      []    -> ""

{-# DEPRECATED withJournalDo "renamed, please use withJournal instead" #-}
withJournalDo = withJournal

-- | Like withJournal, but if the first journal file does not exist, provides an empty
-- journal with that file path set. This is useful for commands like add and import
-- that need to work with a potentially non-existent first journal file,
-- while still reading all specified files (for completions, etc).
--
-- See 'withJournal' for the note about 'inputOptsSetJournalDir' and secondary reads.
withPossibleJournal :: CliOpts -> (Journal -> IO a) -> IO a
withPossibleJournal opts cmd = do
  fs <- NE.toList <$> journalFilePathFromOptsPossible opts
  let iopts = (inputopts_ opts){_journaldir = takeDirectory <$> headMay fs}
  j <- runExceptT $ journalTransform opts <$> readPossibleJournalFiles iopts fs
  either error' cmd j  -- PARTIAL:

-- | Apply some journal transformations, if enabled by options, that should happen late.
-- These happen after parsing, finalising the journal, strict checks, and .latest filtering/updating,
-- but before report calculation. They are, in processing order:
-- --pivot, --anonymise error message, --obfuscate, and preparing lot detail
-- (converting to cost basis for -B or --gain, then, when --lots is off, collapsing it).
--
-- Why not do these in journalFinalise ?
-- That step is supposed to check the data's intrinsic correctness, regardless of view options;
-- whereas here we assume correctness and are just transforming the view (based only on InputOpts).
-- XXX But it's easy to forget to call this. Current callers include withJournal, journalReload, uiReload, withJournalCached.
journalTransform :: CliOpts -> Journal -> Journal
journalTransform opts =
      maybePivot opts
  <&> maybeWarnAboutAnon opts
  <&> maybeObfuscate opts
  <&> maybePrepareLotDetail opts

-- | Prepare lot detail for the report options (see 'journalPrepareLotDetail'),
-- collapsing it so reports show the user's original form. Collapsing is skipped
-- when --lots is set, or when --ignore-lots/-I is set (in which case leaf-@{...}@
-- accounts are treated as ordinary account names).
-- The holdings command gets the journal unchanged: it aggregates lots itself,
-- and needs their units unconverted even with -B.
-- balancesheetequity, when valuing, calculates unrealised gains from the lots' cost basis.
maybePrepareLotDetail :: CliOpts -> Journal -> Journal
maybePrepareLotDetail opts
  | command_ opts == "holdings" = id
  | otherwise = journalPrepareLotDetail ropts unrealisedgains keeplots
  where
    ropts = _rsReportOpts $ reportspec_ opts
    unrealisedgains = command_ opts == "balancesheetequity" && valuingSummedBalances ropts
    rawopts = rawopts_ opts
    keeplots = boolopt "lots" rawopts
            || boolopt "ignore-lots" rawopts

-- | Prepare a journal's lot detail for reports with these options: convert lot
-- postings to their cost basis where -B or --gain needs it (or a report calculating
-- unrealised gains, when unrealisedgains is true), then, unless
-- keeplots is true, collapse lot detail ('journalCollapseLotDetail').
-- hledger, hledger-ui, and hledger-web all display lots this way, so that
-- they report the same amounts.
journalPrepareLotDetail :: ReportOpts -> Bool -> Bool -> Journal -> Journal
journalPrepareLotDetail ropts unrealisedgains keeplots
  | keeplots  = setCostsToBasisForGain
  | otherwise = journalCollapseLotDetail . setCostsToBasisForGain . convertFragmentsToCostBasis
  where
    -- With -B/--value=cost, when lot detail will be collapsed, convert the
    -- per-lot fragments of split postings (eg a disposal from several lots)
    -- to their cost basis now: collapsing merges them into one amount with an
    -- unspecified basis, after which the basis values would be lost. The later
    -- per-report cost conversion is then a no-op for these amounts.
    -- Other amounts are left for that per-report conversion, which comes after
    -- query matching, so that cur: and amt: still match their original
    -- commodity and quantity (as they do with -V/-X).
    convertFragmentsToCostBasis
      | conversionop_ ropts == Just ToCost = \j -> j{jtxns = map convertTxn $ jtxns j}
      | otherwise = id
    convertTxn t
      | any isfragment (tpostings t) = t{tpostings = mapMaybe (\p -> if isfragment p then postingToCost ToCost p else Just p) $ tpostings t}
      | otherwise = t
    isfragment = postingHasTag lotsplitPostingTagName
    -- With --gain, replace lot postings' transacted costs with their cost basis
    -- now, before lot detail is collapsed, for the same reason: the gain
    -- calculation subtracts cost from summed account balances, and summing
    -- merges amounts by commodity and transacted cost (dropping differing
    -- bases), so the basis is carried in the transacted cost, which sums
    -- correctly. Then gain is value minus cost basis for lot postings however
    -- their costs were written (@ or @@), as it already was for -B (#2751).
    -- A report calculating unrealised gains (a valued balance sheet with equity) needs it too:
    -- its unrealised gain offsets are calculated from each posting's cost basis
    -- (see 'journalAddUnrealisedGainPostings'), so a disposal from several lots,
    -- collapsed, would otherwise be offset at its sale price.
    -- (Market prices inferred from costs were recorded earlier, and are unaffected.)
    -- Not for other reports, which would then show a disposal's cost basis as its price.
    setCostsToBasisForGain
      | balancecalc_ ropts == CalcGain || unrealisedgains = journalMapPostingAmounts (mapMixedAmount amountSetCostToBasis)
      | otherwise = id

-- | If the --pivot option is present, replace the journal's account names by specified other values.
maybePivot :: CliOpts -> Journal -> Journal
maybePivot opts =
  case maybestringopt "pivot" . rawopts_ $ opts of
    Just tag -> journalPivot $ T.pack tag
    Nothing  -> id

-- #2133
-- | If the --anon flag is present, raise an informative error.
maybeWarnAboutAnon :: CliOpts -> Journal -> Journal
maybeWarnAboutAnon opts =
  if boolopt "anon" $ rawopts_ opts
    then error' $ unlines [
       "--anon does not give privacy, and perhaps should be avoided;"
      ,"please see https://github.com/hledgerorg/hledger/issues/2133 ."
      ,"For now it has been renamed to --obfuscate (a hidden flag)."
      ]
    else id

-- | If the --obfuscate flag is present, apply light obfuscation to the journal data.
maybeObfuscate :: CliOpts -> Journal -> Journal
maybeObfuscate opts =
  if anon_ . inputopts_ $ opts
      then anon
      else id

-- | Write some output to stdout or to a file selected by --output-file.
-- If the file exists it will be overwritten.
writeOutput :: CliOpts -> String -> IO ()
writeOutput opts s = do
  mf <- outputFileOrViewFile opts
  case mf of
    Nothing -> putStr s
    Just f  -> evaluate (length s) >> writeFile f s >> viewIfRequested opts f  -- generate all output first, see writeOutputLazyText

-- | Write some output, to a file specified by --output-file if any,
-- otherwise to stdout.
-- If writing to a file and the file exists, it will be overwritten.
-- If writing to stdout, a pager is used when appropriate and possible.
writeOutputLazyText :: CliOpts -> TL.Text -> IO ()
writeOutputLazyText opts s = do
  mf <- outputFileOrViewFile opts
  case mf of
    Nothing -> runPager $ TL.unpack s
    -- Generate all of the output before opening the file, so that an error while generating it
    -- doesn't leave an empty or truncated file.
    Just f  -> evaluate (TL.length s) >> TL.writeFile f s >> viewIfRequested opts f

-- | The file to write output to: the --output-file if any; or with --view, hledger's view file
-- (see 'viewFile'); or Nothing for stdout.
outputFileOrViewFile :: CliOpts -> IO (Maybe FilePath)
outputFileOrViewFile opts = do
  mf <- outputFileFromOpts opts
  case mf of
    Nothing | viewRequested opts -> Just <$> viewFile opts
    _ -> return mf

-- | Create (or replace) view.FMT in hledger's cache directory (eg ~/.cache/hledger), to write output to,
-- and return its path. It's in the user's own files, not a shared temporary directory,
-- so that other users can't interfere with it; and it's created readable only by the user (on unix),
-- since a home directory may be readable by others.
-- Since it is in a place the user didn't choose, this always warns where it is, before creating it.
viewFile :: CliOpts -> IO FilePath
viewFile opts = do
  d <- getXdgDirectory XdgCache "hledger"
  createDirectoryIfMissing True d
  let f = d </> "view." ++ outputFormatFromOpts opts
  hPutStrLn stderr $ "writing " ++ f ++ " (if it's sensitive, delete it after viewing)"
  -- openTempFile creates a file with owner-only permissions, which writing it later keeps
  (tmp, h) <- openTempFile d "view.tmp"
  hClose h
  renameFile tmp f
  return f

-- | With --view, open a written output file in the system's default viewer for it.
-- If that fails, the file is still there.
viewIfRequested :: CliOpts -> FilePath -> IO ()
viewIfRequested opts f = when (viewRequested opts) $
  launch f >>= either couldnotopen return
  where
    couldnotopen tried = warnIO $ printf "could not open a viewer (tried: %s)" (intercalate ", " tried)

-- | Prepend the effective report heading (followed by a blank line) to a
-- report's lazy text output, if non-empty. Used by reports whose default
-- heading is empty; pass the explicit --title value or "" via
-- effectiveTitle.
withTitle :: ReportOpts -> TL.Text -> TL.Text
withTitle ropts body =
  let h = effectiveTitle ropts ""
  in if T.null h then body
     else TL.fromStrict h <> "\n\n" <> body

-- | Write some text output with 'writeOutput', after the effective report heading
-- if any (see 'withTitle'). For commands producing simple text, like lists of names.
writeOutputWithTitle :: CliOpts -> T.Text -> IO ()
writeOutputWithTitle opts =
  writeOutput opts . TL.unpack . withTitle (_rsReportOpts $ reportspec_ opts) . TL.fromStrict

-- -- | Get a journal from the given string and options, or throw an error.
-- readJournal :: CliOpts -> String -> IO Journal
-- readJournal opts s = readJournal def Nothing s >>= either error' return

-- | Re-read the option-specified journal file(s), but only if any of
-- them has changed since last read. (If the file is standard input,
-- this will either do nothing or give an error, not tested yet).
-- Returns a journal or error message, and a flag indicating whether
-- it was re-read or not.  Like withJournal and journalReload, reads
-- the full journal, without filtering.
journalReloadIfChanged :: CliOpts -> Day -> Journal -> ExceptT String IO (Journal, Bool)
journalReloadIfChanged opts _d j = do
  let maybeChangedFilename f = do changed <- journalFileHasChanged j f
                                  return $ if changed then Just f else Nothing
  changedfiles <- liftIO $ catMaybes <$> mapM maybeChangedFilename (journalAllFilePaths j)
  case changedfiles of
    []  -> return (j, False)
    f:_ -> do
      -- XXX not sure why we use cmdarg's verbosity here, but keep it for now
      verbose <- liftIO isLoud
      when (verbose || debugLevel >= 6) . liftIO $ printf "%s has changed, reloading\n" f
      newj <- journalReload opts
      return (newj, True)

-- | Re-read the journal file(s) specified by options, applying any
-- transformations specified by options. Or return an error string.
-- Reads the full journal, without filtering.
--
-- Sets 'InputOpts._journaldir' on the iopts used for this read. Callers that
-- subsequently do another 'readJournalFile' / 'readJournalFiles' call should
-- apply 'inputOptsSetJournalDir' to those iopts (see 'withJournal').
journalReload :: CliOpts -> ExceptT String IO Journal
journalReload opts = journalReloadWithOverrides opts M.empty

-- | Check a change to one of the journal's files before writing it:
-- re-read the journal as 'journalReload' would after this text was written to this file
-- (which need not exist yet), without writing anything.
-- Return the journal that read gives, or its error message.
-- So the change passes exactly the checks the next read will make, with these options
-- (balancing, balance assertions, lots, strict checks, etc), in the context of all the journal's files.
-- The text should have \n line endings.
journalCheckChange :: CliOpts -> FilePath -> T.Text -> ExceptT String IO Journal
journalCheckChange opts f t = do
  cf <- liftIO $ canonicalizePath f
  journalReloadWithOverrides opts $ M.singleton cf t

-- | Edit some of the journal's files in place (see 'applyFileEdits'),
-- if the journal would still read without error afterward (checked as 'journalCheckChange' does)
-- and the given check of that re-read journal passes.
-- Return the re-read journal, marked as read now, and how to undo the edits; or why no file was changed.
-- A journal read partly from standard input can't be re-read, so it can't be edited.
journalApplyEdits :: CliOpts -> (Journal -> Either EditError ()) -> [FileEdit] -> IO (Either EditError (Journal, Undo))
journalApplyEdits opts check edits = applyFileEdits (journalRereadChecked opts check) edits >>= markedReadNow

-- | Undo some edits made by 'journalApplyEdits', if their files are still exactly as the edits left them
-- and the journal would still read without error afterward.
-- Return the re-read journal, marked as read now, and how to redo the edits; or why no file was changed.
journalUndoEdits :: CliOpts -> Undo -> IO (Either EditError (Journal, Undo))
journalUndoEdits opts u = undoFileEdits (journalRereadChecked opts (const $ Right ())) u >>= markedReadNow

-- Mark an edit's re-read journal as read now.
markedReadNow :: Either EditError (Journal, Undo) -> IO (Either EditError (Journal, Undo))
markedReadNow r = do
  t <- getPOSIXTime
  return $ (\(j, u) -> (journalSetLastReadTime t j, u)) <$> r

-- Re-read the journal with some files' new text (as 'journalCheckChange' does), and check the result.
journalRereadChecked :: CliOpts -> (Journal -> Either EditError ()) -> M.Map FilePath T.Text -> IO (Either EditError Journal)
journalRereadChecked opts check overrides = do
  paths <- journalFilePathFromOptsPossible opts
  if any ((== "-") . snd . splitReaderPrefix) paths
  then return $ Left $ CantEdit "part of the journal was read from standard input, which can't be read again to check the change, so nothing was edited"
  else either (Left . JournalWouldBreak) (\j -> j <$ check j) <$>
    runExceptT (journalReloadWithOverrides opts overrides)

-- | Set the status mark of a transaction (from this journal) in its journal file, changing nothing else
-- (see 'entrySetStatus'). Return the re-read journal and how to undo the change, or why no file was changed.
journalSetTransactionStatus :: CliOpts -> Journal -> Transaction -> Status -> IO (Either EditError (Journal, Undo))
journalSetTransactionStatus opts j t st =
  either (return . Left) (journalApplyEdits opts onlyStatusChanged . pure) $ do
    e <- transactionEdit j t
    new <- entrySetStatus st (feOld e)
    return e{feNew = new}
  where
    -- the transaction at this position, as re-read, should differ only in its status
    atPos = find ((== fst (tsourcepos t)) . fst . tsourcepos) . jtxns
    onlyStatusChanged j' = case (atPos j, atPos j') of
      (Just old, Just new) | showTransaction new == showTransaction old{tstatus = st} -> Right ()
      _ -> Left $ CantEdit "the change was not made, since it would have changed the transaction unexpectedly"

-- | Like 'journalReload', but reading the given replacement text for some files (see 'InputOpts._fileoverrides').
journalReloadWithOverrides :: CliOpts -> M.Map FilePath T.Text -> ExceptT String IO Journal
journalReloadWithOverrides opts overrides = do
  -- The default file need not exist yet, since it may be overridden;
  -- the read still requires every file it reads from disk to exist.
  journalpaths <- liftIO $ dbg6 "reloading files" <$> journalFilePathFromOptsPossible opts
  let iopts = (inputopts_ opts){_journaldir = Just (takeDirectory (NE.head journalpaths)), _fileoverrides = overrides}
  journalTransform opts <$> readJournalFiles iopts (NE.toList journalpaths)

-- | Has the specified file changed since the journal was last read ?
-- Typically this is one of the journal's journalFilePaths. These are
-- not always real files, so the file's existence is tested first;
-- for non-files the answer is always no.
--
-- A file has changed if its modification time is different from when it was read, even if earlier
-- (eg because an older version was restored). Comparing with the time of reading instead would miss
-- changes made while the journal was being read, or just after: file systems' clocks can be
-- less precise than the system clock, eg several milliseconds behind it on linux.
-- We do that only for files with no recorded modification time, such as those hledger has just written.
journalFileHasChanged :: Journal -> FilePath -> IO Bool
journalFileHasChanged Journal{jfiletimes, jlastreadtime} f =
  maybe False changed <$> maybeFileModificationTime f
  where
    changed tmod = maybe (tmod > jlastreadtime) (tmod /=) $ M.lookup f jfiletimes

-- | Is standard input open, and a terminal ?
isStdinTerminal :: IO Bool
isStdinTerminal = do
  op <- hIsOpen stdin
  if op then hIsTerminalDevice stdin else return False

-- | Attempt to open a web browser on the given url, all platforms.
-- On Windows this goes through the open-browser package, which asks the
-- Win32 API to open the url. Elsewhere it runs the platform's launchers in
-- turn until one exits successfully (one that is not installed counts as
-- failing): `open` on mac; `xdg-open` and then some older launchers that
-- may be installed on Linux. If nothing starts, print the url instead.
openBrowserOn :: String -> IO ExitCode
openBrowserOn u = launch u >>= either couldnotstart (const $ return ExitSuccess)
  where
    couldnotstart tried = do
      putStrLn $ printf "Could not start a web browser (tried: %s)" $ intercalate ", " tried
      putStrLn $ printf "Please open your browser and visit %s" u
      return $ ExitFailure 127

-- | Open a url or file with the platform's default application for it, as described for 'openBrowserOn'.
-- If nothing could be started, return what was tried.
launch :: String -> IO (Either [String] ())
launch u
  | os == "mingw32" = do
      ok <- openBrowser u
      return $ if ok then Right () else Left ["the Win32 API"]
  | otherwise = trylaunchers launchers
    where
      trylaunchers (cmd:rest) = do
        r <- try $ readProcessWithExitCode cmd [u] ""
        case r of
          Right (ExitSuccess,_,_)    -> return $ Right ()
          Right (ExitFailure _,_,_)  -> trylaunchers rest
          Left (_ :: IOException)    -> trylaunchers rest
      trylaunchers [] = return $ Left launchers
      launchers | os == "darwin" = ["open"]
                | otherwise      = ["xdg-open", "sensible-browser", "gnome-www-browser", "firefox"]

-- | Back up this file with a (incrementing) numbered suffix then
-- overwrite it with this new text, or give an error, but only if the text
-- is different from the current file contents, and return a flag
-- indicating whether we did anything.
--
-- The given text should have unix line endings (\n); the existing
-- file content will be normalised to unix line endings before
-- comparing the two. If the file is overwritten, the new file will
-- have the current system's native line endings (\n on unix, \r\n on
-- windows). This could be different from the file's previous line
-- endings, if working with a DOS file on unix or vice-versa.
--
writeFileWithBackupIfChanged :: FilePath -> T.Text -> IO Bool
writeFileWithBackupIfChanged f t = do
  s <- readFilePortably f
  if t == s then return False
            else backUpFile f >> T.writeFile f t >> return True

-- | Back up this file with a (incrementing) numbered suffix, then
-- overwrite it with this new text, or give an error.
writeFileWithBackup :: FilePath -> String -> IO ()
writeFileWithBackup f t = backUpFile f >> writeFile f t

-- | Back up this file with a (incrementing) numbered suffix, or give an error.
backUpFile :: FilePath -> IO ()
backUpFile fp = do
  fs <- safeGetDirectoryContents $ takeDirectory $ fp
  let (d,f) = splitFileName fp
      versions = mapMaybe (f `backupNumber`) fs
      next = maximum (0:versions) + 1
      f' = printf "%s.%d" f next
  copyFile fp (d </> f')

safeGetDirectoryContents :: FilePath -> IO [FilePath]
safeGetDirectoryContents "" = getDirectoryContents "."
safeGetDirectoryContents fp = getDirectoryContents fp

-- | Does the second file represent a backup of the first, and if so which version is it ?
-- XXX nasty regex types intruding, add a simpler api to Hledger.Utils.Regex
backupNumber :: FilePath -> FilePath -> Maybe Int
backupNumber f g = case g =~ ("^" ++ f ++ "\\.([0-9]+)$") of
                        (_::FilePath, _::FilePath, _::FilePath, [ext::FilePath]) -> readMay ext
                        _ -> Nothing

-- Identify the closest match for this description in past/future transactions,
-- considering both similarity and proximity to today's date.
-- If the options specify a query, only matched transactions are considered.
journalSimilarTransaction :: CliOpts -> Journal -> T.Text -> Maybe Transaction
journalSimilarTransaction cliopts j desc =
  fmap fourth4 $ headMay $ journalTransactionsSimilarTo j today desc q 0 1
  where
    today = cliopts ^. rsDay
    q = queryFromFlags $ _rsReportOpts $ reportspec_ cliopts

-- | Render a 'PostingsReport' or 'AccountTransactionsReport' as Text,
-- determining the appropriate starting widths and increasing as necessary.
postingsOrTransactionsReportAsText
    :: Bool -> CliOpts -> (Int -> Int -> (a, [WideBuilder], [WideBuilder]) -> TB.Builder)
    -> (a -> MixedAmount) -> (a -> MixedAmount) -> [a] -> TB.Builder
postingsOrTransactionsReportAsText alignAll opts itemAsText itemamt itembal report =
    mconcat . snd $ mapAccumL renderItem (startWidth amt, startWidth bal) itemsWithAmounts
  where
    minWidth  = 12
    chunkSize = 1000

    renderItem (amtWidth, balWidth) item@(_, amt1, bal1) = ((amtWidth', balWidth'), itemBuilder)
      where
        itemBuilder = itemAsText amtWidth' balWidth' item
        amtWidth' = if alignAll then amtWidth else maximumStrict $ amtWidth : map wbWidth amt1
        balWidth' = if alignAll then balWidth else maximumStrict $ balWidth : map wbWidth bal1

    startWidth f = maximum $ minWidth : map wbWidth (concatMap f startAlign)
      where
        startAlign = (if alignAll then id else take chunkSize) itemsWithAmounts

    itemsWithAmounts = map (\x -> (x, showAmt $ itemamt x, showAmt $ itembal x)) report
    showAmt = showMixedAmountLinesB oneLineNoCostFmt{displayColour=opts^.color__}
    amt = second3
    bal = third3

tests_Cli_Utils = testGroup "Utils" [

   testGroup "journalSetTransactionStatus" [
     testCase "in the main file, only the mark changes" $ inTempDir $ \d -> do
        let f = d </> "a.journal"
        T.writeFile f "2024-01-01 a\n    a  1\n    b\n\n2024-01-02 b\n    a  1\n    b\n"
        r <- setStatusOfFirst (opts f) Cleared
        fmap (map tstatus . jtxns . fst) r @?= Right [Cleared, Unmarked]
        T.readFile f >>= (@?= "2024-01-01 * a\n    a  1\n    b\n\n2024-01-02 b\n    a  1\n    b\n")
    ,testCase "unmark" $ inTempDir $ \d -> do
        let f = d </> "a.journal"
        T.writeFile f "2024-01-01 * a\n    a  1\n    b\n"
        _ <- setStatusOfFirst (opts f) Unmarked
        T.readFile f >>= (@?= "2024-01-01 a\n    a  1\n    b\n")
    ,testCase "in an included file" $ inTempDir $ \d -> do
        let (f, g) = (d </> "a.journal", d </> "b.journal")
        T.writeFile f "include b.journal\n"
        T.writeFile g "2024-01-01 a\n    a  1\n    b\n"
        r <- setStatusOfFirst (opts f) Pending
        fmap (map tstatus . jtxns . fst) r @?= Right [Pending]
        T.readFile g >>= (@?= "2024-01-01 ! a\n    a  1\n    b\n")
        T.readFile f >>= (@?= "include b.journal\n")
    ,testCase "can be undone" $ inTempDir $ \d -> do
        let f = d </> "a.journal"
            txt = "2024-01-01 a\n    a  1\n    b\n"
        T.writeFile f txt
        r <- setStatusOfFirst (opts f) Cleared
        case r of
          Right (_, u) -> do
            r' <- journalUndoEdits (opts f) u
            fmap (map tstatus . jtxns . fst) r' @?= Right [Unmarked]
            T.readFile f >>= (@?= txt)
          Left e -> assertFailure $ show e
    ,testCase "not if the file has changed since it was read" $ inTempDir $ \d -> do
        let f = d </> "a.journal"
        T.writeFile f "2024-01-01 a\n    a  1\n    b\n"
        j <- readOrFail (opts f)
        T.writeFile f "; new\n2024-01-01 a\n    a  1\n    b\n"
        r <- case jtxns j of
          t:_ -> journalSetTransactionStatus (opts f) j t Cleared
          []  -> assertFailure "no transaction"
        either (\case FileChanged _ -> True; _ -> False) (const False) r @? "should fail with FileChanged"
        T.readFile f >>= (@?= "; new\n2024-01-01 a\n    a  1\n    b\n")
    ,testCase "not a forecast transaction" $ inTempDir $ \d -> do
        let f = d </> "a.journal"
            o = (opts f){inputopts_ = (inputopts_ defcliopts){forecast_ = Just $ DateSpan (Just $ Exact $ fromGregorian 2024 1 1) (Just $ Exact $ fromGregorian 2024 3 1)}}
        T.writeFile f "~ monthly from 2024-01 to 2024-03\n    a  1\n    b\n"
        j <- readOrFail o
        case filter (isJust . lookup generatedTransactionTagName . ttags) $ jtxns j of
          t:_ -> journalSetTransactionStatus o j t Cleared >>= assertCantEdit "generated"
          []  -> assertFailure "no forecast transaction"
    ,testCase "not a CSV transaction" $ inTempDir $ \d -> do
        let f = d </> "a.csv"
        T.writeFile f "2024-01-01,1\n"
        T.writeFile (f <> ".rules") "fields date, amount\naccount1 a\n"
        setStatusOfFirst (opts f) Cleared >>= assertCantEdit "not a journal file"
    ,testCase "not a transaction read from standard input" $ do
        j <- readJournal'' "2024-01-01 a\n    a  1\n    b\n"
        case jtxns j of
          t:_ -> journalSetTransactionStatus (opts "-") j t Cleared >>= assertCantEdit "not read from a file"
          []  -> assertFailure "no transaction"
    ,testCase "not in a file included from standard input" $ inTempDir $ \d -> do
        let f = d </> "a.journal"
        T.writeFile f "2024-01-01 a\n    a  1\n    b\n"
        j <- readOrFail (opts f)
        case jtxns j of
          t:_ -> journalSetTransactionStatus (opts "-") j t Cleared >>= assertCantEdit "standard input"
          []  -> assertFailure "no transaction"
        T.readFile f >>= (@?= "2024-01-01 a\n    a  1\n    b\n")
    ]

  --  testGroup "journalApplyValue" [
  --    -- Print the time required to convert one of the sample journals' amounts to value.
  --    -- Pretty clunky, but working.
  --    -- XXX sample.journal has no price records, but is always present.
  --    -- Change to eg examples/5000x1000x10.journal to make this useful.
  --    testCase "time" $ do
  --      ej <- io $ readJournalFile definputopts "examples/3000x1000x10.journal"
  --      case ej of
  --        Left e  -> crash $ T.pack e
  --        Right j -> do
  --          (t,_) <- io $ timeItT $ do
  --            -- Enable -V, and ensure the valuation date is later than
  --            -- all prices for consistent timing.
  --            let ropts = defreportopts{
  --              value_=True,
  --              period_=PeriodTo $ fromGregorian 3000 01 01
  --              }
  --            j' <- journalApplyValue ropts j
  --            sum (journalAmounts j') `seq` return ()
  --          io $ printf "[%.3fs] " t
  --          ok
  -- ]

 ]
  where
    opts f = defcliopts{file_ = [f]}
    inTempDir = withSystemTempDirectory "hledger-test"
    readOrFail o = runExceptT (journalReload o) >>= either assertFailure return
    -- read the journal and set the status of its first transaction
    setStatusOfFirst o st = do
      j <- readOrFail o
      case jtxns j of
        t:_ -> journalSetTransactionStatus o j t st
        []  -> assertFailure "no transaction"
    assertCantEdit msgpart r = case r of
      Left (CantEdit msg) -> (msgpart `isInfixOf` msg) @? ("unexpected message: " <> msg)
      _                   -> assertFailure "should fail with CantEdit"
