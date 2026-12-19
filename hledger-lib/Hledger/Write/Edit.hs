{-|
Editing files in place: replacing, deleting or inserting whole lines,
leaving the rest of each file byte-identical.
This is the base of hledger's edit-in-place API; see doc/PLAN-edit-in-place.md.
-}

{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}

module Hledger.Write.Edit (
  FileEdit(..),
  EditError(..),
  showEditError,
  applyEditsToText,
  applyFileEdits,
  Undo,
  undoFiles,
  undoFileEdits,
  transactionEdit,
  entrySetStatus,
  tests_Hledger_Write_Edit,
) where

import Control.Exception (IOException, try)
import Control.Monad (forM, forM_, unless, when)
import Control.Monad.Except (ExceptT(..), liftEither, runExceptT, throwError)
import Data.ByteString qualified as B
import Data.Char (isDigit, isSpace)
import Data.Hashable (hash)
import Data.List (find, sortOn)
import Data.Map qualified as M
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Safe (headMay, lastMay, minimumMay)
import System.Directory (canonicalizePath)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Text.Megaparsec.Pos (SourcePos(..), unPos)

import Hledger.Data.Posting (generatedTransactionTagName)
import Hledger.Data.Types
import Hledger.Utils.Test

-- | A change to some whole lines of a file: replace lines feStart up to (not including) feEnd,
-- which must currently have the text feOld, with the text feNew.
-- Lines are numbered from 1. When feStart equals feEnd, the new text is inserted before that line
-- (or appended, if that is the line after the last). An empty feNew deletes the lines.
-- The texts have \n line endings, and include the line ending of their last line if it has one
-- (as a slice of the journal's text does). In the file, the new lines get the file's own line ending.
data FileEdit = FileEdit {
   feFile  :: FilePath
  ,feStart :: Int
  ,feEnd   :: Int
  ,feOld   :: Text
  ,feNew   :: Text
  } deriving (Eq, Show)

-- | Why some edits were not made. In each case, no file was changed.
data EditError
  = FileChanged FilePath         -- ^ the file is no longer as it was when the edit was made (eg someone else changed it)
  | BadEdit FilePath Int String  -- ^ an edit starting at this line is invalid: outside the file, or overlapping another
  | CantEditFile FilePath String -- ^ the file can't be read or written, or isn't UTF-8 text
  | JournalWouldBreak String     -- ^ the journal would not read after the edits; the reader's error message
  | CantEdit String              -- ^ the item can't be edited, for this reason
  deriving (Eq, Show)

showEditError :: EditError -> String
showEditError e = case e of
  FileChanged f         -> "nothing was edited: " <> f <> " has changed since it was read"
  BadEdit f l msg       -> f <> ":" <> show l <> ": " <> msg
  CantEditFile f msg    -> "could not edit " <> f <> ": " <> msg
  JournalWouldBreak msg -> "the change was not made, since the journal would then have this error:\n" <> msg
  CantEdit msg          -> msg

-- | A line's content and its line ending: "\n", "\r\n", or "" for a last line without one.
type Line = (Text, Text)

-- | Split text into lines, keeping their line endings. Empty text has no lines.
textLines :: Text -> [Line]
textLines t
  | T.null t  = []
  | T.null rest = [(l, "")]
  | otherwise = withEnding : textLines (T.drop 1 rest)
  where
    (l, rest) = T.breakOn "\n" t
    withEnding = maybe (l, "\n") (, "\r\n") $ T.stripSuffix "\r" l

renderLines :: [Line] -> Text
renderLines ls = T.concat $ concat [[c, e] | (c, e) <- ls]

-- | Some lines as an edit's text: with \n line endings, and the last line's ending only if it has one.
linesText :: [Line] -> Text
linesText ls = T.concat [c <> (if T.null le then "" else "\n") | (c, le) <- ls]

-- | Apply some edits to a file's text (as read from disk, with its own line endings and any byte order mark).
-- All edits refer to line numbers in the text as given, so their order doesn't matter, but they must not overlap.
-- Lines outside the edited ranges are unchanged; new lines get the text's line ending (its first one, or else \n),
-- and the text still ends with a newline, or not, as before.
-- Fails if an edit's range is outside the text, overlaps another, or its expected text differs from the actual text
-- (when the file has changed since the edit was made).
applyEditsToText :: [FileEdit] -> Text -> Either EditError Text
applyEditsToText edits t0 = do
  mapM_ checkRange sorted
  sequence_ $ zipWith checkOverlap sorted (drop 1 sorted)
  (bom <>) . renderLines . fixEndings <$> splice 1 ls sorted
  where
    (bom, t) = maybe ("", t0) ("\xFEFF",) $ T.stripPrefix "\xFEFF" t0
    ls = textLines t
    nlines = length ls
    sorted = sortOn feStart edits
    eol = fromMaybe "\n" $ headMay [e | (_, e) <- ls, not $ T.null e]
    endsWithoutNewline = maybe False (T.null . snd) $ lastMay ls

    checkRange FileEdit{..} =
      unless (1 <= feStart && feStart <= feEnd && feEnd <= nlines + 1) $
        Left $ BadEdit feFile feStart $ "lines " <> show feStart <> "-" <> show (feEnd - 1) <> " are not in the file, which has " <> show nlines <> " lines"
    checkOverlap a b =
      unless (feEnd a <= feStart b && feStart a /= feStart b) $
        Left $ BadEdit (feFile b) (feStart b) "this edit overlaps another"

    -- Replace each edit's lines, working through the lines from line number i.
    splice :: Int -> [Line] -> [FileEdit] -> Either EditError [Line]
    splice _ rest [] = Right rest
    splice i rest (FileEdit{..}:es) = do
      let
        (before, from) = splitAt (feStart - i) rest
        (old, rest')   = splitAt (feEnd - feStart) from
      when (linesText old /= feOld) $
        Left $ FileChanged feFile
      ((before <> newLines feNew) <>) <$> splice feEnd rest' es

    newLines = map (\(c, le) -> (c, if T.null le then "" else eol)) . textLines . T.replace "\r\n" "\n"

    -- Every line but the last has a line ending; the last has one if the original last line did.
    fixEndings xs = zipWith fix [1 :: Int ..] xs
      where
        n = length xs
        fix i (c, le)
          | i == n && endsWithoutNewline = (c, "")
          | T.null le                    = (c, eol)
          | otherwise                    = (c, le)

-- | Apply edits to some files, safely:
--
-- 1. read each file afresh, and apply its edits to that text, failing if the edited lines have changed
-- 2. call the given check function, which should re-read the journal with the new texts in place of those files
--    (keyed by canonical path, with \n line endings and no byte order mark, as the reader expects),
--    and check the result; failing if it returns an error
-- 3. check that no file has changed since step 1
-- 4. write the files, in place, and return the check's result, and how to undo the edits.
--
-- If any step fails, no file is written. But a write by another program between steps 3 and 4,
-- or a failure while writing one of several files, can't be prevented.
-- Files must be UTF-8 text; their line endings and any byte order mark are kept.
applyFileEdits :: (M.Map FilePath Text -> IO (Either EditError a)) -> [FileEdit] -> IO (Either EditError (a, Undo))
applyFileEdits = applyFileEditsIf M.empty

-- | How to undo some edits made by 'applyFileEdits':
-- for each edited file, an edit restoring the lines that were changed, and a hash of the file's bytes just after the edits.
newtype Undo = Undo [(FileEdit, Int)]
  deriving (Eq, Show)

-- | The files an undo would change.
undoFiles :: Undo -> [FilePath]
undoFiles (Undo us) = [feFile e | (e, _) <- us]

-- | Undo some edits, as 'applyFileEdits' does (with the same check), if their files are still exactly as the edits left them;
-- failing with 'FileChanged' otherwise. Returns the check's result, and how to redo the edits.
undoFileEdits :: (M.Map FilePath Text -> IO (Either EditError a)) -> Undo -> IO (Either EditError (a, Undo))
undoFileEdits check (Undo us) = applyFileEditsIf (M.fromList [(feFile e, h) | (e, h) <- us]) check (map fst us)

-- | Apply edits as 'applyFileEdits' does, if the files with a hash here still have it.
-- The hashes are keyed by canonical path.
applyFileEditsIf :: M.Map FilePath Int -> (M.Map FilePath Text -> IO (Either EditError a)) -> [FileEdit] -> IO (Either EditError (a, Undo))
applyFileEditsIf hashes check edits = runExceptT $ do
  editsbyfile <- M.toList . M.fromListWith (flip (<>)) <$>
    forM edits (\e -> do cf <- tryIO (feFile e) $ canonicalizePath (feFile e); return (cf, [e]))
  files <- forM editsbyfile $ \(f, es) -> do
    bytes <- tryIO f $ B.readFile f
    when (maybe False (/= hash bytes) $ M.lookup f hashes) $ throwError $ FileChanged f
    txt <- liftEither $ either (const $ Left $ CantEditFile f "it is not UTF-8 text") Right $ TE.decodeUtf8' bytes
    newtxt <- liftEither $ applyEditsToText es txt
    return (f, bytes, txt, es, newtxt)
  a <- ExceptT $ check $
    M.fromList [(f, T.replace "\r\n" "\n" $ fromMaybe t $ T.stripPrefix "\xFEFF" t) | (f, _, _, _, t) <- files]
  forM_ files $ \(f, bytes, _, _, _) -> do
    bytes' <- tryIO f $ B.readFile f
    when (bytes' /= bytes) $ throwError $ FileChanged f
  undo <- forM files $ \(f, _, txt, es, newtxt) -> do
    let newbytes = TE.encodeUtf8 newtxt
    tryIO f $ B.writeFile f newbytes
    return (reverseEdit f es txt newtxt, hash newbytes)
  return (a, Undo undo)
  where
    tryIO :: FilePath -> IO b -> ExceptT EditError IO b
    tryIO f act = ExceptT $ either (\ex -> Left $ CantEditFile f $ show (ex :: IOException)) Right <$> try act

-- | An edit of a file's edited text that restores its original text: it replaces the span of lines
-- from the first edited line to the end of the last edited one with the original lines there.
-- (One edit for the whole span, since reversing each edit separately can give edits starting at the same line.)
-- The texts are as in the file, with any byte order mark.
reverseEdit :: FilePath -> [FileEdit] -> Text -> Text -> FileEdit
reverseEdit f es old new = FileEdit f lo newhi (slice lo newhi newls) (slice lo oldhi oldls)
  where
    oldls = textLines $ dropBom old
    newls = textLines $ dropBom new
    lo    = fromMaybe 1 $ minimumMay $ map feStart es
    oldhi = foldr (max . feEnd) lo es
    -- lines outside the span are unchanged, so the span's length changed as much as the file's
    newhi = oldhi + length newls - length oldls
    -- lines lo up to hi, as an edit's text
    slice lo' hi = linesText . take (hi - lo') . drop (lo' - 1)
    dropBom t = fromMaybe t $ T.stripPrefix "\xFEFF" t

-- | An edit of this transaction's entry in its journal file, which initially changes nothing
-- (its feNew is its current text, as read; set feNew to change it).
-- Fails if the transaction has no entry of its own in a journal file,
-- eg because it was generated by a periodic transaction rule, or read from a CSV file.
transactionEdit :: Journal -> Transaction -> Either EditError FileEdit
transactionEdit Journal{jitems, jfiles} Transaction{tsourcepos=(start@(SourcePos f l _), SourcePos _ l2 c2), ttags}
  | notfromfile || JITransaction start `notElem` jitems = Left $ CantEdit reason
  | otherwise = case find ((== f) . jfpath) jfiles of
      Nothing                  -> Left $ CantEdit $ "the text of " <> f <> " is not available"
      Just JournalFile{jftext} -> Right $ FileEdit f firstline endline old old
        where old = renderLines $ take (endline - firstline) $ drop (firstline - 1) $ textLines jftext
  where
    firstline = unPos l
    -- the end position is usually at the start of the next line, unless the entry ends the file without a newline
    endline = if unPos c2 == 1 then unPos l2 else unPos l2 + 1
    -- read from standard input, or constructed in code
    notfromfile = f `elem` ["", "-"]
    reason
      | generatedTransactionTagName `elem` map fst ttags = "this transaction was generated by a periodic transaction rule, so it has no entry to edit"
      | notfromfile = "this transaction was not read from a file, so it can't be edited"
      | otherwise = "this transaction was read from " <> f <> ", which is not a journal file, so it can't be edited"

-- | Set the status mark of a transaction entry (its text, as in a journal file), changing only its first line,
-- and that as little as possible. Posting status marks are not changed.
entrySetStatus :: Status -> Text -> Either EditError Text
entrySetStatus st txt = case T.uncons txt of
  Just (c, _) | isDigit c -> Right $ newfirstline <> rest
  _                       -> Left $ CantEdit "this is not a transaction entry"
  where
    (firstline, rest)  = T.break (== '\n') txt
    (date, afterdate)  = T.break isSpace firstline
    (spaces, afterspaces) = T.span (`elem` [' ', '\t']) afterdate
    -- the rest of the line after any mark, and one space after that
    body = case T.uncons afterspaces of
      Just (m, r) | m `elem` ['*', '!'] -> fromMaybe r $ T.stripPrefix " " r
      _                                 -> afterspaces
    mark = case st of
      Cleared  -> Just "*"
      Pending  -> Just "!"
      Unmarked -> Nothing
    newfirstline = case mark of
      Nothing | T.null body -> date
              | otherwise   -> date <> spaces <> body
      Just m  | T.null body -> date <> " " <> m
              | otherwise   -> date <> spaces <> m <> " " <> body

tests_Hledger_Write_Edit :: TestTree
tests_Hledger_Write_Edit = testGroup "Write.Edit" [
   testGroup "applyEditsToText" [
     testCase "replace" $ apply [ed 2 3 "b\n" "B\n"] "a\nb\nc\n" @?= Right "a\nB\nc\n"
    ,testCase "replace with more lines" $ apply [ed 2 3 "b\n" "B\nBB\n"] "a\nb\nc\n" @?= Right "a\nB\nBB\nc\n"
    ,testCase "delete" $ apply [ed 1 3 "a\nb\n" ""] "a\nb\nc\n" @?= Right "c\n"
    ,testCase "delete all" $ apply [ed 1 2 "a\n" ""] "a\n" @?= Right ""
    ,testCase "insert" $ apply [ed 2 2 "" "x\n"] "a\nb\n" @?= Right "a\nx\nb\n"
    ,testCase "append" $ apply [ed 3 3 "" "x\n"] "a\nb\n" @?= Right "a\nb\nx\n"
    ,testCase "into an empty file" $ apply [ed 1 1 "" "x\n"] "" @?= Right "x\n"
    ,testCase "several edits, given in any order" $
        apply [ed 4 5 "d\n" "D\n", ed 1 2 "a\n" "A\n", ed 3 3 "" "x\n"] "a\nb\nc\nd\n" @?= Right "A\nb\nx\nc\nD\n"
    ,testCase "a replace followed by an insert at its end" $
        apply [ed 1 2 "a\n" "A\n", ed 2 2 "" "x\n"] "a\nb\n" @?= Right "A\nx\nb\n"
    ,testCase "changed text" $ apply [ed 2 3 "b\n" "B\n"] "a\nX\nc\n" @?= Left (FileChanged "f")
    ,testCase "overlapping edits" $
        apply [ed 1 3 "a\nb\n" "", ed 2 3 "b\n" ""] "a\nb\nc\n" @?= Left (BadEdit "f" 2 "this edit overlaps another")
    ,testCase "two inserts at one line" $
        either (const True) (const False) (apply [ed 1 1 "" "x\n", ed 1 1 "" "y\n"] "a\n") @? "should fail"
    ,testCase "range outside the file" $
        either (const True) (const False) (apply [ed 3 4 "" ""] "a\n") @? "should fail"
    ,testCase "CRLF line endings are kept, and used for new lines" $
        apply [ed 2 3 "b\n" "B\nBB\n"] "a\r\nb\r\nc\r\n" @?= Right "a\r\nB\r\nBB\r\nc\r\n"
    ,testCase "no final newline, last line edited" $ apply [ed 2 3 "b" "B\n"] "a\nb" @?= Right "a\nB"
    ,testCase "no final newline, appending" $ apply [ed 3 3 "" "x\n"] "a\nb" @?= Right "a\nb\nx"
    ,testCase "no final newline, earlier line edited" $ apply [ed 1 2 "a\n" "A\n"] "a\nb" @?= Right "A\nb"
    ,testCase "a byte order mark is kept" $ apply [ed 1 2 "a\n" "A\n"] "\xFEFF\&a\n" @?= Right "\xFEFF\&A\n"
    ,testCase "non-ASCII text" $ apply [ed 1 2 "€ ü\n" "日本\n"] "€ ü\nb\n" @?= Right "日本\nb\n"
    ]
  ,testGroup "applyFileEdits" [
     testCase "writes the edited file" $ withTempFile "a\nb\n" $ \f -> do
        r <- applyFst okcheck [FileEdit f 2 3 "b\n" "B\n"]
        r @?= Right ()
        B.readFile f >>= (@?= "a\nB\n")
    ,testCase "gives the check the new text, normalised" $ withTempFile "\xEF\xBB\xBF\&a\r\nb\r\n" $ \f -> do
        r <- applyFst (return . Right . M.elems) [FileEdit f 2 3 "b\n" "B\n"]
        r @?= Right ["a\nB\n"]
        B.readFile f >>= (@?= "\xEF\xBB\xBF\&a\r\nB\r\n")
    ,testCase "writes nothing if the check fails" $ withTempFile "a\nb\n" $ \f -> do
        r <- applyFst (const $ return $ Left $ JournalWouldBreak "bad") [FileEdit f 2 3 "b\n" "B\n"]
        r @?= (Left (JournalWouldBreak "bad") :: Either EditError ())
        B.readFile f >>= (@?= "a\nb\n")
    ,testCase "writes nothing if the file changes during the check" $ withTempFile "a\nb\n" $ \f -> do
        r <- applyFst (\_ -> B.writeFile f "a\nb\nc\n" >> return (Right ())) [FileEdit f 2 3 "b\n" "B\n"]
        r @?= Left (FileChanged f)
        B.readFile f >>= (@?= "a\nb\nc\n")
    ,testCase "refuses a file that isn't UTF-8" $ withTempFile "a\n\xff\n" $ \f -> do
        r <- applyFst okcheck [FileEdit f 1 2 "a\n" "A\n"]
        r @?= Left (CantEditFile f "it is not UTF-8 text")
    ,testCase "undo restores the file exactly, and redo redoes" $ withTempFile "\xEF\xBB\xBF\&a\r\nb\r\nc" $ \f -> do
        let original = "\xEF\xBB\xBF\&a\r\nb\r\nc"
            edited   = "\xEF\xBB\xBF\&b\r\nC\r\nCC"
        Right ((), u) <- applyFileEdits okcheck [FileEdit f 1 2 "a\n" "", FileEdit f 3 4 "c" "C\nCC\n"]
        B.readFile f >>= (@?= edited)
        undoFiles u @?= [f]
        Right ((), r) <- undoFileEdits okcheck u
        B.readFile f >>= (@?= original)
        Right ((), _) <- undoFileEdits okcheck r
        B.readFile f >>= (@?= edited)
    ,testCase "undo is refused if the file has changed since" $ withTempFile "a\nb\n" $ \f -> do
        Right ((), u) <- applyFileEdits okcheck [FileEdit f 2 3 "b\n" "B\n"]
        B.appendFile f "c\n"
        r <- fmap fst <$> undoFileEdits okcheck u
        r @?= Left (FileChanged f)
        B.readFile f >>= (@?= "a\nB\nc\n")
    ]
  ,testGroup "reverseEdit restores the text" [testCase name $ roundtrip es t | (name, es, t) <- [
       ("replace",                      [ed 2 3 "b\n" "B\n"],                        "a\nb\nc\n")
      ,("replace with more lines",      [ed 2 3 "b\n" "B\nBB\n"],                    "a\nb\nc\n")
      ,("delete all",                   [ed 1 2 "a\n" ""],                            "a\n")
      ,("insert",                       [ed 2 2 "" "x\n"],                            "a\nb\n")
      ,("into an empty file",           [ed 1 1 "" "x\n"],                            "")
      ,("several edits",                [ed 4 5 "d\n" "D\n", ed 1 2 "a\n" "A\n", ed 3 3 "" "x\n"], "a\nb\nc\nd\n")
      ,("a replace and an insert at its end", [ed 1 2 "a\n" "", ed 2 2 "" "x\n"],      "a\nb\n")
      ,("CRLF line endings",            [ed 2 3 "b\n" "B\nBB\n"],                    "a\r\nb\r\nc\r\n")
      ,("no final newline, last line edited", [ed 2 3 "b" "B\n"],                   "a\nb")
      ,("no final newline, appending",  [ed 3 3 "" "x\n"],                            "a\nb")
      ,("a byte order mark",            [ed 1 2 "a\n" "A\nB\n"],                     "\xFEFF\&a\n")
      ]]
  ,testGroup "entrySetStatus" [
     testCase "mark" $ setst Cleared "2024-01-01 desc\n    a  1\n" @?= Right "2024-01-01 * desc\n    a  1\n"
    ,testCase "mark pending" $ setst Pending "2024-01-01 desc\n" @?= Right "2024-01-01 ! desc\n"
    ,testCase "unmark" $ setst Unmarked "2024-01-01 * desc\n" @?= Right "2024-01-01 desc\n"
    ,testCase "unmark pending" $ setst Unmarked "2024-01-01 ! desc\n" @?= Right "2024-01-01 desc\n"
    ,testCase "cleared to pending" $ setst Pending "2024-01-01 * desc\n" @?= Right "2024-01-01 ! desc\n"
    ,testCase "pending to cleared" $ setst Cleared "2024-01-01 ! desc\n" @?= Right "2024-01-01 * desc\n"
    ,testCase "unchanged" $ setst Cleared "2024-01-01 * desc\n" @?= Right "2024-01-01 * desc\n"
    ,testCase "unmarked, unchanged" $ setst Unmarked "2024-01-01 desc\n" @?= Right "2024-01-01 desc\n"
    ,testCase "code" $ setst Cleared "2024-01-01 (123) desc\n" @?= Right "2024-01-01 * (123) desc\n"
    ,testCase "secondary date" $ setst Cleared "2024-01-01=2024-01-05 desc\n" @?= Right "2024-01-01=2024-01-05 * desc\n"
    ,testCase "comment, no description" $ setst Pending "2024-01-01  ; c\n" @?= Right "2024-01-01  ! ; c\n"
    ,testCase "bare date" $ setst Cleared "2024-01-01\n    a  1\n" @?= Right "2024-01-01 *\n    a  1\n"
    ,testCase "bare date, unmark" $ setst Unmarked "2024-01-01 *\n" @?= Right "2024-01-01\n"
    ,testCase "wider spacing is kept" $ setst Cleared "2024-01-01\t  desc\n" @?= Right "2024-01-01\t  * desc\n"
    ,testCase "spacing after the mark is kept" $ setst Pending "2024-01-01 *   desc\n" @?= Right "2024-01-01 !   desc\n"
    ,testCase "posting marks are not changed" $ setst Unmarked "2024-01-01 * d\n    * a  1\n" @?= Right "2024-01-01 d\n    * a  1\n"
    ,testCase "no final newline" $ setst Cleared "2024-01-01 d" @?= Right "2024-01-01 * d"
    ,testCase "not an entry" $ setst Cleared "account a\n" @?= Left (CantEdit "this is not a transaction entry")
    ]
  ]
  where
    setst = entrySetStatus
    ed = FileEdit "f"
    apply = applyEditsToText
    okcheck = const $ return $ Right ()
    applyFst c es = fmap fst <$> applyFileEdits c es
    -- applying the edits, then their reverse edit, gives the original text
    roundtrip es t = case apply es t of
      Right t' -> apply [reverseEdit "f" es t t'] t' @?= Right t
      Left e   -> assertFailure $ show e
    -- run a test with a temporary file containing these bytes, passing its canonical path
    withTempFile :: B.ByteString -> (FilePath -> IO ()) -> IO ()
    withTempFile bytes act = withSystemTempDirectory "hledger-edit-test" $ \d -> do
      let f = d </> "f.journal"
      B.writeFile f bytes
      canonicalizePath f >>= act
