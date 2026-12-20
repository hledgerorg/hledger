-- The error screen, showing a current error condition (such as a parse error after reloading the journal)

{-# LANGUAGE FlexibleContexts  #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards   #-}
{-# OPTIONS_GHC -Wno-incomplete-record-updates #-}

module Hledger.UI.ErrorScreen
 (esNew
 ,esUpdate
 ,esDraw
 ,esHandle
 ,uiCheckBalanceAssertions
 ,uiReload
 ,uiReloadIfFileChanged
 ,uiToggleBalanceAssertions
 ,uiToggleTransactionStatus
 ,uiUndo
 ,statusMarkKey
 ,uiAdjustOpts
 )
where

import Brick
-- import Brick.Widgets.Border ("border")
import Control.Exception (ErrorCall, IOException, catch)
import Control.Monad.IO.Class (liftIO)
import Data.Function ((&))
import Data.List (find)
import Data.Maybe (fromMaybe, isNothing)
import Data.Text qualified as T
import Data.Time.Calendar (Day)
import Data.Void (Void)
import Graphics.Vty (Event(..),Key(..),Modifier(..))
import Lens.Micro ((^.), set)
import Text.Megaparsec
import Text.Megaparsec.Char

import Hledger.Cli hiding (mode, progname,prognameandversion)
import Hledger.Write.Edit (EditError(..), showEditError)
import Hledger.UI.UIOptions
import Hledger.UI.UITypes
import Hledger.UI.UIState
import Hledger.UI.UIUtils
import Hledger.UI.UIScreens
import Hledger.UI.Editor

esDraw :: ErrorScreenState -> UIState -> [Widget Name]
esDraw ESS{..} UIState{aMode=mode} =
  case mode of
    Help       -> [helpDialog, maincontent]
    _          -> [maincontent]
  where
    maincontent = Widget Greedy Greedy $ do
      render $ defaultLayout toplabel bottomlabel $ withAttr (attrName "error") $ str $ _essError
      where
        toplabel =
              withAttr (attrName "border" <> attrName "bold") (str "Oops. Please fix this problem then press g to reload")
              -- <+> (if ignore_assertions_ copts then withAttr ("border" <> "query") (str " ignoring") else str " not ignoring")

        bottomlabel = quickhelp
                        -- case mode of
                        -- Minibuffer ed -> minibuffer ed
                        -- _             -> quickhelp
          where
            quickhelp = borderKeysStr [
               ("h", "help")
              ,("ESC", "cancel/top")
              ,("E", "editor")
              ,("g", "reload")
              ,("q", "quit")
              ]


esHandle :: ErrorScreenState -> BrickEvent Name AppEvent -> EventM Name UIState ()
esHandle ESS{..} ev = do
  ui0 <- get'
  case ui0 of
    ui@UIState{aopts=UIOpts{uoCliOpts=copts}
              ,ajournal=j
              ,aMode=mode
              } ->
      case mode of
        Help ->
          case ev of
            VtyEvent (EvKey (KChar 'q') []) -> halt
            VtyEvent (EvKey (KChar 'l') [MCtrl]) -> redraw
            VtyEvent (EvKey (KChar 'z') [MCtrl]) -> suspend ui
            _                    -> helpHandle ev

        _ -> do
          d <- liftIO getCurrentDay
          case ev of
            VtyEvent (EvKey (KChar 'q') []) -> halt
            VtyEvent (EvKey KEsc        []) -> put' $ uiCheckBalanceAssertions d $ resetScreens d ui
            VtyEvent (EvKey (KChar c)   []) | c `elem` ['h','?'] -> put' $ setMode Help ui

            -- g or file change: reload the journal and rebuild app state.
            e | e `elem` [VtyEvent (EvKey (KChar 'g') []), AppEvent FileChange] -> esReload copts d ui

            -- E: run editor, reload the journal.
            VtyEvent (EvKey (KChar 'E') []) -> do
              suspendAndResume' $ do
                let
                  (pos,f) = case parsewithString hledgerparseerrorpositionp _essError of
                              Right (f',l,c) -> (Just (l, Just c),f')
                              Left  _       -> (endPosition, journalFilePath j)
                runEditor pos f
              esReloadIfFileChanged copts d j ui

            VtyEvent (EvKey (KChar 'I') []) -> uiToggleBalanceAssertions d (popScreen ui)
            VtyEvent (EvKey (KChar 'l') [MCtrl]) -> redraw
            VtyEvent (EvKey (KChar 'z') [MCtrl]) -> suspend ui
            _ -> return ()


    where
      -- Reload from the error screen: drop the error screen, then reload and regenerate the
      -- revealed parent (uiReload re-pushes an error screen if it still fails), and recheck
      -- balance assertions. This works for any parent, since every screen now regenerates from
      -- its own stored parameters.
      esReload copts d ui =
        uiReload copts d (popScreen ui) >>= put' . uiCheckBalanceAssertions d
      esReloadIfFileChanged copts d j ui =
        liftIO (uiReloadIfFileChanged copts d j (popScreen ui)) >>= put' . uiCheckBalanceAssertions d

-- | Parse the file name, line and column number from a hledger parse error message, if possible.
-- Temporary, we should keep the original parse error location. XXX
-- Keep in sync with 'Hledger.Data.Transaction.showGenericSourcePos'
hledgerparseerrorpositionp :: ParsecT Void String t (String, Int, Int)
hledgerparseerrorpositionp = do
  anySingle `manyTill` single '"'
  f <- anySingle `manyTill` (oneOf ['"','\n'])
  choice [
      do
          string " (line "
          l <- read <$> some digitChar
          string ", column "
          c <- read <$> some digitChar
          return (f, l, c),
      do
          string " (lines "
          l <- read <$> some digitChar
          single '-'
          some digitChar
          single ')'
          return (f, l, 1)
      ]


-- Defined here so it can reference the error screen:

-- | Modify some input options for loading the journal in hledger-ui, given its startup options:
-- always enable --forecast, so forecast transactions can be shown or hidden without reloading.
-- If --forecast wasn't used at startup, mark the forecast as only for display, so assert rules ignore it.
uiAdjustOpts :: UIOpts -> CliOpts -> CliOpts
uiAdjustOpts uopts copts =
  enableForecast uopts copts & set forecastOnlyForDisplay (isNothing $ uopts ^. forecast)

-- | Run a journal-loading action, converting exceptions to Left so callers can
-- show them on the error screen instead of crashing the app. Journal reader
-- parse errors are returned as Left already, but some load errors are thrown
-- as exceptions: ErrorCall (from error', eg for CSV conversion problems) or
-- possibly IO errors (eg a watched file missing momentarily during an editor's save).
catchLoadErrors :: IO (Either String a) -> IO (Either String a)
catchLoadErrors act =
  act
  `catch` (\e -> return $ Left $ show (e :: ErrorCall))
  `catch` (\e -> return $ Left $ show (e :: IOException))

-- | Reload the journal from its input files, then update the ui app state accordingly.
-- This means regenerate the entire screen stack from top level down to the current screen, using the provided today-date.
-- As a convenience (usually), if journal reloading fails, this enters the error screen, or if already there, updates its message.
--
-- The provided cli options can influence reloading; then if reloading succeeds they are saved in the ui state,
-- otherwise the UIState keeps its old options. (XXX needed for.. ?)
--
-- Like at hledger-ui startup, --forecast is always enabled.
-- A forecast period specified in the provided opts, or at startup, is preserved.
--
uiReload :: CliOpts -> Day -> UIState -> EventM Name UIState UIState
uiReload copts d ui0 = do
  ej <- liftIO $
    let loadopts = uiLoadOpts $ uiAdjustOpts (astartupopts ui0) copts
    in if journalIsFromStdin (ajournal ui0)
       then return $ Right $ auncollapsedjournal ui0  -- stdin can't be re-read; keep the journal as loaded
       else catchLoadErrors $ runExceptT $ journalReload loadopts
  -- dbg1IO "uiReload before reload" (map tdescription $ jtxns $ ajournal ui0)
  -- show any warnings collected during the reload (until the next keypress)
  ui <- liftIO $ uiAddWarnings ui0
  -- The reload may have written to the terminal, eg output from third-party code
  -- not using our warning handler; repaint the whole screen to repair any disruption.
  redraw
  return $ case ej of
    Right jraw ->
      -- dbg1 "uiReload after reload" (map tdescription $ jtxns jraw) $
      -- save the uncollapsed journal; regenerateScreens derives the display journal from it
      regenerateScreens d ui{auncollapsedjournal = jraw}
    Left err ->
      case ui of
        UIState{aScreen=ES _} -> ui{aScreen=esNew err}
        _                      -> pushScreen (esNew err) ui
      -- XXX GHC 9.2 warning:
      -- hledger-ui/Hledger/UI/ErrorScreen.hs:164:59: warning: [-Wincomplete-record-updates]
      --     Pattern match(es) are non-exhaustive
      --     In a record-update construct:
      --         Patterns of type ‘Screen’ not matched:
      --             AccountsScreen _ _ _ _ _
      --             RegisterScreen _ _ _ _ _ _
      --             TransactionScreen _ _ _ _ _ _

-- | Like uiReload, except it skips re-reading the journal if its file(s) have not changed
-- since it was last loaded. The up app state is always updated, since the options or today-date may have changed.
-- Also, this one runs in IO, suitable for suspendAndResume.
uiReloadIfFileChanged :: CliOpts -> Day -> Journal -> UIState -> IO UIState
uiReloadIfFileChanged copts d j ui0 = do
  ej <-
    let loadopts = uiLoadOpts $ uiAdjustOpts (astartupopts ui0) copts
    in catchLoadErrors $ runExceptT $ journalReloadIfChanged loadopts d j
  -- show any warnings collected during the reload (until the next keypress)
  ui <- uiAddWarnings ui0
  return $ case ej of
    -- changed: save the uncollapsed journal; regenerateScreens derives the display journal from it
    Right (jraw, True)  -> regenerateScreens d ui{auncollapsedjournal = jraw}
    -- unchanged: nothing reloaded, refresh in place (opts/date may have changed), keep the journal
    Right (_,    False) -> regenerateScreens d ui
    Left err -> case aScreen ui of
        ES _ -> ui{aScreen=esNew err}
        _    -> pushScreen (esNew err) ui

-- | The status mark a key toggles: * for cleared, ! for pending.
statusMarkKey :: Char -> Maybe Status
statusMarkKey '*' = Just Cleared
statusMarkKey '!' = Just Pending
statusMarkKey _   = Nothing

-- | Toggle a transaction's status mark in its journal file, then update the ui app state:
-- the transaction gets the given status, or is unmarked if it has it already.
-- It is looked up by source position in the journal as loaded,
-- since the one displayed may have been changed, eg by valuation or pivoting.
-- If the file has changed since it was read, this edits nothing, reloads, and says so;
-- if the transaction can't be edited (eg it is a forecast transaction), it says why.
-- These messages are shown until the next keypress.
-- If it succeeds, it says what it did, briefly, and the change can be undone (see 'uiUndo').
uiToggleTransactionStatus :: CliOpts -> Day -> Status -> Transaction -> UIState -> EventM Name UIState UIState
uiToggleTransactionStatus copts d st t ui0 = do
  r <- liftIO $ either (Left . JournalWouldBreak) id <$>
    catchLoadErrors (Right <$> journalSetTransactionStatus (uiEditOpts copts ui0) jraw tloaded st')
  ui <- liftIO $ uiAddWarnings ui0
  case r of
    Right (j', undo) -> do
      -- keep the list fully evaluated, so dropped edits aren't retained
      let undos = take undoLimit $ (desc, undo) : aUndos ui
      liftIO $ uiShowMessage (capitalise desc) $
        length undos `seq` regenerateScreens d ui{auncollapsedjournal = j', aUndos = undos}
    Left e@(FileChanged _) -> uiAddEditError e <$> uiReload copts d ui
    Left e                 -> return $ uiAddEditError e ui
  where
    jraw     = auncollapsedjournal ui0
    tloaded  = fromMaybe t $ find ((== fst (tsourcepos t)) . fst . tsourcepos) $ jtxns jraw
    st'      = if tstatus tloaded == st then Unmarked else st
    desc     = unwords [action, T.unpack $ showDate $ tdate tloaded, T.unpack $ tdescription tloaded]
    action   = case st' of
      Cleared  -> "marked cleared"
      Pending  -> "marked pending"
      Unmarked -> "unmarked"

-- | Undo the latest edit made in place during this session (see 'uiToggleTransactionStatus'),
-- if its files are still as it left them, then update the ui app state, and say what was undone.
-- If a file has changed since, this edits nothing, forgets that edit, reloads, and says so.
uiUndo :: CliOpts -> Day -> UIState -> EventM Name UIState UIState
uiUndo copts d ui0 = case aUndos ui0 of
  [] -> liftIO $ uiShowMessage "Nothing to undo" ui0
  (desc, undo) : older -> do
    r <- liftIO $ either (Left . JournalWouldBreak) id <$>
      catchLoadErrors (Right <$> journalUndoEdits (uiEditOpts copts ui0) undo)
    ui <- liftIO $ uiAddWarnings ui0
    case r of
      Right (j', _) -> liftIO $ uiShowMessage ("Undone: " <> desc) $
        regenerateScreens d ui{auncollapsedjournal = j', aUndos = older}
      Left (FileChanged f) ->
        uiAddWarning ("can't undo " <> desc <> ", since " <> f <> " has changed since then") <$> uiReload copts d ui{aUndos = older}
      Left e -> return $ uiAddEditError e ui

-- | How many edits can be undone.
undoLimit :: Int
undoLimit = 100

-- | The options to re-read the journal with after an edit: those hledger-ui loads it with.
uiEditOpts :: CliOpts -> UIState -> CliOpts
uiEditOpts copts ui = uiLoadOpts $ uiAdjustOpts (astartupopts ui) copts

-- | Add a warning to those shown, on one line (the warning overlay shows just one).
uiAddWarning :: String -> UIState -> UIState
uiAddWarning w ui = ui{aWarnings = aWarnings ui ++ [unwords $ lines w]}

uiAddEditError :: EditError -> UIState -> UIState
uiAddEditError = uiAddWarning . showEditError

-- Re-check any balance assertions in the current journal,
-- and if any fail, enter (or update) the error screen.
-- Or if balance assertions are disabled or pivot is active, do nothing.
-- (When pivot is active, assertions have already been checked on the pre-pivot journal,
-- and the current post-pivot journal's account names don't match the original assertions.)
uiCheckBalanceAssertions :: Day -> UIState -> UIState
uiCheckBalanceAssertions _d ui@UIState{ajournal=j, aopts=UIOpts{uoCliOpts=CliOpts{inputopts_=InputOpts{pivot_=pval}}}}
  | ui^.ignore_assertions = ui        -- user disabled checks
  | not (null pval) = ui              -- post-pivot journal, assertions already checked pre-pivot
  | otherwise = either (uiShowError ui) (const ui) $ journalCheckBalanceAssertions j

-- | Recheck balance assertions and assert rules in the current journal (when the user re-enables checks),
-- and if any fail, enter (or update) the error screen.
-- Assert rules are checked as at load time: on the journal as loaded (with lot detail),
-- with the same input options (ignoring forecast transactions unless --forecast was used at startup),
-- with today's date.
-- Should not be used with --pivot or --obfuscate, which change account names.
uiCheckAssertions :: Day -> UIState -> UIState
uiCheckAssertions d ui@UIState{ajournal=j, auncollapsedjournal=uj, astartupopts=uopts, aopts=UIOpts{uoCliOpts=copts}} =
  either (uiShowError ui) (const ui) $ do
    journalCheckBalanceAssertions j
    journalCheckAssertsWith (inputopts_ $ uiAdjustOpts uopts copts){_ioDay=d} uj

-- | Show this error on the error screen, entering it or updating it.
uiShowError :: UIState -> String -> UIState
uiShowError ui err = case ui of
  UIState{aScreen=ES sst} -> ui{aScreen=ES sst{_essError=err}}
  _                        -> pushScreen (esNew err) ui

-- | Toggle ignoring balance assertions and assert rules (when user presses I), and if no longer ignoring, recheck them.
-- Normally the recheck is done quickly on the in-memory journal.
-- But if --pivot or --obfuscate is active, a full journal reload is done instead
-- (because they change account names, so the checks can't be done on the in-memory journal).
-- In that case, this operation could be slower and could reveal other data changes (not just check failures).
uiToggleBalanceAssertions :: Day -> UIState -> EventM Name UIState ()
uiToggleBalanceAssertions d ui@UIState{aopts=UIOpts{uoCliOpts=CliOpts{inputopts_=InputOpts{pivot_=pivotval, anon_=obfuscated}}}} =
  let ui' = toggleIgnoreBalanceAssertions ui
  in case (ui'^.ignore_assertions, null pivotval && not obfuscated) of
    (True, _)      -> put' ui'                                -- ignoring enabled, no check needed
    (False, True)  -> put' $ uiCheckAssertions d ui'          -- account names unchanged, can check in memory
    (False, False) -> uiReload (ui'^.cliOpts) d ui' >>= put'  -- pivoted or obfuscated journal, must reload (with checks now enabled) to check it
