{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE QuasiQuotes #-}
{-# LANGUAGE ScopedTypeVariables #-}

module Hledger.Web.Handler.AddR
  ( getAddR
  , postAddR
  , putAddR
  ) where

import Data.Aeson.Types (Result(..))
import Data.Char (isDigit, isSpace)
import Data.List (dropWhileEnd, intersperse)
import Data.Text qualified as T
import Network.HTTP.Types.Status (status400)
import Text.Blaze.Html (preEscapedToHtml)
import Yesod

import Hledger
import Hledger.Cli (CliOpts(..))
import Hledger.Cli.Commands.Add (appendToJournalFileOrStdout, journalFileTextAfterAppends)
import Hledger.Cli.Commands.Print (layoutFromRawOpts)
import Hledger.Web.Import
import Hledger.Web.WebOptions (WebOpts(..))
import Hledger.Web.Widget.AddForm (addForm)

-- | Replace newlines with spaces in the transaction fields which are written
-- to the journal file verbatim: the description, the code, and the posting
-- account names. A newline in one of these would split the rendered entry
-- across lines, letting arbitrary journal directives (eg an include) be
-- written into the file. The journal format can't represent a newline in
-- these fields anyway - their parsers stop at end of line - and the CSV
-- reader collapses them likewise, so nothing that could round trip is lost.
-- Comments are left alone: they are rendered as one ";" line per line, so
-- newlines in them are safe. Except for the preceding comment, which is
-- written as is: there, any line which isn't a comment is made one.
-- (Amounts' text, like commodity symbols and lot labels, is not handled here;
-- 'isOneEntry' catches any newline that remains.)
transactionCollapseNewlines :: Transaction -> Transaction
transactionCollapseNewlines t = t
  { tprecedingcomment = T.unlines . map commentline . T.lines $ tprecedingcomment t
  , tdescription = collapse $ tdescription t
  , tcode        = collapse $ tcode t
  , tpostings    = map collapseacct $ tpostings t
  }
  where
    collapse = T.map (\c -> if c == '\n' || c == '\r' then ' ' else c)
    commentline l
      | isBlankOrCommentLine l = l
      | otherwise              = "; " <> l
    -- Account names are also normalised to single spaces, since two spaces
    -- would end the account name when the entry is read back.
    collapseacct p = p{paccount = T.unwords . T.words $ paccount p}

-- | Is this line of journal text blank, or a comment line ?
isBlankOrCommentLine :: Text -> Bool
isBlankOrCommentLine = maybe True (isLineCommentStart . fst) . T.uncons . T.stripStart

-- | Is this journal text just one transaction entry, optionally preceded by comment lines ?
-- Ie, is there one line beginning with a date, with only indented lines after it ?
-- Directives and other entries can't be indented, so this ensures that the text
-- of a submitted transaction contains none of those, whichever field they were in.
isOneEntry :: Text -> Bool
isOneEntry txt =
  case dropWhile isBlankOrCommentLine $ dropWhileEnd isblank $ T.lines txt of
    l:ls -> startswith isDigit l && all (\x -> startswith isSpace x && not (isblank x)) ls
    []   -> False
  where
    isblank = T.all isSpace
    startswith f = maybe False (f . fst) . T.uncons

getAddR :: Handler ()
getAddR = do
  checkServerSideUiEnabled
  postAddR

postAddR :: Handler ()
postAddR = do
  checkServerSideUiEnabled
  VD{j, today} <- getViewData
  require AddPermission

  ((res, view), enctype) <- runFormPost $ addForm j today
  case res of
    FormSuccess (t,f) -> do
      let t' = txnTieKnot $ transactionCollapseNewlines t
      appendTransactionChecked f (showTransaction t') >>= \case
        Left e -> showErrors [T.pack e] >> showForm view enctype
        Right () -> do
          setMessageI (HMsg "Transaction added.")
          redirect JournalR
    FormMissing -> showForm view enctype
    FormFailure errs -> showErrors errs >> showForm view enctype
  where
    -- Escape each error, then join the lines with <br>. An unbalanced
    -- transaction's error embeds an excerpt of the submitted entry (account
    -- names, amounts), so it must be escaped; only the <br> we insert is
    -- raw. (Cf EditR, which uses toHtml.)
    showErrors = mapM_ (setMessage . mconcat . intersperse (preEscapedToHtml ("<br>" :: T.Text)) . map toHtml . T.lines)
    showForm view enctype =
      sendResponse =<< defaultLayout [whamlet|
        <h2>Add transaction
        <div .row.add-page>
          <form#addform.form.col-xs-12.col-sm-11 method=post enctype=#{enctype}>
            ^{view}
      |]

-- Add a single new transaction, send as JSON via PUT, to the journal.
-- The web form handler above should probably use PUT as well.
-- If the journal would not be readable with it added (see 'appendTransactionChecked'),
-- the error is returned with status 400 and the journal is not changed (#2864, #2869).
putAddR :: Handler RepJson
putAddR = do
  VD{jfull, opts} <- getViewData
  require AddPermission

  (r :: Result Transaction) <- parseCheckJsonBody
  case r of
    Error err -> sendStatusJSON status400 ("could not parse json: " ++ err ::String)
    Success t -> do
      let showtxn = showTransactionWithLayout (layoutFromRawOpts $ rawopts_ $ cliopts_ opts)
      appendTransactionChecked (journalFilePath jfull) (showtxn $ transactionCollapseNewlines t) >>= \case
        Left err -> sendStatusJSON status400 err
        Right () -> sendResponseCreated TransactionsR

-- | Append a transaction, rendered as journal text, to one of the journal's files,
-- if the journal would still be readable with it added: checked as the next read
-- would check it, with the server's options (see 'checkedJournalWrite').
-- Otherwise write nothing and return the error message.
-- Text which is more than one transaction entry (see 'isOneEntry') is refused before
-- that check, since just reading an injected include directive could reveal part of
-- the included file, in the error message.
appendTransactionChecked :: FilePath -> Text -> Handler (Either String ())
appendTransactionChecked f txt
  | not $ isOneEntry txt = pure $ Left "this transaction can't be written as a single journal entry; is there a newline in one of its fields ?"
  | otherwise = do
      newtxt <- liftIO $ journalFileTextAfterAppends f [txt]
      checkedJournalWrite f newtxt (appendToJournalFileOrStdout f txt)
