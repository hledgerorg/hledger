{-|

The @get@ command fetches data for the journal:

1. Transactions, by running a @getdata@ helper script in the journal's
   @data/@ directory.
2. Market prices, by running a @getprices@ helper script in the journal's
   @prices/@ directory.

Each phase is skipped (with a notice) when its helper is not present.

-}

{-# LANGUAGE CPP                 #-}
{-# LANGUAGE OverloadedStrings   #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell     #-}

module Hledger.Cli.Commands.Get (
  getmode
 ,getcmd
) where

import Control.Exception (IOException, try)
import Control.Monad (unless, when, (>=>))
import Data.ByteString.Char8 qualified as B8
import Data.Char (isAlphaNum, isSpace)
import Data.List (intercalate, nub, partition, sortOn)
#if !MIN_VERSION_base(4,20,0)
import Data.List (foldl')
#endif
import Data.Map.Strict qualified as M
import Data.Maybe (catMaybes)
import Data.Set qualified as S
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Data.Time.Calendar (Day)
import System.Console.CmdArgs.Explicit
import System.Directory (createDirectoryIfMissing, doesFileExist)
import System.Exit (ExitCode(..))
import System.FilePath (takeDirectory, (</>))
import System.IO (hPutStr, hPutStrLn, stderr)
import System.Process (cwd, proc, readCreateProcessWithExitCode)

import Hledger
import Hledger.Cli.CliOptions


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
-- with -t/--transactions or -p/--prices, runs only the selected phase(s).
getcmd :: CliOpts -> Journal -> IO ()
getcmd opts@CliOpts{rawopts_=rawopts} j = do
  let
    txns    = boolopt "transactions" rawopts
    prices  = boolopt "prices" rawopts
    noflags = not txns && not prices
  when (txns   || noflags) $ fetchData opts j
  when (prices || noflags) $ fetchPrices opts j

-- | Like 'warn' but throws away the trailing-action argument; for the common
-- "log a warning, then continue" pattern.
warn_ :: String -> IO ()
warn_ msg = warn msg (return ())

-- | Show a helper script's command line on stderr (stdout is kept for data).
logCommand :: Bool -> String -> IO ()
logCommand dryRun cmdline = hPutStrLn stderr $ (if dryRun then "would run: " else "running: ") <> cmdline


-- ====================================================================
-- 2. Data fetching (transactions)
-- ====================================================================

dataScriptName :: FilePath
dataScriptName = "getdata"

-- | Run the data-fetching phase. If data/getdata is present, runs it with cwd = data/, forwarding both
-- its stdout and its stderr to our stderr (it saves its data in files, so its
-- output is progress information, and stdout is kept for data). If the helper
-- is missing, logs a skip notice and returns.
fetchData :: CliOpts -> Journal -> IO ()
fetchData CliOpts{rawopts_=rawopts} j = do
  let
    dryRun  = boolopt "dry-run" rawopts
    jdir    = takeDirectory (journalFilePath j)
    dataDir = jdir </> dataDirName
    script  = dataDir </> dataScriptName
  exists <- doesFileExist script
  if not exists
    then hPutStrLn stderr $ "no " <> script <> " script, skipping data fetch"
    else do
      let cmdline = "cd " <> dataDir <> " && " <> dataScriptName
      logCommand dryRun cmdline
      unless dryRun $ do
        eres <- try (readCreateProcessWithExitCode (proc script []){cwd = Just dataDir} "")
                  :: IO (Either IOException (ExitCode, String, String))
        case eres of
          Left e ->
            warn_ $ dataScriptName <> " failed: " <> show e
          Right (ec, out, err) -> do
            hPutStr stderr out
            hPutStr stderr err
            case ec of
              ExitFailure n -> warn_ $ dataScriptName <> " exited " <> show n
              ExitSuccess   -> return ()


-- ====================================================================
-- 3. Prices fetching
-- ====================================================================

pricesScriptName :: FilePath
pricesScriptName = "getprices"

pricesDirName :: FilePath
pricesDirName = "prices"

-- | The path of the per-commodity prices file in 'dir' for the given code.
pricesFileFor :: FilePath -> CurrencyCode -> FilePath
pricesFileFor dir code = dir </> pricesDirName </> T.unpack code <> ".prices"

-- | Parse a journal-format text blob and extract its P directives.
parsePrices :: T.Text -> IO (Either String [PriceDirective])
parsePrices txt = do
  hdl <- textToHandle txt
  fmap jpricedirectives <$> runExceptT (readJournal definputopts Nothing hdl)

-- | How the command's stdout will be presented, used only for logging.
-- The actual file write is done by the merge code at the end of the run.
data Redirect
  = ToStdout         -- ^ stdout (-o -); shown without any "> ..." suffix
  | ToFile FilePath  -- ^ collected into a file; shown as " >FILE"

redirSuffix :: Redirect -> String
redirSuffix ToStdout    = ""
redirSuffix (ToFile f)  = " >" <> f

-- | Run the prices-fetching phase. If prices/getprices is present, iterates over journal commodities
-- and invokes the helper once per commodity, merging results into
-- prices/<COMM>.prices files. If the helper is missing, logs a skip notice
-- and returns.
fetchPrices :: CliOpts -> Journal -> IO ()
fetchPrices CliOpts{rawopts_=rawopts} j = do
  let
    dryRun  = boolopt "dry-run" rawopts
    moutput = case stringopt "output" rawopts of
                "" -> Nothing
                s  -> Just s
    jdir     = takeDirectory (journalFilePath j)
    script   = jdir </> pricesDirName </> pricesScriptName
  exists <- doesFileExist script
  if not exists
    then hPutStrLn stderr $ "no " <> script <> " script, skipping prices fetch"
    else do
      today <- getCurrentDay
      let
        base      = journalBaseCurrencyCode j
        commspans = commodityDateSpansByCode (journalPostings j)
        runFor    = runFetch script base commspans today dryRun
      codes <- withoutUnsafe script base id $ nub . filter (/= base) . map toCurrencyCode $ journalCommoditiesUsed j
      case moutput of
        Just "-" ->
          mapM_ (\code -> runFor ToStdout code >>= maybe (return ()) T.putStr) codes
        Just outfile -> do
          outs <- mapM (runFor (ToFile outfile)) codes
          let combined = T.concat (catMaybes outs)
          unless (T.null combined) $
            mergeAndWritePrices outfile combined >>= reportOutcome outfile
        Nothing ->
          mapM_ (\code -> do
                  let outfile = pricesFileFor jdir code
                  mout <- runFor (ToFile outfile) code
                  maybe (return ()) (mergeAndWritePrices outfile >=> reportOutcome outfile) mout)
                codes

-- | Fetch prices for one commodity. Logs the command line (see 'logCommand'),
-- runs the script (unless dry-run), and forwards its stderr.
-- Returns 'Nothing' if there are no prices to write — either because the
-- script failed (in which case a warning has been logged to stderr) or
-- because it produced no output. Otherwise returns 'Just' the captured stdout.
runFetch :: FilePath -> CurrencyCode -> M.Map CurrencyCode (Day, Day) -> Day -> Bool
         -> Redirect -> CurrencyCode -> IO (Maybe T.Text)
runFetch script base commspans today dryRun redir code =
  case M.lookup code commspans of
    Nothing -> return Nothing
    Just (start, _end) -> do
      let code'   = T.unpack code
          args    = [T.unpack base, code', show start, show today]
          cmdline = unwords (pricesScriptName : args) <> redirSuffix redir
      logCommand dryRun cmdline
      if dryRun
        then return Nothing
        else do
          eres <- try (readCreateProcessWithExitCode (proc script args) "")
                    :: IO (Either IOException (ExitCode, String, String))
          case eres of
            Left e -> do
              warn_ $ pricesScriptName <> " failed for " <> code' <> ": " <> show e
              return Nothing
            Right (ec, out, err) -> do
              hPutStr stderr err
              case ec of
                ExitFailure n -> do
                  warn_ $ pricesScriptName <> " exited " <> show n <> " for " <> code'
                  return Nothing
                ExitSuccess ->
                  return $ if null out then Nothing else Just (T.pack out)

-- | Does this script contain the line in 2.0 and 2.0.1's starter getprices script
-- which could run shell code found in commodity symbols ? (Ignoring commented-out lines.)
-- Users' copies of that script are not updated when they upgrade hledger, so we check for it.
isUnsafePricesScript :: FilePath -> IO Bool
isUnsafePricesScript f = either (const False) (any isUnsafeLine . B8.lines) <$> (try (B8.readFile f) :: IO (Either IOException B8.ByteString))
  where
    isUnsafeLine l = not ("#" `B8.isPrefixOf` B8.dropWhile isSpace l) && "eval \"$CMD\"" `B8.isInfixOf` l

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
        <> "Please replace it: see https://hledger.org/hledger.html#updating-getprices"
      let (ok, notok) = partition (\x -> isShellSafe base && isShellSafe (code x)) xs
      unless (null notok) $ warnIO $
        "until then, not fetching prices for: " <> intercalate ", " (map (T.unpack . code) notok)
      return ok

-- | Key by which we deduplicate two P directives.
priceKey :: PriceDirective -> (Day, CommoditySymbol, CommoditySymbol)
priceKey pd = (pddate pd, pdcommodity pd, acommodity (pdamount pd))

-- | Outcome of attempting to merge new prices into a file.
data MergeOutcome
  = MergedWritten Int Int       -- ^ wrote the file: existing kept, new added
  | NothingNew                  -- ^ no new keys; file untouched
  | NotPureFileRefused          -- ^ existing file has non-price content; refused
  | PriceParseError String      -- ^ couldn't parse a prices blob

-- | Quick textual safeguard: file contains only P directives and blank lines.
isPurePricesFile :: T.Text -> Bool
isPurePricesFile =
  all (\line -> let l = T.strip line in T.null l || "P" `T.isPrefixOf` l)
  . T.lines

-- | Load existing P directives from a file. Empty list if file is missing.
-- Returns Left if the file exists but contains content other than P
-- directives / blank lines, or if it can't be parsed.
loadExistingPrices :: FilePath -> IO (Either MergeOutcome [PriceDirective])
loadExistingPrices f = do
  exists <- doesFileExist f
  if not exists
    then return (Right [])
    else do
      txt <- T.readFile f
      if not (isPurePricesFile txt)
        then return (Left NotPureFileRefused)
        else either (Left . PriceParseError) Right <$> parsePrices txt

-- | Merge new prices into a destination file (creating if needed).
-- 'newcontent' is the raw text we'd otherwise write — a journal-format
-- blob produced by the helper. Existing prices win on key conflicts;
-- new prices on unseen keys are added. The merged set is written sorted
-- ascending by (date, from, to). If nothing new would be added, the file
-- is left untouched.
mergeAndWritePrices :: FilePath -> T.Text -> IO MergeOutcome
mergeAndWritePrices outfile newcontent = do
  eexisting <- loadExistingPrices outfile
  case eexisting of
    Left outcome -> return outcome
    Right existing -> do
      enew <- parsePrices newcontent
      case enew of
        Left e -> return (PriceParseError ("could not parse new prices: " <> e))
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

-- | Write a one-line summary of a merge outcome to stderr.
reportOutcome :: FilePath -> MergeOutcome -> IO ()
reportOutcome outfile outcome = hPutStrLn stderr $ case outcome of
  MergedWritten ex ad ->
    "wrote " <> outfile <> " (existing " <> show ex <> ", added " <> show ad <> ")"
  NothingNew ->
    outfile <> ": no new prices"
  NotPureFileRefused ->
    "Refusing to overwrite " <> outfile <>
    ": it contains content other than P directives, which would be lost."
  PriceParseError msg ->
    outfile <> ": could not read existing prices: " <> msg

-- | Identify the (earliest, latest) posting date for each commodity used in these postings' main amounts.
commodityDateSpansByCode :: [Posting] -> M.Map CurrencyCode (Day, Day)
commodityDateSpansByCode = foldl' addPosting M.empty
  where
    addPosting m p = foldl' (addCode (postingDate p)) m (codesIn p)
    addCode d m c  = M.insertWith merge c (d, d) m
    merge (s1, e1) (s2, e2) = (min s1 s2, max e1 e2)
    codesIn p      = map (toCurrencyCode . acommodity) $ amountsRaw (pamount p)
