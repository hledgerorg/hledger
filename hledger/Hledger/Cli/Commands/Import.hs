{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE MultiWayIf #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE TupleSections #-}

module Hledger.Cli.Commands.Import (
  importmode
 ,importcmd
)
where

import Control.Monad
import Data.List
import Data.Maybe (isJust)
import Data.Text.IO qualified as T
import System.Console.CmdArgs.Explicit
import Text.Printf

import Hledger
import Hledger.Cli.CliOptions
import Hledger.Cli.Commands.Add (appendToJournalFileOrStdout, journalFileTextAfterAppends)
import Hledger.Cli.Utils (journalCheckChange)
import Hledger.Cli.Commands.Get (getcmd)
import Hledger.Cli.Commands.Print (layoutFlag, layoutFromRawOpts)
import System.Directory (canonicalizePath, doesDirectoryExist, getCurrentDirectory, listDirectory)
import System.IO (stderr)
import System.FilePath (takeDirectory, takeFileName, (</>))

importmode = hledgerCommandMode
  $(embedFileRelative "Hledger/Cli/Commands/Import.txt")
  [flagNone ["get","g"] (setboolopt "get") "fetch new data first by running the get command"
  ,flagNone ["catchup"] (setboolopt "catchup") "just mark all transactions as already imported"
  ,flagNone ["dry-run"] (setboolopt "dry-run") "just show the transactions to be imported"
  ,flagReq  ["to"] (\s opts -> Right $ setopt "to" s opts) "FILE" "append to this journal file, not the main one"
  ,layoutFlag
  ]
  cligeneralflagsgroups1
  hiddenflags
  ([], Just $ argsFlag "[-f JOURNALFILE] [DATAFILES]")

importcmd opts@CliOpts{rawopts_=rawopts,inputopts_=iopts} j = do
  -- With -g/--get, run the get command first to fetch new data before importing.
  when (boolopt "get" rawopts) $ getcmd opts j
  -- XXX could be helpful to show the last-seen date, and number of old transactions, too
  target <- importTarget j $ maybestringopt "to" rawopts
  let
    argfiles = listofstringopt "args" rawopts
    rulesdir = takeDirectory (journalFilePath j) </> rulesDirName
    catchup = boolopt "catchup" rawopts
    dryRun = boolopt "dry-run" rawopts
    postinglayout = layoutFromRawOpts rawopts
    combinedStyles = 
      let
        maybeInputStyles = commodity_styles_ . balancingopts_ $ iopts
        inferredStyles =  journalCommodityStyles j
      in
        case maybeInputStyles of
          Nothing -> Just inferredStyles
          Just inputStyles -> Just $ inputStyles <> inferredStyles

    -- Note: inputOptsSetJournalDir is needed here because this is a secondary
    -- read after the main journal has been loaded; without it the CSV rules
    -- reader would fall back to the rules file's directory for source/archive
    -- lookups instead of the main journal's data/ directory.
    iopts' = inputOptsSetJournalDir j $ iopts{
      new_=True,  -- read only new transactions since last time
      new_save_=False,  -- defer saving .latest files until the end
      strict_=False,  -- defer strict checks until the end
      ignore_lots_=True,  -- don't calculate lots: the new transactions' lots are in the main journal. checkImport does it, with them all.
      _importing=True,  -- let the CSV rules reader do its import-specific things (oldest source file, archiving)
      _dryrun=dryRun,   -- but with --dry-run, archive nothing, remove no data file, and run no data generating command
      balancingopts_=defbalancingopts{commodity_styles_= combinedStyles},  -- use amount styles from both when balancing txns
      _contextdecls=journalReadingDeclarations j  -- and the main journal's account types, lots: tags and commodity aliases,
                                                  -- eg to recognise its conversion accounts and lot disposals (#2057, #2884)
      }

  inputfiles <- case argfiles of
    [] -> discoverRulesFiles rulesdir
    fs -> getCurrentDirectory >>= flip expandFileArgs fs
  let inputstr = intercalate ", " $ map (quoteIfNeeded.takeFileName) inputfiles

  case inputfiles of
    [] -> error' $  -- PARTIAL:
      "please specify one or more data files to import from,\n"
      ++ "or add .rules files in a rules/ directory next to the journal."
    fs -> do
      enewjandstates <- runExceptT $ readJournalFilesAndImportStates iopts' fs
      case enewjandstates of
        Left err -> error' err
        Right (newj, states) ->
          case sortOn tdate $ map transactionWithRuleAmounts $ jtxns newj of
            [] -> hPrintf stderr "no new transactions found in %s\n" inputstr

            newts | catchup -> do
              -- a source with dedup none keeps no state, so it can't be marked
              forM_ [f | NoImportState f <- states] $ \f ->
                hPrintf stderr "%s has a dedup none rule, so it can't be marked as caught up\n" (takeFileName f)
              if dryRun
                then hPrintf stderr "would skip %d new transactions (dry run)\n\n" (length newts)
                else do
                  hPrintf stderr "marked %s as caught up, skipping %d transactions\n\n" inputstr (length newts)
                  saveImportStates states

            newts -> do
              if dryRun
              then do
                -- show txns to be imported
                hPrintf stderr "would import %d new transactions from %s:\n\n" (length newts) inputstr
                mapM_ (T.putStr . showTransactionWithLayout postinglayout) newts

                -- then check that the journal would be readable with them added
                checkImport

              else do
                -- first check that the journal would be readable with them added
                checkImport

                -- then append the transactions to the target file (the main journal file, or the --to file).
                -- XXX This writes unix line endings (\n), some at least,
                -- even if the file uses dos line endings (\r\n), which could leave
                -- mixed line endings in the file. See also writeFileWithBackupIfChanged.
                mapM_ (appendToJournalFileOrStdout target . showTransactionWithLayout postinglayout) newts

                hPrintf stderr "imported %d new transactions from %s to %s\n" (length newts) inputstr target

                -- and if we got this far, update each file's .latest or .seen file
                saveImportStates states

              where
                -- Check that the whole journal would still be readable with the new transactions
                -- appended to the target file, as the next read would check it, with these options
                -- (balancing, balance assertions, lots, strict checks if enabled..). Or stop with its error.
                -- (They are appended with appendToJournalFileOrStdout.)
                checkImport = do
                  newtxt <- journalFileTextAfterAppends target $ map (showTransactionWithLayout postinglayout) newts
                  runExceptT (journalCheckChange opts target newtxt) >>= either error' (const $ return ())

-- | The file to append imported transactions to: the journal's main file,
-- or the file given with --to, which must be one of the journal's files
-- (so that the next read of the journal, and import's check, see the new transactions).
-- Returns that file's path as the journal knows it, or raises an error.
importTarget :: Journal -> Maybe FilePath -> IO FilePath
importTarget j Nothing = return $ journalFilePath j
importTarget j (Just f) = do
  cf <- canonicalizePath =<< expandHomePath f
  jfs <- forM (filter (/= "-") $ journalFilePaths j) $ \jf -> (,jf) <$> canonicalizePath jf
  case lookup cf jfs of
    Just jf -> return jf
    Nothing -> error' $ printf  -- PARTIAL:
      "--to %s: this file is not part of the journal read from %s.\n\
      \Include it (and if it's included by a glob pattern, create it first) or choose one of the journal's files."
      f (journalFilePath j)

-- | Give an imported transaction's postings the amounts (and balance assertions) the rules gave them,
-- not those from reading the transaction on its own: an amount left out stays left out,
-- an amount in a commodity alias stays in it, and an inferred cost is not added.
-- They are inferred or converted again when the journal is read, where they can depend on the rest of the journal:
-- eg a sale's gain, calculated from its lots' cost basis.
-- (Balance assignments keep their inferred amount, so they aren't written as assignments.)
transactionWithRuleAmounts :: Transaction -> Transaction
transactionWithRuleAmounts t = t{tpostings = map unInfer $ tpostings t}
  where
    unInfer p
      | isMissingMixedAmount (pamount o) && isJust (pbalanceassertion o) = p
      | otherwise = p{pamount = pamount o, pbalanceassertion = pbalanceassertion o}
      where o = originalPosting p

-- | List the .rules files in the given directory, in alphabetical order,
-- skipping files whose name begins with '.' (hidden) or '_'
-- (disabled, or shared rules included by others).
-- Returns an empty list if the directory does not exist.
discoverRulesFiles :: FilePath -> IO [FilePath]
discoverRulesFiles dir = do
  exists <- doesDirectoryExist dir
  if not exists
    then return []
    else do
      names <- listDirectory dir
      return $ sort [ dir </> n | n <- names
                                , ".rules" `isSuffixOf` n
                                , not (any (`isPrefixOf` n) [".", "_"]) ]
