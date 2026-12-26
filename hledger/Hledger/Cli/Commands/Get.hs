{-|

The @get@ command fetches data for the journal:

1. Transactions, by running a @getdata@ helper script in the journal's
   @data/@ directory.
2. Market prices, by running a @getprices@ helper script in the journal's
   @prices/@ directory.

Each phase is skipped (with a notice) when its helper is not present.
If a download fails, there's a warning and the rest is still attempted, since such failures are often temporary.
If a helper can't be run at all, which needs fixing, the rest is still attempted, then the command fails.

Progress is shown on stderr (stdout is kept for data): @getdata@'s output as it happens, since it might ask for input,
then the names of the files it saved;
and for prices, one line per commodity, with @getprices@' messages and command line only when there's a problem.
Several commodities' prices are downloaded at once; those which fail are retried one at a time.
With --debug, all commands and script output are shown as they happen, and prices are downloaded one at a time.

-}

{-# LANGUAGE CPP                 #-}
{-# LANGUAGE LambdaCase          #-}
{-# LANGUAGE MultiWayIf          #-}
{-# LANGUAGE OverloadedStrings   #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell     #-}
{-# LANGUAGE TupleSections       #-}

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

import Control.Concurrent (forkIO, killThread, modifyMVar, newEmptyMVar, newMVar, putMVar, readMVar, swapMVar, takeMVar)
import Control.Exception (IOException, SomeException, finally, throwIO, try)
import Control.Monad (filterM, forM, forM_, replicateM, unless, when)
import Data.Bifunctor (first)
import Data.ByteString.Char8 qualified as B8
import Data.Char (isAlphaNum, isSpace)
import Data.Either (fromRight)
import Data.List (intercalate, isPrefixOf, nub, partition, sortOn)
#if !MIN_VERSION_base(4,20,0)
import Data.List (foldl')
#endif
import Data.Map.Strict qualified as M
import Data.Maybe (catMaybes, fromMaybe, listToMaybe)
import Data.Set qualified as S
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Text.Encoding.Error (lenientDecode)
import Data.Text.IO qualified as T
import Data.Time.Calendar (Day)
import Data.Time.Clock (UTCTime)
import GHC.IO.Handle (hDuplicate)
import System.Console.ANSI (Color(..), ColorIntensity(..), ConsoleIntensity(..), ConsoleLayer(..), SGR(..), setSGRCode)
import System.Console.CmdArgs.Explicit
import System.Directory (canonicalizePath, createDirectoryIfMissing, doesFileExist, getFileSize, getModificationTime, listDirectory, makeAbsolute, makeRelativeToCurrentDirectory)
import System.Exit (ExitCode(..))
import System.FilePath (isPathSeparator, makeValid, takeDirectory, takeExtension, takeFileName, (</>))
import System.IO (Handle, hClose, hPutStr, hPutStrLn, stderr)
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
  -- Failures are visible in the output above; but a getdata failure could be a long way above, so repeat that.
  when noflags $ warnIfIncomplete dataresult
  when (max dataresult pricesresult == HelperNotRun) $ error' "a helper script, or a command it needs, could not be run. See the messages above."

-- | The result of a fetching phase, from best to worst.
data FetchResult
  = Fetched          -- ^ nothing failed (or there was nothing to do)
  | FetchIncomplete  -- ^ some data could not be fetched or saved; trying again later might work
  | HelperNotRun     -- ^ the helper script, or a command it needs, could not be run; this needs fixing
  deriving (Eq, Ord)

-- | Remind the user, after any other output, that some data could not be fetched.
warnIfIncomplete :: FetchResult -> IO ()
warnIfIncomplete result = when (result == FetchIncomplete) $ warnIO "some data could not be fetched, see the messages above."

-- | Show a line of progress information on stderr (stdout is kept for data).
logLn :: String -> IO ()
logLn = hPutStrLn stderr

-- | Show the heading of a fetching phase, in bold if supported. The phase's results are shown below it, indented.
logHeading :: String -> IO ()
logHeading s = styled [SetConsoleIntensity BoldIntensity] s >>= logLn

-- | Color this text, if color should be used on stderr.
colored :: Color -> String -> IO String
colored c = styled [SetColor Foreground Vivid c]

-- | Style this text, if color should be used on stderr.
styled :: [SGR] -> String -> IO String
styled sgrs s = do
  usecolor <- useColorOnStderr
  return $ if usecolor then setSGRCode sgrs <> s <> setSGRCode [Reset] else s

-- | Should commands, and all of their output, be shown as they happen ?
showAll :: Bool
showAll = debugLevel >= 1

-- | Show a file path as a shell argument, relative to the current directory if it's below that.
showPathArg :: FilePath -> IO String
showPathArg = fmap shellQuoteIfNeeded . makeRelativeToCurrentDirectory


-- | Say that a phase is being skipped because its helper script does not exist, and how to add one.
logNoScript :: String -> FilePath -> IO ()
logNoScript phase script = do
  scriptarg <- showPathArg script
  logLn $ phase <> ": no " <> scriptarg <> " script, skipping (to add one: " <> addScriptsCommand jdir <> ")"
  where jdir = takeDirectory $ takeDirectory script

-- | The command which adds any missing helper scripts to this directory, where the main journal file is.
addScriptsCommand :: FilePath -> String
addScriptsCommand jdir = "hledger init --template get " <> shellQuoteIfNeeded jdir

-- | The result of running a helper script.
data HelperResult
  = HelperSucceeded HelperOutput   -- ^ it exited successfully
  | HelperFailed Int HelperOutput  -- ^ it exited with this non-zero exit code
  | HelperNotStarted String        -- ^ it could not be run, as this message explains

-- | What a helper script's non-zero exit code means for its phase.
exitCodeResult :: Int -> FetchResult
exitCodeResult n = if n == commandNotFound then HelperNotRun else FetchIncomplete

-- | The exit code which, by the usual shell convention, means that a command the script needs was not found.
commandNotFound :: Int
commandNotFound = 127

-- | A helper script's stdout and stderr, if captured.
data HelperOutput = HelperOutput
  { helperStdout :: T.Text
  , helperStderr :: T.Text
  }

-- | What to do with a helper script's stdout or stderr.
data HelperStream
  = ShowLive  -- ^ show it on our stderr, immediately
  | Capture   -- ^ return it
  deriving (Eq)

-- | Run a helper script with these arguments, optionally in another directory.
-- Its stdin is the terminal, if ours is, so it can ask for passwords etc.
-- (otherwise it's empty, so that the script won't consume input meant for hledger, such as run's commands).
runHelper :: FilePath -> [String] -> Maybe FilePath -> HelperStream -> HelperStream -> IO HelperResult
runHelper script args mdir stdoutmode stderrmode = do
  absscript <- makeAbsolute script  -- so that it's still found from another directory
  interactive <- isStdinTerminal
  eres <- try $ do
    outstream <- streamFor stdoutmode
    errstream <- streamFor stderrmode
    let helper = (proc absscript args)
          { cwd     = mdir
          , std_in  = if interactive then Inherit else CreatePipe
          , std_out = outstream
          , std_err = errstream
          }
    withCreateProcess helper $ \mstdin mstdout mstderr ph -> do
      mapM_ hClose mstdin
      getErr <- maybe (return $ return "") readInBackground mstderr  -- read both at once, so neither can fill up and block
      out <- maybe (return "") T.hGetContents mstdout
      err <- getErr
      ec  <- waitForProcess ph
      return (ec, HelperOutput out err)
  case eres :: Either IOException (ExitCode, HelperOutput) of
    Left e
      | isPermissionError e -> do
          scriptarg <- showPathArg script
          return $ HelperNotStarted $ scriptarg <> " is not executable. You can fix it with: chmod +x " <> scriptarg
      | otherwise -> return $ HelperNotStarted $ takeFileName script <> " could not be run: " <> show e
    Right (ExitSuccess, output)   -> return $ HelperSucceeded output
    Right (ExitFailure n, output) -> return $ HelperFailed n output
  where
    streamFor = \case
      Capture  -> return CreatePipe
      ShowLive -> UseHandle <$> hDuplicate stderr  -- a duplicate, because it will be closed

-- | Start reading all of this handle's content, in another thread.
-- Returns an action which waits for that to finish and returns the content.
-- Any undecodable text is replaced, and any read error is ignored; it's intended for messages, not data.
readInBackground :: Handle -> IO (IO T.Text)
readInBackground h = do
  var <- newEmptyMVar
  _ <- forkIO $ (try (B8.hGetContents h) :: IO (Either IOException B8.ByteString))
    >>= putMVar var . either (const "") (TE.decodeUtf8With lenientDecode)
  return $ takeMVar var

-- | Start running these actions in other threads, in order, at most this many at once.
-- Meanwhile, run the given function with a list of actions which wait for and return each one's result
-- (or rethrow its exception). When the function ends, any actions still running are stopped.
withConcurrently :: forall a b. Int -> [IO a] -> ([IO a] -> IO b) -> IO b
withConcurrently n actions f = do
  jobs  <- forM actions $ \action -> do
    var <- newEmptyMVar
    return (try action >>= putMVar var, readMVar var >>= either (throwIO :: SomeException -> IO a) return)
  queue <- newMVar $ map fst jobs
  let
    worker = modifyMVar queue (\js -> return (drop 1 js, listToMaybe js)) >>= mapM_ (>> worker)
  threads <- replicateM n $ forkIO worker
  f (map snd jobs) `finally` (swapMVar queue [] >> mapM_ killThread threads)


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
    then logNoScript "Transactions" script >> return Fetched
    else do
      dirarg <- showPathArg dataDir
      let cmdline = "cd " <> dirarg <> " && ./" <> dataScriptName
      if dryRun
        then logLn ("would run: " <> cmdline) >> return Fetched
        else do
          logHeading $ "Transactions: running " <> dataDirName <> "/" <> dataScriptName
          when showAll $ logLn $ "running: " <> cmdline
          oldfiles <- dataFiles dataDir
          result <- runHelper script [] (Just dataDir) ShowLive ShowLive
          newfiles <- dataFiles dataDir
          let showsaved = logLn $ "  " <> savedFilesSummary [(f, size) | (f, info@(_, size)) <- M.toList newfiles, M.lookup f oldfiles /= Just info]
          case result of
            HelperSucceeded _    -> showsaved >> return Fetched
            HelperFailed n _     -> do
              warnIO $ dataScriptName <> " failed, with exit code " <> show n
              showsaved
              return $ exitCodeResult n
            HelperNotStarted msg -> warnIO msg >> return HelperNotRun

-- | The files directly in this directory, with their modification time and size, so we can see which ones a script saves.
-- Hidden and temporary (.tmp) files are ignored, and so are any which can't be read.
dataFiles :: FilePath -> IO (M.Map FilePath (UTCTime, Integer))
dataFiles dir = do
  names <- filter (\f -> not ("." `isPrefixOf` f) && takeExtension f /= ".tmp") . fromRight [] <$> tryIO (listDirectory dir)
  M.fromList . catMaybes <$> forM names (\f -> do
    let path = dir </> f
    isfile <- doesFileExist path
    info   <- tryIO $ (,) <$> getModificationTime path <*> getFileSize path
    return $ if isfile then (f,) <$> either (const Nothing) Just info else Nothing)
  where
    tryIO = try :: IO a -> IO (Either IOException a)

-- | Describe the data files saved by the script, given their names and sizes; naming them if there are just a few.
-- They were not necessarily new, or changed: we can't tell if they contain any new transactions.
-- But we do point out any which are empty, since that's often caused by a failed download.
savedFilesSummary :: [(FilePath, Integer)] -> String
savedFilesSummary files
  | n == 0     = "no files saved in " <> dataDirName <> "/"
  | n <= 5     = saved <> ": " <> intercalate ", " [f <> (if size == 0 then " (empty)" else "") | (f, size) <- files]
  | nempty > 0 = saved <> " (" <> show nempty <> " empty)"
  | otherwise  = saved
  where
    n      = length files
    nempty = length $ filter ((== 0) . snd) files
    saved  = show n <> (if n == 1 then " file" else " files") <> " saved"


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

-- | How many commodities' prices to download at once.
-- Enough to be much faster, but not so many as to trouble the providers.
maxPriceDownloads :: Int
maxPriceDownloads = 4

-- | Run the prices-fetching phase. If prices/getprices is present, runs it for each of the journal's commodities
-- other than the base currency (several at once, except with --debug),
-- merging the results into prices/<COMM>.prices files (see 'mergeAndWritePrices').
-- Shows the outcome for each commodity, then a summary, and if the journal doesn't include the updated files, says how to do that.
-- If the helper is missing, logs a skip notice.
fetchPrices :: CliOpts -> Journal -> IO FetchResult
fetchPrices opts@CliOpts{rawopts_=rawopts} j = do
  today <- getCurrentDay
  scriptarg <- showPathArg script
  let
    args (code, start) = [T.unpack base, T.unpack code, show start, show today]
    -- This doesn't show the output being redirected to the prices file, since that would lose older prices.
    cmdline fetch = unwords $ scriptarg : map shellQuoteIfNeeded (args fetch)

    -- Start downloading each commodity's prices, then save them and show the outcomes, in order.
    fetchAll fetches
      | n > 1     = withConcurrently n downloads $ \waits -> saveAll width [] $ zip fetches $ zipWith (orRetry waits) waits downloads
      | otherwise = saveAll width [] $ zip fetches downloads
      where
        n         = if showAll then 1 else min maxPriceDownloads (length fetches)
        downloads = map download fetches
        width     = foldl' max 0 $ map (strWidth . T.unpack . fst) fetches

    -- Some providers reject simultaneous requests. So if a download fails, let the others finish, then try it again alone.
    orRetry others wait retry = wait >>= \case
      HelperFailed n _ | n /= commandNotFound -> sequence_ others >> retry
      result -> return result

    download fetch = do
      when showAll $ logLn $ "running: " <> cmdline fetch
      runHelper script (args fetch) Nothing Capture (if showAll then ShowLive else Capture)

    -- Wait for and save each download, showing the outcomes, stopping early if the script can't be run.
    -- When it fails because a command it needs is missing, it might still work for other commodities, so continue;
    -- but show the details only if they are different from last time.
    saveAll _ _ [] = return []
    saveAll width lastmissing ((fetch@(code, _), getresult) : rest) = do
      let label = "  " <> T.unpack code <> replicate (width - strWidth (T.unpack code)) ' ' <> "  "
      unless showAll $ hPutStr stderr label  -- show what we are waiting for
      (outcome, details) <- getresult >>= save fetch
      status <- showOutcome outcome
      logLn $ (if showAll then label else "") <> status
      let ismissing = outcome == FetchFailed commandNotFound
      unless (ismissing && details == lastmissing) $ forM_ details $ logLn . ("      " <>)
      ((outfile code, outcome) :) <$>
        if outcome == ScriptNotRun
        then return [(outfile c, NotTried) | ((c, _), _) <- rest]
        else saveAll width (if ismissing then details else lastmissing) rest

    -- Save one commodity's downloaded prices, returning the outcome and any details worth showing.
    save fetch@(code, _) = \case
      HelperSucceeded output -> savePrices (outfile code) (helperStdout output) >>= \case
        Left err       -> return (SaveFailed, lines err)
        Right NoPrices -> return (NoPrices, messages output)
        Right outcome  -> return (outcome, [])
      HelperFailed n output -> return
        (FetchFailed n
        ,[cmdline fetch | not showAll, n /= commandNotFound] <> messages output <> filter (not . ("P " `isPrefixOf`)) (map T.unpack $ T.lines $ helperStdout output)
        )
      HelperNotStarted msg -> return (ScriptNotRun, [msg])
    messages = map T.unpack . T.lines . helperStderr

  exists <- doesFileExist script
  if not exists
    then logNoScript "Prices" script >> return Fetched
    else do
      fetches <- withoutUnsafe script base fst
        [(code, start) | code <- codes, Just (start, _) <- [M.lookup code commspans]]
      if | null fetches -> logLn "Prices: no commodities to fetch prices for" >> return Fetched
         | dryRun       -> mapM_ (logLn . ("would run: " <>) . cmdline) fetches >> return Fetched
         | otherwise    -> do
            logHeading $ "Prices in " <> T.unpack base <> ": running " <> pricesDirName <> "/" <> pricesScriptName
            outcomes <- fetchAll fetches
            when (length outcomes > 1) $ pricesSummary (map snd outcomes) >>= logLn . ("  " <>)
            unincluded <- filesNotInJournal opts j $ nub [f | (f, PricesAdded _ _) <- outcomes]
            unless (null unincluded) $ hPutStr stderr $ unlines
              ["These prices files are not included in the journal, so reports will not use them:"
              ,"  " <> intercalate ", " (map takeFileName unincluded)
              ,"To include all prices files, add this line to " <> journalFilePath j <> ":"
              ,"  include " <> pricesDirName <> "/*.prices"
              ]
            return $ foldl' max Fetched $ map (outcomeResult . snd) outcomes
  where
    dryRun    = boolopt "dry-run" rawopts
    moutput   = maybestringopt "output" rawopts
    jdir      = takeDirectory (journalFilePath j)
    script    = jdir </> pricesDirName </> pricesScriptName
    base      = journalBaseCurrencyCode j
    commspans = commodityDateSpansByCode (journalPostings j)
    codes     = nub . filter (/= base) . map toCurrencyCode $ journalCommoditiesUsed j
    outfile code = fromMaybe (pricesFileFor jdir code) moutput

-- | Merge some fetched prices into a file; or if the file is "-", print them.
savePrices :: FilePath -> T.Text -> IO (Either String PricesOutcome)
savePrices "-" txt = T.putStr txt >> return (Right Printed)
savePrices f txt = mergeAndWritePrices f txt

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
  = PricesAdded Int Day  -- ^ wrote this many new prices to the file; its latest price is now on this date
  | NothingNew Day       -- ^ no new prices, file untouched; its latest price is on this date
  | Printed              -- ^ printed on stdout
  | NoPrices             -- ^ the helper succeeded but provided no prices
  | FetchFailed Int      -- ^ the helper failed, with this exit code
  | SaveFailed           -- ^ the prices could not be read or saved
  | ScriptNotRun         -- ^ the helper could not be run
  | NotTried             -- ^ the helper could not be run before this
  deriving (Eq)

-- | What one commodity's outcome means for the whole prices phase.
outcomeResult :: PricesOutcome -> FetchResult
outcomeResult = \case
  FetchFailed n -> exitCodeResult n
  SaveFailed    -> FetchIncomplete
  ScriptNotRun  -> HelperNotRun
  NotTried      -> HelperNotRun
  _             -> Fetched

-- | Describe one commodity's outcome, with color if appropriate.
showOutcome :: PricesOutcome -> IO String
showOutcome = \case
  PricesAdded n latest -> (<> ", latest " <> show latest) <$> colored Green (show n <> " new")
  NothingNew latest    -> return $ "unchanged, latest " <> show latest
  Printed              -> return "printed"
  NoPrices             -> return "no prices"
  FetchFailed n        -> colored Red $ "failed (exit code " <> show n <> ")"
  SaveFailed           -> colored Red "failed"
  ScriptNotRun         -> colored Red "failed"
  NotTried             -> return "not tried"

-- | A one-line summary of all the outcomes.
pricesSummary :: [PricesOutcome] -> IO String
pricesSummary outcomes = do
  parts <- sequence [style $ show n <> " " <> label | (n, label, style) <- counts, n > 0]
  return $ show (length outcomes) <> " commodities: " <> intercalate ", " parts
  where
    count p = length $ filter p outcomes
    counts =
      [(count (\case PricesAdded _ _ -> True; Printed -> True; _ -> False), "updated", colored Green)
      ,(count (\case NothingNew _ -> True; _ -> False), "unchanged", return)
      ,(count (\case NoPrices -> True; _ -> False), "with no prices", return)
      ,(count (\o -> outcomeResult o /= Fetched && o /= NotTried), "failed", colored Red)
      ,(count (\case NotTried -> True; _ -> False), "not tried", return)
      ]

-- | Quick textual safeguard: file contains only P directives and blank lines.
isPurePricesFile :: T.Text -> Bool
isPurePricesFile =
  all (\line -> let l = T.strip line in T.null l || "P" `T.isPrefixOf` l)
  . T.lines

-- | Load existing P directives from a file. Empty list if file is missing.
-- Returns an error message if the file exists but contains content other than P
-- directives / blank lines, or if it can't be parsed.
loadExistingPrices :: FilePath -> IO (Either String [PriceDirective])
loadExistingPrices f = do
  exists <- doesFileExist f
  if not exists
    then return (Right [])
    else do
      txt <- T.readFile f
      if not (isPurePricesFile txt)
        then return $ Left "it contains content other than P directives, which would be lost."
        else first ("its existing prices could not be read: " <>) <$> parsePrices txt

-- | Merge new prices into a destination file (creating if needed).
-- 'newcontent' is the raw text we'd otherwise write — a journal-format
-- blob produced by the helper. Existing prices win on key conflicts;
-- new prices on unseen keys are added. The merged set is written sorted
-- ascending by (date, from, to). If nothing new would be added, the file
-- is left untouched. If something goes wrong, returns an error message.
mergeAndWritePrices :: FilePath -> T.Text -> IO (Either String PricesOutcome)
mergeAndWritePrices outfile newcontent = do
  outpath <- makeRelativeToCurrentDirectory outfile
  let notUpdating err = return $ Left $ "not updating " <> outpath <> ", because " <> err
  parsePrices newcontent >>= \case
    Left err -> notUpdating $ pricesScriptName <> "'s output could not be read: " <> err
    Right [] -> return $ Right NoPrices
    Right newpds@(p:ps) -> loadExistingPrices outfile >>= \case
      Left err -> notUpdating err
      Right existing -> do
        let existingKeys = S.fromList (map priceKey existing)
            added        = filter ((`S.notMember` existingKeys) . priceKey) newpds
            latest       = foldl' max (pddate p) $ map pddate $ ps <> existing
        if null added
          then return $ Right $ NothingNew latest
          else do
            let merged = sortOn priceKey (existing <> added)
            createDirectoryIfMissing True (takeDirectory outfile)
            T.writeFile outfile $ T.unlines $ map showPriceDirective merged
            return $ Right $ PricesAdded (length added) latest

-- | Identify the (earliest, latest) posting date for each commodity used in these postings' main amounts.
commodityDateSpansByCode :: [Posting] -> M.Map CurrencyCode (Day, Day)
commodityDateSpansByCode = foldl' addPosting M.empty
  where
    addPosting m p = foldl' (addCode (postingDate p)) m (codesIn p)
    addCode d m c  = M.insertWith merge c (d, d) m
    merge (s1, e1) (s2, e2) = (min s1 s2, max e1 e2)
    codesIn p      = map (toCurrencyCode . acommodity) $ amountsRaw (pamount p)
