{-|

The @get@ command fetches data for the journal:

1. Transactions, by running a @getdata@ helper script in the journal's
   @data/@ directory.
2. Market prices, by running a @getprices@ helper script in the journal's
   @prices/@ directory.

Each phase is skipped (with a notice) when its helper is not present.
If a download fails, there's a warning and the rest is still attempted, since such failures are often temporary.
If a helper can't be run at all, which needs fixing, the rest is still attempted, then the command fails.

-}

{-# LANGUAGE CPP                 #-}
{-# LANGUAGE LambdaCase          #-}
{-# LANGUAGE MultiWayIf          #-}
{-# LANGUAGE OverloadedStrings   #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell     #-}

module Hledger.Cli.Commands.Get (
  getmode
 ,getcmd
 ,fetchData
 ,fetchPrices
 ,FetchResult(..)
 ,warnIfIncomplete
  -- * Helpers for checking the setup
 ,dataScriptName
 ,pricesScriptName
 ,pricesDirName
 ,addScriptsCommand
 ,filesNotReadBy
 ,isUnsafePricesScript
 ,updatingGetpricesUrl
) where

import Control.Exception (IOException, try)
import Control.Monad (filterM, unless, when)
import Data.ByteString.Char8 qualified as B8
import Data.Char (isAlphaNum, isSpace)
import Data.List (intercalate, nub, partition, sortOn)
#if !MIN_VERSION_base(4,20,0)
import Data.List (foldl')
#endif
import Data.Map.Strict qualified as M
import Data.Maybe (fromMaybe)
import Data.Set qualified as S
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Data.Time.Calendar (Day)
import GHC.IO.Handle (hDuplicate)
import System.Console.CmdArgs.Explicit
import System.Directory (canonicalizePath, createDirectoryIfMissing, doesFileExist, makeAbsolute, makeRelativeToCurrentDirectory)
import System.Exit (ExitCode(..))
import System.FilePath (isPathSeparator, makeValid, takeDirectory, takeFileName, (</>))
import System.IO (hClose, hPutStr, hPutStrLn, stderr)
import System.IO.Error (isPermissionError)
import System.Process (CreateProcess(..), StdStream(..), proc, waitForProcess, withCreateProcess)

import Hledger
import Hledger.Cli.CliOptions
import Hledger.Cli.Utils (isStdinTerminal, journalReload)


-- ====================================================================
-- 1. Command entry point
-- ====================================================================

-- | Command line options for this command.
getmode = hledgerCommandMode
  $(embedFileRelative "Hledger/Cli/Commands/Get.txt")
  [flagNone ["transactions"] (setboolopt "transactions") "fetch transactions only"
  ,flagNone ["prices"]       (setboolopt "prices")       "fetch prices only"
  ,flagNone ["dry-run"] (setboolopt "dry-run") "just print the commands that would be run"
  -- The -o/--output flag is disabled for now: it only meaningfully applies
  -- to the prices phase, which is awkward in the combined command.
  -- The supporting code paths below are preserved so this can be re-enabled
  -- easily later.
  -- ,flagReq  ["output","o"] (\s opts -> Right $ setopt "output" s opts) "FILE"
  --    "write all prices to FILE (or - for stdout) instead of per-commodity prices/<COMM>.prices files"
  ]
  cligeneralflagsgroups2
  hiddenflags
  ([], Nothing)

-- | The get command. By default runs both phases (data then prices);
-- with --transactions or --prices, runs only the selected phase(s).
-- If a helper script could not be run, raises an error at the end; other failures cause just a warning.
getcmd :: CliOpts -> Journal -> IO ()
getcmd opts@CliOpts{rawopts_=rawopts} j = do
  let
    txns    = boolopt "transactions" rawopts
    prices  = boolopt "prices" rawopts
    noflags = not txns && not prices
  dataresult   <- if txns   || noflags then fetchData opts j   else return Fetched
  pricesresult <- if prices || noflags then fetchPrices opts j else return Fetched
  let result = max dataresult pricesresult
  warnIfIncomplete result
  when (result == HelperNotRun) $ error' "a helper script could not be run, see the messages above."

-- | The result of a fetching phase, from best to worst.
data FetchResult
  = Fetched          -- ^ nothing failed (or there was nothing to do)
  | FetchIncomplete  -- ^ some data could not be fetched or saved; trying again later might work
  | HelperNotRun     -- ^ the helper script, or a command it needs, could not be run; this needs fixing
  deriving (Eq, Ord)

-- | Remind the user, after any other output, that some data could not be fetched.
warnIfIncomplete :: FetchResult -> IO ()
warnIfIncomplete result = when (result == FetchIncomplete) $ warnIO "some data could not be fetched, see the messages above."

-- | Show a helper script's command line on stderr (stdout is kept for data).
-- It should be one that the user can run in their shell, to troubleshoot.
logCommand :: Bool -> String -> IO ()
logCommand dryRun cmdline = hPutStrLn stderr $ (if dryRun then "would run: " else "running: ") <> cmdline

-- | Show a file path as a shell argument, relative to the current directory if it's below that.
showPathArg :: FilePath -> IO String
showPathArg = fmap shellQuoteIfNeeded . makeRelativeToCurrentDirectory


-- | Say that a phase is being skipped because its helper script does not exist, and how to add one.
logNoScript :: FilePath -> String -> IO ()
logNoScript script what = hPutStrLn stderr $
  "no " <> script <> " script, skipping " <> what <> " (to add one: " <> addScriptsCommand jdir <> ")"
  where jdir = takeDirectory $ takeDirectory script

-- | The command which adds any missing helper scripts to this directory, where the main journal file is.
addScriptsCommand :: FilePath -> String
addScriptsCommand jdir = "hledger init --template get " <> shellQuoteIfNeeded jdir

-- | The result of running a helper script.
data HelperResult
  = HelperSucceeded T.Text  -- ^ it exited successfully, with this stdout if captured
  | HelperFailed            -- ^ it ran and reported failure
  | HelperUnusable          -- ^ it, or a command it needs, can't be run, so there's no point in trying it again
  deriving (Eq)

-- | What to do with a helper script's stdout.
data HelperStdout
  = ShowStdout     -- ^ show it on our stderr, immediately
  | CaptureStdout  -- ^ return it
  deriving (Eq)

-- | Run a helper script with these arguments, optionally in another directory.
-- Its stderr goes directly to ours. Its stdin is the terminal, if ours is, so it can ask for passwords etc.
-- (otherwise it's empty, so that the script won't consume input meant for hledger, such as run's commands).
-- If it fails, a warning is shown, mentioning this context (eg a commodity) if non-empty.
runHelper :: FilePath -> [String] -> Maybe FilePath -> HelperStdout -> String -> IO HelperResult
runHelper script args mdir stdoutmode context = do
  absscript <- makeAbsolute script  -- so that it's still found from another directory
  interactive <- isStdinTerminal
  eres <- try $ do
    outstream <- case stdoutmode of
      CaptureStdout -> return CreatePipe
      ShowStdout    -> UseHandle <$> hDuplicate stderr  -- a duplicate, because it will be closed
    let helper = (proc absscript args)
          { cwd     = mdir
          , std_in  = if interactive then Inherit else CreatePipe
          , std_out = outstream
          }
    withCreateProcess helper $ \mstdin mstdout _ ph -> do
      mapM_ hClose mstdin
      out <- maybe (return "") T.hGetContents mstdout
      ec  <- waitForProcess ph
      return (ec, out)
  case eres :: Either IOException (ExitCode, T.Text) of
    Left e
      | isPermissionError e -> do
          warnIO $ script <> " is not executable. You can fix it with: chmod +x " <> shellQuoteIfNeeded script
          return HelperUnusable
      | otherwise -> do
          warnIO $ name <> " could not be run: " <> show e
          return HelperUnusable
    Right (ExitSuccess, out) -> return $ HelperSucceeded out
    Right (ExitFailure n, out) -> do
      T.hPutStr stderr out
      warnIO $ name <> " failed" <> (if null context then "" else " for " <> context) <> ", with exit code " <> show n
      return $ if n == commandNotFound then HelperUnusable else HelperFailed
  where
    name = takeFileName script
    commandNotFound = 127  -- the usual shell convention


-- ====================================================================
-- 2. Data fetching (transactions)
-- ====================================================================

dataScriptName :: FilePath
dataScriptName = "getdata"

-- | Run the data-fetching phase. If data/getdata is present, runs it with cwd = data/, showing both
-- its stdout and its stderr on our stderr (it saves its data in files, so its
-- output is progress information, and stdout is kept for data). If the helper
-- is missing, logs a skip notice.
fetchData :: CliOpts -> Journal -> IO FetchResult
fetchData CliOpts{rawopts_=rawopts} j = do
  let
    dryRun  = boolopt "dry-run" rawopts
    jdir    = takeDirectory (journalFilePath j)
    dataDir = jdir </> dataDirName
    script  = dataDir </> dataScriptName
  exists <- doesFileExist script
  if not exists
    then logNoScript script "transactions" >> return Fetched
    else do
      dirarg <- showPathArg dataDir
      logCommand dryRun $ "cd " <> dirarg <> " && ./" <> dataScriptName
      if dryRun
        then return Fetched
        else runHelper script [] (Just dataDir) ShowStdout "" >>= \case
          HelperSucceeded _ -> return Fetched
          HelperFailed      -> return FetchIncomplete
          HelperUnusable    -> return HelperNotRun


-- ====================================================================
-- 3. Prices fetching
-- ====================================================================

pricesScriptName :: FilePath
pricesScriptName = "getprices"

pricesDirName :: FilePath
pricesDirName = "prices"

-- | The path of the per-commodity prices file in 'dir' for the given code.
-- So that the file will be directly in the prices directory, and matched by *.prices,
-- any path separators or leading dot in the code are replaced by underscores
-- (and on Windows, so are other characters not allowed in file names).
-- Different codes could get the same file; that's ok, prices are merged by commodity.
pricesFileFor :: FilePath -> CurrencyCode -> FilePath
pricesFileFor dir code = dir </> makeValid (pricesDirName </> unhide (map unseparate $ T.unpack code) <> ".prices")
  where
    unseparate c = if isPathSeparator c then '_' else c
    unhide = \case
      '.':cs -> '_':cs
      cs     -> cs

-- | Parse a journal-format text blob and extract its P directives.
parsePrices :: T.Text -> IO (Either String [PriceDirective])
parsePrices txt = do
  hdl <- textToHandle txt
  fmap jpricedirectives <$> runExceptT (readJournal definputopts Nothing hdl)

-- | Run the prices-fetching phase. If prices/getprices is present, runs it for each of the journal's commodities
-- other than the base currency, merging the results into prices/<COMM>.prices files (see 'mergeAndWritePrices').
-- Then shows a summary, and if the journal doesn't include the updated files, says how to do that.
-- If the helper is missing, logs a skip notice.
fetchPrices :: CliOpts -> Journal -> IO FetchResult
fetchPrices opts@CliOpts{rawopts_=rawopts} j = do
  today <- getCurrentDay
  let
    dryRun    = boolopt "dry-run" rawopts
    moutput   = maybestringopt "output" rawopts
    jdir      = takeDirectory (journalFilePath j)
    script    = jdir </> pricesDirName </> pricesScriptName
    base      = journalBaseCurrencyCode j
    commspans = commodityDateSpansByCode (journalPostings j)
    codes     = nub . filter (/= base) . map toCurrencyCode $ journalCommoditiesUsed j
    outfile   = \code -> fromMaybe (pricesFileFor jdir code) moutput
    args      = \(code, start) -> [T.unpack base, T.unpack code, show start, show today]
    -- (Its output is not shown as being redirected to the prices file, since that would lose older prices.)
    logFetch  = \fetch -> do
      scriptarg <- showPathArg script
      logCommand dryRun $ unwords $ scriptarg : map shellQuoteIfNeeded (args fetch)

    -- Fetch and save each commodity's prices, stopping early if the script is unusable.
    fetchAll [] = return []
    fetchAll (fetch@(code, _) : rest) = do
      logFetch fetch
      result <- runHelper script (args fetch) Nothing CaptureStdout (T.unpack code)
      outcome <- case result of
        HelperSucceeded ""  -> return NoPrices
        HelperSucceeded out -> savePrices (outfile code) out
        HelperFailed        -> return FetchFailed
        HelperUnusable      -> return ScriptUnusable
      ((outfile code, outcome) :) <$>
        if result == HelperUnusable then return [(outfile c, NotTried) | (c, _) <- rest] else fetchAll rest

  exists <- doesFileExist script
  if not exists
    then logNoScript script "prices" >> return Fetched
    else do
      fetches <- withoutUnsafe script base fst
        [(code, start) | code <- codes, Just (start, _) <- [M.lookup code commspans]]
      if | null fetches -> hPutStrLn stderr "no commodities to fetch prices for" >> return Fetched
         | dryRun       -> mapM_ logFetch fetches >> return Fetched
         | otherwise    -> do
            outcomes <- fetchAll fetches
            hPutStrLn stderr $ pricesSummary $ map snd outcomes
            unincluded <- filesNotInJournal opts j $ nub [f | (f, MergedWritten _ _) <- outcomes]
            unless (null unincluded) $ hPutStr stderr $ unlines
              ["These prices files are not included in the journal, so reports will not use them:"
              ,"  " <> intercalate ", " (map takeFileName unincluded)
              ,"To include all prices files, add this line to " <> journalFilePath j <> ":"
              ,"  include " <> pricesDirName <> "/*.prices"
              ]
            return $ foldl' max Fetched $ map (outcomeResult . snd) outcomes

-- | Merge some fetched prices into a file and report the outcome; or if the file is "-", print them.
savePrices :: FilePath -> T.Text -> IO PricesOutcome
savePrices "-" txt = T.putStr txt >> return Printed
savePrices f txt = do
  outcome <- mergeAndWritePrices f txt
  reportOutcome f outcome
  return outcome

-- | Which of these files, which may have just been created, would not be read as part of the journal ?
-- If any were not read before, this re-reads the journal, to see if it includes them now (eg with a glob pattern).
-- If the journal can't be re-read, returns none.
filesNotInJournal :: CliOpts -> Journal -> [FilePath] -> IO [FilePath]
filesNotInJournal opts j fs
  | "-" `elem` journalFilePaths j = return []
  | otherwise = do
      missing <- fs `filesNotReadBy` j
      if null missing
        then return []
        else runExceptT (journalReload opts) >>= either (const $ return []) (missing `filesNotReadBy`)

-- | Which of these files were not read when reading this journal ?
filesNotReadBy :: [FilePath] -> Journal -> IO [FilePath]
filesNotReadBy fs j = do
  jpaths <- mapM canonicalizePath $ journalFilePaths j
  filterM (fmap (`notElem` jpaths) . canonicalizePath) fs

-- | Does this script contain the line in 2.0 and 2.0.1's starter getprices script
-- which could run shell code found in commodity symbols ? (Ignoring commented-out lines.)
-- Users' copies of that script are not updated when they upgrade hledger, so we check for it.
isUnsafePricesScript :: FilePath -> IO Bool
isUnsafePricesScript f = either (const False) (any isUnsafeLine . B8.lines) <$> (try (B8.readFile f) :: IO (Either IOException B8.ByteString))
  where
    isUnsafeLine l = not ("#" `B8.isPrefixOf` B8.dropWhile isSpace l) && "eval \"$CMD\"" `B8.isInfixOf` l

-- | Where we explain how to replace an unsafe getprices script.
updatingGetpricesUrl :: String
updatingGetpricesUrl = "https://hledger.org/hledger.html#updating-getprices"

-- | Is this commodity symbol free of characters that are special to the shell ?
isShellSafe :: CurrencyCode -> Bool
isShellSafe = T.all (\c -> isAlphaNum c || c `elem` (".^=_-/:" :: String))

-- | Given the base currency and the commodities to fetch prices for,
-- if this prices script is unsafe, show a warning and drop any commodities which should not be passed to it.
withoutUnsafe :: FilePath -> CurrencyCode -> (a -> CurrencyCode) -> [a] -> IO [a]
withoutUnsafe script base code xs = do
  unsafescript <- isUnsafePricesScript script
  if not unsafescript
    then return xs
    else do
      warnIO $ script <> " is an old version with a security problem.\n"
        <> "Please replace it: see " <> updatingGetpricesUrl
      let (ok, notok) = partition (\x -> isShellSafe base && isShellSafe (code x)) xs
      unless (null notok) $ warnIO $
        "until then, not fetching prices for: " <> intercalate ", " (map (T.unpack . code) notok)
      return ok

-- | Key by which we deduplicate two P directives.
priceKey :: PriceDirective -> (Day, CommoditySymbol, CommoditySymbol)
priceKey pd = (pddate pd, pdcommodity pd, acommodity (pdamount pd))

-- | The outcome of attempting to fetch and save a commodity's prices.
data PricesOutcome
  = MergedWritten Int Int       -- ^ wrote the file: existing kept, new added
  | Printed                     -- ^ printed on stdout
  | NothingNew                  -- ^ no new keys; file untouched
  | NoPrices                    -- ^ the helper succeeded but provided no prices
  | FetchFailed                 -- ^ the helper failed (and a warning has been shown)
  | ScriptUnusable              -- ^ the helper, or a command it needs, could not be run (and a warning has been shown)
  | NotTried                    -- ^ the helper was found to be unusable before this
  | NotPureFileRefused          -- ^ existing file has non-price content; refused
  | OldPricesParseError String  -- ^ couldn't parse the existing prices file
  | NewPricesParseError String  -- ^ couldn't parse the helper's output

-- | What one commodity's outcome means for the whole prices phase.
outcomeResult :: PricesOutcome -> FetchResult
outcomeResult = \case
  MergedWritten _ _ -> Fetched
  Printed           -> Fetched
  NothingNew        -> Fetched
  NoPrices          -> Fetched
  ScriptUnusable    -> HelperNotRun
  NotTried          -> HelperNotRun
  _                 -> FetchIncomplete

-- | A one-line summary of all the outcomes.
pricesSummary :: [PricesOutcome] -> String
pricesSummary outcomes = "prices: " <> intercalate ", " [show n <> " " <> label | (n, label) <- counts, n > 0]
  where
    count p = length $ filter p outcomes
    counts =
      [(count (\case MergedWritten _ _ -> True; Printed -> True; _ -> False), "updated")
      ,(count (\case NothingNew -> True; _ -> False), "unchanged")
      ,(count (\case NoPrices -> True; _ -> False), "with no prices")
      ,(count (\o -> outcomeResult o /= Fetched && case o of NotTried -> False; _ -> True), "failed")
      ,(count (\case NotTried -> True; _ -> False), "not tried")
      ]

-- | Quick textual safeguard: file contains only P directives and blank lines.
isPurePricesFile :: T.Text -> Bool
isPurePricesFile =
  all (\line -> let l = T.strip line in T.null l || "P" `T.isPrefixOf` l)
  . T.lines

-- | Load existing P directives from a file. Empty list if file is missing.
-- Returns Left if the file exists but contains content other than P
-- directives / blank lines, or if it can't be parsed.
loadExistingPrices :: FilePath -> IO (Either PricesOutcome [PriceDirective])
loadExistingPrices f = do
  exists <- doesFileExist f
  if not exists
    then return (Right [])
    else do
      txt <- T.readFile f
      if not (isPurePricesFile txt)
        then return (Left NotPureFileRefused)
        else either (Left . OldPricesParseError) Right <$> parsePrices txt

-- | Merge new prices into a destination file (creating if needed).
-- 'newcontent' is the raw text we'd otherwise write — a journal-format
-- blob produced by the helper. Existing prices win on key conflicts;
-- new prices on unseen keys are added. The merged set is written sorted
-- ascending by (date, from, to). If nothing new would be added, the file
-- is left untouched.
mergeAndWritePrices :: FilePath -> T.Text -> IO PricesOutcome
mergeAndWritePrices outfile newcontent = do
  eexisting <- loadExistingPrices outfile
  case eexisting of
    Left outcome -> return outcome
    Right existing -> do
      enew <- parsePrices newcontent
      case enew of
        Left e -> return (NewPricesParseError e)
        Right newpds -> do
          let existingKeys = S.fromList (map priceKey existing)
              added        = filter ((`S.notMember` existingKeys) . priceKey) newpds
          if null added
            then return NothingNew
            else do
              let merged = sortOn priceKey (existing <> added)
                  out    = T.unlines (map showPriceDirective merged)
              createDirectoryIfMissing True (takeDirectory outfile)
              T.writeFile outfile out
              return (MergedWritten (length existing) (length added))

-- | Report the outcome of merging prices into a file, on stderr.
reportOutcome :: FilePath -> PricesOutcome -> IO ()
reportOutcome outfile = \case
  MergedWritten ex ad ->
    hPutStrLn stderr $ "wrote " <> outfile <> " (existing " <> show ex <> ", added " <> show ad <> ")"
  NothingNew ->
    hPutStrLn stderr $ outfile <> ": no new prices"
  NotPureFileRefused ->
    warnIO $ "not updating " <> outfile <> ", because it contains content other than P directives, which would be lost."
  OldPricesParseError msg ->
    warnIO $ "not updating " <> outfile <> ", because its existing prices could not be read: " <> msg
  NewPricesParseError msg ->
    warnIO $ "not updating " <> outfile <> ", because " <> pricesScriptName <> "'s output could not be read: " <> msg
  _ -> return ()

-- | Identify the (earliest, latest) posting date for each commodity used in these postings' main amounts.
commodityDateSpansByCode :: [Posting] -> M.Map CurrencyCode (Day, Day)
commodityDateSpansByCode = foldl' addPosting M.empty
  where
    addPosting m p = foldl' (addCode (postingDate p)) m (codesIn p)
    addCode d m c  = M.insertWith merge c (d, d) m
    merge (s1, e1) (s2, e2) = (min s1 s2, max e1 e2)
    codesIn p      = map (toCurrencyCode . acommodity) $ amountsRaw (pamount p)
