{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE MultiWayIf #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE TupleSections #-}

module Hledger.Cli.Commands.Import (
  importmode
 ,importcmd
 ,discoverRulesFiles
)
where

import Control.Applicative ((<|>))
import Control.Monad
import Data.Containers.ListUtils (nubOrd)
import Data.List
import Data.Map qualified as M
import Data.Maybe (isJust, isNothing)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import System.Console.CmdArgs.Explicit
import Text.Printf

import Hledger
import Hledger.Cli.CliOptions
import Hledger.Cli.Commands.Add (appendToJournalFileOrStdout, journalFileTextAfterAppends)
import Hledger.Cli.Utils (journalCheckChange)
import Hledger.Cli.Commands.Get (FetchResult(..), fetchData, fetchPrices, warnIfIncomplete)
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
  -- With -g/--get, do what the get command does first, to fetch new data before importing.
  -- If some downloads fail, import what there is. But if getdata can't be run at all, stop, since that needs fixing.
  when (boolopt "get" rawopts) $ do
    dataresult <- fetchData opts j
    when (dataresult == HelperNotRun) $
      error' "the getdata script could not be run, so nothing was imported.\nTo import without fetching, omit -g/--get."
    pricesresult <- fetchPrices opts j
    warnIfIncomplete $ max dataresult pricesresult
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
  let listfiles = intercalate ", " . map (quoteIfNeeded.takeFileName)

  case inputfiles of
    [] -> error' $  -- PARTIAL:
      "please specify one or more data files to import from,\n"
      ++ "or add .rules files in a rules/ directory next to the journal."
    fs -> do
      enewjandstates <- runExceptT $ readJournalFilesAndImportStates iopts' fs
      case enewjandstates of
        Left err -> error' err
        Right (newj, states) -> do
          let
            -- the input files whose data command failed (a warning has been shown), and the others
            failed   = [f | FailedSourceState f <- states]
            readok   = filter ((`notElem` failed) . snd . splitReaderPrefix) inputfiles
            inputstr = listfiles readok
          unless (null failed) $
            hPrintf stderr "could not get data for %s, see above\n" (listfiles failed)
          -- Amounts are written with the decimal mark the target file will read them with,
          -- whatever their display style (#2892).
          case sortOn tdate $ map (transactionWithDecimalMarks (appendedAmountDecimalMark j target) . transactionWithRuleAmounts) $ jtxns newj of
            [] -> unless (null readok) $ hPrintf stderr "no new transactions found in %s\n" inputstr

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
                -- Also check that their amounts would be read back as they were written.
                checkImport = do
                  oldtxt <- journalFileTextAfterAppends target []
                  newtxt <- journalFileTextAfterAppends target $ map (showTransactionWithLayout postinglayout) newts
                  j' <- runExceptT (journalCheckChange opts target newtxt) >>= either error' return
                  -- the names by which the re-read journal knows the target file
                  ctarget <- canonicalizePath target
                  targetnames <- filterM (fmap (== ctarget) . canonicalizePath) $
                    nubOrd [sourceName $ fst $ tsourcepos t | t <- jtxns j']
                  either error' return $ checkAmountsReadBack target targetnames (length $ T.lines oldtxt) newts j'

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

-- | The decimal mark with which amounts of this commodity, appended to this file of the journal, will be read, if known:
-- the one declared by a decimal-mark directive in effect at the end of the file,
-- or else by the commodity's commodity directive, or else by a D directive in effect at the end of the file.
appendedAmountDecimalMark :: Journal -> FilePath -> CommoditySymbol -> Maybe DecimalMark
appendedAmountDecimalMark j f c = do
  jf <- find ((== f) . jfpath) $ jfiles j
  jfdecimalmark jf <|> declaredmark <|> jfdefaultmark jf
  where declaredmark = M.lookup c (jdeclaredcommodities j) >>= cformat >>= asdecimalmark

-- | Make a transaction's amounts, including balance assertion amounts, use the decimal mark
-- which the given function returns for their commodity, if any.
transactionWithDecimalMarks :: (CommoditySymbol -> Maybe DecimalMark) -> Transaction -> Transaction
transactionWithDecimalMarks markfor t = t{tpostings = map withMarks $ tpostings t}
  where
    withMarks p = p{pamount = mixedAmountWithDecimalMarks markfor $ pamount p
                   ,pbalanceassertion = assertion <$> pbalanceassertion p}
    assertion ba = ba{baamount = amountWithDecimalMarks markfor $ baamount ba}

-- | Check that the imported transactions, appended to this file (known by these names in the re-read journal)
-- after its first N lines, have the same amounts in the re-read journal as were written
-- (eg, that no decimal mark was misread), or return an error message.
checkAmountsReadBack :: FilePath -> [FilePath] -> Int -> [Transaction] -> Journal -> Either String ()
checkAmountsReadBack f fnames oldlines newts j =
  case [(t, i, p, rp, rt) | (t, rt) <- zip newts readback, (i, p, rp) <- zip3 [0..] (tpostings t) (written rt), numbers p /= numbers rp] of
    [] -> Right ()
    (t, i, p, rp, rt):_ -> Left $ printf (unlines [
        "%s:%d:"
      ,"%sThis amount would be written as %s, but read back as %s:"
      ,"hledger chose the wrong decimal mark for %s (please report this as a bug)."
      ,"A decimal-mark directive at the top of the file will avoid it."
      ]) ef el ex (showMixedAmount $ pamount p) (showMixedAmount $ styleAmounts (styles p) $ pamount rp) (takeFileName f)
      where
        -- show the transaction as it would be written (not its original postings), at its position in the re-read journal
        (ef, el, _, ex) = makePostingErrorExcerpt t{tsourcepos = tsourcepos rt, tpostings = [q{poriginal = Nothing} | q <- tpostings t]} i (\_ _ -> Nothing)
        styles = M.fromList . map (\a -> (acommodity a, astyle a)) . amountsRaw . pamount
  where
    readback = sortOn (fst . tsourcepos)
      [t | t <- jtxns j, let SourcePos tf tl _ = fst $ tsourcepos t, tf `elem` fnames, unPos tl > oldlines]
    -- the re-read transaction's postings as they were written, without any generated by hledger
    written = map originalPosting . filter (isNothing . lookup generatedPostingTagName . ptags) . tpostings
    numbers p = concatMap amountNumbers (amountsRaw $ pamount p) ++ maybe [] (amountNumbers . baamount) (pbalanceassertion p)
    amountNumbers a = aquantity a
      : maybe [] (amountNumbers . costAmount) (acost a)
      ++ maybe [] amountNumbers (cbCost =<< acostbasis a)
    costAmount (UnitCost a)  = a
    costAmount (TotalCost a) = a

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
