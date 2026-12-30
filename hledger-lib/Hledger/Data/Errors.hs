{-|
Helpers for making error messages.
-}

{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}

module Hledger.Data.Errors (
  decorateExcerpt,
  makeAccountTagErrorExcerpt,
  makeCommodityTagErrorExcerpt,
  makePriceDirectiveErrorExcerpt,
  makeTransactionErrorExcerpt,
  makePostingErrorExcerpt,
  makePostingAccountErrorExcerpt,
  makeBalanceAssertionErrorExcerpt,
  postingSourceLine,
  transactionAsWritten,
  writtenPostings,
  isGeneratedPosting,
)
where

import Data.Function ((&))
import Data.Maybe
import Data.Text (Text)
import Data.Text qualified as T
import Safe (atMay, headMay)

import Hledger.Data.Amount (showPriceDirective)
import Hledger.Data.Posting (generatedPostingTagName, isVirtual, lotsplitPostingTagName, originalPosting, postingHasTag)
import Hledger.Data.Transaction (showTransaction)
import Hledger.Data.Types
import Hledger.Utils


-- | Given an account name and its account directive, and a problem tag within the latter:
-- render it as a megaparsec-style excerpt, showing the original line number and
-- marked column or region.
-- Returns the file path, line number, column(s) if known,
-- and the rendered excerpt, or as much of these as is possible.
-- The returned columns will be accurate for the rendered error message but not for the original journal data.
makeAccountTagErrorExcerpt :: (AccountName, AccountDeclarationInfo) -> TagName -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
makeAccountTagErrorExcerpt (a, adi) _t = (f, l, merrcols, ex)
  -- XXX findtxnerrorcolumns is awkward, I don't think this is the final form
  where
    SourcePos f pos _ = adisourcepos adi
    l = unPos pos
    txt   = showAccountDirective (a, adi) & textChomp & (<>"\n")
    ex = decorateExcerpt l merrcols txt
    -- Calculate columns which will help highlight the region in the excerpt
    -- (but won't exactly match the real data, so won't be shown in the main error line)
    merrcols = Nothing
      -- don't bother for now
      -- Just (col, Just col2)
      -- where
      --   col  = undefined -- T.length (showTransactionLineFirstPart t') + 2
      --   col2 = undefined -- col + T.length tagname - 1      

showAccountDirective (a, AccountDeclarationInfo{..}) =
  showDirectiveWithComment ("account " <> a) "    ; " adicomment

-- | Given a commodity and a problem tag within it:
-- render it as a megaparsec-style excerpt, showing the original line number.
-- Returns the file path, line number, column(s) if known, and the rendered excerpt.
makeCommodityTagErrorExcerpt :: Commodity -> TagName -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
makeCommodityTagErrorExcerpt comm _t = (f, l, merrcols, ex)
  where
    SourcePos f pos _ = csourcepos comm
    l = unPos pos
    txt = showCommodityDirective comm & textChomp & (<>"\n")
    ex = decorateExcerpt l merrcols txt
    merrcols = Nothing

showCommodityDirective :: Commodity -> Text
showCommodityDirective Commodity{..} =
  showDirectiveWithComment ("commodity " <> csymbol) "  ; " ccomment

-- | Render a directive's first line with its comment:
-- the comment's first line (if not empty) after the given separator on the same line,
-- and any further comment lines indented below it.
showDirectiveWithComment :: Text -> Text -> Text -> Text
showDirectiveWithComment directive sep comment =
  case T.lines comment of
    []     -> directive
    (l:ls) -> T.intercalate "\n" $
      (if T.null l then directive else directive <> sep <> l) : map ("    ; " <>) ls

-- | Decorate a data excerpt with megaparsec-style left margin, line number,
-- and marker/underline for the column(s) if known, for inclusion in an error message.
decorateExcerpt :: Int -> Maybe (Int, Maybe Int) -> Text -> Text
decorateExcerpt l = decorateExcerptAt l 0 0

-- | Like decorateExcerpt, but put the line number and the marker beside and below
-- the excerpt lines with these 0-based indexes, rather than the first.
decorateExcerptAt :: Int -> Int -> Int -> Maybe (Int, Maybe Int) -> Text -> Text
decorateExcerptAt l numbered marked mcols txt = T.unlines $ concat
  [ ((if i == numbered then numberedmargin else margin) <> line) : [marker | i == marked, Just marker <- [mmarker]]
  | (i, line) <- zip [0..] $ T.lines txt ]
  where
    numberedmargin = T.pack (show l) <> " | "
    margin = T.replicate (T.length numberedmargin - 2) " " <> "| "
    mmarker = do
      (col, mendcol) <- mcols
      Just $ margin <> T.replicate (col-1) " " <> T.replicate (fromMaybe col mendcol - col + 1) "^"

-- | Given a problem price directive,
-- and maybe a function to calculate the error region's column(s) in its rendered text:
-- generate a megaparsec-style error message with highlighted excerpt.
-- Returns the source file path, line number, column(s) if known, and the rendered excerpt,
-- or as much of these as possible.
-- Columns will be accurate for the rendered error message, not for the original journal entry.
makePriceDirectiveErrorExcerpt :: PriceDirective -> Maybe (PriceDirective -> Text -> Maybe (Int, Maybe Int)) -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
makePriceDirectiveErrorExcerpt pd mfinderrorcolumns = (file, line, merrcols, excerpt)
  where
    SourcePos file pos _ = pdsourcepos pd
    line = unPos pos
    pdtxt = showPriceDirective pd
    merrcols = mfinderrorcolumns >>= \finderrorcolumns -> finderrorcolumns pd pdtxt
    excerpt = decorateExcerpt line merrcols $ pdtxt <> "\n"

-- | Given a problem transaction and a function calculating the best
-- column(s) for marking the error region:
-- render it as a megaparsec-style excerpt, showing the original line number
-- on the transaction line, and a column(s) marker.
-- Returns the file path, line number, column(s) if known,
-- and the rendered excerpt, or as much of these as is possible.
-- The returned columns will be accurate for the rendered error message but not for the original journal data.
makeTransactionErrorExcerpt :: Transaction -> (Transaction -> Maybe (Int, Maybe Int)) -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
makeTransactionErrorExcerpt t finderrcols = (f, l, mcols, decorateExcerpt l mcols $ showTransactionForExcerpt t)
  where
    (f, l) = transactionSourceLine t
    mcols = finderrcols t

-- | Render a transaction for an error excerpt: without its preceding comment lines
-- (which are not part of the entry, and would shift the line numbering), chomped and newline-terminated.
showTransactionForExcerpt :: Transaction -> Text
showTransactionForExcerpt t = showTransaction t{tprecedingcomment=""} & textChomp & (<>"\n")

-- | Given a transaction, the 0-based index of a problem posting within it,
-- and a function calculating the best column(s) for marking the error region
-- (from the posting as written, and its line in the excerpt):
-- render the transaction, as written, as a megaparsec-style excerpt,
-- showing the original line number on the problem posting's line, and a column(s) marker.
-- Returns the file path, line number, column(s) if known, and the rendered excerpt.
-- The returned columns will be accurate for the rendered error message but not for the original journal data.
--
-- "As written" means without inferred amounts or generated postings (see transactionAsWritten).
-- But if the problem posting is itself a generated one, it is included and marked,
-- and the line number is the transaction's, shown on its first line.
makePostingErrorExcerpt :: Transaction -> Int -> (Posting -> Text -> Maybe (Int, Maybe Int)) -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
makePostingErrorExcerpt t i = postingErrorExcerpt t i (map originalPosting before, map originalPosting rest)
  where (before, rest) = writtenPostingsSplitAt i t

-- | Make an excerpt for the posting at this 0-based index in a transaction, as described above,
-- showing the given postings: those before the problem posting, and it and those after it.
postingErrorExcerpt :: Transaction -> Int -> ([Posting], [Posting]) -> (Posting -> Text -> Maybe (Int, Maybe Int)) -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
postingErrorExcerpt t i (before, rest) finderrcols = (f, l, mcols, decorateExcerptAt l numbered n mcols txt)
  where
    (f, l) = postingSourceLine t i
    render ps = showTransactionForExcerpt t{tpostings = ps}
    txt = render $ before <> rest
    n = length $ T.lines $ render before  -- the problem posting's line in the excerpt
    -- if the posting has no line of its own (eg it was generated), l is the transaction's line, so number that
    numbered = if l == snd (transactionSourceLine t) then 0 else n
    mcols = do
      p <- headMay rest
      errline <- T.lines txt `atMay` n
      finderrcols p errline

-- | Like makePostingErrorExcerpt, marking the posting's account name.
makePostingAccountErrorExcerpt :: Transaction -> Int -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
makePostingAccountErrorExcerpt t i = makePostingErrorExcerpt t i $ \p _ -> Just $ postingAccountColumns p

-- | The start and end columns of a posting's account name (without any brackets), when rendered by showTransaction.
postingAccountColumns :: Posting -> (Int, Maybe Int)
postingAccountColumns p = (col, Just $ col + T.length (paccount p) - 1)
  where col = if isVirtual p then 6 else 5

-- | Like makePostingErrorExcerpt, marking the posting's balance assertion.
-- But this shows the transaction as processed, with inferred amounts and generated postings,
-- since those affect the calculated balance and can be the reason for the failure.
makeBalanceAssertionErrorExcerpt :: Transaction -> Int -> (FilePath, Int, Maybe (Int, Maybe Int), Text)
makeBalanceAssertionErrorExcerpt t i = postingErrorExcerpt t i (splitAt i $ tpostings t) $ \_ errline ->
  -- the assertion begins at the last = or == or =* or ==*
  case T.dropWhileEnd (/= '=') errline of
    "" -> Nothing
    s  -> Just (T.length (T.dropWhileEnd (`elem` ['=','*']) s) + 1, Just $ T.length errline)

-- | The file and line number where a transaction begins.
transactionSourceLine :: Transaction -> (FilePath, Int)
transactionSourceLine t = (f, unPos l)
  where SourcePos f l _ = fst $ tsourcepos t

-- | The file and line number of the posting at this 0-based index in a transaction.
-- (We don't save this when parsing, but it can be calculated: as written,
-- each posting takes one line, plus one for each following comment line.)
-- For a posting which was generated, not written, it's the transaction's line.
postingSourceLine :: Transaction -> Int -> (FilePath, Int)
postingSourceLine t i = (f, if any isGeneratedPosting (headMay rest) then tl else clampToTransactionLines t l)
  where
    (f, tl) = transactionSourceLine t
    (before, rest) = writtenPostingsSplitAt i t
    l = tl + 1 + commentLines (tcomment t) + sum [1 + commentLines (pcomment p) | p <- before]
    -- the lines used by a comment, below the line it begins on
    commentLines c = max 0 (length (T.lines c) - 1)

-- | Clamp a calculated error line number to this transaction's source line
-- range. Calculated posting line numbers count the lines of the rendered
-- entry, which can have more lines than the source region that produced it
-- (notably with CSV, where a one-line record can produce a many-line entry);
-- don't let them point beyond the entry's recorded source lines.
clampToTransactionLines :: Transaction -> Int -> Int
clampToTransactionLines t = max startline . min lastline
  where
    (SourcePos _ l1 _, SourcePos _ l2 c2) = tsourcepos t
    startline = unPos l1
    -- the end position is usually the start of the line after the entry
    lastline  = max startline $ unPos l2 - if unPos c2 == 1 then 1 else 0

-- | Revert a transaction to (approximately) the form the user wrote, for
-- error display: postings are reverted to their original parse-time form,
-- a posting split across lots appears once, and generated postings are dropped.
-- This keeps error excerpts looking like the journal file rather than the processed in-memory entry (#2686).
transactionAsWritten :: Transaction -> Transaction
transactionAsWritten t = t{tpostings = map originalPosting $ writtenPostings t}

-- | A transaction's postings which correspond to the ones written: not generated postings,
-- and of the fragments of a posting split across lots, only the first.
writtenPostings :: Transaction -> [Posting]
writtenPostings t = [p | (p, False) <- zip ps (laterLotSplitFragments ps), not $ isGeneratedPosting p]
  where ps = tpostings t

-- | Divide a transaction's written postings at the one with this 0-based index in the transaction:
-- the ones before it, and it and the ones after it.
-- It is included even if it is a generated posting; and if it is a later fragment
-- of a posting split across lots, the first fragment takes its place.
writtenPostingsSplitAt :: Int -> Transaction -> ([Posting], [Posting])
writtenPostingsSplitAt i t = (written before, map fst (take 1 rest) <> written (drop 1 rest))
  where
    ps = zip (tpostings t) (laterLotSplitFragments $ tpostings t)
    (before, rest) = splitAt (i - length laterfragments) ps
    laterfragments = takeWhile snd $ reverse $ take (i+1) ps
    written qs = [p | (p, False) <- qs, not $ isGeneratedPosting p]

-- | For each posting, is it a later fragment of a posting split across lots ?
-- Fragments of the same written posting are adjacent, tagged 'lotsplitPostingTagName',
-- and share their original posting (as in 'journalCollapseLotDetail').
laterLotSplitFragments :: [Posting] -> [Bool]
laterLotSplitFragments ps = zipWith sibling (Nothing : map Just ps) ps
  where
    sibling (Just prev) p = isFragment prev && isFragment p && poriginal prev == poriginal p
    sibling Nothing _     = False
    isFragment = postingHasTag lotsplitPostingTagName

-- | True if this posting was generated by processing (has the _generated-posting tag).
isGeneratedPosting :: Posting -> Bool
isGeneratedPosting = postingHasTag generatedPostingTagName
