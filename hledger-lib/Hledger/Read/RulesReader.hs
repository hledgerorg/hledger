--- * module
--- ** doc
-- In Emacs, use TAB on lines beginning with "-- *" to collapse/expand sections.
{-|

A reader for a CSV rules file. 
This reads the actual data from a file specified by a `source` rule
or from a similarly-named file in the same directory.

Most of the code for reading rules files and csv files is in this module.
-}
-- Lots of haddocks in this file are for non-exported types.
-- Here's a command that will render them:
-- stack haddock hledger-lib --fast --no-haddock-deps --haddock-arguments='--ignore-all-exports' --open

--- ** language
{-# LANGUAGE CPP    #-}
{-# LANGUAGE FlexibleInstances    #-}
{-# LANGUAGE OverloadedStrings    #-}
{-# LANGUAGE RecordWildCards      #-}
{-# LANGUAGE ScopedTypeVariables  #-}
{-# LANGUAGE ViewPatterns         #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE TupleSections #-}

--- ** exports
module Hledger.Read.RulesReader (
  -- * Reader
  reader,
  -- * Misc.
  dataFileFor,
  rulesFileFor,
  getRulesFile,
  readRules,
  rulesEncoding,
  readJournalFromCsv,
  readParsedJournalFromCsv,
  parseBalanceAssertionType,
  -- * Tests
  tests_RulesReader,
)
where

--- ** imports
import Prelude hiding (Applicative(..))
import Control.Applicative (Applicative(..))
import Control.Concurrent (forkIO)
import Control.DeepSeq (deepseq)
import Control.Exception.Safe (catchAny, tryIO)
import Control.Monad (guard, mfilter, unless, void, when)
import Control.Monad.Except       (ExceptT(..), liftEither, throwError, withExceptT)
import Control.Monad.Fail qualified as Fail
import Control.Monad.IO.Class     (MonadIO, liftIO)
import Control.Monad.State.Strict (StateT, get, gets, modify', evalStateT)
import Control.Monad.Trans.Class  (lift)
import Data.Char                  (toLower, toUpper, isAsciiLower, isDigit, isSpace, isAlphaNum)
import Data.Bifunctor             (first, second)
import Data.Bits (xor)
import Data.ByteString qualified as B
import Data.Encoding (encodingFromStringExplicit, DynEncoding)
import Data.Either (fromRight, isLeft, partitionEithers)
import Data.Functor ((<&>))
import Data.Graph (SCC(..), stronglyConnComp)
import Data.List (elemIndex, find, nub, nubBy, sort, sortOn, isInfixOf, isPrefixOf, stripPrefix)
#if !MIN_VERSION_base(4,20,0)
import Data.List (foldl')
#endif
import Data.List.Extra (groupOn)
import Data.List.NonEmpty qualified as NE
import Data.Maybe (catMaybes, fromMaybe, isJust, isNothing, mapMaybe)
import Data.Set qualified as S
import Data.MemoUgly (memo)
import Data.Function (on)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Data.Text.IO qualified as T
import Data.Word (Word8, Word64)
import Data.Time.Clock.POSIX (POSIXTime)
import Data.Time ( Day, TimeZone, UTCTime, LocalTime, ZonedTime(ZonedTime), fromGregorian, toGregorian, utc,
  defaultTimeLocale, getCurrentTimeZone, localDay, parseTimeM, utcToLocalTime, localTimeToUTC, zonedTimeToUTC,
  utcToLocalZonedTime, zonedTimeToLocalTime)
import Safe (atMay, headDef, headMay, lastDef, lastMay, readDef, readMay)
import System.Directory (canonicalizePath, createDirectoryIfMissing, doesDirectoryExist, getHomeDirectory, getModificationTime, listDirectory, removeFile)
import System.Exit      (ExitCode(..))
import System.FilePath (isAbsolute, normalise, splitDirectories, stripExtension, takeBaseName, takeDirectory, takeExtension, takeFileName, (<.>), (</>))
import System.IO       (Handle, hClose, hPutStrLn, stderr, hGetContents')
import System.Process  (CreateProcess(..), StdStream(CreatePipe), shell, waitForProcess, withCreateProcess)
import Data.Foldable (asum)
import Text.Megaparsec hiding (match, parse)
import Text.Megaparsec qualified as P (match)
import Text.Megaparsec.Char (char, digitChar, eol, newline, string)
import Text.Printf (printf)

import Hledger.Data
import Hledger.Utils
import Hledger.Read.ImportState (dedupKeyTagName)
import Hledger.Read.Common (aliasesFromOpts, lotNameWithoutDigitGroups, Reader(..), InputOpts(..), AmountParseKind(..), amountp, amountp', postingamountp, statusp, includeFileParser, journalFinalise, accountnamep, transactioncommentp, postingcommentp )
import Hledger.Write.Csv

--- ** doctest setup
-- $setup
-- >>> :set -XOverloadedStrings

--- ** reader
_READER__________________________________________ = undefined  -- VSCode outline separator


reader :: MonadIO m => Reader m
reader = Reader
  {rFormat     = Rules
  ,rExtensions = ["rules"]
  ,rReadFn     = parse
  -- When included by a journal file, the data is read as usual but not finalised;
  -- the including journal's finalisation handles that.
  ,rParser     = \iopts -> includeFileParser $ \f -> readRulesFileWith iopts f (const pure)
  }

getDownloadDir = do
  home <- getHomeDirectory
  return $ home </> "Downloads"  -- XXX

-- | Read, parse and post-process a "Journal" from the given rules file, or give an error.
-- See 'readRulesFileWith' for details. This ignores the provided input file handle.
parse :: InputOpts -> FilePath -> Handle -> ExceptT String IO Journal
parse iopts rulesfile h = do
  lift $ hClose h -- We don't need it (XXX why ?)
  readRulesFileWith iopts rulesfile $ \adderrorcontext j -> do
    -- apply any command line account aliases. Can fail with a bad replacement pattern.
    j' <- liftEither $ journalApplyAliases (aliasesFromOpts iopts) j
    -- if finalisation fails, show also the CSV record which generated the failing entry
    withExceptT adderrorcontext $
      journalFinalise iopts{balancingopts_=(balancingopts_ iopts){ignore_assertions_=True}} rulesfile "" j'

-- | Read the given rules file and the data it specifies, convert the data to an unfinalised journal,
-- post-process that with the given action (which also receives the error context adder described
-- in 'readJournalFromCsv', useful for annotating finalisation errors), and then archive the data if appropriate.
-- This is the core of the rules reader; it is also used when a rules file is included by a journal file.
-- It provides some extra features like data cleaning/generating commands and data archiving.
--
-- Unlike CsvReader, this ignores the --rules option.
-- Instead, it reads a data file (or data-generating command) specified by the @source@ rule,
-- or if there is no @source@ rule, it raises an error.
--
-- The source rule's path is resolved as follows:
--
-- * @~/foo.csv@ or @/abs/foo.csv@ - used as-is (home is expanded).
-- * @./foo.csv@ or @../foo.csv@ - anchored relative to the rules file's directory (no fallback).
-- * bare filename (@foo.csv@) or other relative path (@sub/foo.csv@) - looked for in
--   the journal's data directory first, otherwise in @~/Downloads@.
--
-- The data directory is the same one used by the @archive@ rule and the @get@ command.
-- By default it is @data/@ next to the main input file.
-- When the input file's directory is unknown, eg when reading from stdin, the data directory is @data/@ next to the rules file.
--
-- The directory comes from 'InputOpts._journaldir', set by the CLI entry points
-- ('withJournal', 'withPossibleJournal', 'journalReload'). Library callers doing a
-- secondary read after a journal has been loaded (the pattern used by the @import@
-- command) should apply 'inputOptsSetJournalDir' to their iopts.
--
-- The source rule can specify a glob pattern: @source foo*.csv@.
-- If the glob pattern matches multiple files, the newest (last modified) file is used (with one exception, described below).
--
-- The source rule can specify a data-cleaning command, after a @|@ separator: @source foo*.csv | sed -e 's/USD/$/g'@.
-- This command is executed by the user's default shell, receives the data file's content on stdin,
-- and should output CSV data suitable for the conversion rules.
-- A # character can be used to comment out the data-cleaning command: @source foo*.csv  # | ...@.
--
-- Or the source rule can specify just a data-generating command, with no file pattern: @source | foo-csv.sh@.
-- In this case the command receives no input; it should output CSV data suitable for the conversion rules.
--
-- If the archive rule is present:
-- 1. After successfully reading the data file or data command and converting to a journal, while doing a non-dry-run import:
-- the data will be archived in an @archive/@ subdirectory of the data directory (see above), auto-creating it if needed.
-- (The subdirectory keeps archived files out of sight of the source rule's glob, which might otherwise re-match them.)
-- The archive file name will be based on the rules file and the data file's modification date and extension
-- (or when the source is a data-generating command: the current date and the ".csv" extension).
-- 2. import will prefer the oldest file matched by a glob pattern (not the newest).
--
-- Balance assertions are not checked when the rules file is read directly;
-- when it is included by a journal file, they are checked along with the rest of the journal.
--
readRulesFileWith :: InputOpts -> FilePath -> ((String -> String) -> ParsedJournal -> ExceptT String IO Journal) -> ExceptT String IO Journal
readRulesFileWith iopts rulesfile postprocess = do

  -- The rules reader does a lot; we must be organised.

  -- 1. gather contextual info
  --  gives: import flag, dryrun flag, rulesdir

  let
    import_  = _importing iopts
    dryrun   = _dryrun iopts
    yn b = if b then "yes" else "no"
  dbg2MsgIO $ "importing? " <> yn import_
  when import_ $ dbg2MsgIO $ "dry run? " <> yn dryrun

  -- 2. parse the source and archive rules
  --  needs: rules file
  --  gives: file pattern, data cleaning/generating command, archive flag

  -- XXX higher-than usual logging priority for file reading (normally 6 or 7), to bypass excessive noise from elsewhere
  (rules, rulesfiles) <- readRules $ dbg1 "reading rules file" rulesfile
  let
    msourcearg = getDirective "source" rules
      -- Nothing -> error' $ rulesfile ++ " source rule must specify a file pattern or a command"
    -- A # anywhere starts a same-line comment, stripped from the whole source value.
    -- Surrounding whitespace is then removed from the whole source argument and from each part of it.
    stripcomment = T.takeWhile (/= '#')
    stripspaces  = T.strip
    mpatandcmd = T.breakOn "|" . stripspaces . stripcomment <$> msourcearg
    mpat =  -- a non-empty file pattern, or nothing
      case T.unpack . stripspaces . fst <$> mpatandcmd of
        Just s | not $ null s -> Just s
        _ -> Nothing
    mcmd = dbg2 "data command" $  -- a non-empty command, or nothing
      mpatandcmd >>= \sc ->
        let c = T.unpack . stripspaces . T.drop 1 . snd $ sc
        in if null c then Nothing else Just c

    archive = isJust (getDirective "archive" rules)

  -- 3. find the file to be read, if any
  --  needs: file pattern, data command, import flag, archive flag, data dir, downloads dir
  --  gives: data file, data file description

  -- The data/ directory lives next to the main journal file.
  -- This is the same directory used by the get command and by the archive rule below.
  let
    journaldir = fromMaybe (takeDirectory $ dbg2 "rulesfile" rulesfile) $ dbg2 "input file directory" $ _journaldir iopts
    datadir    = dbg2 "data directory" $ journaldir </> dataDirName
    datacmddesc = if isJust mpat then "data cleaning command" else "data generating command"

  (mdatafile, datafiledesc) <- dbg2 "data file found ?" <$>
    case (journaldir `seq` datadir `seq` dbg2 "file pattern" mpat, dbg2 datacmddesc mcmd) of
    (Nothing, Nothing) -> error' $ "to make " ++ rulesfile ++ " readable,\n please add a 'source' rule with a non-empty file pattern or command"
    (Nothing, Just _) -> return (Nothing, "")
    (Just pat, _) -> do
      dldir <- liftIO getDownloadDir
      -- Source-rule path resolution (platform-independent):
      --  ./foo or ../foo  -> anchored relative to the rules file's directory (no fallback)
      --  /abs or ~/foo    -> used as-is (no fallback)
      --  bare or sub/foo  -> looked for under the data directory, then ~/Downloads
      let firstSeg = headDef "" $ splitDirectories pat
          anchoredToRulesDir = firstSeg `elem` [".", ".."]
          -- ~ isn't a real path concept; only special as a leading literal segment.
          isAbsoluteOrTilde = isAbsolute pat || firstSeg == "~"
          plainRelative = not anchoredToRulesDir && not isAbsoluteOrTilde
          primarydir = if anchoredToRulesDir then takeDirectory rulesfile else datadir
          primarydesc | anchoredToRulesDir = "relative to rules directory"
                      | otherwise          = "in data directory"
      fs <- liftIO $ do
        primaryfs <- expandGlob primarydir pat >>= sortByModTime
        dbg2IO ("matched files "<>primarydesc<>", oldest first") primaryfs
        if not (null primaryfs) || not plainRelative
          then return primaryfs
          else do
            dlfs <- expandGlob dldir pat >>= sortByModTime
            dbg2IO ("matched files in "<>dldir<>", oldest first") dlfs
            return dlfs
      return $
        if import_ && archive
        then (headMay fs, " oldest file")
        else (lastMay fs, " newest file")

  -- 4. log which file we are reading/importing/cleaning/generating
  --  needs: data file, data file description, import flag

  case (mdatafile, datafiledesc) of
    (Just f, desc) -> dbg1IO ("trying to " ++ (if import_ then "import" else "read") ++ desc) f
    (Nothing, _)   -> return ()

  -- 5. read raw, cleaned or generated data
  --  needs: file pattern, data file, optional data file encoding, data command
  --  gives: clean data (possibly empty)

  -- the data file, if it exists, and its modification time
  mexistingdatafile <- liftIO $ maybe (return Nothing) (\f -> fmap (f,) <$> maybeFileModificationTime f) mdatafile
  let
    -- Show a source command on stderr, saying which rules file it's from.
    logCommand c = hPutStrLn stderr $ takeFileName rulesfile <> ": running source command: " <> c
  -- This is Nothing if a data generating command failed.
  mcleandata <- fmap (dbg1With (\t -> "read "++(show $ maybe 0 (length . T.lines) t)++" lines")) $
    -- when just finding the files read, don't read the data or run any command
    if _scanfiles iopts then return (Just "") else
    case (mpat, mexistingdatafile, mcmd) of

    -- file pattern, but no file found
    (Just _, Nothing, _) -> -- trace "file pattern, but no file found" $
      return $ Just ""

    -- file found, and maybe a data cleaning command
    (_, Just (f,_), mc) -> do  -- trace "file found" $
      mencoding <- rulesEncoding rulesfile rules
      liftIO $ Just <$> do
        raw <- openFileOrStdin f >>= hGetContentsPortably mencoding
        maybe (return raw) (\c -> logCommand c >> runCommandAsFilter rulesfile c raw) mc

    -- no file pattern, but a data generating command
    -- (run even in a dry run import, which needs the data to preview it;
    -- hledger can't tell whether the command is safe to repeat)
    (Nothing, _, Just cmd) ->
      liftIO $
        (logCommand cmd >> Just <$> runCommand rulesfile cmd)
        -- if it fails, warn and carry on
        `catchAny` (\e -> warnIO (dropErrorLabel $ show e) >> return Nothing)

    -- neither a file pattern nor a data generating command
    (Nothing, _, Nothing) -> -- trace "no file pattern or data generating command" $
      error' $ rulesfile ++ " source rule must specify a file pattern or a command"

  let cleandata = fromMaybe "" mcleandata

  -- 6. convert the clean data to a (possibly empty) journal, and post-process it
  --  needs: clean data, rules, data file if any, rules files
  --  gives: journal

  j <- do
    -- Note the other files this journal's data came from - the included rules files,
    -- and the data file if any - for the files command, and to detect changes when reloading.
    let auxfiles = (rulesfile, filter ((/= rulesfile) . fst) rulesfiles <> [(normalise f, Just t) | Just (f,t) <- [mexistingdatafile]])
    (j1, adderrorcontext) <- readParsedJournalFromCsv rulesfile rules auxfiles (fromMaybe "(cmd)" mdatafile) cleandata Nothing
    postprocess adderrorcontext j1

  -- 7. if non-empty, successfully read and converted, and we're doing a non-dry-run
  --  archiving import: archive the data, then consume the source file.
  --  needs: import/archive/dryrun flags, data dir, rules file, data file if any, clean data
  when (not (T.null cleandata) && import_ && archive && not dryrun) $ liftIO $ do
    let archivedir = datadir </> "archive"
    -- Archive a copy of the data, unless the most recent archive already holds exactly
    -- this data. That happens when re-running a data-generating command that produces
    -- the same output, or processing a duplicate of an already-archived file; archiving
    -- it again would just accumulate identical copies.
    mprevarchive <- latestArchive archivedir rulesfile >>= maybe (return Nothing) (fmap Just . T.readFile)
    when (mprevarchive /= Just cleandata) $
      saveToArchive archivedir rulesfile mdatafile cleandata
    -- Now that the data is safely archived (or was already), remove the original source
    -- data file if any. This only runs if the archiving above did not raise an error,
    -- and lets a later run advance to the next (newer) glob-matched file.
    maybe (return ()) removeFile mdatafile

  return j{jsourcefailed=isNothing mcleandata}

-- | Remove the "Error: " label from an error message, eg to show it as a warning instead.
dropErrorLabel :: String -> String
dropErrorLabel s = fromMaybe s $ stripPrefix "Error: " s

-- | For the given rules file, run the given shell command, in the rules file's directory.
-- The command gets an empty stdin, so it can't wait for input or consume hledger's stdin,
-- which would cause confusion and/or hangs in some situations.
-- If the command fails, raise an error and show its error output;
-- otherwise return its output, and show any error output as a warning.
runCommand :: FilePath -> String -> IO Text
runCommand rulesfile cmd = do
  let process = (shell cmd) { cwd = Just $ takeDirectory rulesfile, std_in = CreatePipe, std_out = CreatePipe, std_err = CreatePipe }
  withCreateProcess process $ \mhin mhout mherr phandle -> do
    case (mhin, mhout, mherr) of
      (Just hin, Just hout, Just herr) -> do
        hClose hin
        out <- T.hGetContents hout
        err <- hGetContents' herr
        exitCode <- waitForProcess phandle
        case exitCode of
          ExitSuccess -> do
            unless (null err) $ warnIO err
            return out
          ExitFailure code ->
            error' $ "in " ++ rulesfile ++ ": command \"" ++ cmd ++ "\" failed with exit code " ++ show code
              ++ (if null err then "" else ":\n" ++ err)
      _ -> error' $ "in " ++ rulesfile ++ ": failed to create pipes for command execution"

-- | For the given rules file, run the given shell command, in the rules file's directory, passing the given text as input.
-- Return the output, or if the command fails, raise an informative error.
runCommandAsFilter :: FilePath -> String -> Text -> IO Text
runCommandAsFilter rulesfile cmd input = do
  let process = (shell cmd) { cwd = Just $ takeDirectory rulesfile, std_in = CreatePipe, std_out = CreatePipe, std_err = CreatePipe }
  withCreateProcess process $ \mhin mhout mherr phandle -> do
    case (mhin, mhout, mherr) of
      (Just hin, Just hout, Just herr) -> do
        forkIO $ T.hPutStr hin input >> hClose hin
        out <- T.hGetContents hout
        err <- hGetContents' herr
        exitCode <- waitForProcess phandle
        case exitCode of
          ExitSuccess -> return out
          ExitFailure code ->
            error' $ "in " ++ rulesfile ++ ": command \"" ++ cmd ++ "\" failed with exit code " ++ show code
              ++ (if null err then "" else ":\n" ++ err)
      _ -> error' $ "in " ++ rulesfile ++ ": failed to create pipes for command execution"

type DirPath = FilePath

-- | Save some successfully imported data
-- (more precisely: data that was successfully read and maybe cleaned, or that was generated, during an import)
-- to the given archive directory, autocreating that if needed, and show informational output on stderr.
-- The arguments are:
-- the archive directory,
-- the rules file (for naming),
-- the data file name, if any,
-- the data that was read, cleaned, or generated.
-- The archive file name will be RULESFILEBASENAME.DATAFILEMODDATEORCURRENTDATE.DATAFILEEXTORCSV.
-- Note for a data generating command, where there's no data file, we use the current date
-- and a .csv file extension (meaning "character-separated values" in this case).
-- This does not remove the source data file; the caller does that once archiving has succeeded.
saveToArchive :: DirPath -> FilePath -> Maybe FilePath -> Text -> IO ()
saveToArchive archivedir rulesfile mdatafile cleandata = do
  createDirectoryIfMissing True archivedir
  (_, cleanname) <- archiveFileName rulesfile mdatafile
  let cleanarchive = archivedir </> cleanname
  hPutStrLn stderr $ "archiving " <> cleanarchive
  T.writeFile cleanarchive cleandata

-- | In the given archive directory, if it exists, find the most recently modified
-- data file archived there for the given rules file, if any.
--
-- We don't know which extension the archived data files use, but they are named beginning
-- with the rules file's base name followed by a dot (see 'archiveFileName'), which is normally
-- good enough. Any ".orig." originals are ignored, so this returns a cleaned/generated copy.
latestArchive :: DirPath -> FilePath -> IO (Maybe FilePath)
latestArchive archivedir rulesfile = do
  exists <- doesDirectoryExist archivedir
  if not exists then return Nothing
  else do
    let prefix = takeBaseName rulesfile <> "."
    fs <- listDirectory archivedir
    let archives = [archivedir </> f | f <- fs, prefix `isPrefixOf` f, not (".orig." `isInfixOf` f)]
    lastMay <$> sortByModTime archives

-- | Figure out the file names to use when archiving, for the given rules file and the given data file if any.
-- The second name is for the final (possibly cleaned) data; the first name has ".orig" added,
-- and is used if both original and cleaned data are being archived. They will be like this:
-- ("RULESFILEBASENAME.orig.DATAFILEMODDATE.DATAFILEEXT", "RULESFILEBASENAME.DATAFILEMODDATE.DATAFILEEXT")
archiveFileName :: FilePath -> Maybe FilePath -> IO (String, String)
archiveFileName rulesfile mdatafile = do
  let base = takeBaseName rulesfile
  case mdatafile of
    Just datafile -> do
      -- the local date, as with getCurrentDay below (not the UTC date, which can be a day off)
      moddate <- show . localDay . zonedTimeToLocalTime <$> (utcToLocalZonedTime =<< getModificationTime datafile)
      let ext = takeExtension datafile
      return (
         base <.> "orig" <.> moddate <.> ext
        ,base            <.> moddate <.> ext
        )
    Nothing -> do
      let ext = "csv"
      curdate <- show <$> getCurrentDay
      return (
         base <.> "orig" <.> curdate <.> ext
        ,base            <.> curdate <.> ext
        )

--- ** reading rules files
--- *** rules utilities
_RULES_READING__________________________________________ = undefined

-- | Given a rules file path, what would be the corresponding data file ?
-- (Remove a .rules extension.)
dataFileFor :: FilePath -> Maybe FilePath
dataFileFor = stripExtension "rules"

-- | Given a csv file path, what would be the corresponding rules file ?
-- (Add a .rules extension.)
rulesFileFor :: FilePath -> FilePath
rulesFileFor = (++ ".rules")

-- | Return the given rules file path, or if none is given,
-- the default rules file for the given csv file;
-- or if the csv file is "-", raise an error.
getRulesFile :: FilePath -> Maybe FilePath -> FilePath
getRulesFile csvfile mrulesfile =
  case mrulesfile of
    Nothing | csvfile == "-" ->
      error' "please use --rules when reading CSV from stdin"  -- PARTIAL
        -- XXX is this bad ? everything else here uses ExceptT
    Nothing -> rulesFileFor csvfile
    Just f -> f

-- | An exception-throwing IO action that reads and validates
-- the specified CSV rules file (which may include other rules files).
-- Also returns the paths of all the rules files read, and their modification times
-- just before reading, so that changes to any of them can be detected later
-- (see jauxfiles and jfiletimes).
readRules :: FilePath -> ExceptT String IO (CsvRules, [(FilePath, Maybe POSIXTime)])
readRules f = do
  liftIO $ dbg6IO "using conversion rules file" f
  mtime <- liftIO $ maybeFileModificationTime f
  (txt, sourcelines, includedfiles) <- expandIncludes (takeDirectory f) f =<< liftIO (readFilePortably f)
  rules <- liftEither $ parseAndValidateCsvRules f sourcelines txt
  return (rules, nubBy ((==) `on` fst) $ (f, mtime) : includedfiles)

-- | Read the encoding specified by the @encoding@ rule, if any.
-- Or throw an error if an unrecognised encoding is specified.
rulesEncoding :: FilePath -> CsvRules -> ExceptT String IO (Maybe DynEncoding)
rulesEncoding rulesfile rules = do
  case T.unpack <$> getDirective "encoding" rules of
    Nothing     -> return Nothing
    Just encstr -> case encodingFromStringExplicit $ dbg4 "encoding name" encstr of
      Nothing  -> throwError $ rulesfile <> ": Invalid encoding: " <> encstr
      Just enc -> return . Just $ dbg4 "encoding" enc

-- | Inline all files referenced by include directives in this hledger CSV rules text, recursively.
-- Included file paths may be relative to the directory of the provided file path.
-- Unlike with journal files, this is done as a pre-parse step to simplify the CSV rules parser.
-- So that errors can still be reported at the right place, this also returns
-- each expanded line's source: the file it came from and its line number there;
-- and the included files, with their modification times just before reading.
-- Raises an error if an included file can not be read, or forms an include cycle.
expandIncludes :: FilePath -> FilePath -> Text -> ExceptT String IO (Text, [(FilePath, Int)], [(FilePath, Maybe POSIXTime)])
expandIncludes dir file content = do
  cfile <- liftIO $ canonicalizePath file
  (ls, includedfiles) <- expandLines [cfile] dir file content
  let (txts, sources) = unzip ls
  return (T.unlines txts, sources, includedfiles)
  where
    -- The first argument is the canonical paths of this file and its ancestors, for cycle detection.
    expandLines :: [FilePath] -> FilePath -> FilePath -> Text -> ExceptT String IO ([(Text, (FilePath, Int))], [(FilePath, Maybe POSIXTime)])
    expandLines ancestors dir1 file1 content1 = mconcat <$> mapM expandLine (zip [1..] $ T.lines content1)
      where
        expandLine (lnum, line) =
          case line of
            (T.stripPrefix "include " -> Just f) -> do
              let f'   = dir1 </> T.unpack (T.strip f)
                  err  = throwError . includeErrorMsg file1 lnum line
              cf' <- liftIO $ canonicalizePath f'
              when (cf' `elem` ancestors) $ err $ "This included file forms a cycle: " ++ f'
              mtime <- liftIO $ maybeFileModificationTime f'
              etxt <- liftIO $ tryIO $ readFilePortably f'
              case etxt of
                Left e    -> err $ "Could not read this included file:\n" ++ show e
                Right txt -> second ((f', mtime):) <$> expandLines (cf':ancestors) (takeDirectory f') f' txt
            _ -> return ([(line, (file1, lnum))], [])

-- | Format an error message about a problematic include directive:
-- the directive's file path, line number and line excerpt, megaparsec-style,
-- followed by the given message.
includeErrorMsg :: FilePath -> Int -> Text -> String -> String
includeErrorMsg file lnum line msg = unlines
  [ file ++ ":" ++ show lnum ++ ":1:"
  , pad ++ " |"
  , lnumstr ++ " | " ++ T.unpack line
  , pad ++ " | ^"
  , msg
  ]
  where
    lnumstr = show lnum
    pad = replicate (length lnumstr) ' '

-- defaultRulesText :: FilePath -> Text
-- defaultRulesText _csvfile = T.pack $ unlines
--   ["# hledger csv conversion rules" --  for " ++ csvFileFor (takeFileName csvfile)
--   ,"# cf http://hledger.org/hledger.html#csv"
--   ,""
--   ,"account1 assets:bank:checking"
--   ,""
--   ,"fields date, description, amount1"
--   ,""
--   ,"#skip 1"
--   ,"#newest-first"
--   ,""
--   ,"#date-format %-d/%-m/%Y"
--   ,"#date-format %-m/%-d/%Y"
--   ,"#date-format %Y-%h-%d"
--   ,""
--   ,"#currency $"
--   ,""
--   ,"if ITUNES"
--   ," account2 expenses:entertainment"
--   ,""
--   ,"if (TO|FROM) SAVINGS"
--   ," account2 assets:bank:savings\n"
--   ]

-- | An error-throwing IO action that parses this text as CSV conversion rules
-- and runs some extra validation checks. The file path is used in error messages.
-- The lines' sources, as returned by expandIncludes, are used to report
-- errors in included files at the right file and line number.
parseAndValidateCsvRules :: FilePath -> [(FilePath, Int)] -> T.Text -> Either String CsvRules
parseAndValidateCsvRules rulesfile sourcelines s =
  case parseCsvRules rulesfile s of
    Left err    -> Left $ errorBundlePretty $ fixErrorSourcePosition sourcelines s $ finalizeCustomErrorBundle err
    Right rules -> first ((rulesfile <> ":\n") <>) $ validateCsvRules $ translateRulePositions sourcelines rules

-- | Translate the rules' recorded source positions, which are line numbers
-- in the include-expanded rules text (see expandIncludes), to positions in
-- the original rules files, using the line sources returned by expandIncludes.
translateRulePositions :: [(FilePath, Int)] -> CsvRules -> CsvRules
translateRulePositions sourcelines rules =
  rules{ rassignments       = map translate $ rassignments rules
       , rconditionalblocks = cbs
       , rblocksassigning   = mkBlocksAssigning cbs
       , reachrow           = translateEachRow <$> reachrow rules
       }
  where
    cbs = map translateBlock $ rconditionalblocks rules
    translateBlock cb = cb{cbAssignments = map translate $ cbAssignments cb, cbPos = translatePos $ cbPos cb}
    translateEachRow er = er{erFields = translateFields $ erFields er, erPostings = map translatePosting $ erPostings er, erPos = translatePos $ erPos er}
    translatePosting rp = rp{rpFields = translateFields $ rpFields rp, rpPos = translatePos $ rpPos rp}
    translateFields (RowFields as bs) = RowFields (map translate as) (map translateBlock bs)
    translate a = a{faPos = translatePos $ faPos a}
    translatePos p = p >>= \(_,l) -> atMay sourcelines (l-1)

-- | Adjust this parse error bundle's position state, using the line sources
-- returned by expandIncludes, so that the (first) error is reported at the
-- right file and line number even when it is in text that was inlined from
-- an included rules file. The bundle should already have been adjusted by
-- finalizeCustomErrorBundle, and the given text should be the expanded rules
-- text that was parsed.
fixErrorSourcePosition :: [(FilePath, Int)] -> T.Text -> HledgerParseErrors -> HledgerParseErrors
fixErrorSourcePosition sourcelines s bundle =
  case msource of
    Nothing -> bundle
    Just (sourcefile, sourceline) ->
      bundle{bundlePosState = (bundlePosState bundle)
        { pstateInput      = T.drop linestartoffset s
        , pstateOffset     = linestartoffset
        , pstateSourcePos  = SourcePos sourcefile (mkPos sourceline) (mkPos 1)
        , pstateLinePrefix = ""
        }}
  where
    erroroffset = errorOffset $ NE.head $ bundleErrors bundle
    textbeforeerror = T.take erroroffset s
    expandedlinenum = T.count "\n" textbeforeerror + 1
    linestartoffset = T.length textbeforeerror - T.length (T.takeWhileEnd (/= '\n') textbeforeerror)
    msource = case atMay sourcelines (expandedlinenum - 1) of
      Just source -> Just source
      -- at end of input, just after the last line: report the line after the last line's source
      Nothing     -> (\(file, lnum) -> (file, lnum + 1)) <$> lastMay sourcelines

instance ShowErrorComponent String where
  showErrorComponent = id

-- | Parse this text as CSV conversion rules. The file path is for error messages.
parseCsvRules :: FilePath -> T.Text -> Either (ParseErrorBundle T.Text HledgerParseErrorData) CsvRules
-- parseCsvRules rulesfile s = runParser csvrulesfile nullrules{baseAccount=takeBaseName rulesfile} rulesfile s
parseCsvRules = runParser (evalStateT rulesp defrules)

-- | Return the validated rules, or an error.
validateCsvRules :: CsvRules -> Either String CsvRules
validateCsvRules rules = do
  unless (isAssigned "date")   $ Left "Please specify (at top level) the date field. Eg: date %1"
  Right rules
  where
    isAssigned f = isJust $ hledgerField rules [] f

--- *** rules types
_RULES_TYPES__________________________________________ = undefined

-- | A set of data definitions and account-matching patterns sufficient to
-- convert a particular CSV data file into meaningful journal transactions.
data CsvRules' a = CsvRules' {
  rdirectives        :: [(DirectiveName,Text)],
    -- ^ top-level rules, as (keyword, value) pairs
  rcsvfieldindexes   :: [(CsvFieldName, CsvFieldIndex)],
    -- ^ csv field names and their column number, if declared by a fields list
  rassignments       :: [FieldAssignment],
    -- ^ top-level assignments to hledger fields
  rconditionalblocks :: [ConditionalBlock],
    -- ^ conditional blocks (AKA "if rules"), which containing additional assignments/rules to apply to matched csv records
  rblocksassigning :: a, -- (String -> [ConditionalBlock])
    -- ^ all conditional blocks which can potentially assign field with a given name (memoized)
  reachrow           :: Maybe EachRow,
    -- ^ the each row block, if any
  rcurrentrow        :: Maybe Int,
    -- ^ when evaluating an each row block's rules, the row being evaluated (1-based);
    --   unsuffixed CSV field references and whole-record matchers then refer to that row
  rbelow             :: Maybe (CsvRules' a)
    -- ^ when evaluating an each row posting's rules, the layer of rules below these
    --   (a posting block's defaults, then the top-level currency rule), giving the fields
    --   these don't assign (see hledgerFieldValue)
}

-- | Type used by parsers. Directives, assignments and conditional blocks
-- are in the reverse order compared to what is in the file and rblocksassigning is non-functional,
-- could not be used for processing CSV records yet
type CsvRulesParsed = CsvRules' ()

-- | Type used after parsing is done. Directives, assignments and conditional blocks
-- are in the same order as they were in the input file and rblocksassigning is functional.
-- Ready to be used for CSV record processing
type CsvRules = CsvRules' (Text -> [ConditionalBlock])  -- XXX simplify

instance Eq CsvRules where
  r1 == r2 = (rdirectives r1, rcsvfieldindexes r1, rassignments r1) ==
             (rdirectives r2, rcsvfieldindexes r2, rassignments r2)

-- Custom Show instance used for debug output: omit the rblocksassigning field, which isn't showable.
instance Show CsvRules where
  show r = "CsvRules { rdirectives = " ++ show (rdirectives r) ++
           ", rcsvfieldindexes = "     ++ show (rcsvfieldindexes r) ++
           ", rassignments = "         ++ show (rassignments r) ++
           ", rconditionalblocks = "   ++ show (rconditionalblocks r) ++
           ", reachrow = "             ++ show (reachrow r) ++
           " }"

type CsvRulesParser a = StateT CsvRulesParsed SimpleTextParser a

-- | The keyword of a CSV rule - "fields", "skip", "if", etc.
type DirectiveName    = Text

-- | CSV field name.
type CsvFieldName     = Text

-- | 1-based CSV column number.
type CsvFieldIndex    = Int

-- | Percent symbol followed by a CSV field name or column number. Eg: %date, %1.
type CsvFieldReference = Text

-- | One of the standard hledger fields or pseudo-fields that can be assigned to.
-- Eg date, account1, amount, amount1-in, date-format.
type HledgerFieldName = Text

-- | A text value to be assigned to a hledger field, possibly
-- containing csv field references to be interpolated.
type FieldTemplate    = Text

-- | An assignment to a hledger field: the field name, the value template,
-- and the rules file position where it was written, useful in error messages.
-- The position is not part of a rule's identity: it is ignored when comparing.
data FieldAssignment = FieldAssignment {
   faName       :: HledgerFieldName
  ,faTemplate   :: FieldTemplate
  ,faPos        :: Maybe (FilePath, Int)  -- ^ rules file and line number, if known
  ,faFromFields :: Bool                   -- ^ made by a fields list, which named a column after this field
  } deriving (Show)

instance Eq FieldAssignment where
  a == b = (faName a, faTemplate a) == (faName b, faTemplate b)

-- | Make a field assignment with unknown source position (used in tests).
fa :: HledgerFieldName -> FieldTemplate -> FieldAssignment
fa n t = FieldAssignment n t Nothing False

-- | A reference to a regular expression match group. Eg \1.
type MatchGroupReference = Text

-- | A %{...} expression in a field assignment's value, eg %{upper(%desc)}.
data TemplateExpr =
    TECall Text [TemplateExpr]       -- ^ a built-in function call
  | TEField CsvFieldReference        -- ^ a csv field reference, eg %desc
  | TEHledgerField HledgerFieldName  -- ^ a hledger field reference, eg comment
  | TEMatch MatchGroupReference      -- ^ a match group reference, eg \1
  | TEString Text                    -- ^ a double-quoted string
  | TENumber Int                     -- ^ an integer
  deriving (Show)

-- | A built-in function usable in template expressions.
data TemplateFunction = TemplateFunction {
   tfName  :: Text
  ,tfArity :: (Int, Maybe Int)                -- ^ minimum and (if limited) maximum number of arguments
  ,tfCheck :: [TemplateExpr] -> Maybe String  -- ^ further checks on the arguments as written, returning an error message
  ,tfApply :: [Text] -> Text                  -- ^ the implementation, applied to the evaluated arguments
  }

-- | A strptime date parsing pattern, as supported by Data.Time.Format.
type DateFormat       = Text

-- | A representation of a matcher's prefix, which indicates how it should be
-- interpreted or combined with other matchers.
data MatcherPrefix =
    Or      -- ^ no prefix
  | And     -- ^ &&
  | Not     -- ^ !
  | AndNot  -- ^ && !
  deriving (Show, Eq)

dbgShowMatcherPrefix Or = ""
dbgShowMatcherPrefix And = "&&"
dbgShowMatcherPrefix Not = "&&"
dbgShowMatcherPrefix AndNot = "&& !"

-- | A single test for matching a CSV record, in one way or another.
data Matcher =
    RecordMatcher MatcherPrefix Regexp                          -- ^ match if this regexp matches the overall CSV record
  | FieldMatcher MatcherPrefix CsvFieldReference Regexp         -- ^ match if this regexp matches the referenced CSV field's value
  | FieldComparison MatcherPrefix CsvFieldReference ComparisonOp ComparisonValue
                                                                -- ^ match if the referenced CSV field's value, read as a number or date
                                                                --   like this value, compares with it like this
  | FieldDatePart MatcherPrefix CsvFieldReference DatePart Int Int
                                                                -- ^ match if the referenced CSV field's value, read as a date, has a day of month
                                                                --   or month in this range (inclusive; wrapping around if the first is greater)
  deriving (Show, Eq)

-- | A part of a date which a field matcher can test.
data DatePart = DayOfMonthPart | MonthPart
  deriving (Show, Eq)

-- | A date part's keyword in a field matcher, and its highest value.
datePartKeyword :: DatePart -> Text
datePartKeyword DayOfMonthPart = "day"
datePartKeyword MonthPart      = "month"

datePartMax :: DatePart -> Int
datePartMax DayOfMonthPart = 31
datePartMax MonthPart      = 12

-- | Get a part of a date.
datePartOf :: DatePart -> Day -> Int
datePartOf part d = let (_, m, dom) = toGregorian d in case part of
  DayOfMonthPart -> dom
  MonthPart      -> m

-- | A comparison operator in a field matcher: <, <=, >, >= or =.
data ComparisonOp = Lt | LtEq | Gt | GtEq | Eq
  deriving (Show, Eq)

-- | The value in a field matcher's comparison, which also says how to read the field's value.
data ComparisonValue =
    NumberValue Quantity     -- ^ compare the field's value read as an amount (its signed number)
  | MagnitudeValue Quantity  -- ^ compare the field's value read as an amount (its number, ignoring sign)
  | DateValue Day            -- ^ compare the field's value read as a date
  deriving (Show, Eq)

-- | Compare two values with a comparison operator.
compareWith :: Ord a => ComparisonOp -> a -> a -> Bool
compareWith op a b = case op of
  Lt   -> a <  b
  LtEq -> a <= b
  Gt   -> a >  b
  GtEq -> a >= b
  Eq   -> a == b

matcherPrefix :: Matcher -> MatcherPrefix
matcherPrefix (RecordMatcher prefix _) = prefix
matcherPrefix (FieldMatcher prefix _ _) = prefix
matcherPrefix (FieldComparison prefix _ _ _) = prefix
matcherPrefix (FieldDatePart prefix _ _ _ _) = prefix

matcherSetPrefix :: MatcherPrefix -> Matcher -> Matcher
matcherSetPrefix p (RecordMatcher _ r)  = RecordMatcher p r
matcherSetPrefix p (FieldMatcher _ f r) = FieldMatcher p f r
matcherSetPrefix p (FieldComparison _ f op v) = FieldComparison p f op v
matcherSetPrefix p (FieldDatePart _ f dp a b) = FieldDatePart p f dp a b

-- | The CSV field a matcher tests, if it tests just one.
matcherFieldRef :: Matcher -> Maybe CsvFieldReference
matcherFieldRef (RecordMatcher _ _) = Nothing
matcherFieldRef (FieldMatcher _ f _) = Just f
matcherFieldRef (FieldComparison _ f _ _) = Just f
matcherFieldRef (FieldDatePart _ f _ _ _) = Just f

dbgShowMatcher (RecordMatcher Or r)  = show $ reString r
dbgShowMatcher (RecordMatcher p r)  = unwords [dbgShowMatcherPrefix p, show $ reString r]
dbgShowMatcher (FieldMatcher Or f r) = unwords [T.unpack f, show $ reString r]
dbgShowMatcher (FieldMatcher p f r) = unwords [dbgShowMatcherPrefix p, T.unpack f, show $ reString r]
dbgShowMatcher (FieldComparison Or f op v) = unwords [T.unpack f, show op, show v]
dbgShowMatcher (FieldComparison p f op v) = unwords [dbgShowMatcherPrefix p, T.unpack f, show op, show v]
dbgShowMatcher (FieldDatePart Or f dp a b) = unwords [T.unpack f, T.unpack $ datePartKeyword dp, show a <> ".." <> show b]
dbgShowMatcher (FieldDatePart p f dp a b) = unwords [dbgShowMatcherPrefix p, T.unpack f, T.unpack $ datePartKeyword dp, show a <> ".." <> show b]

-- | A conditional block: a set of CSV record matchers, and a sequence
-- of rules which will be enabled only if one or more of the matchers
-- succeeds.
--
-- Four types of rule are allowed inside conditional blocks: field
-- assignments, skip, end, merge. (A skip, end or merge rule is stored
-- as if it was a field assignment, and executed in
-- applyConditionalSkips/applyMergeRules. XXX)
data ConditionalBlock = CB {
   cbMatchers    :: [Matcher]
  ,cbAssignments :: [FieldAssignment]
  ,cbPos         :: Maybe (FilePath, Int)  -- ^ rules file and line number of the if (or ifs table row), if known
  } deriving (Show)

instance Eq ConditionalBlock where
  a == b = (cbMatchers a, cbAssignments a) == (cbMatchers b, cbAssignments b)

-- | An each row block: rules which generate postings from each row of a record group,
-- in addition to the postings from the numbered rules.
data EachRow = EachRow {
   erFields   :: RowFields     -- ^ the block's own assignments: with no posting blocks, the fields of
                               --   the one posting for each row; otherwise defaults for all postings
  ,erPostings :: [RowPosting]  -- ^ its posting blocks, in the order written
  ,erPos      :: Maybe (FilePath, Int)
  } deriving (Show, Eq)

-- | The assignments to one posting's fields, or to its defaults:
-- unconditional ones, and the if rules (and ifs table rows) which can override them.
data RowFields = RowFields {
   rfAssignments :: [FieldAssignment]
  ,rfBlocks      :: [ConditionalBlock]
  } deriving (Show, Eq)

-- | A posting block in an each row block. The matchers are those of the if rule
-- containing it, if any; the posting is generated for the rows they match.
data RowPosting = RowPosting {
   rpMatchers :: [Matcher]
  ,rpFields   :: RowFields
  ,rpPos      :: Maybe (FilePath, Int)
  } deriving (Show, Eq)

dbgShowConditionalBlock :: ConditionalBlock -> String
dbgShowConditionalBlock cb =
  maybe "" (\(f,l) -> f ++ ":" ++ show l ++ ": ") (cbPos cb)
  ++ unwords (map dbgShowMatcher $ cbMatchers cb)

defrules :: CsvRulesParsed
defrules = CsvRules' {
  rdirectives=[],
  rcsvfieldindexes=[],
  rassignments=[],
  rconditionalblocks=[],
  rblocksassigning = (),
  reachrow = Nothing,
  rcurrentrow = Nothing,
  rbelow = Nothing
  }

-- | Create CsvRules from the content parsed out of the rules file
mkrules :: CsvRulesParsed -> CsvRules
mkrules rules =
  let conditionalblocks = reverse $ rconditionalblocks rules
  in
    CsvRules' {
    rdirectives=reverse $ rdirectives rules,
    rcsvfieldindexes=rcsvfieldindexes rules,
    rassignments=reverse $ rassignments rules,
    rconditionalblocks=conditionalblocks,
    rblocksassigning = mkBlocksAssigning conditionalblocks,
    reachrow = reachrow rules,
    rcurrentrow = Nothing,
    rbelow = Nothing
    }

-- | Make the (possibly memoized) function looking up the conditional blocks
-- which can potentially assign a given field.
mkBlocksAssigning :: [ConditionalBlock] -> (Text -> [ConditionalBlock])
mkBlocksAssigning conditionalblocks =
  maybeMemo (\f -> filter (any ((==f).faName) . cbAssignments) conditionalblocks)
  where maybeMemo = if length conditionalblocks >= 15 then memo else id

--- *** rules parsers
_RULES_PARSING__________________________________________ = undefined

{-
Grammar for the CSV conversion rules, more or less:

RULES: RULE*

RULE: ( SOURCE | ARCHIVE | DEDUP | FIELD-LIST | FIELD-ASSIGNMENT | CONDITIONAL-BLOCK | SKIP | TIMEZONE | NEWEST-FIRST | INTRA-DAY-REVERSED | DATE-FORMAT | DECIMAL-MARK | COMMENT | BLANK ) NEWLINE

SOURCE: source SPACE FILEPATH

ARCHIVE: archive

DEDUP: dedup SPACE ( date | uid SPACE FIELD-VALUE | record | none )

FIELD-LIST: fields SPACE FIELD-NAME ( SPACE? , SPACE? FIELD-NAME )*

FIELD-NAME: QUOTED-FIELD-NAME | BARE-FIELD-NAME

QUOTED-FIELD-NAME: " (any CHAR except double-quote)+ "

BARE-FIELD-NAME: (any CHAR except space, tab, #, ;)+

FIELD-ASSIGNMENT: JOURNAL-FIELD ASSIGNMENT-SEPARATOR FIELD-VALUE

JOURNAL-FIELD: date | date2 | status | code | description | comment | account1 | account2 | amount | JOURNAL-PSEUDO-FIELD

JOURNAL-PSEUDO-FIELD: amount-in | amount-out | currency

ASSIGNMENT-SEPARATOR: SPACE | ( : SPACE? )

FIELD-VALUE: VALUE (possibly containing CSV-FIELD-REFERENCEs and REGEX-MATCHGROUP-REFERENCEs)

CSV-FIELD-REFERENCE: % CSV-FIELD

REGEX-MATCHGROUP-REFERENCE: \ DIGIT+

CSV-FIELD: ( FIELD-NAME | FIELD-NUMBER ) (corresponding to a CSV field)

FIELD-NUMBER: DIGIT+

CONDITIONAL-BLOCK: if ( FIELD-MATCHER NEWLINE )+ INDENTED-BLOCK

FIELD-MATCHER: ( CSV-FIELD-NAME SPACE? )? ( MATCHOP SPACE? )? PATTERNS

MATCHOP: ~

PATTERNS: ( NEWLINE REGEXP )* REGEXP

INDENTED-BLOCK: ( SPACE ( FIELD-ASSIGNMENT | COMMENT ) NEWLINE )+

REGEXP: ( NONSPACE CHAR* ) SPACE?

VALUE: SPACE? ( CHAR* ) SPACE?

COMMENT: SPACE? COMMENT-CHAR VALUE

COMMENT-CHAR: # | ;

NONSPACE: any CHAR not a SPACE-CHAR

BLANK: SPACE?

SPACE: SPACE-CHAR+

SPACE-CHAR: space | tab

CHAR: any character except newline

DIGIT: 0-9

-}

addDirective :: (DirectiveName, Text) -> CsvRulesParsed -> CsvRulesParsed
addDirective d r = r{rdirectives=d:rdirectives r}

addAssignment :: FieldAssignment -> CsvRulesParsed -> CsvRulesParsed
addAssignment a r = r{rassignments=a:rassignments r}

setIndexesAndAssignmentsFromList :: Maybe (FilePath, Int) -> [CsvFieldName] -> CsvRulesParsed -> CsvRulesParsed
setIndexesAndAssignmentsFromList pos fs = addAssignmentsFromList fs . setCsvFieldIndexesFromList fs
  where
    setCsvFieldIndexesFromList :: [CsvFieldName] -> CsvRulesParsed -> CsvRulesParsed
    setCsvFieldIndexesFromList fs' r = r{rcsvfieldindexes=zip fs' [1..]}

    addAssignmentsFromList :: [CsvFieldName] -> CsvRulesParsed -> CsvRulesParsed
    addAssignmentsFromList fs' r = foldl' maybeAddAssignment r journalfieldnames
      where
        maybeAddAssignment rules f = (maybe id addAssignmentFromIndex $ elemIndex f fs') rules
          where
            addAssignmentFromIndex i = addAssignment $ FieldAssignment f (T.pack $ '%':show (i+1)) pos True

addConditionalBlock :: ConditionalBlock -> CsvRulesParsed -> CsvRulesParsed
addConditionalBlock b r = r{rconditionalblocks=b:rconditionalblocks r}

addConditionalBlocks :: [ConditionalBlock] -> CsvRulesParsed -> CsvRulesParsed
addConditionalBlocks bs r = r{rconditionalblocks=bs++rconditionalblocks r}

rulesp :: CsvRulesParser CsvRules
rulesp = do
  input <- getInput
  _ <- many $ choice
    [blankorcommentlinep                                                <?> "blank or comment line"
    ,(directivep        >>= modify' . addDirective)                     <?> "directive"
    ,(do pos <- getRulesPos
         fieldnamelistp >>= modify' . setIndexesAndAssignmentsFromList pos) <?> "field name list"
    ,(fieldassignmentp  >>= modify' . addAssignment)                    <?> "field assignment"
    -- conditionalblockp backtracks because it shares "if" prefix with conditionaltablep.
    ,try (conditionalblockp >>= modify' . addConditionalBlock)          <?> "if rule"
    -- 'reverse' is there to ensure that conditions are added in the order they listed in the file
    ,(conditionaltablep >>= modify' . addConditionalBlocks . reverse)   <?> "ifs table"
    ,(do off <- getOffset
         er <- eachrowp
         seen <- gets $ isJust . reachrow
         when seen $ customFailure $ parseErrorAt off "only one each row block is allowed; use posting blocks inside it"
         modify' (\r -> r{reachrow = Just er}))                         <?> "each row block"
    ]
  eof
  rules <- mkrules <$> (get >>= withoutLegacyAmountRules input)
  checkFieldReferenceLoops input rules
  checkMergeRules input rules
  return rules

-- | The unnumbered amount fields, whose top-level rules have a legacy meaning (setting postings 1 and 2).
legacyAmountFields :: [HledgerFieldName]
legacyAmountFields = ["amount", "amount-in", "amount-out", "balance"]

-- | In a rules file with an each row block, the unnumbered amount fields belong to that block.
-- So drop the top-level assignments to them made by a fields list (which just names those columns),
-- and report any written explicitly (at top level or in an if rule) as an error, at the first one's line.
withoutLegacyAmountRules :: Text -> CsvRulesParsed -> CsvRulesParser CsvRulesParsed
withoutLegacyAmountRules input rules
  | isNothing (reachrow rules) = return rules
  | otherwise =
      case sortOn (fmap snd . faPos) [a | a <- rassignments rules ++ concatMap cbAssignments (rconditionalblocks rules)
                                       , islegacy a, not $ faFromFields a] of
        a:_ -> customFailure $ parseErrorAt (ruleLineOffset input $ maybe 1 snd $ faPos a) $ T.unpack $
                 faName a <> " can't be used outside the each row block, in a rules file which has one\n"
                 <> "(there, " <> faName a <> " is for each row's postings); "
                 <> "move it into the each row block, or use a numbered name like " <> numbered (faName a)
        []  -> return rules{rassignments = filter (not . islegacy) $ rassignments rules}
  where
    islegacy = (`elem` legacyAmountFields) . faName
    numbered f = let (name, suffix) = T.breakOn "-" f in name <> "1" <> suffix  -- eg amount-in -> amount1-in

-- | Check that each merge by or merge while rule can be parsed,
-- reporting the first that can't at its line.
-- (merge N is checked only when it is used, as it always has been.)
checkMergeRules :: Text -> CsvRules -> CsvRulesParser ()
checkMergeRules input rules =
  case [ (a, e) | a <- sortOn (fmap snd . faPos) $ rassignments rules ++ concatMap cbAssignments (rconditionalblocks rules)
                , faName a == "merge"
                , isJust $ mergeKeyword $ faTemplate a
                , Left e <- [parseMergeRule $ faTemplate a] ] of
    []       -> return ()
    (a, e):_ -> customFailure $ parseErrorAt (ruleLineOffset input $ maybe 1 snd $ faPos a) e

-- | Check that the hledger field references in %{...} expressions don't form a loop,
-- where a field's value would depend on itself through other fields.
-- (A field's own name refers to its previous value, which is fine.)
-- All assignments are considered, whether or not they could apply to the same CSV record.
-- A loop is reported at the last-written assignment involved in it.
-- This takes the rules text, from which the rules were parsed, to calculate the error position.
checkFieldReferenceLoops :: Text -> CsvRules -> CsvRulesParser ()
checkFieldReferenceLoops input rules =
  case [loop | CyclicSCC loop <- stronglyConnComp graph] of
    [] -> return ()
    loop:_ -> customFailure $ parseErrorAt (ruleLineOffset input $ maybe 1 snd $ faPos =<< lastassignment) $
      "these hledger fields' values depend on each other in a loop: " <> T.unpack (T.intercalate ", " $ sort loop)
      where
        lastassignment = lastMay $ sortOn (fmap snd . faPos)
          [a | a <- assignments, faName a `elem` loop, any (`elem` loop) (otherRefs a)]
  where
    assignments = rassignments rules ++ concatMap cbAssignments (rconditionalblocks rules)
    otherRefs a = filter (/= faName a) $ templateHledgerFieldRefs $ faTemplate a
    graph = [ (f, f, nub $ concatMap otherRefs as)
            | as@(a:_) <- groupOn faName $ sortOn faName assignments, let f = faName a ]

-- | The offset of the first non-space character on this line of the rules text,
-- for reporting an error found after parsing at a rule's line.
ruleLineOffset :: Text -> Int -> Int
ruleLineOffset input l = sum (map ((+1) . T.length) before) + maybe 0 (T.length . T.takeWhile isSpace) (headMay rest)
  where (before, rest) = splitAt (l-1) $ T.lines input

blankorcommentlinep :: CsvRulesParser ()
blankorcommentlinep = lift (dbgparse 8 "trying blankorcommentlinep") >> choiceInState [blanklinep, commentlinep]

blanklinep :: CsvRulesParser ()
blanklinep = lift skipNonNewlineSpaces >> newline >> return () <?> "blank line"

commentlinep :: CsvRulesParser ()
commentlinep = lift skipNonNewlineSpaces >> commentcharp >> lift restofline >> return () <?> "comment line"

commentcharp :: CsvRulesParser Char
commentcharp = oneOf (";#" :: [Char])

directivep :: CsvRulesParser (DirectiveName, Text)
directivep = (do
  lift $ dbgparse 8 "trying directive"
  doff <- getOffset
  d <- choiceInState $ map (lift . string) directives
  (voff, v) <- (((char ':' >> lift (many spacenonewline)) <|> lift (some spacenonewline)) >> ((,) <$> getOffset <*> directivevalp))
       <|> (optional (char ':') >> lift skipNonNewlineSpaces >> lift eolof >> return (doff, ""))
  checkDirectiveValue voff d v
  checkSingleSource doff d
  return (d, v)
  ) <?> "directive"

-- | Check the value of directives which take a specific kind of value, when parsing,
-- so that a bad value is reported with its position in the rules file.
-- (The same checks are made where the values are used, for rules built without parsing.)
-- Surrounding whitespace is ignored here, so as not to reject old rules files
-- which loaded before (eg with a trailing space after an unused balance-type).
checkDirectiveValue :: Int -> DirectiveName -> Text -> CsvRulesParser ()
checkDirectiveValue off d v0 = let v = T.strip v0 in case d of
  "dedup" | Left e <- parseDedupRule v -> bad e
  _ | T.null v -> return ()  -- (an empty value is checked, if needed, where it's used)
  "decimal-mark" | not (isValidDecimalMark v) ->
    bad $ "decimal-mark's argument should be \".\" or \",\" (not \"" <> v <> "\")"
  "skip" | isNothing (readMay (T.unpack v) :: Maybe Int) ->
    bad $ "skip's argument should be a number of lines, or nothing (not \"" <> v <> "\")"
  "balance-type" | isNothing (parseBalanceAssertionType $ T.unpack v) ->
    bad $ "balance-type \"" <> v <> "\" is invalid. Use =, ==, =* or ==*."
  _ -> return ()
  where
    bad = customFailure . parseErrorAt off . T.unpack
    isValidDecimalMark t = case T.uncons t of
      Just (c, rest) -> T.null rest && isDecimalMark c
      Nothing        -> False

-- | Report an error if this is a second source rule (#2862).
-- Only one source rule is used, so others would be silently ignored.
checkSingleSource :: Int -> DirectiveName -> CsvRulesParser ()
checkSingleSource off d = do
  seen <- gets $ elem "source" . map fst . rdirectives
  when (d == "source" && seen) $ customFailure $ parseErrorAt off $ unlines
    ["only one source rule is allowed, but this is another one."
    ,"To read several data files, use one rules file for each"
    ,"(they can share common rules with include)."]

-- | Parse a dedup rule's value: the method it selects for detecting new records,
-- and for @dedup uid@, the template for each record's key.
-- (@dedup record@ gives no template: the whole record is the key.)
parseDedupRule :: Text -> Either Text (DedupMethod, Maybe FieldTemplate)
parseDedupRule v = case (method, template) of
  ("date",   "") -> Right (DedupByDate, Nothing)
  ("uid",    "") -> Left "dedup uid needs a template for the key, eg: dedup uid %id"
  ("uid",    _ ) -> Right (DedupByKey, Just template)
  ("record", "") -> Right (DedupByKey, Nothing)
  ("none",   "") -> Right (DedupNone, Nothing)
  _              -> Left $ "dedup's argument should be date, uid TEMPLATE, record or none (not \"" <> T.strip v <> "\")"
  where
    (method, rest) = T.break isSpace $ T.strip v
    template = T.strip rest

directives :: [Text]
directives =
  ["source"
  ,"archive"
  ,"dedup"
  ,"encoding"
  ,"date-format"
  ,"decimal-mark"
  ,"separator"
  -- ,"default-account"
  -- ,"default-currency"
  ,"skip"
  ,"timezone"
  ,"newest-first"
  ,"intra-day-reversed"
  , "balance-type"
  ]

directivevalp :: CsvRulesParser Text
directivevalp = T.pack <$> anySingle `manyTill` lift eolof

fieldnamelistp :: CsvRulesParser [CsvFieldName]
fieldnamelistp = (do
  lift $ dbgparse 8 "trying fieldnamelist"
  string "fields"
  optional $ char ':'
  lift skipNonNewlineSpaces1
  let separator = lift skipNonNewlineSpaces >> char ',' >> lift skipNonNewlineSpaces
  f <- fromMaybe "" <$> optional fieldnamep
  fs <- some $ (separator >> fromMaybe "" <$> optional fieldnamep)
  lift restofline
  return . map T.toLower $ f:fs
  ) <?> "field name list"

fieldnamep :: CsvRulesParser Text
fieldnamep = quotedfieldnamep <|> barefieldnamep

quotedfieldnamep :: CsvRulesParser Text
quotedfieldnamep =
    char '"' *> takeWhile1P Nothing (`notElem` ("\"\n:;#~" :: [Char])) <* char '"'

barefieldnamep :: CsvRulesParser Text
barefieldnamep = takeWhile1P Nothing (`notElem` (" \t\n,;#~" :: [Char]))

-- | Get the current source position as a rules file position: the file path
-- and line number. When parsing rules with included files, this is a position
-- in the expanded text; it should be translated to the original file and line
-- with translateRulePositions after parsing.
getRulesPos :: CsvRulesParser (Maybe (FilePath, Int))
getRulesPos = do
  SourcePos f l _ <- lift getSourcePos
  return $ Just (f, unPos l)

fieldassignmentp :: CsvRulesParser FieldAssignment
fieldassignmentp = fieldassignmentp' journalfieldnamep

-- | Parse a field assignment, whose field name is parsed by the given parser.
fieldassignmentp' :: CsvRulesParser HledgerFieldName -> CsvRulesParser FieldAssignment
fieldassignmentp' namep = do
  lift $ dbgparse 8 "trying fieldassignmentp"
  pos <- getRulesPos
  f <- namep
  v <- choiceInState [ assignmentseparatorp >> fieldvalp
                     , lift eolof >> return ""
                     ]
  return $ FieldAssignment f v pos False
  <?> "field assignment"

journalfieldnamep :: CsvRulesParser Text
journalfieldnamep = do
  lift (dbgparse 8 "trying journalfieldnamep")
  choiceInState $ map (lift . string) journalfieldnames

maxpostings = 99

-- Transaction fields and pseudo fields for CSV conversion.
-- Names must precede any other name they contain, for the parser
-- (amount-in before amount; date2 before date). TODO: fix
journalfieldnames =
  concat [[ "account" <> i
          ,"amount" <> i <> "-in"
          ,"amount" <> i <> "-out"
          ,"amount" <> i
          ,"balance" <> i
          ,"comment" <> i
          ,"currency" <> i
          ] | x <- [maxpostings, (maxpostings-1)..1], let i = T.pack $ show x]
  ++
  ["amount-in"
  ,"amount-out"
  ,"amount"
  ,"balance"
  ,"code"
  ,"comment"
  ,"currency"
  ,"date2"
  ,"date"
  ,"description"
  ,"status"
  ,"skip"  -- skip, end and merge are not really fields, but we list them here to allow conditional rules that skip or merge records
  ,"end"
  ,"merge"
  ]

assignmentseparatorp :: CsvRulesParser ()
assignmentseparatorp = do
  lift $ dbgparse 8 "trying assignmentseparatorp"
  _ <- choiceInState [ lift skipNonNewlineSpaces >> char ':' >> lift skipNonNewlineSpaces
                     , lift skipNonNewlineSpaces1
                     ]
  return ()

fieldvalp :: CsvRulesParser Text
fieldvalp = do
  lift $ dbgparse 8 "trying fieldvalp"
  T.concat <$> lift (templatepartp (/= '\n')) `manyTill` lift eolof

-- | Parse part of a field assignment's value, returning it as written:
-- a %{...} expression (which is checked here, so that errors are reported
-- with their position in the rules file), or other text whose characters
-- satisfy the predicate.
templatepartp :: (Char -> Bool) -> TextParser m Text
templatepartp ok =
      takeWhile1P Nothing (\c -> ok c && c /= '%')
  <|> fst <$> P.match templateexprp
  <|> T.singleton <$> satisfy ok

-- | Parse a %{...} expression. Unknown functions, wrong numbers of
-- arguments, and other invalid arguments are reported as parse errors.
templateexprp :: TextParser m TemplateExpr
templateexprp = string "%{" *> region asFancy (sp *> termp <* sp <* char '}')
  where
    -- Make syntax errors "fancy", so that an enclosing try followed by
    -- an alternative doesn't replace them with the alternative's error
    -- (megaparsec 9.8+ prefers the error at the alternative's start).
    asFancy e@TrivialError{} = FancyError (errorOffset e) $ S.singleton $ ErrorFail $
                                 T.unpack $ T.stripEnd $ T.pack $ parseErrorTextPretty e
    asFancy e = e
    sp = skipNonNewlineSpaces
    termp = choice
      [namedp
      ,TEField  <$> templatefieldrefp
      ,TEMatch  <$> templatematchrefp
      ,TEString <$> stringp
      ,TENumber <$> numberp
      ] <?> "function call, hledger field name, CSV field reference, match group reference, double-quoted string or number"
    -- a function call, or a bare name, which refers to a hledger field
    namedp = do
      off <- getOffset
      name <- T.cons <$> satisfy isAsciiLower <*> takeWhileP Nothing (\c -> isAsciiLower c || isDigit c || c == '_')
      margs <- optional $ try (sp *> char '(') *> sp *> (termp <* sp) `sepBy` (char ',' *> sp) <* char ')'
      let check = either (customFailure . parseErrorAt off) return
      case margs of
        Just args -> check (checkTemplateCall name args) >> return (TECall name args)
        Nothing   -> check (checkHledgerFieldReference name) >> return (TEHledgerField name)
    -- \" and \\ are escapes; other backslashes are kept, so "\1" can be a replace backreference
    stringp = char '"' *> (T.concat <$> many strpartp) <* char '"' <?> "double-quoted string"
    strpartp = takeWhile1P Nothing (`notElem` ['"', '\\', '\n'])
           <|> (char '\\' *> option "\\" (T.singleton <$> oneOf ['"', '\\']))
    numberp = do
      sign <- option "" (string "-")
      digits <- takeWhile1P (Just "digit") isDigit
      maybe (fail "invalid number") return $ readMay $ T.unpack $ sign <> digits

-- | Check a template function call's name and arguments.
checkTemplateCall :: Text -> [TemplateExpr] -> Either String ()
checkTemplateCall name args = case lookupTemplateFunction name of
  Nothing -> Left $ "unknown function \"" <> T.unpack name <> "\" (known functions: "
                    <> T.unpack (T.intercalate ", " $ map tfName templateFunctions) <> ")"
  Just TemplateFunction{tfArity=(lo,mhi), tfCheck}
    | n < lo || maybe False (n >) mhi ->
        Left $ printf "%s takes %s, but was given %d" name (arity lo mhi) n
    | otherwise -> maybe (Right ()) Left $ tfCheck args
  where
    n = length args
    arity :: Int -> Maybe Int -> String
    arity lo (Just hi) | lo == hi = plural lo
                       | otherwise = printf "%d to %d arguments" lo hi
    arity lo Nothing = printf "%d or more arguments" lo
    plural 1 = "1 argument"
    plural k = printf "%d arguments" k

-- | Check that a bare name in a %{...} expression is a hledger field which can be referenced.
-- skip, end and merge are actions, not values, and are kept free for use as keywords later;
-- they get the unknown field error. amount-in/amount-out are not supported.
checkHledgerFieldReference :: Text -> Either String ()
checkHledgerFieldReference name
  | isJust $ lookupTemplateFunction name =
      Left $ printf "%s is a function; it should be followed by parentheses, eg %s(...)" name name
  | name `elem` journalfieldnames, name `notElem` ["skip", "end", "merge"] = Right ()
  | otherwise = Left $ printf
      "unknown hledger field \"%s\". To refer to a CSV field, write %%%s. The hledger fields are: %s"
      name name ("date, date2, status, code, description, comment, amount, balance, currency, and commentN, accountN, amountN, balanceN, currencyN (N = 1-99)" :: String)

lookupTemplateFunction :: Text -> Maybe TemplateFunction
lookupTemplateFunction name = find ((== name) . tfName) templateFunctions

-- | The built-in functions available in %{...} expressions.
-- All arguments and results are text.
templateFunctions :: [TemplateFunction]
templateFunctions =
  [TemplateFunction "upper"   (1, Just 1) noCheck (T.toUpper . arg1)
  ,TemplateFunction "lower"   (1, Just 1) noCheck (T.toLower . arg1)
  ,TemplateFunction "capitalize" (1, Just 1) noCheck (capitalize . arg1)
  ,TemplateFunction "capitalise" (1, Just 1) noCheck (capitalize . arg1)
  ,TemplateFunction "trim"    (1, Just 1) noCheck (T.strip . arg1)
  ,TemplateFunction "negate"  (1, Just 1) noCheck (signedPart (simplifySign . negateStr) . arg1)
  ,TemplateFunction "abs"     (1, Just 1) noCheck (signedPart (absStr . simplifySign) . arg1)
  ,TemplateFunction "concat"  (1, Nothing) noCheck T.concat
  ,TemplateFunction "join"    (2, Nothing) noCheck joinFn
  ,TemplateFunction "default" (1, Nothing) noCheck (headDef "" . filter nonBlank)
  ,TemplateFunction "replace" (3, Just 3) checkReplace replaceFn
  ,TemplateFunction "substr"  (2, Just 3) checkSubstr substrFn
  ]
  where
    noCheck = const Nothing
    arg1 = headDef ""
    nonBlank = not . T.null . T.strip
    -- join(SEPARATOR, TEXT, ...): the texts which are not empty or all whitespace, separated by SEPARATOR
    joinFn (sep:ts) = T.intercalate sep $ filter nonBlank ts
    joinFn []       = ""
    -- upper-case the first letter of each whitespace-separated word, and lower-case the rest
    capitalize = snd . T.mapAccumL (\atstart c -> (isSpace c, if atstart then toUpper c else toLower c)) True
    absStr t = fromMaybe t $ T.stripPrefix "-" t
    -- Apply a sign-changing function to an amount text, or to the part
    -- after a commodity symbol written before the sign (eg the -5 in $-5).
    signedPart f t = case T.break (\c -> isDigit c || isSign c) t of
      (sym, rest) | not (T.null sym), Just (c, _) <- T.uncons rest, isSign c -> sym <> f rest
      _ -> f t
      where isSign c = c `elem` ['-', '+', '(']

    -- replace(TEXT, "REGEX", REPLACEMENT): replace all case-insensitive matches of REGEX,
    -- REPLACEMENT may use \N to insert REGEX's match groups.
    checkReplace [_, TEString r, repl] = case toRegexCI r of
      Left e -> Just e
      Right _ | TEString t <- repl, maxBackref t > regexGroupCount r ->
        Just $ "replace's replacement refers to match group \\" <> show (maxBackref t)
               <> ", but the regular expression has only " <> show (regexGroupCount r) <> " group(s)"
      _ -> Nothing
    checkReplace _ = Just "replace's second argument (the regular expression) should be a double-quoted string"
    replaceFn (s:r:repl:_) = either (const s) T.pack $ do
      re <- toRegexCI r
      regexReplaceUnmemo re (T.unpack repl) (T.unpack s)
    replaceFn as = arg1 as

    -- substr(TEXT, START, LENGTH): LENGTH characters (or all) from position START,
    -- where 1 is the first character and -1 the last (as in SQLite and Oracle).
    checkSubstr (_:TENumber start:rest) | start /= 0, all isLength rest = Nothing
      where isLength (TENumber n) = n >= 0
            isLength _            = False
    checkSubstr _ = Just "substr's position should be a number other than 0 (1 is the first character, -1 the last), and its length a number, at least 0"
    substrFn (s:start:rest) =
      let i  = readDef 1 (T.unpack start)
          s' = if i < 0 then T.takeEnd (negate i) s else T.drop (i - 1) s
      in case rest of
           len:_ -> T.take (readDef (T.length s') (T.unpack len)) s'
           []    -> s'
    substrFn as = arg1 as

    -- the highest \N backreference in a replacement pattern
    maxBackref = go . T.unpack
      where
        go ('\\':cs) | (ds@(_:_), rest) <- span isDigit cs = max (readDef 0 ds) (go rest)
        go (_:cs) = go cs
        go []     = 0

    -- the number of parenthesised groups in a regular expression
    -- (approximately: open parentheses not escaped or in a bracket expression)
    regexGroupCount :: Text -> Int
    regexGroupCount = go . T.unpack
      where
        go ('\\':_:cs) = go cs
        go ('[':cs)    = go (skipBracket cs)
        go ('(':cs)    = 1 + go cs
        go (_:cs)      = go cs
        go []          = 0
        -- a ] at the start of a bracket expression (after any ^) is a literal
        skipBracket cs = let cs' = fromMaybe cs (T.unpack <$> T.stripPrefix "^" (T.pack cs))
                         in drop 1 $ dropWhile (/= ']') $ drop 1 cs'

-- A conditional block: one or more matchers, one per line, followed by one or more indented rules.
conditionalblockp :: CsvRulesParser ConditionalBlock
conditionalblockp = do
  lift $ dbgparse 8 "trying conditionalblockp"
  -- "if\nMATCHER" or "if    \nMATCHER" or "if MATCHER"
  start <- getOffset
  pos <- getRulesPos
  onifline <- string "if" >>( (newline >> return False)
                              <|> (lift skipNonNewlineSpaces1 >> isNothing <$> optional newline))
  -- one or more matchers, one per line; with comment lines possibly interspersed.
  -- A matcher on the same line as "if" may begin with a comment character;
  -- on later lines, such lines are comments.
  -- (Once a non-comment, non-indented, non-blank line is seen, it must be a matcher,
  -- so that errors in matchers are reported.)
  let matcherlinep = try (skipMany (try commentlinep) >> lookAhead (void $ lift nonspace)) >> matcherp
  moff <- getOffset
  ms <- if onifline
        then (:) <$> matcherp <*> many matcherlinep
        else many matcherlinep
  when (null ms) $
    customFailure $ parseErrorAt moff $
      "start of if rule found, but no matchers afterward\n"
      ++ "(matchers should be on the same line as \"if\", or on the following lines.\n"
      ++ "Note: a line beginning with a comment character (# or ;) is a comment;\n"
      ++ "to match a leading comment character, escape it, eg \\#)"
  -- one or more indented assignments; with blank lines and comment lines
  -- (indented or not) possibly interspersed
  as <- catMaybes <$>
    many (choice
          [ blankorcommentlinep >> return Nothing
          , lift skipNonNewlineSpaces1 >>
            choice [ lift eolof >> return Nothing
                   , do off <- getOffset
                        try $ lookAhead eachwordp  -- not the whole header, so a malformed one gets this error too
                        customFailure $ parseErrorAt off "each row must be at top level, not inside an if rule"
                   , fmap Just fieldassignmentp
                   ]
          ])
  when (null as) $
    customFailure $ parseErrorAt start $  "start of if rule found, but no assignment rules afterward\n(assignment rules in an if rule should be indented)"
  return $ CB{cbMatchers=ms, cbAssignments=as, cbPos=pos}
  <?> "if rule"

-- An ifs table (AKA if table, conditional table): "ifs" (or "if") followed by separator, followed by some field names,
-- followed by many lines, each of which is either:
-- a comment line (possibly indented), or
-- one matcher, followed by field assignments (as many as there were fields in the header).
-- A blank line (possibly containing spaces) or end of file ends the table.
conditionaltablep :: CsvRulesParser [ConditionalBlock]
conditionaltablep = conditionaltablep' journalfieldnamep 0

-- | Parse an ifs table, whose field names are parsed by the given parser,
-- and which is indented this much (eg in an each row block).
-- An indented table's rows are indented at least as much, and a less indented line also ends it.
conditionaltablep' :: CsvRulesParser HledgerFieldName -> Int -> CsvRulesParser [ConditionalBlock]
conditionaltablep' namep indent = do
  lift $ dbgparse 8 "trying conditionaltablep"
  start <- getOffset
  string "if"
  -- "ifs" (preferred) allows spaces before the first delimiter;
  -- plain "if" does not, since a space there would start an if block
  ifs <- isJust <$> optional (char 's')
  when ifs $ lift skipNonNewlineSpaces
  sep <- lift (satisfy (\c -> not (isAlphaNum c || isSpace c)) <?> "delimiter (a punctuation character)")
  -- spaces are allowed around the field names
  fields <-(lift skipNonNewlineSpaces *> namep <* lift skipNonNewlineSpaces) `sepBy1` (char sep)
  newline
  body <- catMaybes <$> (flip manyTill (try blanklinep <|> lift eof <|> lessindented) $
          choice [ try commentlinep >> return Nothing
                 , fmap Just $ rowindent >> bodylinep sep fields
                 ])
  when (null body) $
    customFailure $ parseErrorAt start $ "start of ifs table found, but no table rows afterward"
  return $ flip map body $ \(ms,vs,pos) ->
    -- values have surrounding whitespace removed, so they can be aligned; blank values don't assign
    CB{cbMatchers=ms, cbAssignments=[FieldAssignment f v pos False | (f, v) <- zip fields (map T.strip vs), not $ T.null v], cbPos=pos}
  <?> "ifs table"
  where
    lessindented | indent > 0 = try $ lookAhead $ lineindentp >>= guard . (< indent)
                 | otherwise  = empty
    rowindent = when (indent > 0) $ lift skipNonNewlineSpaces
    bodylinep :: Char -> [Text] -> CsvRulesParser ([Matcher],[FieldTemplate],Maybe (FilePath,Int))
    bodylinep sep fields = do
      off <- getOffset
      pos <- getRulesPos
      ms <- matcherp' (lookAhead . void . char $ sep) `manyTill` char sep
      -- separators inside %{...} expressions don't separate values
      vs <- lift $ (T.concat <$> many (templatepartp (\c -> c /= sep && c /= '\n'))) `sepBy` char sep <* eolof
      if (length vs /= length fields)
        then customFailure $ parseErrorAt off $ ((printf "line of ifs table should have %s, but this one has %d" (values $ length fields) (length vs)) :: String)
        else return (ms,vs,pos)
      where
        values :: Int -> String
        values 1 = "1 value"
        values n = show n <> " values"


-- | The names of the fields which can be assigned in an each row block.
-- Names must precede any other name they contain, for the parser (as in journalfieldnames).
rowfieldnames :: [HledgerFieldName]
rowfieldnames = ["account", "amount-in", "amount-out", "amount", "balance", "comment", "currency"]

-- | Parse the name of a field which can be assigned in an each row block,
-- or report an error for another name.
rowfieldnamep :: CsvRulesParser HledgerFieldName
rowfieldnamep = do
  off <- getOffset
  name <- takeWhile1P (Just "field name") (\c -> isAlphaNum c || c == '-' || c == '_')
  let unnumbered = T.filter (not . isDigit) name  -- eg amount2-in -> amount-in
      err = customFailure . parseErrorAt off . T.unpack
  if name `elem` rowfieldnames then return name
  else if unnumbered `elem` rowfieldnames && name `elem` journalfieldnames
  then err $ name <> " can't be used in an each row block; use " <> unnumbered
  else err $ name <> " can't be used in an each row block. The rules allowed there are "
             <> T.intercalate ", " (sort rowfieldnames) <> ", if, ifs and posting"

-- | Parse the start of an each row block: the words each row, alone on a line.
-- No other rule starts with the word each, so after it anything else is an error.
eachrowheaderp :: CsvRulesParser ()
eachrowheaderp = do
  off <- getOffset
  try eachwordp
  rest <- takeWhileP Nothing (/= '\n')
  unless (T.words rest == ["row"]) $
    customFailure $ parseErrorAt off "\"each row\" should be alone on its line, with the block's rules indented below it"
  lift eolof

-- | Parse the word each, which begins an each row block.
eachwordp :: CsvRulesParser ()
eachwordp = string "each" >> notFollowedBy (satisfy isAlphaNum)

-- | Parse an each row block: "each row", then rules indented below it,
-- giving the fields of one posting for each row, or posting blocks, possibly in if rules.
-- Indentation shows what is inside what: posting blocks and if rules contain
-- the following lines indented more than they are.
eachrowp :: CsvRulesParser EachRow
eachrowp = do
  lift $ dbgparse 8 "trying eachrowp"
  start <- getOffset
  pos <- getRulesPos
  eachrowheaderp
  items <- rowitemsp 0
  when (null items) $ customFailure $ parseErrorAt start
    "start of each row block found, but no rules afterward\n(the rules in an each row block should be indented)"
  (fields, postings) <- partitionEithers <$> mapM blockitem items
  return $ EachRow (mconcatFields fields) (concat postings) pos
  where
    -- something directly in the block: some of its own fields, or posting blocks
    blockitem (off, item) = case item of
      RowAssignment a     -> return $ Left $ RowFields [a] []
      RowTable cbs        -> return $ Left $ RowFields [] cbs
      RowPostingBlock pos body -> (\fs -> Right [RowPosting [] fs pos]) <$> postingfields off body
      RowIf ms pos body   -> do
        nonesting body
        let as = [a | (_, RowAssignment a) <- body]
            ps = [(o, ppos, pbody) | (o, RowPostingBlock ppos pbody) <- body]
        case (as, ps) of
          (_:_, _:_) -> customFailure $ parseErrorAt off "this if rule contains both posting fields and posting blocks; split it in two"
          (_, [])    -> return $ Left $ RowFields [] [CB{cbMatchers=ms, cbAssignments=as, cbPos=pos}]
          ([], _)    -> Right <$> sequence [(\fs -> RowPosting ms fs ppos) <$> postingfields o pbody | (o, ppos, pbody) <- ps]
    -- the fields of a posting block
    postingfields off body = do
      when (null body) $ customFailure $ parseErrorAt off
        "start of posting block found, but no rules afterward\n(the rules in a posting block should be indented more than posting)"
      mconcatFields <$> mapM postingitem body
    postingitem (off, item) = case item of
      RowAssignment a   -> return $ RowFields [a] []
      RowTable cbs      -> return $ RowFields [] cbs
      RowPostingBlock _ _ -> customFailure $ parseErrorAt off "a posting block can't contain another posting block"
      RowIf ms pos body -> do
        nonesting body
        case [o | (o, RowPostingBlock _ _) <- body] of
          o:_ -> customFailure $ parseErrorAt o "a posting block can't contain another posting block"
          []  -> return $ RowFields [] [CB{cbMatchers=ms, cbAssignments=[a | (_, RowAssignment a) <- body], cbPos=pos}]
    -- an if rule can't contain another if rule or ifs table
    nonesting body = case [o | (o, i) <- body, isif i] of
      o:_ -> customFailure $ parseErrorAt o "an if rule in an each row block can't contain another if rule or ifs table"
      []  -> return ()
    isif RowIf{}    = True
    isif RowTable{} = True
    isif _          = False
    mconcatFields fs = RowFields (concatMap rfAssignments fs) (concatMap rfBlocks fs)

-- | Something in an each row block, posting block, or if rule there.
data RowItem
  = RowAssignment FieldAssignment
  | RowTable [ConditionalBlock]                            -- ^ an ifs table, as if rules
  | RowIf [Matcher] (Maybe (FilePath, Int)) [(Int, RowItem)]
  | RowPostingBlock (Maybe (FilePath, Int)) [(Int, RowItem)]

-- | Parse the items on the following lines which are indented more than this,
-- and any blank or comment lines among them, each paired with its offset (for error messages).
rowitemsp :: Int -> CsvRulesParser [(Int, RowItem)]
rowitemsp parent = catMaybes <$> many (Nothing <$ try blankorcommentlinep <|> Just <$> itemlinep)
  where
    itemlinep = do
      indent <- try $ do
        n <- lineindentp
        guard $ n > parent
        return n
      off <- getOffset
      (off,) <$> rowitemp indent

-- | Parse an item in an each row block, whose line is indented this much
-- (the indentation has been parsed).
rowitemp :: Int -> CsvRulesParser RowItem
rowitemp indent = choice
  [ do pos <- getRulesPos
       try $ string "posting" >> lift skipNonNewlineSpaces >> lift eolof
       RowPostingBlock pos <$> rowitemsp indent
  , try (lookAhead $ string "ifs" <|> (string "if" <* satisfy (\c -> not $ isAlphaNum c || isSpace c)))
    >> RowTable <$> conditionaltablep' rowfieldnamep indent
  , try (lookAhead $ string "if" >> satisfy isSpace) >> rowifp
  , RowAssignment <$> fieldassignmentp' rowfieldnamep
  ]
  where
    -- An if rule, like a top-level one, except that matchers on the lines below it
    -- are indented as much as it is, and the rules it contains are indented more.
    rowifp = do
      start <- getOffset
      pos <- getRulesPos
      onifline <- string "if" >> ((newline >> return False) <|> (lift skipNonNewlineSpaces1 >> isNothing <$> optional newline))
      let matcherlinep = try (skipMany (try commentlinep) >> lineindentp >>= guard . (== indent) >> lookAhead (void $ lift nonspace)) >> matcherp
      ms <- if onifline then (:) <$> matcherp <*> many matcherlinep else many matcherlinep
      when (null ms) $ customFailure $ parseErrorAt start
        "start of if rule found, but no matchers afterward\n(matchers should be on the same line as \"if\", or on the following lines, indented as much as \"if\")"
      body <- rowitemsp indent
      when (null body) $ customFailure $ parseErrorAt start
        "start of if rule found, but no rules afterward\n(the rules in an if rule should be indented more than \"if\")"
      return $ RowIf ms pos body

-- | Parse a line's indentation (spaces or tabs, each counting as one), returning its width.
lineindentp :: CsvRulesParser Int
lineindentp = T.length <$> lift (takeWhileP Nothing (\c -> c == ' ' || c == '\t'))

-- A single matcher, on one line: an optional prefix (&, !..), then either a field matcher
-- (a csv field reference followed by a comparison, a day or month test, or a pattern), or a whole-record matcher (a pattern).
-- Something that looks a bit like a field matcher but isn't one (eg, % not followed by a field name,
-- or a field reference with nothing after it) is a whole-record pattern, to not break legacy rules.
matcherp' :: CsvRulesParser () -> CsvRulesParser Matcher
matcherp' end = do
  lift $ dbgparse 8 "trying matcherp"
  p <- matcherprefixp
  mf <- optional $ try $ csvfieldreferencep <* lift skipNonNewlineSpaces <* notFollowedBy (matcherendp end)
  case mf of
    Nothing -> RecordMatcher p <$> regexp end                                <?> "record matcher"
    Just f  -> (uncurry (FieldComparison p f) <$> comparisonp end)
               <|> ((\(dp, a, b) -> FieldDatePart p f dp a b) <$> datePartp end)
               <|> (FieldMatcher p f <$> regexp end)                         <?> "field matcher"

matcherp :: CsvRulesParser Matcher
matcherp = matcherp' (lift eolof)

-- | A comparison, which can follow the field reference in a field matcher:
-- a comparison operator (<, <=, >, >=, =) and either a date in YYYY-MM-DD format,
-- or a plain number (an optional sign, digits, and optionally a period and more digits),
-- eg @< 2025-01-31@ or @<= -100.50@.
-- As with amt: queries, a number with a sign, or a zero, is compared with the signed value;
-- an unsigned non-zero number is compared with its magnitude.
-- Once the operator is seen, anything but a valid date or number after it is an error,
-- rather than being tried as a pattern.
comparisonp :: CsvRulesParser () -> CsvRulesParser (ComparisonOp, ComparisonValue)
comparisonp end = do
  lift $ dbgparse 8 "trying comparisonp"
  off <- getOffset
  op <- choice [LtEq <$ string "<=", Lt <$ char '<', GtEq <$ string ">=", Gt <$ char '>', Eq <$ char '=']
  lift skipNonNewlineSpaces
  mv <- optional $ try $ valuep <* lift skipNonNewlineSpaces <* matcherendp end
  case mv of
    Just v  -> return (op, v)
    Nothing -> customFailure $ parseErrorAt off $ unlines
      ["in a field matcher, a pattern beginning with <, > or = is a comparison, and this one's value is not valid."
      ,"It should be a date in YYYY-MM-DD format, eg: < 2025-01-31"
      ,"or a plain number, with an optional sign, no digit group marks, and period as decimal mark, eg: > -1000.50"
      ,"(Or to match a leading <, > or = as text, write it in brackets, eg: [<])"]
  where
    valuep = (DateValue <$> try isodatep) <|> plainnumberp

    -- exactly YYYY-MM-DD, and a valid date
    isodatep :: CsvRulesParser Day
    isodatep = do
      (s, _) <- P.match $ count 4 digitChar >> char '-' >> count 2 digitChar >> char '-' >> count 2 digitChar
      maybe (Fail.fail "date") return $ parseTimeM False defaultTimeLocale "%Y-%m-%d" $ T.unpack s

    plainnumberp :: CsvRulesParser ComparisonValue
    plainnumberp = do
      msign <- optional $ oneOf ['+','-']
      (digits, _) <- P.match $ some digitChar >> optional (char '.' >> some digitChar)
      n <- maybe (Fail.fail "number") return $ readMay $ T.unpack digits
      return $ case msign of
        Just '-'         -> NumberValue (negate n)
        Nothing | n /= 0 -> MagnitudeValue n
        _                -> NumberValue n

-- | A day of month or month test, which can follow the field reference in a field matcher:
-- the word "day" or "month", and a day of month (1 to 31) or month (1 to 12), or a range of them,
-- eg @day 15@, @day 29..2@ or @month 11..2@.
-- Once the word and a digit are seen, anything but a valid value or range is an error,
-- rather than being tried as a pattern (so a pattern like @day pass@ is still a pattern).
datePartp :: CsvRulesParser () -> CsvRulesParser (DatePart, Int, Int)
datePartp end = do
  lift $ dbgparse 8 "trying datePartp"
  off <- getOffset
  dp <- try $ choice [dp <$ string (datePartKeyword dp) | dp <- [DayOfMonthPart, MonthPart]]
    <* lift skipNonNewlineSpaces1 <* lookAhead (void digitChar)
  let valuep = do
        ds <- some digitChar
        maybe (Fail.fail "date part") return $ mfilter (\v -> v >= 1 && v <= datePartMax dp) $ readMay ds
  mr <- optional $ try $ do
    a <- valuep
    b <- fromMaybe a <$> optional (string ".." >> valuep)
    lift skipNonNewlineSpaces >> matcherendp end
    return (a, b)
  case mr of
    Just (a, b) -> return (dp, a, b)
    Nothing     -> customFailure $ parseErrorAt off $ unlines $ case dp of
      DayOfMonthPart ->
        ["in a field matcher, a pattern beginning with \"day\" and a number is a day of month test, and this one is not valid."
        ,"It should be a day of month (1 to 31), eg: day 15"
        ,"or a range of days, eg: day 10..14, or day 29..2 (wrapping past the month end)"]
      MonthPart ->
        ["in a field matcher, a pattern beginning with \"month\" and a number is a month test, and this one is not valid."
        ,"It should be a month (1 to 12), eg: month 3"
        ,"or a range of months, eg: month 4..6, or month 11..2 (wrapping past the year end)"]

-- | The end of a matcher's text: the given end parser, or (not consumed) a && beginning another matcher.
matcherendp :: CsvRulesParser () -> CsvRulesParser ()
matcherendp end = lookAhead (void $ string "&&") <|> end

matcherprefixp :: CsvRulesParser MatcherPrefix
matcherprefixp = do
  lift $ dbgparse 8 "trying matcherprefixp"
  (do
    char '&' >> optional (char '&') >> lift skipNonNewlineSpaces
    fromMaybe And <$> optional (char '!' >> lift skipNonNewlineSpaces >> return AndNot))
  <|> (char '!' >> lift skipNonNewlineSpaces >> return Not)
  <|> return Or

-- | A matcher's CSV field reference, eg %date, %1 or %"csv date".
-- An unquoted name ends before a comparison operator, so %amount<0 is a comparison like %amount < 0.
csvfieldreferencep :: CsvRulesParser CsvFieldReference
csvfieldreferencep = do
  lift $ dbgparse 8 "trying csvfieldreferencep"
  char '%'
  T.cons '%' . textQuoteIfNeeded <$> (quotedfieldnamep <|> takeWhile1P Nothing (`notElem` (" \t\n,;#~<>=" :: [Char])))
    -- XXX this parses any generic field name, which may not actually be a valid CSV field name [#2289]

-- A single regular expression
regexp :: CsvRulesParser () -> CsvRulesParser Regexp
regexp end = do
  lift $ dbgparse 8 "trying regexp"
  c <- lift nonspace
  cs <- anySingle `manyTill` matcherendp end
  case toRegexCI . T.strip . T.pack $ c:cs of
       Left x -> Fail.fail $ "CSV parser: " ++ x
       Right x -> return x

_RULES_LOOKUP__________________________________________ = undefined

-- | Look up the value of a top-level directive.
-- If it is declared more than once, the last declaration wins,
-- like most other rules (but see getDirectiveFirstWins).
getDirective :: DirectiveName -> CsvRules -> Maybe FieldTemplate
getDirective directivename = lookup directivename . reverse . rdirectives

-- | Like getDirective, but if the directive is declared more than once,
-- the first declaration wins. Used for the skip directive.
getDirectiveFirstWins :: DirectiveName -> CsvRules -> Maybe FieldTemplate
getDirectiveFirstWins directivename = lookup directivename . rdirectives

-- | Look up the value (template) of a csv rule by rule keyword.
csvRule :: CsvRules -> DirectiveName -> Maybe FieldTemplate
csvRule rules = (`getDirective` rules)

-- | Look up the assignment (name, value template, rules file position)
-- which is effective for a hledger field, considering field list/field
-- assignment rules, the current record, and conditional rules.
hledgerFieldAssignment :: CsvRules -> CsvRecordGroup -> HledgerFieldName -> Maybe FieldAssignment
hledgerFieldAssignment rules record f = fst <$> lastMay (hledgerFieldAssignments rules record f)

-- | Look up the value template assigned to a hledger field by field
-- list/field assignment rules, taking into account the current record and
-- conditional rules.
hledgerField :: CsvRules -> CsvRecordGroup -> HledgerFieldName -> Maybe FieldTemplate
hledgerField rules record f = faTemplate <$> hledgerFieldAssignment rules record f

-- | Look up the final value assigned to a hledger field, with csv field
-- references, regular expression match group references and %{...} expressions interpolated.
--
-- In an assignment's %{...} expressions, the name of the field being assigned
-- gives the value from its previous assignment, and another hledger field's name
-- gives that field's final value. Both give "" if the field has no assignment.
--
-- With layers of rules (see rbelow), a field's value comes from the first layer
-- which assigns it (see fieldLayer), and the previous value of its first assignment
-- there comes from the layers below. Other fields' names still give their final values.
hledgerFieldValue :: CsvRules -> CsvRecordGroup -> HledgerFieldName -> Maybe Text
hledgerFieldValue rules record = fieldValue S.empty
  where
    -- The value of field f. seen holds the fields whose values are being computed,
    -- so that a reference loop (which checkFieldReferenceLoops rejects) can't hang.
    fieldValue seen f = layerValue $ fieldLayer rules record f
      where
        seen' = S.insert f seen
        -- the value from this layer's assignments
        layerValue layer = valueFrom $ reverse $ hledgerFieldAssignments layer record f
          where
            -- the value from the first of these assignments, which are latest first
            valueFrom [] = Nothing
            valueFrom ((a, arules) : earlier) = Just $ renderTemplate arules record lookupField (faTemplate a)
              where
                previous = fromMaybe "" $ case earlier of
                  [] -> rbelow layer >>= \below -> layerValue (fieldLayer below record f)
                  _  -> valueFrom earlier
                lookupField g
                  | g == f             = previous
                  | g `S.member` seen' = ""
                  | otherwise          = fromMaybe "" $ fieldValue seen' g

-- | The layer of these rules (see rbelow) which gives a hledger field's value:
-- the first which assigns it, or a field counted with it (see layerFieldGroup),
-- or else the bottom layer. Without layers, just these rules.
fieldLayer :: CsvRules -> CsvRecordGroup -> HledgerFieldName -> CsvRules
fieldLayer rules record f = case rbelow rules of
  Just below | not assigns -> fieldLayer below record f
  _                        -> rules
  where assigns = any (not . null . hledgerFieldAssignments rules record) $ layerFieldGroup f

-- | The fields which count as one when choosing a field's layer of rules (see fieldLayer):
-- amount, amount-in and amount-out, so that eg a posting block's own amount-in
-- isn't combined with a default amount.
layerFieldGroup :: HledgerFieldName -> [HledgerFieldName]
layerFieldGroup f
  | f `elem` amountfields = amountfields
  | otherwise             = [f]
  where amountfields = ["amount", "amount-in", "amount-out"]

maybeNegate :: MatcherPrefix -> Bool -> Bool
maybeNegate Not origbool = not origbool
maybeNegate _   origbool = origbool

-- | Given the conversion rules, a CSV record and a hledger field name, find all the
-- assignments to that field which apply to this record, in the order they take effect:
-- top-level ones, then those in matched if blocks, in rules file order.
-- The last one is the effective one.
-- Each is paired with the rules for rendering it: for an assignment in an if block,
-- rules with just that block, so that its match group references use that block's matchers.
--
-- Note conditional blocks' patterns are matched against an approximation of the
-- CSV record: all the field values, without enclosing quotes, comma-separated.
--
hledgerFieldAssignments :: CsvRules -> CsvRecordGroup -> HledgerFieldName -> [(FieldAssignment, CsvRules)]
hledgerFieldAssignments rules record f =
     [(a, rules) | a <- rassignments rules, faName a == f]
  ++ [(a, rules{rconditionalblocks = [cb]})  -- XXX handle rblocksassigning
     | cb <- dbg' $ filter (isBlockActive rules record) $ rblocksassigning rules f
     , a <- cbAssignments cb
     , faName a == f]
  where
    dbg' [] = []
    dbg' ms = dbg2Msg (
      " for the " ++ T.unpack f ++ " field, these if rules matched:"
      ++ concatMap (("\n  " ++) . dbgShowConditionalBlock) ms
      ) ms

-- does this conditional block match the current csv record ?
isBlockActive :: CsvRules -> CsvRecordGroup -> ConditionalBlock -> Bool
isBlockActive rules record CB{..} = any (all matcherMatches) $ groupedMatchers cbMatchers
  where
    -- Does this individual matcher match the current csv record ?
    -- A matcher's target can be a specific CSV field, or the "whole record".
    --
    -- In the former case, note that the field reference must be either numeric or
    -- a csv field name declared by a `fields` rule; anything else will emit a warning to stderr
    -- (to reduce confusion when a hledger field name doesn't work; not an error, to avoid breaking legacy rules; see #2289).
    --
    -- In the latter case, the matched value will be a synthetic CSV record.
    -- Note this will not necessarily be the same as the original CSV record:
    -- the field separator will be comma, and quotes enclosing field values,
    -- and any whitespace outside those quotes, will be removed.
    -- (This means that a field containing a comma will now look like two fields.)
    --
    matcherMatches :: Matcher -> Bool
    matcherMatches = \case
      RecordMatcher prefix             pat -> maybeNegate prefix $ match pat $ matchedRecordText rules record
      FieldMatcher  prefix csvfieldref pat -> maybeNegate prefix $ match pat $
        fromMaybe "" $ replaceCsvFieldReference rules record csvfieldref
        -- (warn msg "") where msg = "if "<>T.unpack csvfieldref<>": this should be a name declared with 'fields', or %NUM"
        --  #2289: we'd like to warn the user when an unknown CSV field is being referenced,
        --  but it's useful to ignore it for easier reuse of rules files.
      -- a value which can't be read as a number or date (eg an empty one) doesn't match
      FieldComparison prefix csvfieldref op v -> maybeNegate prefix $ fromMaybe False $ case v of
        NumberValue n    -> (\a -> compareWith op (aquantity a) n)       <$> csvFieldAmount rules record csvfieldref
        MagnitudeValue n -> (\a -> compareWith op (abs $ aquantity a) n) <$> csvFieldAmount rules record csvfieldref
        DateValue d      -> (\fd -> compareWith op fd d)                 <$> csvFieldDate   rules record csvfieldref
      -- likewise a value which can't be read as a date
      FieldDatePart prefix csvfieldref dp a b -> maybeNegate prefix $ maybe False (inRange . datePartOf dp) $
        csvFieldDate rules record csvfieldref
        where
          inRange v | a <= b    = a <= v && v <= b
                    | otherwise = v >= a || v <= b
      where match p v = regexMatchText (dbg7 "regex" p) (dbg7 "value" v)

    -- | Group matchers into associative pairs based on prefix, e.g.:
    --   A
    --   & B
    --   C
    --   D
    --   & E
    --   => [[A, B], [C], [D, E]]
    --  & ! M (and not M) are converted to ! M (not M) within the and groups.
    groupedMatchers :: [Matcher] -> [[Matcher]]
    groupedMatchers [] = []
    groupedMatchers (m:ms) = (m:ands) : groupedMatchers rest
      where
        (andandnots, rest) = span (\a -> matcherPrefix a `elem` [And, AndNot]) ms
        ands = [matcherSetPrefix p a | a <- andandnots, let p = if matcherPrefix a == AndNot then Not else And]

-- | The text a whole-record matcher tests: the record group's,
-- or in an each row block, just the current row's.
matchedRecordText :: CsvRules -> CsvRecordGroup -> Text
matchedRecordText rules record =
  recordAsApproximateText $ maybe record (\k -> take 1 $ drop (k-1) record) $ rcurrentrow rules

-- | Convert a CSV record group to text, for whole-record matching.
-- This will be only an approximation of the original record(s);
-- values will always be comma-separated (across all records in the group),
-- and any enclosing quotes and whitespace outside those quotes will be removed.
recordAsApproximateText :: CsvRecordGroup -> Text
recordAsApproximateText = T.intercalate "," . concat

-- | A way to get the values of hledger fields referenced in %{...} expressions.
type HledgerFieldLookup = HledgerFieldName -> Text

-- | A part of a field assignment's template.
data TemplatePart =
    TPText Text                   -- ^ literal text
  | TPMatch MatchGroupReference   -- ^ eg \1
  | TPExpr TemplateExpr           -- ^ eg %{upper(%desc)}
  | TPField CsvFieldReference     -- ^ eg %desc

-- | Render a field assignment's template, possibly interpolating referenced
-- CSV field values, match groups, or %{...} expressions.
-- Outer whitespace is removed from interpolated values.
renderTemplate :: CsvRules -> CsvRecordGroup -> HledgerFieldLookup -> FieldTemplate -> Text
renderTemplate rules record lookupfield t = maybe t (mconcat . map render) $ templateParts t
  where
    render (TPText s)  = s
    render (TPMatch m) = replaceRegexGroupReference rules record m
    render (TPExpr e)  = evalTemplateExpr rules record lookupfield e
    render (TPField r) = fromMaybe "" $ replaceCsvFieldReference rules record r

-- | The references in a field assignment's template to later rows (%FIELD_N) which this record group doesn't have.
templateMissingRowRefs :: CsvRules -> CsvRecordGroup -> FieldTemplate -> [CsvFieldReference]
templateMissingRowRefs rules rows t =
  [ r | TPField r <- fromMaybe [] $ templateParts t, csvFieldRefRow rules r > length rows ]

-- | The row of a record group which a CSV field reference refers to:
-- N for %FIELD_N (unless a field is declared with that name), otherwise 1.
csvFieldRefRow :: CsvRules -> CsvFieldReference -> Int
csvFieldRefRow rules ref
  | isJust $ lookup (T.toLower name) $ rcsvfieldindexes rules = 1  -- a declared name like date_2 is just that field
  | otherwise = maybe 1 snd $ splitRowSuffix name
  where name = T.dropAround (`elem` ("%()"::String)) ref

-- | The CSV field references in a field assignment's template, including those in %{...} expressions.
templateCsvFieldRefs :: FieldTemplate -> [CsvFieldReference]
templateCsvFieldRefs t = concatMap partRefs $ fromMaybe [] $ templateParts t
  where
    partRefs (TPField r) = [r]
    partRefs (TPExpr e)  = exprRefs e
    partRefs _           = []
    exprRefs (TECall _ args) = concatMap exprRefs args
    exprRefs (TEField r)     = [r]
    exprRefs _               = []

-- | The highest row of a record group which these rules refer to, with %FIELD_N references
-- in field assignments or if rules' matchers; 1 if they refer to no later row.
-- (An each row block, which uses every row, is not counted.)
rulesMaxRowRef :: CsvRules -> Int
rulesMaxRowRef rules = maximum $ 1 : map (csvFieldRefRow rules) refs
  where
    refs = concatMap (templateCsvFieldRefs . faTemplate) (rassignments rules ++ concatMap cbAssignments blocks)
           ++ mapMaybe matcherFieldRef (concatMap cbMatchers blocks)
    blocks = rconditionalblocks rules

-- | The hledger fields referenced by a field assignment's template.
templateHledgerFieldRefs :: FieldTemplate -> [HledgerFieldName]
templateHledgerFieldRefs t = [f | TPExpr e <- fromMaybe [] $ templateParts t, f <- exprRefs e]
  where
    exprRefs (TECall _ args)    = concatMap exprRefs args
    exprRefs (TEHledgerField f) = [f]
    exprRefs _                  = []

-- | Parse a field assignment's template into parts.
templateParts :: FieldTemplate -> Maybe [TemplatePart]
templateParts = parseMaybe $ many
  (   TPText  <$> literaltextp
  <|> TPMatch <$> templatematchrefp
  <|> TPExpr  <$> templateexprp
  <|> TPField <$> templatefieldrefp
  )
  where
    literaltextp :: SimpleTextParser Text
    literaltextp = some (nonBackslashOrPercent <|> nonRefBackslash <|> nonRefPercent) <&> T.pack
      where
        nonBackslashOrPercent = noneOf ['\\', '%'] <?> "character other than backslash or percent"
        nonRefBackslash = try (char '\\' <* notFollowedBy digitChar) <?> "backslash that does not begin a match group reference"
        nonRefPercent   = try (char '%'  <* notFollowedBy (satisfy (\c -> isFieldNameChar c || c == '(' || c == '{'))) <?> "percent that does not begin a field reference or expression"

-- | Parse a match group reference in a template, eg \1.
templatematchrefp :: TextParser m MatchGroupReference
templatematchrefp = liftA2 T.cons (char '\\') (takeWhile1P (Just "matchref") isDigit)

-- | Parse a csv field reference in a template, eg %date, %1, %(date).
templatefieldrefp :: TextParser m CsvFieldReference
templatefieldrefp = try parenFieldrefp <|> bareFieldrefp
  where
    bareFieldrefp  = liftA2 T.cons (char '%')  (takeWhile1P (Just "reference") isFieldNameChar)
    parenFieldrefp = do
      _ <- string "%("
      name <- takeWhile1P (Just "reference") isFieldNameChar
      _ <- char ')'
      return $ "%(" <> name <> ")"

isFieldNameChar :: Char -> Bool
isFieldNameChar c = isAlphaNum c || c == '_' || c == '-'

-- | Evaluate a %{...} expression for this CSV record. The result has outer whitespace removed.
evalTemplateExpr :: CsvRules -> CsvRecordGroup -> HledgerFieldLookup -> TemplateExpr -> Text
evalTemplateExpr rules record lookupfield = T.strip . eval
  where
    eval (TECall name args) = maybe "" (\f -> tfApply f $ map eval args) $ lookupTemplateFunction name
    eval (TEField r)        = fromMaybe "" $ replaceCsvFieldReference rules record r
    eval (TEHledgerField f) = T.strip $ lookupfield f
    eval (TEMatch m)        = replaceRegexGroupReference rules record m
    eval (TEString s)       = s
    eval (TENumber n)       = T.pack $ show n

-- | Replace something that looks like a Regex match group reference with the
-- resulting match group value after applying the Regex.
replaceRegexGroupReference :: CsvRules -> CsvRecordGroup -> MatchGroupReference -> Text
replaceRegexGroupReference rules record s = case T.uncons s of
    Just ('\\', group) -> fromMaybe "" $ regexMatchValue rules record group
    _                  -> s

regexMatchValue :: CsvRules -> CsvRecordGroup -> Text -> Maybe Text
regexMatchValue rules record sgroup = let
  matchgroups  = concatMap (getMatchGroups rules record)
               $ concatMap cbMatchers
               $ filter (isBlockActive rules record)
               $ rconditionalblocks rules
               -- XXX adjusted to not use memoized field as caller might be sending a subset of rules with just one CB (hacky)
  group = (read (T.unpack sgroup) :: Int) - 1 -- adjust to 0-indexing
  in atMay matchgroups group

getMatchGroups :: CsvRules -> CsvRecordGroup -> Matcher -> [Text]
getMatchGroups rules record (RecordMatcher _ regex) =
  regexMatchTextGroups regex $ matchedRecordText rules record  -- groups might be wrong
getMatchGroups rules record (FieldMatcher _ fieldref regex) =
  regexMatchTextGroups regex $ fromMaybe "" $ replaceCsvFieldReference rules record fieldref
getMatchGroups _ _ FieldComparison{} = []
getMatchGroups _ _ FieldDatePart{} = []

-- | Read the value of a referenced CSV field as an amount, the way the amount field is read
-- (using the decimal-mark rule, with parentheses or a double minus meaning negative,
-- and allowing a commodity symbol), if it is a simple amount (not an expression).
csvFieldAmount :: CsvRules -> CsvRecordGroup -> CsvFieldReference -> Maybe Amount
csvFieldAmount rules record fieldref = do
  v <- replaceCsvFieldReference rules record fieldref
  either (const Nothing) Just $ runCsvAmountParser rules Nothing amountp $ simplifySign v

-- | Read the value of a referenced CSV field as a date, the way the date field is read
-- (using the date-format rule, or the simple date formats), if possible.
-- This is the date as written, with no time zone conversion.
csvFieldDate :: CsvRules -> CsvRecordGroup -> CsvFieldReference -> Maybe Day
csvFieldDate rules record fieldref = do
  v <- replaceCsvFieldReference rules record fieldref
  parseDateWithCustomOrDefaultFormats False Nothing utc (csvRule rules "date-format") v

-- | Replace something that looks like a reference to a csv field ("%date", "%1",
-- or "%(date)") with that field's value. If it doesn't look like a field reference,
-- or if we can't find a csv field with that name, return nothing.
replaceCsvFieldReference :: CsvRules -> CsvRecordGroup -> CsvFieldReference -> Maybe Text
replaceCsvFieldReference rules record s = case T.uncons s of
    Just ('%', rest)
      | Just ('(', rest') <- T.uncons rest
      , Just (fieldname, _) <- T.unsnoc rest'  -- strip trailing ')'
      -> csvFieldValue rules record fieldname
      | otherwise
      -> csvFieldValue rules record rest
    _ -> Nothing

-- | Get the (whitespace-stripped) value of a CSV field from a group of one
-- or more merged CSV records. The field is identified by its name or column
-- number ("date" or "1"), referring to the group's first record (or in an
-- each row block, the row being evaluated); or with a _ROWNUM suffix
-- ("date_2" or "1_2"), referring to that record of the group.
-- An explicitly declared field name always takes precedence over the _ROWNUM interpretation.
csvFieldValue :: CsvRules -> CsvRecordGroup -> CsvFieldName -> Maybe Text
csvFieldValue rules rows fieldname =
  case fieldindex fieldname of
    Just i  -> valueat (fromMaybe 1 $ rcurrentrow rules) i
    Nothing -> do
      (base, rownum) <- splitRowSuffix fieldname
      i <- fieldindex base
      valueat rownum i
  where
    -- the column number of a field referenced by number or declared name, if any
    fieldindex f
      | T.all isDigit f = readMay $ T.unpack f
      | otherwise       = lookup (T.toLower f) $ rcsvfieldindexes rules
    valueat rownum i = do
      row <- atMay rows (rownum-1)
      T.strip <$> atMay row (i-1)

-- | Split a csv field reference of the form NAME_ROWNUM into its parts,
-- if it looks like one; the row number must be 1 or greater.
-- Eg "date_2" -> ("date", 2).
splitRowSuffix :: CsvFieldName -> Maybe (CsvFieldName, Int)
splitRowSuffix f = do
  let (base', digits) = T.breakOnEnd "_" f
  base <- T.stripSuffix "_" base'
  guard $ not (T.null base) && not (T.null digits) && T.all isDigit digits
  rownum <- readMay $ T.unpack digits
  guard $ rownum >= 1
  return (base, rownum)

_CSV_READING__________________________________________ = undefined

-- | Like 'readJournalFromCsv', but returns an unfinalised journal ready for 'journalFinalise':
-- its lists are reversed, as that expects (readJournalFromCsv produces them in normal order,
-- unlike JournalReader's parser; XXX inefficient), and the given data file and its auxiliary files
-- (rules files, and for a rules file, the data file it read, if any) are noted in jauxfiles
-- (and the latter's modification times in jfiletimes),
-- so that the files command can show them and changes to them can be detected when reloading.
readParsedJournalFromCsv :: FilePath -> CsvRules -> (FilePath, [(FilePath, Maybe POSIXTime)]) -> FilePath -> Text -> Maybe SepFormat
                         -> ExceptT String IO (ParsedJournal, String -> String)
readParsedJournalFromCsv rulesfile rules (datafile, auxfiles) csvfile csvtext sep = do
  (j, adderrorcontext) <- readJournalFromCsv rulesfile rules csvfile csvtext sep
  let j' = (journalReverse j){jauxfiles = [(datafile, map fst auxfiles)]}
  return (foldr (uncurry journalAddFileTime) j' auxfiles, adderrorcontext)

-- | Read a Journal from the given CSV data (and filename, used for error
-- messages), or return an error. Proceed as follows:
--
-- 1. Conversion rules are provided, or they are parsed from the specified
--    rules file, or from the default rules file for the CSV data file.
--    If rules parsing fails, or the required rules file does not exist, throw an error.
--
-- 2. Parse the CSV data using the rules, or throw an error.
--
-- 3. Convert the CSV records to hledger transactions using the rules.
--
-- 4. Return the transactions as a Journal, along with an error context adder:
--    a function which, given a later error message (eg from journal
--    finalisation) mentioning a position in this CSV file, appends the
--    corresponding CSV record's field values to it.
--
readJournalFromCsv :: FilePath -> CsvRules -> FilePath -> Text -> Maybe SepFormat -> ExceptT String IO (Journal, String -> String)
readJournalFromCsv rulesfile rules csvfile csvtext sep = do
    -- for now, correctness is the priority here, efficiency not so much

    dbg6IO "csv rules" rules

    -- convert the csv data to lines, numbered with their position in the file,
    -- then remove all empty/blank lines
    let csvlines1 = dbg9 "csvlines1" $ filter (not . T.null . T.strip . snd) $ zip [1..] $ dbg9 "csvlines0" $ T.lines csvtext

    -- if there is a top-level skip rule, skip the specified number of non-empty lines
    skiplines <- case getDirectiveFirstWins "skip" rules of
                      Nothing -> return 0
                      Just "" -> return 1
                      Just s  -> maybe (throwError $ rulesfile <> ": could not parse skip value: " ++ T.unpack s) return . readMay $ T.unpack s
    let csvlines2 = dbg9 "csvlines2" $ drop skiplines csvlines1

    -- convert back to text and parse as csv records
    let
      csvtext1 = T.unlines $ map snd csvlines2
      -- The separator in the rules file takes precedence over the extension or prefix
      separator = case getDirective "separator" rules >>= parseSeparator of
        Just c           -> c
        _ | ext == "ssv" -> ';'
        _ | ext == "tsv" -> '\t'
        _                -> 
          case sep of
            Just Csv -> ','
            Just Ssv -> ';'
            Just Tsv -> '\t'
            Nothing -> ','
        where
          ext = map toLower $ drop 1 $ takeExtension csvfile
      -- parsec seemed to fail if you pass it "-" here   -- TODO: try again with megaparsec
      parsecfilename = if csvfile == "-" then "(stdin)" else csvfile
    dbg6IO "using separator" separator
    -- parse csv records
    csvrecords0 <- dbg7 "parseCsv" <$> parseCsv separator parsecfilename csvtext1
    -- pair each record with the range of file lines it came from
    let csvrecords1 = dbg9 "locateCsvRecords" $ locateCsvRecords (map fst csvlines2) csvrecords0
    -- remove any records skipped by conditional skip or end rules,
    -- then group the records joined by merge rules
    csvrecords2 <- liftEither $ first ((rulesfile <> ": ") <>) $
      applyConditionalSkips rules csvrecords1 >>= applyMergeRules rules
    -- and check the remaining records for any obvious problems
    csvrecords <- liftEither $ dbg7 "validateCsv" <$> validateCsv rulesfile parsecfilename csvrecords2
    dbg6IO "first 3 csv records" $ take 3 csvrecords

    -- transactionFromCsvRecord below will replace characters which journal format can't
    -- represent: semicolons in descriptions (#2413), right parentheses in codes.
    -- Warn once per file for each; count the affected records here.
    let warnfixed fieldname badchar replacement =
          let n = length $ filter (maybe False (T.any (==badchar)) . flip (hledgerFieldValue rules) fieldname . snd) csvrecords
          in when (n > 0) $ warnIO $
             csvfile <> ": replaced '" <> [badchar] <> "' with '" <> replacement <> "' in " <>
             show n <> " " <> T.unpack fieldname <> "(s), since journal format can't represent it"
    warnfixed "description" ';' ".,"
    warnfixed "code"        ')' "]"

    -- warn if any if block containing a merge rule matches on a later row's
    -- field (%FIELD_N): those fields are still empty when merge rules are
    -- applied, so such a matcher can never trigger a merge
    let mergeblockrowrefs =
          [ ref | b <- rconditionalblocks rules
          , any ((=="merge").faName) $ cbAssignments b
          , Just ref <- map matcherFieldRef $ cbMatchers b
          , isRowRef ref ]
        -- a reference to row 2 or later (see csvFieldValue)
        isRowRef ref = csvFieldRefRow rules ref >= 2
    unless (null mergeblockrowrefs) $ warnIO $
      rulesfile <> ": an if block containing a merge rule matches on a later row's field ("
      <> T.unpack (T.intercalate ", " mergeblockrowrefs)
      <> "); this can not trigger a merge, since these fields are empty until after merging"
    -- likewise for a merge while matcher, which tests each record on its own
    let mergewhilerowrefs =
          [ ref | a <- rassignments rules ++ concatMap cbAssignments (rconditionalblocks rules)
          , faName a == "merge"
          , Right (MergeWhile ms) <- [parseMergeRule $ faTemplate a]
          , Just ref <- map matcherFieldRef ms
          , isRowRef ref ]
    unless (null mergewhilerowrefs) $ warnIO $
      rulesfile <> ": a merge while rule matches on a later row's field ("
      <> T.unpack (T.intercalate ", " mergewhilerowrefs)
      <> "); this never matches, since merge while tests each record on its own"

    -- warn if a merge by or merge while rule joined more rows than the rules use: without an each row block,
    -- rows after the highest one referenced (by %FIELD_N) are ignored. Once per file, citing the first such record.
    let maxrow = rulesMaxRowRef rules
        unusedrows =
          [ (groupLineRange ranges, length g, faTemplate a)
          | isNothing $ reachrow rules
          , (ranges, g@(r:_)) <- csvrecords
          , length g > maxrow
          , Just (a, _) <- [lastMay $ hledgerFieldAssignments rules [r] "merge"]
          , Right m <- [parseMergeRule $ faTemplate a]
          , isVariableMerge m ]
        isVariableMerge = \case
          MergeCount _ -> False
          _            -> True
    case unusedrows of
      [] -> return ()
      ((l1, l2), n, mergeval) : others -> warnIO $
        csvfile <> ":" <> show l1 <> "-" <> show l2 <> ": merge " <> T.unpack (T.strip mergeval)
        <> " joined " <> show n <> " rows here, but the rules use only "
        <> (if maxrow == 1 then "row 1" else "rows 1 to " <> show maxrow)
        <> ", so the others are ignored"
        <> (case length others of
              0 -> ""
              1 -> " (here and in 1 other record)"
              o -> " (here and in " <> show o <> " other records)")
        <> ".\nTo use them, refer to their fields with a row number (eg %FIELD_" <> show (maxrow + 1)
        <> "), or make postings from every row with an each row block."

    -- XXX identify header lines some day ?
    -- let (headerlines, datalines) = identifyHeaderLines csvrecords'
    --     mfieldnames = lastMay headerlines

    -- how import should detect new records, and with dedup uid, the template for their keys
    (dedup, mkeytemplate) <- case getDirective "dedup" rules of
      Nothing -> return (DedupByDate, Nothing)
      Just v  -> liftEither $ first (\e -> rulesfile <> ": " <> T.unpack e) $ parseDedupRule v

    tzout <- liftIO getCurrentTimeZone
    mtzin <- case getDirective "timezone" rules of
              Nothing -> return Nothing
              Just s  ->
                maybe (throwError $ rulesfile <> ": could not parse time zone: " ++ T.unpack s) (return.Just) $
                parseTimeM False defaultTimeLocale "%Z" $ T.unpack s
    let
      -- convert CSV records to transactions, saving the CSV line numbers for error positions,
      -- and with deduplication, each record's key in a hidden _uid tag
      txns = dbg7 "csv txns" $
             [ addkey r $ transactionFromCsvRecord timesarezoned mtzin tzout rulesfile (mkpos l1, mkpos $ l2+1) (map fst ranges) rules r
             | (ranges, r) <- csvrecords, let (l1,l2) = groupLineRange ranges ]
        where
          addkey r t
            | dedup == DedupByKey = t{ttags = ttags t ++ [(dedupKeyTagName, csvRecordKey rules mkeytemplate r)]}
            | otherwise           = t
          -- like journal entries, a record's position ends at the start of the line after its last line
          mkpos l = SourcePos parsecfilename (mkPos l) (mkPos 1)
          timesarezoned =
            case csvRule rules "date-format" of
              Just f | any (`T.isInfixOf` f) ["%Z","%z","%EZ","%Ez"] -> True
              _ -> False

      -- Do our best to ensure transactions will be ordered chronologically,
      -- from oldest to newest. This is done in several steps:
      -- 1. Intra-day order: if there's an "intra-day-reversed" rule,
      -- assume each day's CSV records were ordered in reverse of the overall date order,
      -- so reverse each day's txns.
      intradayreversed = dbg6 "intra-day-reversed" $ isJust $ getDirective "intra-day-reversed" rules
      txns1 = dbg7 "txns1" $
        (if intradayreversed then concatMap reverse . groupOn tdate else id) txns
      -- 2. Overall date order: now if there's a "newest-first" rule,
      -- or if there's multiple dates and the first is more recent than the last,
      -- assume CSV records were ordered newest dates first,
      -- so reverse all txns.
      newestfirst = dbg6 "newest-first" $ isJust $ getDirective "newest-first" rules
      mdatalooksnewestfirst = dbg6 "mdatalooksnewestfirst" $
        case nub $ map tdate txns of
          ds@(d:_) -> Just $ d > last ds
          []       -> Nothing
      txns2 = dbg7 "txns2" $
        (if newestfirst || mdatalooksnewestfirst == Just True then reverse else id) txns1
      -- 3. Disordered dates: in case the CSV records were ordered by chaos,
      -- do a final sort by date. If it was only a few records out of order,
      -- this will hopefully refine any good ordering done by steps 1 and 2.
      txns3 = dbg7 "date-sorted csv txns" $ sortOn tdate txns2

      -- The error context adder returned along with the journal:
      -- if the given error message (eg from journal finalisation) mentions
      -- a position in this CSV data file, append the rules file and the
      -- corresponding record's field values to it, to help troubleshoot the conversion rules.
      adderrorcontext errmsg = maybe errmsg addrecord mgroup
        where
          addrecord g = errmsg <> "\nthis entry was converted with rules file " <> rulesfile <> ", from:\n" <> T.unpack (showRecordFields rules g)
          -- the record group whose line range contains the error's line.
          -- (Error positions can't point outside the group's range:
          -- they are clamped to the entry's source lines, see Errors.hs.)
          mgroup = do
            n <- mlineno
            headMay [g | (ranges,g) <- csvrecords, let (l1,l2) = groupLineRange ranges, l1 <= n, n <= l2]
          mlineno =
            case T.breakOn (T.pack $ parsecfilename <> ":") (T.pack errmsg) of
              (_, rest) | not $ T.null rest ->
                readMay $ T.unpack $ T.takeWhile isDigit $ T.drop (length parsecfilename + 1) rest
              _ -> Nothing

    return (nulljournal{jtxns=txns3, jparsededup=dedup}, adderrorcontext)

-- | A CSV record's key for deduplication: the dedup uid template rendered for it,
-- with newlines replaced by spaces and outer whitespace removed.
-- Or if there is no template (dedup record), or it renders empty for this record,
-- the whole record's key: # and a hash of its fields, so that the .seen file
-- doesn't hold a copy of the data.
csvRecordKey :: CsvRules -> Maybe FieldTemplate -> CsvRecordGroup -> Text
csvRecordKey rules mtemplate record
  | T.null key = "#" <> fnv1a64Hex recordtext
  | otherwise  = key
  where
    key = maybe "" (T.strip . T.map newlinetospace . renderTemplate rules record lookupfield) mtemplate
    lookupfield = fromMaybe "" . hledgerFieldValue rules record
    newlinetospace c = if c == '\n' || c == '\r' then ' ' else c
    -- the record's (or merged records') field values, unambiguously separated
    recordtext = T.intercalate "\RS" $ map (T.intercalate "\US") record

-- | The 64-bit FNV-1a hash of some text's UTF-8 bytes, as 16 hex digits.
-- A simple hash which is stable across platforms and hledger versions,
-- so that it can be saved in .seen files.
fnv1a64Hex :: Text -> Text
fnv1a64Hex = T.pack . printf "%016x" . B.foldl' step 0xcbf29ce484222325 . T.encodeUtf8
  where
    step :: Word64 -> Word8 -> Word64
    step h b = (h `xor` fromIntegral b) * 0x100000001b3

-- | Parse special separator names TAB and SPACE, or return the first
-- character. Return Nothing on empty string
parseSeparator :: Text -> Maybe Char
parseSeparator = specials . T.toLower
  where specials "space" = Just ' '
        specials "tab"   = Just '\t'
        specials xs      = fst <$> T.uncons xs

-- Call parseCsvText on a file or stdin, converting the result to ExceptT.
parseCsv :: Char -> FilePath -> Text -> ExceptT String IO [CsvRecord]
parseCsv separator filePath csvtext = ExceptT $
  case filePath of
    "-" -> parseCsvText separator "(stdin)" <$> T.getContents
    _   -> return $ if T.null csvtext then Right mempty else parseCsvText separator filePath csvtext

-- | Parse text into CSV records, using the given field separator.
-- The file path is used only in error messages.
parseCsvText :: Char -> FilePath -> Text -> Either String [CsvRecord]
parseCsvText separator path = first customErrorBundlePretty . runParser (csvp separator) path

-- | Parse one or more RFC 4180 CSV records, but with the given field separator.
-- Fields can be enclosed in double quotes, and then can contain separators, newlines,
-- and double quotes written twice. Unquoted fields can't contain double quotes.
-- (This accepts the same input as the cassava-megaparsec library, which we used before.)
csvp :: Char -> SimpleTextParser [CsvRecord]
csvp separator = sepEndBy1 recordp eol <* eof
  where
    recordp        = notFollowedBy eof *> (sepBy1 fieldp (char separator) <?> "record")
    fieldp         = quotedfieldp <|> unquotedfieldp <?> "field"
    quotedfieldp   = between (char '"') (char '"') $ T.intercalate "\"" <$> sepBy1 quotedtextp escapedquotep
    quotedtextp    = takeWhileP (Just "unescaped character") (/= '"')
    escapedquotep  = string "\"\"" <?> "escaped double-quote"
    unquotedfieldp = takeWhileP (Just "unescaped character") (`notElem` [separator, '"', '\n', '\r'])

-- The lazy tuples in these Located* types are ok to use:
-- they live only briefly, between parsing and transaction conversion,
-- where mkPos and a deepseq force the line numbers;
-- and locateCsvRecords forces each end line to avoid thunk chains.

-- | A CSV record, together with the range of file lines it came from
-- (first line, last line; 1-based, inclusive).
type LocatedCsvRecord = ((Int, Int), CsvRecord)

-- | One or more CSV records being converted to a single transaction:
-- the first is the main record, any others were appended by a merge rule.
type CsvRecordGroup = [CsvRecord]

-- | A CSV record group, together with the range of file lines each of its records came from.
type LocatedCsvRecordGroup = ([(Int, Int)], CsvRecordGroup)

-- | The range of file lines a CSV record group came from:
-- from its first record's first line to its last record's last line.
groupLineRange :: [(Int, Int)] -> (Int, Int)
groupLineRange ranges = (headDef 1 $ map fst ranges, lastDef 1 $ map snd ranges)

-- | Pair each parsed csv record with the range of file lines it came from.
-- The first argument is the original file line numbers of the (non-blank,
-- non-header) lines that were parsed. Each record consumes one of these,
-- plus one more for each newline embedded in its field values (a quoted
-- field can span multiple lines). If the line numbers run out (eg when
-- reading from stdin, whose lines were not counted), continue counting
-- sequentially from the last known line.
locateCsvRecords :: [Int] -> [CsvRecord] -> [LocatedCsvRecord]
locateCsvRecords = go 1
  where
    go _ _ [] = []
    go nextline linenos (r:rs) = l2 `seq` (((l1, l2), r) : go (l2+1) linenos' rs)
      where
        numlines = 1 + sum (map (T.count "\n") r)
        (consumed, linenos') = splitAt numlines linenos
        l1 = headDef nextline consumed
        l2 = lastDef (l1 + numlines - 1) consumed

-- | Scan for csv records where a `skip` or `end` rule applies
-- (conditionally or unconditionally), and apply that rule,
-- removing one or more records.
-- Return an error message if a rule's value can't be parsed as a positive number.
applyConditionalSkips :: CsvRules -> [LocatedCsvRecord] -> Either String [LocatedCsvRecord]
applyConditionalSkips _ [] = Right []
applyConditionalSkips rules (lr@(_, r):rest) = do
  mskip <- ruleRecordCount rules r "skip"
  case (hledgerField rules [r] "end", mskip) of
    (Just _, _)      -> Right []
    (_, Just cnt)    -> applyConditionalSkips rules $ drop (cnt-1) rest
    _                -> (lr:) <$> applyConditionalSkips rules rest

-- | Scan for csv records where a `merge` rule applies
-- (conditionally or unconditionally), and apply that rule,
-- appending some of the following records to the current record's group,
-- to be converted to a single transaction located at
-- the whole group's range of file lines:
--
-- - merge N appends the next N records (or as many as remain).
--
-- - merge by REFS appends the run of following records whose key is the same.
--   The key is the referenced values, each record's rendered on its own.
--   A record whose referenced values are all empty is not merged.
--
-- - merge while MATCHER appends the run of following records which match,
--   each tested on its own.
--
-- Return an error message if a rule's value can't be parsed.
applyMergeRules :: CsvRules -> [LocatedCsvRecord] -> Either String [LocatedCsvRecordGroup]
applyMergeRules _ [] = Right []
applyMergeRules rules ((range, r):rest) = do
  mmerge <- traverse (\(a, arules) -> (,arules) <$> parseMergeRule (faTemplate a)) $
            lastMay $ hledgerFieldAssignments rules [r] "merge"
  let (merged, rest') = case mmerge of
        Nothing                     -> ([], rest)
        Just (MergeCount cnt, _)    -> splitAt cnt rest
        Just (MergeBy refs, arules)
          | all T.null k            -> ([], rest)
          | otherwise               -> span ((== k) . key . snd) rest
          where
            k = key r
            key rec = map (renderTemplate arules [rec] (fromMaybe "" . hledgerFieldValue rules [rec])) refs
        Just (MergeWhile ms, _)     -> span (\(_, rec) -> isBlockActive rules [rec] CB{cbMatchers=ms, cbAssignments=[], cbPos=Nothing}) rest
  ((range : map fst merged, r : map snd merged) :) <$> applyMergeRules rules rest'

-- | Which following records a merge rule appends to a record's group.
data MergeRule
  = MergeCount Int           -- ^ merge [N]: the next N records
  | MergeBy [FieldTemplate]  -- ^ merge by REFS: the following records with the same values for these references
  | MergeWhile [Matcher]     -- ^ merge while MATCHER: the following records while they match
  deriving (Show, Eq)

-- | Parse a merge rule's value, or return an error message.
parseMergeRule :: Text -> Either String MergeRule
parseMergeRule v = case mergeKeyword v of
  Just ("by", refs)  -> MergeBy <$> parseMergeByRefs refs
  Just (_, matchers) -> MergeWhile <$> parseMergeWhileMatchers matchers
  Nothing            -> MergeCount <$> parseRecordCount "merge" v

-- | If this merge rule value begins with by or while, that keyword and the text after it.
mergeKeyword :: Text -> Maybe (Text, Text)
mergeKeyword v = case T.break isSpace $ T.strip v of
  (k, rest) | k `elem` ["by", "while"] -> Just (k, T.strip rest)
  _                                    -> Nothing

-- | Parse merge by's references: one or more CSV field references (%name)
-- or %{...} expressions, separated by spaces.
parseMergeByRefs :: Text -> Either String [FieldTemplate]
parseMergeByRefs refs = maybe (Left err) Right $ parseMaybe (refp `sepBy1` skipNonNewlineSpaces1) refs
  where
    refp = fst <$> P.match templateexprp <|> templatefieldrefp :: SimpleTextParser Text
    err | T.null refs = "merge by needs one or more CSV field references, eg: merge by %id"
        | otherwise   = "merge by should be followed by CSV field references (%name or %{...}) separated by spaces, not: "
                        <> T.unpack refs

-- | Parse merge while's matchers: one line of matchers, as in an if rule,
-- possibly combined with && or && !.
parseMergeWhileMatchers :: Text -> Either String [Matcher]
parseMergeWhileMatchers t
  | T.null t  = Left "merge while needs a matcher, eg: merge while %id ^$"
  | otherwise = first (\e -> "could not parse merge while's matcher: " <> T.unpack (T.strip $ T.pack $ parseErrorTextPretty $ NE.head $ bundleErrors e)) $
                parseWithState' defrules ((:) <$> matcherp <*> many matcherp <* eof) t

-- | The value of this record's skip rule, if any:
-- a positive record count (with no value meaning 1),
-- or an error message if the value can't be parsed as a positive number.
ruleRecordCount :: CsvRules -> CsvRecord -> HledgerFieldName -> Either String (Maybe Int)
ruleRecordCount rules r name = traverse (parseRecordCount name) $ hledgerField rules [r] name

-- | Parse a skip or merge rule's record count (with no value meaning 1),
-- or return an error message if it's not a positive number.
parseRecordCount :: HledgerFieldName -> Text -> Either String Int
parseRecordCount _ "" = Right 1
parseRecordCount name x = case readMay $ T.unpack x of
  Just n | n >= 1 -> Right n
  _ -> Left $ printf "could not parse %s value as a positive number: %s" (T.unpack name) (T.unpack x)

-- | Do some validation on the parsed CSV records (from the named file, read with the named rules file):
-- check that they all have at least two fields.
validateCsv :: FilePath -> FilePath -> [LocatedCsvRecordGroup] -> Either String [LocatedCsvRecordGroup]
validateCsv rulesfile f rs =
  case [g | g@(_, recs) <- rs, any ((<2).length) recs] of
    (ranges, recs):_ -> let (l1,l2) = groupLineRange ranges in Left $ T.unpack $
      csvRecordErrPrefix rulesfile (mkpos l1, mkpos (l2+1)) (map fst ranges) recs
      <> "This CSV record has less than two fields.\n"
      <> "Perhaps the separator is wrong (it can be set with a separator rule)."
    [] -> Right rs
  where
    mkpos l = SourcePos f (mkPos l) (mkPos 1)

-- -- | The highest (0-based) field index referenced in the field
-- -- definitions, or -1 if no fields are defined.
-- maxFieldIndex :: CsvRules -> Int
-- maxFieldIndex r = maximumDef (-1) $ catMaybes [
--                    dateField r
--                   ,statusField r
--                   ,codeField r
--                   ,amountField r
--                   ,amountInField r
--                   ,amountOutField r
--                   ,currencyField r
--                   ,accountField r
--                   ,account2Field r
--                   ,date2Field r
--                   ]

--- ** converting csv records to transactions

transactionFromCsvRecord :: Bool -> Maybe TimeZone -> TimeZone -> FilePath -> (SourcePos, SourcePos) -> [Int] -> CsvRules -> CsvRecordGroup -> Transaction
transactionFromCsvRecord timesarezoned mtzin tzout rulesfile sourcepospair rowlines rules record =
  -- log the record and all the transaction fields from this record
  -- XXX avoid possibly-pessimising deepseq if not needed for debug output ?
  dbg2Msg (T.unpack $ showRecord record) $ deepseq t
  t
  where

    ----------------------------------------------------------------------
    -- 1. Define some helpers:

    -- the start of any error message about this record: its position, an excerpt, and the rules file
    errpfx   = csvRecordErrPrefix rulesfile sourcepospair rowlines record
    rule     = csvRule           rules        :: DirectiveName    -> Maybe FieldTemplate
    -- ruleval  = csvRuleValue      rules record :: DirectiveName    -> Maybe String
    fieldval = hledgerFieldValue rules record :: HledgerFieldName -> Maybe Text
    mdateformat = rule "date-format"
    parseDate = parseDateWithCustomOrDefaultFormats timesarezoned mtzin tzout mdateformat
    mkdateerror datefield datevalue mdateformat' = T.unpack $ errpfx <> T.unlines (
      ["could not parse \""<>datevalue<>"\" as a date using date format "
        <>maybe "\"YYYY/M/D\", \"YYYY-M-D\" or \"YYYY.M.D\"" (T.pack . show) mdateformat'
      ,showRecordFields rules record
      ,withRulesPos
          ("the "<>datefield<>" rule is:   "<>maybe "required, but missing" faTemplate ma)
          (faPos =<< ma)
      ] ++ missingrowsmsg ++
      ["the date-format is: "<>fromMaybe "unspecified" mdateformat'
      ,"you may need to "
        <>"change your "<>datefield<>" rule, "
        <>maybe "add a" (const "change your") mdateformat'<>" date-format rule, "
        <>"or "<>maybe "add a" (const "change your") mskip<>" skip rule"
      ,"for m/d/y or d/m/y dates, use date-format %-m/%-d/%Y or date-format %-d/%-m/%Y"
      ])
      where
        mskip = rule "skip"
        ma = hledgerFieldAssignment rules record datefield
        -- if the rule refers to rows this record doesn't have, say so; probably it wasn't merged as expected
        missingrowsmsg = case maybe [] (templateMissingRowRefs rules record . faTemplate) ma of
          []   -> []
          refs -> [T.intercalate ", " refs <> " " <> (if length refs > 1 then "are" else "is")
                   <> " empty because this record has only " <> rowsword (length record)
                   <> "; check that the merge rules join it with the rows after it"]
        rowsword n = T.pack (show n) <> if n == 1 then " row" else " rows"

    ----------------------------------------------------------------------
    -- 2. Gather values needed for the transaction itself, by evaluating the
    -- field assignment rules using the CSV record's data, and parsing a bit
    -- more where needed (dates, status).

    date        = fromMaybe "" $ fieldval "date"
    -- PARTIAL:
    date'       = fromMaybe (error' $ mkdateerror "date" date mdateformat) $ parseDate date
    mdate2      = fieldval "date2"
    mdate2'     = (maybe (error' $ mkdateerror "date2" (fromMaybe "" mdate2) mdateformat) Just . parseDate) =<< mdate2
    status      =
      case fieldval "status" of
        Nothing -> Unmarked
        Just s  -> either statuserror id $ runParser (statusp <* eof) "" s
          where
            statuserror err = error' . T.unpack $ errpfx <> T.unlines
              ["could not parse status value \""<>s<>"\" (should be *, ! or empty)"
              ,"the parse error is:      "<>T.pack (customErrorBundlePretty err)
              ]
    code        = maybe "" (fixparens . singleline') $ fieldval "code"
    description = maybe "" (fixsemicolons . singleline') $ fieldval "description"
    -- Journal format can't represent a semicolon in a description (when reparsed, it would
    -- start a comment, truncating the description; #2413), or a right parenthesis in a code
    -- (it would end the code early). Replace them with lookalikes.
    -- readJournalFromCsv prints a warning when this happens.
    fixsemicolons = T.replace ";" ".,"
    fixparens     = T.replace ")" "]"
    comment     = maybe "" unescapeNewlines $ fieldval "comment"

    -- Convert some parsed comment text back into following comment syntax,
    -- with the semicolons and indents, so it can be parsed again for tags.
    textToFollowingComment :: Text -> Text
    textToFollowingComment = T.stripStart . T.unlines . map (" ;"<>) . T.lines

    ttags       = fromRight [] $ fmap snd $ rtp transactioncommentp $ textToFollowingComment comment

    singleline' = T.unwords . filter (not . T.null) . map T.strip . T.lines
    unescapeNewlines = T.intercalate "\n" . T.splitOn "\\n"

    ----------------------------------------------------------------------
    -- 3. Generate the postings for which an account has been assigned
    -- (possibly indirectly due to an amount or balance assignment)

    p1IsVirtual = (accountNamePostingType <$> fieldval "account1") == Just VirtualPosting
    ps = [mkPosting cmt mamount mbalance a
         | n <- [1..maxpostings]
         ,let n' = T.pack (show n)
         ,let cmt  = maybe "" unescapeNewlines $ fieldval ("comment"<> n')
         ,let currency = fromMaybe "" (fieldval ("currency"<> n') <|> fieldval "currency")
         ,let mamount  = getAmount errpfx rules record currency p1IsVirtual n
         ,let mbalance = getBalance errpfx rules record currency n'
         ,Just a <- [getAccount errpfx rules record mamount mbalance n' ("posting " <> n')]  -- skips Nothings
         ]

    -- Make a posting from its comment, amount, balance and account (see getAccount).
    mkPosting cmt mamount mbalance (acct,isfinal) =
      nullposting{pdate             = mdate
                 -- read a lot subaccount name's cost with the decimal-mark rule (#2882)
                 ,paccount          = lotNameWithoutDigitGroups nulljournal{jparsedecimalmark=parseDecimalMark rules} $ accountNameWithoutPostingType acct'
                 ,pamount           = fromMaybe missingmixedamt mamount
                 ,ptransaction      = Just t
                 ,pbalanceassertion = mkBalanceAssertion errpfx rules record (fst sourcepospair) <$> mbalance
                 ,pcomment          = cmt
                 ,ptags             = tags
                 ,preal             = accountNamePostingType acct
                 }
      where
        -- Tags in the comment will be parsed and attached to the posting.
        -- A posting date, in the date: tag or in brackets, will also be parsed and applied to the posting.
        -- But it must have a year, or it will be ignored.
        -- A secondary posting date will also be ignored.
        (tags,mdate) =
          fromRight ([],Nothing) $
          fmap (\(_,ts,md,_)->(ts,md)) $
          rtp (postingcommentp Nothing) $
          textToFollowingComment cmt
        acct' | not isfinal && acct==unknownExpenseAccount &&
                fromMaybe False (mamount >>= isNegativeMixedAmount) = unknownIncomeAccount
              | otherwise = acct

    -- The postings generated by the each row block, if any: for each row in turn,
    -- its postings in the order written (see EachRow).
    rowps = case reachrow rules of
      Nothing -> []
      Just er ->
        [p | k <- [1..length record]
           , let defaults = rowRules k (erFields er) topcurrency
           , (m, prules) <- if null (erPostings er)
                            then [(1, defaults)]
                            else [(m, rowRules k (RowFields as (enclosing ++ bs)) defaults)
                                 | (m, RowPosting ms (RowFields as bs) pos) <- zip [1..] (erPostings er)
                                 -- the if rule containing the posting block, if any;
                                 -- kept with the posting's rules for its match groups
                                 , let enclosing = [CB{cbMatchers=ms, cbAssignments=[], cbPos=pos} | not $ null ms]
                                 , all (isBlockActive defaults record) enclosing]
           , Just p <- [rowPosting k m prules]]

    -- The rules for evaluating some each row assignments for row k, above this layer of rules.
    rowRules k (RowFields as bs) below =
      rules{rassignments=as, rconditionalblocks=bs, rblocksassigning=mkBlocksAssigning bs, rcurrentrow=Just k, rbelow=Just below{rcurrentrow=Just k}}

    -- The top-level currency rules: the bottom layer of each row posting rules.
    topcurrency = rules{rassignments     = filter ((== "currency") . faName) $ rassignments rules
                       ,rblocksassigning = \f -> if f == "currency" then rblocksassigning rules f else []}

    -- Make an each row posting from its layers of rules (see rbelow), if it has an account,
    -- for row k (posting m in the block).
    rowPosting :: Int -> Int -> CsvRules -> Maybe Posting
    rowPosting k m prules = mkPosting cmt mamount mbalance <$> getAccount errpfx prules record mamount mbalance "" plabel
      where
        plabel   = "each row posting " <> T.pack (show (m::Int)) <> ", row " <> T.pack (show k)
        rowval   = hledgerFieldValue prules record
        cmt      = maybe "" unescapeNewlines $ rowval "comment"
        currency = fromMaybe "" $ rowval "currency"
        -- the layer giving the amount, for error messages
        amountrules = fieldLayer prules record "amount"
        mamount  = chooseAmount errpfx amountrules record plabel
                     [(f, parseAmount errpfx amountrules record currency v)
                     | f <- ["amount", "amount-in", "amount-out"]
                     , Just v <- [T.strip <$> rowval f]
                     , not $ T.null v]
        mbalance = getBalance errpfx prules record currency ""

    ----------------------------------------------------------------------
    -- 4. Build the transaction (and name it, so the postings can reference it).
    -- Amounts calculated with * or / in an amount expression are rounded, as in journal format.

    t = transactionRoundCalculatedAmounts nulltransaction{
           tsourcepos        = sourcepospair  -- the CSV file line(s) this transaction came from
          ,tdate             = date'
          ,tdate2            = mdate2'
          ,tstatus           = status
          ,tcode             = code
          ,tdescription      = description
          ,tcomment          = comment
          ,ttags             = ttags
          ,tprecedingcomment = ""
          ,tpostings         = ps ++ rowps
          }

-- | Parse the date string using the specified date-format, or if unspecified
-- the "simple date" formats (YYYY/MM/DD, YYYY-MM-DD, YYYY.MM.DD, leading
-- zeroes optional). If a timezone is provided, we assume the DateFormat
-- produces a zoned time and we localise that to the given timezone.
parseDateWithCustomOrDefaultFormats :: Bool -> Maybe TimeZone -> TimeZone -> Maybe DateFormat -> Text -> Maybe Day
parseDateWithCustomOrDefaultFormats timesarezoned mtzin tzout mformat s = localdate <$> mutctime
  -- this time code can probably be simpler, I'm just happy to get out alive
  where
    localdate :: UTCTime -> Day =
      localDay .
      dbg7 ("time in output timezone "++show tzout) .
      utcToLocalTime tzout
    mutctime :: Maybe UTCTime = asum $ map parseWithFormat formats

    parseWithFormat :: String -> Maybe UTCTime
    parseWithFormat fmt =
      if timesarezoned
      then
        dbg7 "zoned CSV time, expressed as UTC" $
        parseTimeM True defaultTimeLocale fmt $ T.unpack s :: Maybe UTCTime
      else
        -- parse as a local day and time; then if an input timezone is provided,
        -- assume it's in that, otherwise assume it's in the output timezone;
        -- then convert to UTC like the above
        let
          mlocaltime =
            fmap (dbg7 "unzoned CSV time") $
            parseTimeM True defaultTimeLocale fmt $ T.unpack s :: Maybe LocalTime
          localTimeAsZonedTime tz lt =  ZonedTime lt tz
        in
          case mtzin of
            Just tzin ->
              (dbg7 ("unzoned CSV time, declared as "++show tzin++ ", expressed as UTC") .
              localTimeToUTC tzin)
              <$> mlocaltime
            Nothing ->
              (dbg7 ("unzoned CSV time, treated as "++show tzout++ ", expressed as UTC") .
                zonedTimeToUTC .
                localTimeAsZonedTime tzout)
              <$> mlocaltime

    formats = map T.unpack $ maybe
               ["%Y/%-m/%-d"
               ,"%Y-%-m-%-d"
               ,"%Y.%-m.%-d"
               -- ,"%-m/%-d/%Y"
                -- ,parseTimeM TruedefaultTimeLocale "%Y/%m/%e" (take 5 s ++ "0" ++ drop 5 s)
                -- ,parseTimeM TruedefaultTimeLocale "%Y-%m-%e" (take 5 s ++ "0" ++ drop 5 s)
                -- ,parseTimeM TruedefaultTimeLocale "%m/%e/%Y" ('0':s)
                -- ,parseTimeM TruedefaultTimeLocale "%m-%e-%Y" ('0':s)
               ]
               (:[])
                mformat

-- | Figure out the amount specified for posting N, if any.
-- A currency symbol to prepend to the amount, if any, is provided,
-- and whether posting 1 requires balancing or not.
-- This looks for a non-empty amount value assigned to "amountN", "amountN-in", or "amountN-out".
-- For postings 1 or 2 it also looks at "amount", "amount-in", "amount-out".
-- If more than one of these has a value, it looks for one that is non-zero.
-- If there's multiple non-zeros, or no non-zeros but multiple zeros, it throws an error.
getAmount :: Text -> CsvRules -> CsvRecordGroup -> Text -> Bool -> Int -> Maybe MixedAmount
getAmount errpfx rules record currency p1IsVirtual n =
  -- Warning! Many tricky corner cases here.
  -- Keep synced with:
  -- hledger_csv.m4.md -> CSV FORMAT -> "amount", "Setting amounts",
  -- hledger/test/csv.test -> 13, 31-34
  let
    unnumberedfieldnames = ["amount","amount-in","amount-out"]

    -- amount field names which can affect this posting
    fieldnames = map (("amount"<> T.pack (show n))<>) ["","-in","-out"]
                 -- For posting 1, also recognise the old amount/amount-in/amount-out names.
                 -- For posting 2, the same but only if posting 1 needs balancing.
                 ++ if n==1 || n==2 && not p1IsVirtual then unnumberedfieldnames else []

    -- assignments to any of these field names with non-empty values
    assignments = [(f,a') | f <- fieldnames
                          , Just v <- [T.strip <$> hledgerFieldValue rules record f]
                          , not $ T.null v
                          -- XXX maybe ignore rule-generated values like "", "-", "$", "-$", "$-" ? cf CSV FORMAT -> "amount", "Setting amounts",
                          , let a = parseAmount errpfx rules record currency v
                          -- With amount/amount-in/amount-out, in posting 2,
                          -- flip the sign and convert to cost, as they did before 1.17
                          , let a' = if f `elem` unnumberedfieldnames && n==2 then mixedAmountCost (maNegate a) else a
                          ]

    -- if any of the numbered field names are present, discard all the unnumbered ones
    discardUnnumbered xs = if null numbered then xs else numbered
      where
        numbered = filter (T.any isDigit . fst) xs

  in chooseAmount errpfx rules record ("posting " <> T.pack (show n)) $ discardUnnumbered assignments

-- | Choose a posting's amount from the amounts assigned to its amount fields
-- (with non-empty values; and labelled with their field names).
-- Zero amounts are ignored, unless all are zero, when the first is used.
-- An amount from an -out field is negated.
-- More than one non-zero amount is an error; the label names the posting in the message.
chooseAmount :: Text -> CsvRules -> CsvRecordGroup -> Text -> [(HledgerFieldName, MixedAmount)] -> Maybe MixedAmount
chooseAmount errpfx rules record plabel assignments =
  let
    -- discard all zero amounts, unless all amounts are zero, in which case discard all but the first
    discardExcessZeros xs = if null nonzeros then take 1 xs else nonzeros
      where
        nonzeros = filter (not . mixedAmountLooksZero . snd) xs

    -- for -out fields, flip the sign  XXX unless it's already negative ? back compat issues / too confusing ?
    negateIfOut f = if "-out" `T.isSuffixOf` f then maNegate else id

  in case discardExcessZeros assignments of
      []      -> Nothing
      [(f,a)] -> Just $ negateIfOut f a
      fs      -> error' . T.unpack . (errpfx <>) . textChomp . T.unlines $
        ["Multiple non-zero amounts were assigned for an amount field, for " <> plabel <> "."
        ,showRecordFields rules record
        ] ++
        [withRulesPos
          ("rule \"" <> f <> " " <>
           maybe "" faTemplate massignment <>
           "\" assigned value \"" <> wbToText (showMixedAmountB defaultFmt a) <> "\"") -- XXX not sure this is showing all the right info
          (faPos =<< massignment)
          | (f,a) <- fs
          , let massignment = hledgerFieldAssignment rules record f
        ] ++
        [""
        ,"Please ensure just one non-zero amount is assigned, perhaps with an if rule."
        ,"See also: https://hledger.org/hledger.html#setting-amounts"
        ,"(hledger manual -> CSV format -> Tips -> Setting amounts)"
        ]
-- | Figure out the expected balance (assertion or assignment) specified for posting N, if any.
-- N is given as the balance field name's suffix (empty for an each row posting).
getBalance :: Text -> CsvRules -> CsvRecordGroup -> Text -> Text -> Maybe Amount
getBalance errpfx rules record currency n = do
  v <- (fieldval ("balance"<> n)
        -- for posting 1, also recognise the old field name
        <|> if n=="1" then fieldval "balance" else Nothing)
  case v of
    "" -> Nothing
    s  -> Just $ parseBalanceAmount errpfx rules record currency n s
  where
    fieldval = fmap T.strip . hledgerFieldValue rules record :: HledgerFieldName -> Maybe Text

-- | Given a non-empty amount string (from CSV) to parse, along with a
-- possibly non-empty currency rule value (see parseCurrency),
-- parse as a hledger MixedAmount (as in journal format), or raise an error.
-- The whole CSV record is provided for the error message.
parseAmount :: Text -> CsvRules -> CsvRecordGroup -> Text -> Text -> MixedAmount
parseAmount errpfx rules record currency s =
    either mkerror mixedAmount $
    if isAmountExpression s
    then runCsvAmountParser rules mcs (postingamountp OrdinaryAmount) s
    else runCsvAmountParser rules mcs amountp (simplifySign s)
  where
    mcs = parseCurrency errpfx rules record currency
    mkerror e = error' . T.unpack $ errpfx <> T.unlines
      ["could not parse \"" <> s <> "\" as an amount"
      ,showRecordFields rules record
      ,showRules rules record
      -- ,"the default-currency is: "++fromMaybe "unspecified" (getDirective "default-currency" rules)
      ,"the parse error is:      " <> T.pack (customErrorBundlePretty e)
      ,"you may need to change your amount*, balance*, or currency* rules, or add or change your skip rule"
      ]

-- | Show the values assigned to each journal field.
showRules rules record = T.unlines $ "hledger field assignment rules:" : concatMap showfieldrules ("account" : journalfieldnames)
  where
    -- the field's effective rule, and below it any earlier-declared rules it overrides
    showfieldrules fld =
      case reverse $ map fst $ hledgerFieldAssignments rules record fld of
        (a:overridden) ->
          withRulesPos (fieldlabel <> faTemplate a) (faPos a)
          : [ withRulesPos ("    (overrides: "<>faTemplate o) (faPos o) <> ")" | o <- overridden ]
        [] -> []
      where
        -- indented field name, padded to a standard column (or longer)
        fieldlabel = T.justifyLeft (fieldColumn - 1) ' ' ("  "<>fld<>":") <> " "
        fieldColumn = 15

-- | Append a rules file position ("(FILE:LINE)") to a line of text, if known.
-- The full file path is shown, so editors/IDEs can jump to the location.
-- To visually separate the paths, they are aligned at a standard column
-- when possible (longer lines push them further right).
withRulesPos :: Text -> Maybe (FilePath, Int) -> Text
withRulesPos txt =
  maybe txt $ \(f,l) ->
    T.justifyLeft (rulesPosColumn - 2) ' ' txt <> "  ("<>T.pack f<>":"<>T.pack (show l)<>")"
  where rulesPosColumn = 45

-- XXX unify these ^v

-- | Almost but not quite the same as parseAmount.
-- Given a non-empty amount string (from CSV) to parse, along with a
-- possibly non-empty currency symbol to prepend,
-- parse as a hledger Amount (as in journal format), or raise an error.
-- The CSV record and the field's numeric suffix (if any) are provided for the error message.
parseBalanceAmount :: Text -> CsvRules -> CsvRecordGroup -> Text -> Text -> Text -> Amount
parseBalanceAmount errpfx rules record currency n s =
  either (mkerror n s) id $
    runCsvAmountParser rules (parseCurrency errpfx rules record currency) amountp (simplifySign s)
  where
    mkerror n' s' e = error' . T.unpack $ errpfx <> T.unlines
      ["could not parse \"" <> s' <> "\" as balance"<> n' <> " amount"
      ,showRecordFields rules record
      ,showRules rules record
      -- ,"the default-currency is: "++fromMaybe "unspecified" mdefaultcurrency
      ,"the parse error is:      "<> T.pack (customErrorBundlePretty e)
      ]

-- | Run a journal amount parser on a CSV amount value, with the rules' decimal mark
-- and the given default commodity and style (if any) in effect, as with a D directive.
runCsvAmountParser :: CsvRules -> Maybe (CommoditySymbol, AmountStyle) -> StateT Journal SimpleTextParser Amount -> Text -> Either HledgerParseErrors Amount
runCsvAmountParser rules mcs p =
  runParser (evalStateT (p <* eof) nulljournal{jparsedecimalmark=parseDecimalMark rules, jparsedefaultcommodity=mcs}) ""

-- | Parse a currency rule's value, if non-empty, as a default commodity and style
-- (like a D directive's): either an amount like "1 USD" or "USD 1", whose symbol
-- and style are used (its decimal mark need not match the decimal-mark rule, as with
-- a D directive), or just a commodity symbol, placed on the left with no space.
-- Raises an error if it is neither; the record is provided for the error message.
parseCurrency :: Text -> CsvRules -> CsvRecordGroup -> Text -> Maybe (CommoditySymbol, AmountStyle)
parseCurrency errpfx rules record currency
  | T.null currency = Nothing
  | otherwise = Just $ fromMaybe mkerror $ asDefault currency <|> asDefault (currency <> "1")
  where
    asDefault t = case runCsvAmountParser rules Nothing (amountp' StyleAmount) t of
      Right a | not (T.null $ acommodity a) -> Just (acommodity a, astyle a)
      _ -> Nothing
    mkerror = error' . T.unpack $ errpfx <> T.unlines
      ["could not parse \"" <> currency <> "\" as a currency"
      ,showRecordFields rules record
      ,showRules rules record
      ,"a currency rule's value should be a commodity symbol, like USD or \"Some Fund\","
      ,"or an amount showing the symbol's position, like 1 USD"
      ]

-- | The start of an error message about a CSV record, in hledger's standard error format:
-- the record's file position (lines), an excerpt showing (an approximation of) the record,
-- and a line naming the rules file being used to convert it.
-- A merged record group's excerpt shows each record on its own line, numbered with its first file line.
csvRecordErrPrefix :: FilePath -> (SourcePos, SourcePos) -> [Int] -> CsvRecordGroup -> Text
csvRecordErrPrefix rulesfile (SourcePos f l1 _, SourcePos _ lend _) rowlines record =
  T.pack (f ++ ":" ++ show firstline ++ lastline ++ ":\n")
  <> T.unlines (zipWith excerptline rowlines record) <> "\n"
  <> "While converting this record with rules file " <> T.pack rulesfile <> ":\n"
  where
    firstline = unPos l1
    excerptline l row = T.justifyRight numwidth ' ' (T.pack $ show l) <> " | " <> recordAsApproximateText [row]
    numwidth = length $ show $ maximum $ firstline : rowlines
    -- the end position is the start of the line after the record
    lastline = let l2 = unPos lend - 1 in if l2 > firstline then "-" ++ show l2 else ""

-- | Show the approximation of the original CSV record, labelled, for debug output.
showRecord :: CsvRecordGroup -> Text
showRecord = ("record: "<>) . recordAsApproximateText

-- | Show a CSV record like showRecord (whose whole-record view helps
-- troubleshoot whole-record matchers), and below it the field values one
-- per line, each with its CSV field number and its field name if one was
-- declared with a fields list; to help troubleshoot rules.
-- A merged record group's whole-record view is labelled as its rows joined,
-- and its rows are shown in turn, with the later rows' references shown with their _ROWNUM suffix.
showRecordFields :: CsvRules -> CsvRecordGroup -> Text
showRecordFields rules rows = T.stripEnd $ T.unlines $ wholerecord : concatMap showrow (zip [1..] rows)
  where
    wholerecord
      | length rows > 1 = "record (rows joined): " <> recordAsApproximateText rows
      | otherwise       = showRecord rows
    showrow (rownum, row) = heading ++ map showfield (zip [1..] row)
      where
        heading = if length rows > 1 then ["row " <> tshow rownum <> ":"] else []
        suffix  = if (rownum::Int) > 1 then "_" <> tshow rownum else ""
        showfield (i, v) =
          "  " <> T.justifyLeft (numwidth + 1 + T.length suffix) ' ' ("%" <> tshow i <> suffix)
          <> " " <> T.justifyLeft (namewidth + T.length suffix) ' ' (maybe "" (<> suffix) $ mfieldname i)
          <> "  " <> v
    tshow = T.pack . show :: Int -> Text
    mfieldname i = lookup i [(ix,n) | (n,ix) <- rcsvfieldindexes rules, not $ T.null n]
    numwidth  = length $ show $ maximum $ 1 : map length rows
    namewidth = maximum $ 0 : [T.length n | (n,_) <- rcsvfieldindexes rules, not $ T.null n]

-- Read a valid decimal mark from the decimal-mark rule, if any.
-- If the rule is present with an invalid argument, raise an error.
parseDecimalMark :: CsvRules -> Maybe DecimalMark
parseDecimalMark rules = do
    s <- T.strip <$> rules `csvRule` "decimal-mark"
    case T.uncons s of
        Just (c, rest) | T.null rest && isDecimalMark c -> return c
        _ -> error' . T.unpack $ "decimal-mark's argument should be \".\" or \",\" (not \""<>s<>"\")"

-- | Make a balance assertion for the given amount, with the given parse
-- position (to be shown in assertion failures), with the assertion type
-- possibly set by a balance-type rule.
-- The CSV rules and current record are also provided, to be shown in case
-- balance-type's argument is bad (XXX refactor).
-- The position of the CSV record is also provided, to be shown if the assertion fails.
mkBalanceAssertion :: Text -> CsvRules -> CsvRecordGroup -> SourcePos -> Amount -> BalanceAssertion
mkBalanceAssertion errpfx rules record pos amt = assrt{baamount=amt, baposition=pos}
  where
    assrt =
      case getDirective "balance-type" rules of
        Nothing -> nullassertion
        Just x  ->
          case parseBalanceAssertionType $ T.unpack $ T.strip x of
            Just (total, inclusive) -> nullassertion{batotal=total, bainclusive=inclusive}
            Nothing -> error' . T.unpack $ errpfx <> T.unlines  -- PARTIAL:
              [ "balance-type \"" <> x <>"\" is invalid. Use =, ==, =* or ==*."
              , showRecordFields rules record
              , showRules rules record
              ]

-- | Detect from a balance assertion's syntax (=, ==, =*, ==*)
-- whether it is (a) total (multi-commodity) and (b) subaccount-inclusive.
-- Returns nothing if invalid syntax was provided.
parseBalanceAssertionType :: String -> Maybe (Bool, Bool)
parseBalanceAssertionType = \case
  "="   -> Just (False, False)
  "=="  -> Just (True,  False)
  "=*"  -> Just (False, True )
  "==*" -> Just (True,  True )
  _     -> Nothing

-- | Figure out the account name specified for posting N, if any.
-- And whether it is the default unknown account (which may be
-- improved later) or an explicitly set account (which may not).
-- N is given as the account field name's suffix (empty for an each row posting),
-- and the posting's label is used in error messages,
-- along with the error message prefix, if the account name is invalid.
getAccount :: Text -> CsvRules -> CsvRecordGroup -> Maybe MixedAmount -> Maybe Amount -> Text -> Text -> Maybe (AccountName, Bool)
getAccount errpfx rules record mamount mbalance n plabel =
  let
    fieldval = hledgerFieldValue rules record :: HledgerFieldName -> Maybe Text
    maccount = T.strip <$> fieldval ("account"<> n)
  in case maccount of
    -- accountN is set to the empty string - no posting will be generated
    Just "" -> Nothing
    -- accountN is set (possibly to "expenses:unknown"! #1192) - mark it final
    Just a  ->
      -- Check it and reject if invalid.. sometimes people try
      -- to set an amount or comment along with the account name.
      case parsewith (accountnamep >> eof) a of
        Left e  -> error' . T.unpack $ errpfx <> T.unlines
          ["could not use \"" <> a <> "\" as the account name for " <> plabel
          ,showRecordFields rules record
          ,showRules rules record
          ,"the parse error is:      " <> T.pack (customErrorBundlePretty e)
          ,"you may need to change your account" <> n <> " rules"
           <> (if accountNameHasEmptyPart a then ", or add an if rule for empty fields" else "")
          ]
        Right _ -> Just (a, True)
    -- accountN is unset
    Nothing ->
      case (mamount, mbalance) of
        -- amountN is set, or implied by balanceN - set accountN to
        -- the default unknown account ("expenses:unknown") and
        -- allow it to be improved later
        (Just _, _) -> Just (unknownExpenseAccount, False)
        (_, Just _) -> Just (unknownExpenseAccount, False)
        -- amountN is also unset - no posting will be generated
        (Nothing, Nothing) -> Nothing

-- | Default account names to use when needed.
unknownExpenseAccount = "expenses:unknown"
unknownIncomeAccount  = "income:unknown"

type CsvAmountString = Text

-- | Does this CSV amount value contain an arithmetic operator, making it an amount expression ?
-- That means a * or / anywhere, or a + or - which is not a leading sign
-- (preceded only by spaces, opening parentheses or other signs)
-- or an exponent sign (immediately preceded by a digit and e or E, as in 1e-5).
-- Double-quoted text is ignored.
--
-- >>> map isAmountExpression ["5", "-5", "+5", "(5)", "-(5)", "--5", "1 + 2", "-(1 + 2)", "(1) + 2", "2 * 3", "\"A-B\" 1", "(1e-5)", "5 e-3"]
-- [False,False,False,False,False,False,True,True,True,True,False,False,True]
isAmountExpression :: Text -> Bool
isAmountExpression = go [] . T.unpack
  where
    -- the first argument is the preceding characters, most recent first
    go _ [] = False
    go prevs ('"':cs) = go ('"':prevs) $ drop 1 $ dropWhile (/= '"') cs
    go prevs (c:cs)
      | c `elem` ['*','/'] = True
      | c `elem` ['+','-'], isOperator prevs = True
      | otherwise = go (c:prevs) cs
    -- is a sign after these characters an operator, not a leading sign or an exponent sign ?
    isOperator (e:d:_) | e `elem` ['e','E'], isDigit d = False
    isOperator prevs = case dropWhile (== ' ') prevs of
      []    -> False
      (p:_) -> p `notElem` ['(','+','-']

-- | Canonicalise the sign in a CSV amount string.
-- Such strings can have a minus sign, parentheses (equivalent to minus),
-- or any two of these (which cancel out),
-- or a plus sign (which is removed),
-- or any sign by itself with no following number (which is removed).
-- See hledger > CSV FORMAT > Tips > Setting amounts.
--
-- These are supported (note, not every possibile combination):
--
-- >>> simplifySign "1"
-- "1"
-- >>> simplifySign "+1"
-- "1"
-- >>> simplifySign "-1"
-- "-1"
-- >>> simplifySign "(1)"
-- "-1"
-- >>> simplifySign "--1"
-- "1"
-- >>> simplifySign "-(1)"
-- "1"
-- >>> simplifySign "-+1"
-- "-1"
-- >>> simplifySign "(-1)"
-- "1"
-- >>> simplifySign "((1))"
-- "1"
-- >>> simplifySign "-"
-- ""
-- >>> simplifySign "()"
-- ""
-- >>> simplifySign "+"
-- ""
simplifySign :: CsvAmountString -> CsvAmountString
simplifySign amtstr
  | Just (' ',t) <- T.uncons amtstr = simplifySign t
  | Just (t,' ') <- T.unsnoc amtstr = simplifySign t
  | Just ('(',t) <- T.uncons amtstr, Just (amt,')') <- T.unsnoc t = simplifySign $ negateStr amt
  | Just ('-',b) <- T.uncons amtstr, Just ('(',t) <- T.uncons b, Just (amt,')') <- T.unsnoc t = simplifySign amt
  | Just ('-',m) <- T.uncons amtstr, Just ('-',amt) <- T.uncons m = amt
  | Just ('-',m) <- T.uncons amtstr, Just ('+',amt) <- T.uncons m = negateStr amt
  | amtstr `elem` ["-","+","()"] = ""
  | Just ('+',amt) <- T.uncons amtstr = simplifySign amt
  | otherwise = amtstr

negateStr :: Text -> Text
negateStr amtstr = case T.uncons amtstr of
    Just ('-',s) -> s
    _            -> T.cons '-' amtstr

--- ** tests
_TESTS__________________________________________ = undefined

tests_RulesReader = testGroup "RulesReader" [
   testGroup "parseCsvRules" [
     testCase "empty file" $
      parseCsvRules "unknown" "" @?= Right (mkrules defrules)
   ]
  ,testGroup "rulesp" [
     testCase "trailing comments" $
      parseWithState' defrules rulesp "skip\n# \n#\n" @?= Right (mkrules $ defrules{rdirectives = [("skip","")]})

    ,testCase "trailing blank lines" $
      parseWithState' defrules rulesp "skip\n\n  \n" @?= (Right (mkrules $ defrules{rdirectives = [("skip","")]}))

    ,testCase "no final newline" $
      parseWithState' defrules rulesp "skip" @?= (Right (mkrules $ defrules{rdirectives=[("skip","")]}))

    ,testCase "assignment with empty value" $
      parseWithState' defrules rulesp "account1 \nif foo\n  account2 foo\n" @?=
        (Right (mkrules $ defrules{rassignments = [fa "account1" ""], rconditionalblocks = [CB{cbMatchers=[RecordMatcher Or (toRegex' "foo")],cbAssignments=[fa "account2" "foo"],cbPos=Nothing}]}))
   ]
  ,testGroup "conditionalblockp" [
    testCase "space after conditional" $
      parseWithState' defrules conditionalblockp "if a\n account2 b\n \n" @?=
        (Right $ CB{cbMatchers=[RecordMatcher Or $ toRegexCI' "a"],cbAssignments=[fa "account2" "b"],cbPos=Nothing})
  ],

  testGroup "parseMergeRule" [
     testCase "no value"   $ parseMergeRule ""  @?= Right (MergeCount 1)
    ,testCase "count"      $ parseMergeRule "2" @?= Right (MergeCount 2)
    ,testCase "by"         $ parseMergeRule "by %id %(date)" @?= Right (MergeBy ["%id", "%(date)"])
    ,testCase "by, expression with spaces" $ parseMergeRule "by  %{lower(%id)}   %2 " @?= Right (MergeBy ["%{lower(%id)}", "%2"])
    ,testCase "by, not a reference" $ assertLeft $ parseMergeRule "by %id date"
    ,testCase "by, no references"   $ assertLeft $ parseMergeRule "by"
    ,testCase "bye is a count"      $ parseMergeRule "bye" @?= Left "could not parse merge value as a positive number: bye"
    ,testCase "while" $ parseMergeRule "while %id ^$ && ! %kind new" @?=
       Right (MergeWhile [FieldMatcher Or "%id" (toRegexCI' "^$"), FieldMatcher AndNot "%kind" (toRegexCI' "new")])
    ,testCase "while, no matcher" $ assertLeft $ parseMergeRule "while"
   ],

  testGroup "csvfieldreferencep" [
    testCase "number" $ parseWithState' defrules csvfieldreferencep "%1" @?= (Right "%1")
   ,testCase "name" $ parseWithState' defrules csvfieldreferencep "%date" @?= (Right "%date")
   ,testCase "quoted name" $ parseWithState' defrules csvfieldreferencep "%\"csv date\"" @?= (Right "%\"csv date\"")
   ]

  ,testGroup "recordmatcherp" [

    testCase "recordmatcherp" $
      parseWithState' defrules matcherp "A A\n" @?= (Right $ RecordMatcher Or $ toRegexCI' "A A")

   ,testCase "recordmatcherp.starts-with-&" $
      parseWithState' defrules matcherp "& A A\n" @?= (Right $ RecordMatcher And $ toRegexCI' "A A")

   ,testCase "recordmatcherp.starts-with-&&" $
      parseWithState' defrules matcherp "&& A A\n" @?= (Right $ RecordMatcher And $ toRegexCI' "A A")

   ,testCase "recordmatcherp.starts-with-&&-!" $
      parseWithState' defrules matcherp "&& ! A A\n" @?= (Right $ RecordMatcher AndNot $ toRegexCI' "A A")

   ,testCase "recordmatcherp.does-not-start-with-%" $
      parseWithState' defrules matcherp "description A A\n" @?= (Right $ RecordMatcher Or $ toRegexCI' "description A A")
   ]

  ,testGroup "fieldmatcherp" [
    testCase "fieldmatcherp" $
      parseWithState' defrules matcherp "%description A A\n" @?= (Right $ FieldMatcher Or "%description" $ toRegexCI' "A A")

   ,testCase "fieldmatcherp.starts-with-&" $
      parseWithState' defrules matcherp "& %description A A\n" @?= (Right $ FieldMatcher And "%description" $ toRegexCI' "A A")

   ,testCase "fieldmatcherp.starts-with-&&" $
      parseWithState' defrules matcherp "&& %description A A\n" @?= (Right $ FieldMatcher And "%description" $ toRegexCI' "A A")

   ,testCase "fieldmatcherp.starts-with-&&-!" $
      parseWithState' defrules matcherp "&& ! %description A A\n" @?= (Right $ FieldMatcher AndNot "%description" $ toRegexCI' "A A")

   ,testCase "fieldmatcherp.comparison" $
      parseWithState' defrules matcherp "%amount > 0\n" @?= (Right $ FieldComparison Or "%amount" Gt $ NumberValue 0)

   ,testCase "fieldmatcherp.comparison-explicit-plus" $
      parseWithState' defrules matcherp "%amount > +10\n" @?= (Right $ FieldComparison Or "%amount" Gt $ NumberValue 10)

   ,testCase "fieldmatcherp.comparison-signed-decimal" $
      parseWithState' defrules matcherp "& %amount<=-100.5\n" @?= (Right $ FieldComparison And "%amount" LtEq $ NumberValue (-100.5))

   ,testCase "fieldmatcherp.comparison-then-&&" $
      parseWithState' defrules (many matcherp) "%amount >= 10 && %description A\n"
        @?= (Right [FieldComparison Or "%amount" GtEq $ MagnitudeValue 10, FieldMatcher And "%description" $ toRegexCI' "A"])

   ,testCase "fieldmatcherp.comparison-date" $
      parseWithState' defrules matcherp "%date < 2025-01-31\n" @?= (Right $ FieldComparison Or "%date" Lt $ DateValue $ fromGregorian 2025 1 31)

   ,testCase "fieldmatcherp.comparison-escaped" $
      parseWithState' defrules matcherp "%description [<]b>\n" @?= (Right $ FieldMatcher Or "%description" $ toRegexCI' "[<]b>")

   ,testCase "fieldmatcherp.comparison-bad-value" $
      assertBool "" $ all (isLeft . parseWithState' defrules matcherp)
        ["%amount > 1,000\n", "%amount > $5\n", "%description <b>\n"
        ,"%date < 2025/01/31\n", "%date < 2025-1-31\n", "%date < 2025-02-30\n"]

   ,testCase "fieldmatcherp.days" $
      parseWithState' defrules (many matcherp) "%date day 15\n& %date day 29..2\n"
        @?= (Right [FieldDatePart Or "%date" DayOfMonthPart 15 15, FieldDatePart And "%date" DayOfMonthPart 29 2])

   ,testCase "fieldmatcherp.months" $
      parseWithState' defrules (many matcherp) "%date month 3\n& %date month 11..2\n"
        @?= (Right [FieldDatePart Or "%date" MonthPart 3 3, FieldDatePart And "%date" MonthPart 11 2])

   ,testCase "fieldmatcherp.days-not-a-number" $
      parseWithState' defrules matcherp "%description day pass\n" @?= (Right $ FieldMatcher Or "%description" $ toRegexCI' "day pass")

   ,testCase "fieldmatcherp.days-bad" $
      assertBool "" $ all (isLeft . parseWithState' defrules matcherp)
        ["%date day 0\n", "%date day 32\n", "%date day 29-2\n", "%date day 29..\n", "%date day 1 2\n"
        ,"%date month 0\n", "%date month 13\n", "%date month 11-2\n"]
   ]


  ,testGroup "regexp" [
    testCase "regexp.ends-before-&&" $
      parseWithState' defrules (regexp eof) "A A && xxx" @?= (Right $ toRegexCI' "A A")
   ,testCase "regexp contains &" $
      parseWithState' defrules (regexp eof) "A & B" @?= (Right $ toRegexCI' "A & B")
   ]

  , let matchers = [RecordMatcher Or (toRegexCI' "A"), RecordMatcher And (toRegexCI' "B")]
        assignments = [fa "account2" "foo", fa "comment2" "bar"]
        block = CB matchers assignments Nothing
    in
   testGroup "Combine multiple matchers on the same line" [
    testCase "conditionalblockp" $
      parseWithState' defrules conditionalblockp "if A && B\n account2 foo\n comment2 bar" @?= (Right block)
   ,testCase "conditionaltablep" $
      parseWithState' defrules conditionaltablep "if,account2,comment2\nA && B,foo,bar" @?= (Right [block])
   ]

 ,testGroup "hledgerField" [
    let rules = mkrules $ defrules {rcsvfieldindexes=[("csvdate",1)],rassignments=[fa "date" "%csvdate"]}

    in testCase "toplevel" $ hledgerField rules [["a","b"]] "date" @?= (Just "%csvdate")

   ,let rules = mkrules $ defrules{rcsvfieldindexes=[("csvdate",1)], rconditionalblocks=[CB [FieldMatcher Or "%csvdate" $ toRegex' "a"] [fa "date" "%csvdate"] Nothing]}
    in testCase "conditional" $ hledgerField rules [["a","b"]] "date" @?= (Just "%csvdate")

   ,let rules = mkrules $ defrules{rcsvfieldindexes=[("csvdate",1)], rconditionalblocks=[CB [FieldMatcher Not "%csvdate" $ toRegex' "a"] [fa "date" "%csvdate"] Nothing]}
    in testCase "negated-conditional-false" $ hledgerField rules [["a","b"]] "date" @?= (Nothing)
  
   ,let rules = mkrules $ defrules{rcsvfieldindexes=[("csvdate",1)], rconditionalblocks=[CB [FieldMatcher Not "%csvdate" $ toRegex' "b"] [fa "date" "%csvdate"] Nothing]}
    in testCase "negated-conditional-true" $ hledgerField rules [["a","b"]] "date" @?= (Just "%csvdate")

   ,let rules = mkrules $ defrules{rcsvfieldindexes=[("csvdate",1),("description",2)], rconditionalblocks=[CB [FieldMatcher Or "%csvdate" $ toRegex' "a", FieldMatcher Or "%description" $ toRegex' "b"] [fa "date" "%csvdate"] Nothing]}
    in testCase "conditional-with-or-a" $ hledgerField rules [["a"]] "date" @?= (Just "%csvdate")

   ,let rules = mkrules $ defrules{rcsvfieldindexes=[("csvdate",1),("description",2)], rconditionalblocks=[CB [FieldMatcher Or "%csvdate" $ toRegex' "a", FieldMatcher Or "%description" $ toRegex' "b"] [fa "date" "%csvdate"] Nothing]}
    in testCase "conditional-with-or-b" $ hledgerField rules [["_", "b"]] "date" @?= (Just "%csvdate")

   ,let rules = mkrules $ defrules{rcsvfieldindexes=[("csvdate",1),("description",2)], rconditionalblocks=[CB [FieldMatcher Or "%csvdate" $ toRegex' "a", FieldMatcher And "%description" $ toRegex' "b"] [fa "date" "%csvdate"] Nothing]}
    in testCase "conditional.with-and" $ hledgerField rules [["a", "b"]] "date" @?= (Just "%csvdate")

   ,let rules = mkrules $ defrules{rcsvfieldindexes=[("csvdate",1),("description",2)], rconditionalblocks=[CB [FieldMatcher Or "%csvdate" $ toRegex' "a", FieldMatcher And "%description" $ toRegex' "b", FieldMatcher Or "%description" $ toRegex' "c"] [fa "date" "%csvdate"] Nothing]}
    in testCase "conditional.with-and-or" $ hledgerField rules [["_", "c"]] "date" @?= (Just "%csvdate")

   ]

 -- testing match groups (#2158)
 ,testGroup "hledgerFieldValue" $
    let rules = mkrules $ defrules
          { rcsvfieldindexes=[ ("date",1), ("description",2) ]
          , rassignments=[ fa "account2" "equity", fa "amount1" "1" ]
          -- ConditionalBlocks here are in reverse order: mkrules reverses the list
          , rconditionalblocks=[ CB { cbMatchers=[FieldMatcher Or "%description" (toRegex' "PREFIX (.*) - (.*)")]
                                    , cbAssignments=[fa "account1" "account:\\1:\\2"]
                                    , cbPos=Nothing }
                               , CB { cbMatchers=[FieldMatcher Or "%description" (toRegex' "PREFIX (.*)")]
                                    , cbAssignments=[fa "account1" "account:\\1", fa "comment1" "\\1"]
                                    , cbPos=Nothing }
                               ]
          }
        record = [["2019-02-01","PREFIX Text 1 - Text 2"]]
    in [ testCase "scoped match groups forwards" $ hledgerFieldValue rules record "account1" @?= (Just "account:Text 1:Text 2")
       , testCase "scoped match groups backwards" $ hledgerFieldValue rules record "comment1" @?= (Just "Text 1 - Text 2")
       ]
 ]
