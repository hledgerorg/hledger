{-|
Lot tracking for investment accounting.

This module implements two pipeline stages (see doc\/SPEC-finalising.md):

1. Classification ('journalClassifyLotPostings'): identifies lot postings
   and tags them as acquire, dispose, transfer-from, or transfer-to.

2. Calculation ('journalCalculateLots'): walks transactions in date order,
   accumulating a map from commodities to their lots, and:

   - For acquire postings: generates lot names from cost basis and appends
     them to the account name as subaccounts.

   - For dispose postings: selects an existing lot subaccount matched by
     the posting's lot selector, using the configured reduction method
     (FIFO by default, configurable per account\/commodity via @lots:@ tag).
     If needed and if the lot selector permits it, selects multiple lots,
     splitting the posting into one per lot.
     Dispose postings with a transacted price (selling price) generate gain postings.
     Bare disposes without a price (e.g. fee deductions) get lot subaccounts but no gain.

   - For transfer postings: selects lots from the source account (like
     dispose) and recreates them under the destination account. The lot's
     cost basis is preserved through the transfer.
     Multi-lot transfers are supported (eg via @{}@ to transfer all lots).

For background, see doc\/SPEC-lots.md and doc\/PLAN-lots.md.

== Errors

User-visible errors from this module. See also Hledger.Data.Errors and doc/ERRORS.md.

journalCalculateLots:

* validateUserLabels:
  "lot id is not unique: commodity X, date D, label L"

* processAcquirePosting:
  "acquire posting has no cost basis",
  "...has multiple cost basis amounts",
  "X is lotful but this acquire posting has no cost basis or price",
  "...has no lot cost",
  "duplicate lot id: {...} for commodity X"

* processDisposePosting:
  "dispose posting has no cost basis",
  "...has no transacted price (selling price)" / "(buying price, to cover the short)",
  "...has non-negative quantity" / "non-positive quantity (a short position is covered by a positive posting)",
  "SPECID requires a lot selector",
  "lot ... has no cost basis (internal error)",
  "lot subaccount ... does not match resolved lot"

* groupIndexedTransferPostings:
  "transfer-to/from posting ... has no matching ... posting",
  "Mismatched transfer quantities for lot-tracked commodity X",
  "... posting has no lotful commodity"

* processTransferGroup:
  "transfer-from posting has no cost basis",
  "...has multiple cost basis amounts",
  "lot transfers should have no transacted price",
  "transfer-from posting has non-negative quantity",
  "transfer-to posting has no single positive X amount",
  "could not distribute transferred lots exactly (internal error)",
  "lot ... has no cost basis (internal error)",
  "lot cost basis ... does not match transfer-to cost basis"

* selectLots:
  "SPECID requires an explicit lot selector",
  "no X lots available for transfer/disposal from account Y on DATE"
  (with a hint to use a liability account for a short position),
  and on any lot error, a hint naming a later same-date entry which adds
  the commodity to an empty source account (see laterSupplyHint),
  "no lots matching {...} for commodity X in account Y on DATE",
  "lot selector is ambiguous, matches N lots in account Y",
  "Insufficient lots for commodity X in account Y"

* validateGlobalCompliance:
  "METHOD: lot(s) on other account(s) have higher priority than the lots in ACCT"

* poolWeightedAvgCost:
  "no lots with cost basis available for averaging",
  "cannot average lots with different cost commodities",
  "cannot average lots with zero total quantity"

* foldMPostings (via isUnclassifiedLotfulPosting):
  "X is declared lotful ... but this posting was not classified"
  (exempt: zero-amount lotful postings; in a liability account, notes that
  short lots can't be transferred yet)

-}

{-# LANGUAGE CPP #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NamedFieldPuns #-}

module Hledger.Data.Lots (
  journalHasLotFeatures,
  transactionHasLotfulAmounts,
  journalClassifyLotPostings,
  journalStripBalancerCopiedBases,
  transactionAutoSplitFeeOutflows,
  journalCalculateLots,
  journalCheckAcquireBasis,
  journalCheckMixedLotPostings,
  journalCheckNoLotsAccounts,
  journalCheckLotsMethodCoherence,
  journalAveragePoolTotals,
  journalAveragePoolCosts,
  journalCollapseLotDetail,
  journalTagGainPostings,
  transactionTagGainPostings,
  journalAddOrCheckGainPostings,
  isDisposePosting,
  isGainPosting,
  isSetAsideGainPosting,
  lotBaseAccount,
  lotDirectionOf,
  journalLotDirection,
  journalPostingLotAmounts,
  lotSubaccountName,
  mergeCostBasis,
  parseLotName,
  resolveReductionMethodForAccount,
  showLotName,
) where

import Control.Applicative ((<|>))
import Data.Bifunctor (first)
import Control.Monad (foldM, guard, unless, when)
import Data.List (dropWhileEnd, intercalate, mapAccumL, partition, sort, sortOn)
import Data.Ord (Down(..))
#if !MIN_VERSION_base(4,20,0)
import Data.List (foldl')
#endif
import Data.Map.Strict qualified as M
import Data.Maybe (catMaybes, fromMaybe, isJust, isNothing, listToMaybe, mapMaybe)
import Data.Set qualified as S
import Data.Text (Text)
import Data.Text qualified as T
import Data.Char (isDigit)
import Data.Decimal (DecimalRaw(..), decimalPlaces, roundTo)
import Data.Time.Calendar (Day, fromGregorianValid)
import Text.Printf (printf)

import Hledger.Data.AccountName (accountNameType, parentAccountNames, splitLotSubaccount)
import Hledger.Data.AccountType (LotDirection(..), accountTypeLotDirection, isAssetType, isEquityType, isExpenseType, isRevenueType, isLiabilityType, lotDirectionSign)
import Hledger.Data.Amount (amountSetPrecision, amountDisplayPrecision, amountInternalPrecision, defaultMaxDisplayPrecision, AmountFormat(..), mixed, mixedAmountStripCosts, amountRoundedQuantity, amountSetFullPrecisionUpTo, amountSetPrecisionMin, amountSetQuantity, amountsRaw, divideAmountAndUpdatePrecision, isNegativeAmount, maNegate, maSum, mapMixedAmount, mixedAmount, mixedAmountCost, mixedAmountCostBasis, mixedAmountIsZero, multiplyQuantities, nullmixedamt, noCostFmt, oneLineNoCostFmt, showAmountWith, showAmountsDistinctly, showMixedAmountOneLine, showMixedAmountsDistinctly)
import Hledger.Data.Errors (makeAccountTagErrorExcerpt, makeCommodityTagErrorExcerpt, isGeneratedPosting, makePostingAccountErrorExcerpt, makePostingErrorExcerpt, makeTransactionErrorExcerpt, transactionAsWritten, writtenPostings)
import Hledger.Data.Journal (accountUsesNoLotsWith, journalAccountLotsTags, journalAccountType, journalAccountUsesNoLots, journalBaseGainAccount, journalCommodityLotsMethod, journalCommodityStylesWith, journalCommodityUsesLots, journalInheritedAccountTags, journalLotfulCommodities, journalMapPostings, journalMapTransactions, journalPostings, journalTieTransactions, parseReductionMethod)
import Hledger.Data.Posting (atcostDisposalTagName, isAcquirePosting, isDisposePosting, isGainPosting, conversionPostingTagName, generatedPostingTagName, hasAmount, isReal, lotParentAssertionTagName, lotsplitPostingTagName, nullposting, originalPosting, postingAddHiddenAndMaybeVisibleTag, postingCostIsRedundant, postingRemoveHiddenAndVisibleTag, postingDate, postingHasTag, feesplitPostingTagName)
import Hledger.Data.Transaction (transactionCommodityStyles, txnTieKnot)
import Hledger.Data.Types
import Hledger.Utils (dbg5, dbg5With)

-- Types

-- | Map from commodity to (map from lot id to (map from account name to lot balance)).
-- Keyed by commodity at the top level so lots of different commodities don't clash.
-- The inner Map LotId is ordered by date then label, supporting FIFO/LIFO naturally.
-- The innermost Map AccountName allows the same lot to exist at multiple accounts
-- (eg after a partial lot transfer).
type LotState = M.Map CommoditySymbol (M.Map LotId (M.Map AccountName Amount))

-- | Resolve which reduction method to use for a posting, and where it came from.
-- Checks account-inherited tags first, then commodity tags, defaulting to FIFO.
-- Since commodity tags are propagated to ptags, we distinguish by checking the
-- commodity's own declared tags separately.
resolveReductionMethodWithSource :: Journal -> Posting -> CommoditySymbol -> (ReductionMethod, String)
resolveReductionMethodWithSource j p = resolveReductionMethodForAccount j (paccount p)

-- | Resolve which reduction method is in effect for an account and commodity,
-- and where it came from: the account's (inherited) lots: tag if any,
-- else the commodity's lots: tag value if any, else FIFO.
resolveReductionMethodForAccount :: Journal -> AccountName -> CommoditySymbol -> (ReductionMethod, String)
resolveReductionMethodForAccount j acct commodity =
  case accountLotsMethod of
    Just m  -> (m, "from account tag on " ++ T.unpack acct)
    Nothing -> case journalCommodityLotsMethod j commodity of
      Just m  -> (m, "from commodity tag on " ++ T.unpack commodity)
      Nothing -> (FIFO, "default")
  where
    -- Check account-inherited tags only (excluding commodity-propagated tags).
    accountLotsMethod =
      let acctTags = journalInheritedAccountTags j acct
      in case [v | (k, v) <- acctTags, T.toLower k == "lots"] of
           (v:_) -> parseReductionMethod v
           []    -> Nothing

-- | Check that global (*ALL) reduction methods are used coherently:
-- when any account holding a lot-tracked commodity resolves to a global
-- method, every account holding that commodity must resolve to the same
-- method. Mixing a global method with any other is rejected, because the
-- global validation (and, for AVERAGEALL, the global pool updates) only
-- make sense when every account participates. Local methods (FIFO, LIFO,
-- HIFO, SPECID, AVERAGE) may be mixed per account freely.
journalCheckLotsMethodCoherence :: Journal -> Either String Journal
journalCheckLotsMethodCoherence j = do
    mapM_ checkCommodity (M.toList holdings)
    Right j
  where
    -- The base accounts holding each lot-tracked commodity (postings with
    -- a cost basis annotation, or a lotful commodity in an account that
    -- hasn't opted out of lot tracking with lots: NONE), grouped by lot
    -- direction: long lots (asset accounts) and short lots (liability
    -- accounts) are separate pools, which may use different methods.
    holdings :: M.Map (CommoditySymbol, LotDirection) (S.Set AccountName)
    holdings = M.fromListWith S.union
      [ ((acommodity a, journalLotDirectionOrLong j acct), S.singleton acct)
      | p <- journalPostings j
      , let acct = lotBaseAccount (paccount p)
      , a <- amountsRaw (pamount p)
      , isJust (acostbasis a)
        || (journalCommodityUsesLots j (acommodity a) && not (journalAccountUsesNoLots j acct)) ]

    resolutions c accts = [ (acct, m, src)
                          | acct <- S.toList accts
                          , let (m, src) = resolveReductionMethodForAccount j acct c ]

    checkCommodity ((c, _), accts) =
      case [r | r@(_, m, _) <- rs, methodIsGlobal m] of
        [] -> Right ()
        (gacct, gmethod, gsrc):_ ->
          case [r | r@(_, m, _) <- rs, m /= gmethod] of
            []        -> Right ()
            conflicts -> Left $ errmsg c gacct gmethod gsrc conflicts
      where rs = resolutions c accts

    errmsg c gacct gmethod gsrc conflicts =
         maybe "" (\(f, l, _, ex) -> printf "%s:%d:\n%s\n" f l ex) (methodDecl gacct c)
      ++ T.unpack c ++ " uses the global method " ++ show gmethod ++ " (" ++ gsrc ++ ")"
      ++ " in " ++ T.unpack gacct ++ ",\nbut a different method elsewhere:\n"
      ++ unlines ["  " ++ T.unpack acct ++ " uses " ++ show m ++ " (" ++ src ++ ")" | (acct, m, src) <- conflicts]
      ++ "A global (*ALL) method must be used by every account holding the commodity.\n"
      ++ "Declare it once on the commodity declaration, and remove conflicting account lots: tags."

    -- The declaration providing an account's method for a commodity,
    -- rendered as an error excerpt: the nearest self-or-ancestor account
    -- declaration with a method-valued lots: tag, else the commodity's
    -- declaration. Mirrors resolveReductionMethodForAccount's precedence.
    methodDecl :: AccountName -> CommoditySymbol -> Maybe (FilePath, Int, Maybe (Int, Maybe Int), Text)
    methodDecl acct c =
      case [ (a', adi) | a' <- acct : parentAccountNames acct
                       , Just adi <- [lookup a' (jdeclaredaccounts j)]
                       , any isMethodTag (aditags adi) ] of
        ((a', adi):_) -> Just $ makeAccountTagErrorExcerpt (a', adi) "lots"
        []            -> (`makeCommodityTagErrorExcerpt` "lots") <$> M.lookup c (jdeclaredcommodities j)
      where isMethodTag (k, v) = T.toLower k == "lots" && isJust (parseReductionMethod v)

-- | The units and total cost basis of each AVERAGE or AVERAGEALL lot pool,
-- from the journal's lot postings dated before the given date (if any),
-- keyed by base account and commodity. Dividing gives the pool's running
-- average cost: acquisitions carry their acquisition cost and disposals
-- and transfers the then-current average, so the quantity-weighted sum
-- works out to the pool's average. An AVERAGE pool is one account's lots;
-- an AVERAGEALL pool is the lots in all accounts with the same lot
-- direction (long lots in asset accounts, or short lots in liability
-- accounts). Pools with no units, or with cost bases in several
-- commodities, are omitted.
-- The lot subaccount names of AVERAGE lots leave out the cost (it changes
-- as the pool is re-averaged), so this is how reports and generated
-- entries (holdings, close) find it.
journalAveragePoolTotals :: Journal -> Maybe Day -> M.Map (AccountName, CommoditySymbol) (Quantity, Amount)
journalAveragePoolTotals j mend = M.fromList
  [ ((base, c), (units, ub1{aquantity = sum [aquantity a * aquantity ub | (a, ub) <- entries]}))
  | (base, c) <- S.toList $ S.fromList [ (lotBaseAccount sub, acommodity a) | (sub, a) <- lotamts ]
  , let method = fst $ resolveReductionMethodForAccount j base c
  , methodIsAverage method
  , let inPool sub
          | methodIsGlobal method = journalLotDirectionOrLong j (lotBaseAccount sub) == journalLotDirectionOrLong j base
          | otherwise             = lotBaseAccount sub == base
        entries = [ (a, ub) | (sub, a) <- lotamts, acommodity a == c, inPool sub
                            , Just ub <- [cbCost =<< acostbasis a] ]
  , (ub1:_) <- [map snd entries]
  , all ((== acommodity ub1) . acommodity . snd) entries
  , let units = sum [aquantity a | (a, _) <- entries]
  , units /= 0
  ]
  where
    -- the amounts posted to lot subaccounts before the end date
    lotamts = [ (paccount p, a)
              | p <- journalPostings j
              , isJust $ lotSubaccountName $ paccount p
              , maybe True (postingDate p <) mend
              , a <- amountsRaw $ pamount p ]

-- | The average cost of each AVERAGE or AVERAGEALL lot pool, as of (just
-- before) the given date, keyed by base account and commodity. Exact,
-- displayed with at most 8 decimal places. See 'journalAveragePoolTotals'.
journalAveragePoolCosts :: Journal -> Maybe Day -> M.Map (AccountName, CommoditySymbol) Amount
journalAveragePoolCosts j mend =
  M.map (\(units, cost) -> divideAmountAndUpdatePrecision units cost) (journalAveragePoolTotals j mend)

-- | Strip any trailing lot subaccount (a final @:{...}@ component) from an
-- account name. E.g., @\"assets:broker:{2026-01-15, $50}\"@ becomes
-- @\"assets:broker\"@.
lotBaseAccount :: AccountName -> AccountName
lotBaseAccount a = maybe a fst (splitLotSubaccount a)

-- | The lot direction of an account (or of a lot subaccount's base account):
-- Long for asset accounts, Short for liability accounts (which hold short
-- positions), none for other account types. See 'LotDirection'.
lotDirectionOf :: (AccountName -> Maybe AccountType) -> AccountName -> Maybe LotDirection
lotDirectionOf lookupAccountType acct =
  lookupAccountType (lotBaseAccount acct) >>= accountTypeLotDirection

-- | The lot direction of an account in this journal. See 'lotDirectionOf'.
journalLotDirection :: Journal -> AccountName -> Maybe LotDirection
journalLotDirection j = lotDirectionOf (journalAccountType j)

-- | The lot direction of an account in this journal, treating accounts
-- of unknown type (which can hold lots only when written with explicit
-- cost basis annotations) as Long.
journalLotDirectionOrLong :: Journal -> AccountName -> LotDirection
journalLotDirectionOrLong j = fromMaybe Long . journalLotDirection j

-- | Does this account hold lots in this journal ? True for asset and liability
-- accounts, except those opted out of lot tracking with a lots: NONE tag.
journalAccountHoldsLots :: Journal -> AccountName -> Bool
journalAccountHoldsLots j acct =
  isJust (journalLotDirection j acct) && not (journalAccountUsesNoLots j (lotBaseAccount acct))

-- | Does this amount open or receive a lot (an inflow) in an account with
-- this direction ? Positive in a Long account, negative in a Short one.
isLotInflow :: LotDirection -> Amount -> Bool
isLotInflow dir a = aquantity a * lotDirectionSign dir > 0

-- | Does this amount close or send a lot (an outflow) in an account with
-- this direction ? Negative in a Long account, positive in a Short one.
isLotOutflow :: LotDirection -> Amount -> Bool
isLotOutflow dir a = aquantity a * lotDirectionSign dir < 0

-- | Render a lot name in the consolidated hledger format for use as a subaccount name.
-- Format: @{YYYY-MM-DD, COST}@ or @{YYYY-MM-DD, \"LABEL\", COST}@.
-- The cost amount is rendered using its own intrinsic style, but without digit
-- group marks, so that the name can be read back unambiguously without knowing
-- the commodity's style: with no digit group marks, a lone mark is always the
-- decimal mark (#2882). Callers that want the journal's canonical commodity
-- styles applied (eg when building a lot subaccount name) should pre-style the
-- 'CostBasis' with 'styleLotCbCost'.
showLotName :: CostBasis -> T.Text
showLotName CostBasis{cbDate, cbLabel, cbCost} =
  "{" <> T.intercalate ", " parts <> "}"
  where
    parts = catMaybes
      [ fmap (T.pack . show) cbDate
      , fmap (\l -> "\"" <> l <> "\"") cbLabel
      -- Show a zero cost with its commodity symbol (eg $0), not as a bare 0:
      -- the name is the lot's basis of record, and must round-trip faithfully.
      , fmap (T.pack . showAmountWith noCostFmt{displayZeroCommodity=True, displayDigitGroups=False}) cbCost
      ]

-- | Apply the journal's canonical commodity styles to a 'CostBasis's cost
-- amount, for consistent rendering of the amount inside a lot subaccount name.
-- Styles should have been computed with 'NoRounding' (preserving the original
-- decimal digits); all other style fields — decimal mark, digit group separators,
-- commodity position and spacing — come from the canonical style.
styleLotCbCost :: M.Map CommoditySymbol AmountStyle -> CostBasis -> CostBasis
styleLotCbCost styles cb = cb{cbCost = styleAmounts styles <$> cbCost cb}

-- | Widen a 'CostBasis's cost amount's display precision to at least the
-- commodity style's declared precision (if any), so eg with @commodity €1.00@
-- an inferred per-unit cost of 2.5 renders as @2.50@. For user-written
-- explicit costs, prefer 'styleLotCbCost' alone (no widening).
widenLotCbCost :: M.Map CommoditySymbol AmountStyle -> CostBasis -> CostBasis
widenLotCbCost styles cb = cb{cbCost = widen <$> cbCost cb}
  where
    widen a = case M.lookup (acommodity a) styles of
      Just AmountStyle{asprecision = Precision p} -> amountSetPrecisionMin p a
      _                                           -> a

-- | Render a lot subaccount name, dropping the cost component under AVERAGE/AVERAGEALL.
-- AVERAGE pools share a single running per-unit cost that changes on every
-- acquisition; embedding it in the subaccount name would make the subaccount
-- unstable across acquisitions. The running cost remains on each lot's
-- @acostbasis@ for use by reports and @print --lots@.
showLotNameForMethod :: ReductionMethod -> CostBasis -> T.Text
showLotNameForMethod method cb
  | methodIsAverage method = showLotName cb{cbCost = Nothing}
  | otherwise              = showLotName cb

-- | Like 'mergeCostBasis', but under AVERAGE/AVERAGEALL the cost field is
-- ignored: the pool's running cost legitimately differs from what the user
-- wrote on any specific acquire posting.
mergeCostBasisForMethod :: ReductionMethod -> CostBasis -> CostBasis -> Either String CostBasis
mergeCostBasisForMethod method a b
  | methodIsAverage method = mergeCostBasis a{cbCost = Nothing} b{cbCost = Nothing}
  | otherwise              = mergeCostBasis a b

-- | Extract the lot subaccount name (the @{...}@ component) from an account name,
-- or @Nothing@ if there is none.
-- E.g., @\"assets:broker:{2026-01-15, $50}\"@ returns @Just \"{2026-01-15, $50}\"@.
lotSubaccountName :: AccountName -> Maybe Text
lotSubaccountName = fmap snd . splitLotSubaccount

-- | Parse a lot name (as produced by 'showLotName') back into a 'CostBasis'.
-- The input should be the full @{...}@ string including braces.
-- Parts are comma-separated and all optional: date (@YYYY-MM-DD@),
-- label (@\"LABEL\"@), and cost (parsed by the supplied callback).
-- The callback avoids an import cycle (Lots.hs cannot import Read-layer parsers).
parseLotName :: (String -> Maybe Amount) -> Text -> Either String CostBasis
parseLotName parseAmt t = do
  inner <- case T.stripPrefix "{" t >>= T.stripSuffix "}" of
    Just s  -> Right (T.strip s)
    Nothing -> Left $ "lot name must be enclosed in braces: " ++ T.unpack t
  if T.null inner
    then Right $ CostBasis Nothing Nothing Nothing
    else do
      let parts = map T.strip $ splitParts inner
      parseParts parts
  where
    parseParts parts = go parts Nothing Nothing Nothing
      where
        go [] d l c = Right $ CostBasis d l c
        go (p:ps) d l c
          | isDatePart p = case parseDate p of
              Just day -> go ps (Just day) l c
              Nothing  -> Left $ "invalid date in lot name: " ++ T.unpack p
          | isLabelPart p = go ps d (Just (T.drop 1 (T.dropEnd 1 p))) c
          | otherwise = case parseAmt (T.unpack p) of
              Just amt -> go ps d l (Just amt)
              Nothing  -> Left $ fromMaybe ("invalid lot name: " ++ T.unpack p)
                                           (missingDateCommaHint p <|> wrongOrderHint p)

        -- If the cost part starts with a date, or is followed by a comma and
        -- something date- or label-like, the parts are out of order
        -- (eg @{$10, "note"}@ or @{"note", 2026-01-15, $10}@).
        wrongOrderHint :: Text -> Maybe String
        wrongOrderHint p
          | isDatePart (T.take 10 p)
            || any startsAnotherPart (map (T.stripStart . T.drop 1) $ filter ("," `T.isPrefixOf`) $ T.tails p)
          = Just $ "lot name parts must be in this order (if present): {DATE, \"LABEL\", COST}: " ++ T.unpack t
          | otherwise = Nothing
          where startsAnotherPart s = "\"" `T.isPrefixOf` s || isDatePart (T.take 10 s)

        -- If a part starts with what looks like a date but no comma followed,
        -- the user probably forgot the comma (eg @{2026-01-15 $10}@). Show a
        -- corrected form to make the fix obvious.
        missingDateCommaHint :: Text -> Maybe String
        missingDateCommaHint p
          | T.length p > 10
          , let (candidate, rest) = T.splitAt 10 p
          , isDatePart candidate
          , let rest' = T.stripStart rest
          , not (T.null rest')
          , T.head rest' /= ','
          = Just $ "Missing comma in lot name: " ++ T.unpack p
                ++ "\nDid you mean:              " ++ T.unpack candidate ++ ", " ++ T.unpack rest' ++ " ?"
          | otherwise = Nothing

    isDatePart p = T.length p == 10 && T.all (\c -> isDigit c || c == '-') p
    isLabelPart p = "\"" `T.isPrefixOf` p && "\"" `T.isSuffixOf` p && T.length p >= 2

    parseDate p = do
      let s = T.unpack p
      case s of
        [y1,y2,y3,y4,'-',m1,m2,'-',d1,d2] ->
          fromGregorianValid
            (read [y1,y2,y3,y4])
            (read [m1,m2])
            (read [d1,d2])
        _ -> Nothing

    -- Split the inner text of a lot name into up to 3 parts (date, label, cost)
    -- by peeling known-format prefixes in DLC order, exploiting the fact that
    -- dates and labels have unambiguous syntax.  This avoids splitting on commas,
    -- which would break when the cost amount contains a decimal comma (e.g. @1,5@)
    -- or when the commodity symbol contains commas (e.g. @"an, odd, commodity"@).
    -- After each part, @,@ followed by optional whitespace is consumed.
    --
    -- Examples:
    -- @"2026-01-15, \"my, label\", €1,50"@               -> @["2026-01-15", "\"my, label\"", "€1,50"]@
    -- @"2026-01-15, \"an, odd, commodity\" 1,5"@          -> @["2026-01-15", "\"an, odd, commodity\" 1,5"]@
    -- @"2026-01-15, \"a, b\", \"an, odd, commodity\" 1,5" -> @["2026-01-15", "\"a, b\"", "\"an, odd, commodity\" 1,5"]@
    -- @"$100"@                                            -> @["$100"]@
    splitParts :: Text -> [Text]
    splitParts s =
      let (mdate, s1) = peelDate s
          (mlabel, s2) = peelLabel s1
          mcost = let c = T.strip s2 in if T.null c then Nothing else Just c
      in catMaybes [mdate, mlabel, mcost]

    -- Try to peel a date (YYYY-MM-DD) from the front. Returns the date text
    -- and the remainder after stripping a comma separator, or Nothing and the
    -- unchanged input. Requires that the date candidate is followed by end of
    -- string or a comma with optional surrounding whitespace (to keep the 
    -- syntax regular; gives a helpful error if the comma is missing).
    peelDate :: Text -> (Maybe Text, Text)
    peelDate s
      | T.length s >= 10
      , let (candidate, rest) = T.splitAt 10 s
      , isDatePart candidate
      , properBoundary rest
      = (Just candidate, stripSep rest)
      | otherwise = (Nothing, s)
      where
        properBoundary txt = case T.uncons (T.stripStart txt) of
          Nothing       -> True
          Just (',', _) -> True
          _             -> False

    -- Try to peel a double-quoted label from the front. Scans from the opening
    -- quote to the next closing quote. A quoted string is only treated as a
    -- label if it is followed by a comma separator or end of input. If it is
    -- followed by digits or other amount-starting characters (after optional
    -- whitespace), it is a quoted commodity symbol that belongs to the cost
    -- amount, so we leave it alone.
    peelLabel :: Text -> (Maybe Text, Text)
    peelLabel s
      | Just s' <- T.stripPrefix "\"" s
      = let (inner, rest) = T.break (== '"') s'
        in case T.uncons rest of
             Just ('"', rest')
               | looksLikeCostRemainder rest' -> (Nothing, s)  -- quoted commodity symbol, not a label
               | otherwise -> (Just ("\"" <> inner <> "\""), stripSep rest')
             _ -> (Nothing, s)  -- malformed, leave for parseAmt
      | otherwise = (Nothing, s)

    -- After a closing quote, does the remainder look like it continues as a
    -- cost amount (i.e. the quoted string was a commodity symbol, not a label)?
    -- True when the next non-space character is a digit, sign, or decimal mark.
    looksLikeCostRemainder :: Text -> Bool
    looksLikeCostRemainder t' =
      case T.uncons (T.stripStart t') of
        Just (c, _) -> isDigit c || c == '+' || c == '-' || c == '.'
        Nothing     -> False

    -- Strip an optional comma and any surrounding whitespace.
    stripSep :: Text -> Text
    stripSep s0 =
      let s1 = T.stripStart s0
      in case T.uncons s1 of
           Just (',', s2) -> T.stripStart s2
           _              -> s1

-- | Do two lot cost amounts refer to the same cost, for lot identification ?
-- True if their commodities match and their quantities are equal exactly,
-- or one equals the other's display-rounded value, or one equals the other
-- rounded to its own number of decimal places. The latter two let a
-- displayed lot name (eg an inferred $10/3 cost rendered as $3.33333333),
-- or a coarser written cost (eg $3.33), be written back in a journal and
-- still identify the lot, while stored lot costs keep full precision for
-- exact gain arithmetic (#2689). This is the same agreement rule as
-- 'journalCheckAcquireBasis' applies between a written basis and the
-- transacted cost.
lotCostsMatch :: Amount -> Amount -> Bool
lotCostsMatch x y =
  acommodity x == acommodity y &&
  (aquantity x == aquantity y
   || aquantity x == amountRoundedQuantity y
   || amountRoundedQuantity x == aquantity y
   || aquantity x == roundTo (places x) (aquantity y)
   || roundTo (places y) (aquantity x) == aquantity y)
  where places = decimalPlaces . aquantity  -- as written, trailing zeros included

-- | Merge two 'CostBasis' values. For each field, if both are @Just@, they
-- must agree (returns error if not); otherwise takes whichever is @Just@.
-- The first argument is typically the account-name basis (more complete),
-- the second is the amount's existing basis.
mergeCostBasis :: CostBasis -> CostBasis -> Either String CostBasis
mergeCostBasis a b = do
  d <- mergeField "date"  show     (cbDate a) (cbDate b)
  l <- mergeField "label" T.unpack (cbLabel a) (cbLabel b)
  c <- mergeCostField (cbCost a) (cbCost b)
  Right $ CostBasis d l c
  where
    mergeField :: Eq a => String -> (a -> String) -> Maybe a -> Maybe a -> Either String (Maybe a)
    mergeField _ _ Nothing  y       = Right y
    mergeField _ _ x       Nothing  = Right x
    mergeField name showVal (Just x) (Just y)
      | x == y    = Right (Just x)
      | otherwise = Left $ "conflicting cost basis " ++ name
                      ++ ": account name has " ++ showVal x
                      ++ " but amount has " ++ showVal y

    mergeCostField :: Maybe Amount -> Maybe Amount -> Either String (Maybe Amount)
    mergeCostField Nothing  y       = Right y
    mergeCostField x       Nothing  = Right x
    mergeCostField (Just x) (Just y)
      | lotCostsMatch x y = Right (Just x)
      | otherwise = Left $ "conflicting cost basis cost"
                      ++ ": account name has " ++ showAmountWith noCostFmt x
                      ++ " but amount has " ++ showAmountWith noCostFmt y

-- | Does this journal use lots at all ? True if any commodity is declared
-- lotful, any account declaration has a lots: tag, or any posting (in
-- transactions, periodic transaction rules or auto posting rules) has a cost
-- basis annotation or a lot subaccount name. When false, the lot-related
-- finalisation stages would all be no-ops, so journalFinalise skips them.
journalHasLotFeatures :: Journal -> Bool
journalHasLotFeatures j =
     not (S.null $ journalLotfulCommodities j)
  || not (M.null $ journalAccountLotsTags j)
  || any postingHasLotFeature allpostings
  where
    allpostings =
         journalPostings j
      ++ concatMap ptpostings (jperiodictxns j)
      ++ [tmprPosting r | tm <- jtxnmodifiers j, r <- tmpostingrules tm]
    postingHasLotFeature p =
         any (isJust . acostbasis) (amountsRaw $ pamount p)
      || isJust (lotSubaccountName $ paccount p)

-- Classification (pipeline stage 1)

-- | Classify lot-related postings by adding ptype tags.
-- Must be called after journalAddAccountTypes so account types are available,
-- and after transaction balancing, so that all posting amounts (including
-- ones inferred from elided amounts or balance assignments) are known:
-- classification then gives the same result for every entry shape as if all
-- amounts had been written explicitly (#2686, #2690, #2692).
-- The verbosetags parameter controls whether the ptype tags will be made visible in comments.
-- Before classification, try to auto-split lot transfers with fees
-- into a transfer portion and a dispose portion, so both get classified correctly.
journalClassifyLotPostings :: Bool -> Journal -> Journal
journalClassifyLotPostings verbosetags j = journalMapTransactions classify j
  where
    classify t
      | not $ transactionHasLotfulAmounts lotfulcomms t = t  -- nothing lot-related here: leave it, and its knot, alone
      | otherwise =
          txnTieKnot  -- retie the postings' transaction pointers (nothing else does after this)
        . transactionClassifyLotPostings verbosetags lookupType commodityIsLotful accountUsesNoLots
        . transactionAutoSplitFeeOutflows verbosetags lookupType commodityIsLotful accountUsesNoLots
        $ t
    lookupType = journalAccountType j
    lotfulcomms = journalLotfulCommodities j
    commodityIsLotful = (`S.member` lotfulcomms)
    accountUsesNoLots = journalAccountUsesNoLots j

-- | Could this transaction involve lots ? True if any of its amounts has a
-- cost basis annotation or is in one of the given lotful commodities.
-- A cheap test, broader than any of the lot stages' own triggers, so they
-- can skip the (usually many) transactions for which it is false.
transactionHasLotfulAmounts :: S.Set CommoditySymbol -> Transaction -> Bool
transactionHasLotfulAmounts lotfulcomms = any (any lotful . amountsRaw . pamount) . tpostings
  where lotful a = isJust (acostbasis a) || acommodity a `S.member` lotfulcomms

-- | Detect a lot transfer with a fee - an unpriced negative lotful asset
-- posting (bare in a lotful commodity, or carrying a cost basis annotation)
-- whose absolute quantity exceeds the positive quantities received by
-- asset accounts, where the excess matches a non-asset posting (typically a
-- fee paid in the lotful commodity) - and split it into a transfer portion
-- (matching the positive sum) and a dispose portion, so classification can
-- correctly tag the two roles. When the fee counterpart has a transacted
-- price, the dispose portion carries it (and a gain will be calculated);
-- otherwise the dispose portion is priceless (lots are still reduced, but
-- no gain is calculated).
--
-- If no such pattern is found, the transaction is returned unchanged.
-- The transfer portion inherits the original's identity (poriginal preserves
-- the unsplit quantity, so plain print shows the user's original entry).
-- The dispose portion is tagged `_feesplit-posting` so plain print hides it,
-- and `_generated-posting` to mark its provenance; -x or --verbose-tags
-- reveals it.
-- The dispose portion(s) come first, then the transfer portion, which keeps
-- the original posting's balance assertion, so it is still checked after
-- the full original quantity has been posted.
transactionAutoSplitFeeOutflows ::
     Bool
  -> (AccountName -> Maybe AccountType)
  -> (CommoditySymbol -> Bool)
  -> (AccountName -> Bool)
  -> Transaction -> Transaction
transactionAutoSplitFeeOutflows verbosetags lookupAccountType commodityIsLotful accountUsesNoLots t =
    t{tpostings = concatMap (\p -> fromMaybe [p] (trySplit p)) (tpostings t)}
  where
    ps = tpostings t
    isAsset    acct = maybe False isAssetType (lookupAccountType (lotBaseAccount acct))
    -- A fee counterpart is in an account holding no lots (not a liability
    -- account either: those hold short lots).
    isNonAsset acct = isNothing (lotDirectionOf lookupAccountType acct)
    -- An account with a lots: NONE tag doesn't participate in lot tracking.
    -- (Explicit cost basis annotations there are an error, but one which
    -- --ignore-lots silences, so entries with them must still balance as usual.)
    optedOut p = accountUsesNoLots (lotBaseAccount (paccount p))
                 && not (any (isJust . acostbasis) (amountsRaw (pamount p)))

    -- Try to split posting p into a transfer portion and dispose portion(s).
    -- Requires: a single unpriced negative asset amount, either bare in a
    -- lotful commodity or carrying a cost basis annotation, with matching
    -- non-asset counterpart(s). Positive postings naturally exclude p itself.
    -- Fee fragments from an earlier split (during balancing) are left alone.
    trySplit p = do
      guard $ not (postingHasTag feesplitPostingTagName p)
      guard $ isAsset (paccount p)
      guard $ not (optedOut p)
      [a] <- Just $ amountsRaw (pamount p)
      guard $ aquantity a < 0
           && (commodityIsLotful (acommodity a) || isJust (acostbasis a))
           && isNothing (acost a)
      let comm    = acommodity a
          fromQty = negate (aquantity a)
          toQty   = sum [ aquantity pa
                        | q  <- ps
                        , isAsset (paccount q)
                        , not (optedOut q)
                        , pa <- amountsRaw (pamount q)
                        , acommodity pa == comm
                        , aquantity pa > 0
                        , isNothing (acost pa)
                        ]
          feeQty  = fromQty - toQty
      guard $ toQty > 0 && feeQty > 0
      feeAmts <- findFeeCounterparts comm feeQty
      let origP = originalPosting p
          -- The fee portions come first, then the transfer portion, which
          -- keeps any balance assertion (checked after the full original
          -- quantity has been posted). This order also shows, and re-reads,
          -- the lot processing order (fee disposals before the transfer).
          p1    = p{ pamount = mixedAmount (amountSetQuantity (negate toQty)  a)
                   , poriginal = Just origP }
          mkFeePart fa
                = addTag feesplitPostingTagName
                $ addTag generatedPostingTagName
                $ p{ pamount = mixedAmount (amountSetQuantity (negate (aquantity fa)) a){ acost = acost fa }
                   , poriginal = Just origP
                   , pbalanceassertion = Nothing }
      Just (map mkFeePart feeAmts ++ [p1])

    addTag name = postingAddHiddenAndMaybeVisibleTag False verbosetags (name, "")

    -- Find non-lot-account counterpart posting amounts accounting for the given
    -- fee quantity in the given commodity: the first single amount equal to
    -- it, or otherwise all of the positive amounts, if they sum to it exactly.
    findFeeCounterparts comm qty
      | (fa:_) <- [fa | fa <- candidates, aquantity fa == qty] = Just [fa]
      | not (null candidates) && sum (map aquantity candidates) == qty = Just candidates
      | otherwise = Nothing
      where
        candidates =
          [ pa
          | q  <- ps, isNonAsset (paccount q)
          , pa <- amountsRaw (pamount q)
          , acommodity pa == comm, aquantity pa > 0
          ]

-- | Classify lot-related postings by adding a ptype tag.
-- For each posting with a cost basis (any account type):
-- - determine if it's of type "acquire" or "dispose" (based on amount sign)
-- - or "transfer-from" or "transfer-to" (if counterposting with same commodity exists in a different account).
-- For asset postings without cost basis:
-- - a lotful posting can be classified as "transfer-to" (see shouldClassifyLotful)
-- - a bare positive posting can be classified as "transfer-to" if there's a
--   matching transfer-from counterpart (see shouldClassifyBareTransferTo).
-- The lookupAccountType function should typically be `journalAccountType journal`.
-- The commodityIsLotful function should typically be `journalCommodityUsesLots journal`.
-- The verbosetags parameter controls whether the tags are made visible in comments.
--
-- For more detail on classification rules, please see doc/SPEC-lots.md > Lot postings.
--
transactionClassifyLotPostings :: Bool -> (AccountName -> Maybe AccountType) -> (CommoditySymbol -> Bool) -> (AccountName -> Bool) -> Transaction -> Transaction
transactionClassifyLotPostings verbosetags lookupAccountType commodityIsLotful accountUsesNoLots t@Transaction{tpostings=ps}
  | not (any hasLotRelevantAmount ps)
    = lotDbg t "no lot-relevant amounts, skipping" t
  | otherwise = lotDbg t "classifying" $ t{tpostings=zipWith classifyAt [0..] ps}
  where
    hasCostBasis :: Posting -> Bool
    hasCostBasis p = let amts = amountsRaw (pamount p)
                         result = any (isJust . acostbasis) amts
                     in dbg5 ("classifyLotPostings: hasCostBasis " ++ show (paccount p) ++ " amts=" ++ show (length amts)) result

    -- An account with a lots: NONE tag doesn't participate in lot tracking:
    -- its postings are not classified and are invisible to counterpart
    -- detection. (If they have lot annotations, 'journalCheckNoLotsAccounts'
    -- will report that.)
    optedOut :: Posting -> Bool
    optedOut p = accountUsesNoLots (lotBaseAccount (paccount p))

    -- Is this posting in a Short (liability) account, holding short lots ?
    -- Short lots take no part in transfer detection (transferring them is
    -- not supported yet): such postings are never transfer counterparts,
    -- and are classified only as acquire or dispose (see shouldClassifyShort).
    isShortPosting :: Posting -> Bool
    isShortPosting p = lotDirectionOf lookupAccountType (paccount p) == Just Short

    -- Equity conversion postings record a trade; they never hold or move lots.
    hasLotRelevantAmount :: Posting -> Bool
    hasLotRelevantAmount p = isReal p && not (hasBalancerCopiedBasis p) && not (optedOut p)
      && not (postingHasTag conversionPostingTagName p)
      && (hasCostBasis p || hasNegativeLotfulAmount p || hasPositiveLotfulAmount p)

    hasNegativeLotfulAmount :: Posting -> Bool
    hasNegativeLotfulAmount p =
      let amts = amountsRaw (pamount p)
      in not (any (isJust . acostbasis) amts)
         && any isNegativeAmount amts
         && amountsAreLotful amts

    hasPositiveLotfulAmount :: Posting -> Bool
    hasPositiveLotfulAmount p =
      let amts = amountsRaw (pamount p)
      in not (any (isJust . acostbasis) amts)
         && not (any isNegativeAmount amts)
         && any (\a -> aquantity a > 0) amts  -- has a strictly positive amount (not zero or amountless)
         && amountsAreLotful amts

    -- Same-account transfer pairs: within each account, match positive and negative
    -- unpriced postings with the same commodity and absolute quantity as transfer pairs.
    -- When there are more of one sign than the other, the excess are left unmatched
    -- (and will be classified normally as acquire/dispose).
    -- Priced postings are excluded (a priced posting is a deliberate trade,
    -- eg a stock split's dispose/re-acquire postings; and lot transfers may
    -- not have a transacted price, so pairing one would only force an error).
    sameAcctTransferSet :: S.Set Int
    sameAcctTransferSet = S.fromList $ concatMap matchPairs $ M.elems grouped
      where
        grouped :: M.Map (AccountName, CommoditySymbol, Quantity) ([Int], [Int])
        grouped = foldl' addPosting M.empty (zip [0..] ps)
        addPosting m (i, p)
          | not (isReal p) = m
          | not (hasLotRelevantAmount p) = m
          | isShortPosting p = m
          | otherwise = foldl' (addAmt i (lotBaseAccount (paccount p))) m (amountsRaw (pamount p))
        addAmt i acct m a
          | isJust (acost a) = m
          | q < 0     = M.insertWith mergePair (acct, acommodity a, negate q) ([i], []) m
          | q > 0     = M.insertWith mergePair (acct, acommodity a, q)        ([], [i]) m
          | otherwise = m
          where q = aquantity a
        mergePair (n1, p1) (n2, p2) = (n1++n2, p1++p2)
        matchPairs (negs, poss) =
          let n = min (length negs) (length poss)
          in take n negs ++ take n poss

    -- Could this balancer-copied-basis posting (see 'hasBalancerCopiedBasis')
    -- serve as the elided destination or source of a lot transfer? True for
    -- a nonzero, unpriced amount in a lot-tracking asset account. Such
    -- postings are otherwise invisible to classification, since they may be
    -- the artifact of a disposal missing its selling price (positive mirror)
    -- or an acquisition missing its cost (negative mirror); but those
    -- readings would fail anyway (no price / no lot cost), so preferring the
    -- transfer reading only makes otherwise-erroring entries work.
    -- (A forgotten-price disposal is thus read as a lot transfer to the
    -- elided account, quietly; print -a shows the result for checking.)
    isMirroredTransferCandidate :: Posting -> Bool
    isMirroredTransferCandidate p =
      let amts = amountsRaw (pamount p)
          baseAcct = lotBaseAccount (paccount p)
      in maybe False isAssetType (lookupAccountType baseAcct)
         && not (accountUsesNoLots baseAcct)
         && any ((/= 0) . aquantity) amts
         && not (any (isJust . acost) amts)

    -- Precompute per-commodity, per-quantity transfer counterpart info (O(n)).
    -- Keyed by (commodity, |quantity|) for exact quantity matching, the primary
    -- transfer detection; see negSums/posSums below for the sum-based fallback.
    -- For each key, which accounts have:
    --   negative postings with cost basis  (transfer-from candidates; any account type)
    --   positive postings with cost basis  (transfer-to candidates, standard path; any account type)
    --   positive asset postings without cost basis  (transfer-to candidates, bare path; asset only)
    -- Account lists are deduplicated (typically 1-2 accounts per commodity).
    negCBAccts, posCBAccts, posNoCBAccts :: M.Map (CommoditySymbol, Quantity) [AccountName]
    (negCBAccts, posCBAccts, posNoCBAccts) = foldl' collect (M.empty, M.empty, M.empty) (zip [0..] ps)
      where
        collect (!neg, !pos, !noCB) (i, p)
              | not (isReal p) = (neg, pos, noCB)  -- skip virtual postings
              -- skip balancer-copied basis annotations, except elided
              -- transfer source/destination candidates (isMirroredTransferCandidate)
              | hasBalancerCopiedBasis p, not (isMirroredTransferCandidate p) = (neg, pos, noCB)
              | i `S.member` sameAcctTransferSet = (neg, pos, noCB)  -- skip same-account transfer pairs
              | optedOut p = (neg, pos, noCB)  -- skip lots: NONE accounts' postings
              | isShortPosting p = (neg, pos, noCB)  -- short lots don't transfer
              | otherwise =
              let baseAcct = lotBaseAccount (paccount p)
                  isAsset  = maybe False isAssetType (lookupAccountType baseAcct)
                  amts     = amountsRaw (pamount p)
                  acct     = baseAcct
                  isNeg    = any isNegativeAmount amts
                  hasCB    = any (isJust . acostbasis) amts
                  isLotful = amountsAreLotful amts
                  cbKeys   = [(acommodity a, abs (aquantity a)) | a <- amts, isJust (acostbasis a)]
                  allKeys  = [(acommodity a, abs (aquantity a)) | a <- amts]
                  -- Include cost-basis negatives (any account type) and bare lotful
                  -- negatives on asset accounts. Non-asset bare lotful negatives
                  -- (e.g. revenue) are excluded — they shouldn't be transfer counterparts.
                  -- Equity transfers are handled separately via hasEquityCounterpart.
                  neg'     = if isNeg && (hasCB || (isLotful && isAsset))
                             then foldl' (addAcct acct) neg (if hasCB then cbKeys else allKeys) else neg
                  pos'     = if not isNeg && hasCB
                             then foldl' (addAcct acct) pos cbKeys else pos
                  noCB'    = if not isNeg && isAsset && not hasCB
                             then foldl' (addAcct acct) noCB allKeys else noCB
              in (neg', pos', noCB')
        -- Add an account to a (commodity, quantity) key's account list, deduplicating.
        addAcct acct m k = M.insertWith (\_ old -> if acct `elem` old then old else acct : old) k [acct] m

    -- Is there a transfer counterpart for a posting in this account, with this sign,
    -- in this commodity and quantity?
    hasCounterpart :: AccountName -> Bool -> CommoditySymbol -> Quantity -> Bool
    hasCounterpart acct isNeg c q
      | isNeg     = anyOtherAcct posCBAccts || anyOtherAcct posNoCBAccts
      | otherwise = anyOtherAcct negCBAccts
      where anyOtherAcct m = any (/= acct) (M.findWithDefault [] (c, abs q) m)

    -- Is there a transfer-from counterpart (negative with cost basis or lotful)
    -- for this commodity and quantity?
    hasTransferFromCounterpart :: AccountName -> CommoditySymbol -> Quantity -> Bool
    hasTransferFromCounterpart acct c q = any (/= acct) (M.findWithDefault [] (c, abs q) negCBAccts)

    -- Commodity-only transfer-from check (ignores quantity).
    -- Fallback for transfer+fee patterns where quantities don't match exactly.
    hasTransferFromCommodityMatch :: AccountName -> CommoditySymbol -> Bool
    hasTransferFromCommodityMatch acct c =
      any (\((c', _), accts) -> c' == c && any (/= acct) accts)
          (M.toList negCBAccts)

    -- Per-commodity totals of unpriced transfer-candidate amounts, with their
    -- accounts. Used for sum-based transfer detection when quantities don't
    -- pair one to one (a split or consolidating transfer, #2692).
    -- Priced amounts are excluded (a priced posting is a deliberate trade,
    -- eg a fee disposal), as are auto-split fee dispose fragments (feesplit
    -- tag), which would otherwise inflate the outflow total.
    -- Side criteria mirror the counterpart maps above: negatives need cost
    -- basis (any account type) or bare lotful in an asset account; positives
    -- need cost basis (any account type) or an asset account.
    negSums, posSums :: M.Map CommoditySymbol (Quantity, [AccountName])
    (negSums, posSums) = foldl' collectSums (M.empty, M.empty) (zip [0..] ps)
      where
        collectSums (!neg, !pos) (i, p)
          | not (isReal p) = (neg, pos)
          | hasBalancerCopiedBasis p = (neg, pos)
          | i `S.member` sameAcctTransferSet = (neg, pos)
          | postingHasTag feesplitPostingTagName p = (neg, pos)
          | optedOut p = (neg, pos)
          | isShortPosting p = (neg, pos)
          | otherwise = foldl' addAmt (neg, pos) amts
          where
            acct = lotBaseAccount (paccount p)
            isAsset = maybe False isAssetType (lookupAccountType acct)
            isLotful = amountsAreLotful amts
            amts = amountsRaw (pamount p)
            addAmt (!neg', !pos') a
              | isJust (acost a) = (neg', pos')
              | q < 0, hasCB || (isLotful && isAsset) = (addTo neg' (negate q), pos')
              | q > 0, hasCB || isAsset               = (neg', addTo pos' q)
              | otherwise = (neg', pos')
              where
                q = aquantity a
                hasCB = isJust (acostbasis a)
                addTo m qty = M.insertWith merge (acommodity a) (qty, [acct]) m
                merge (newq, newaccts) (oldq, oldaccts) =
                  (newq + oldq, foldr insertAcct oldaccts newaccts)
                insertAcct x xs = if x `elem` xs then xs else x : xs

    -- Is there a sum-matched transfer counterpart for this commodity ?
    -- True when the commodity's total unpriced outflow equals its total
    -- unpriced inflow (per the sum maps above), and the opposite side
    -- includes an account other than this posting's. Detects transfers
    -- whose postings don't pair one to one (#2692).
    hasSumCounterpart :: AccountName -> Bool -> CommoditySymbol -> Bool
    hasSumCounterpart acct isNeg c =
      case (M.lookup c negSums, M.lookup c posSums) of
        (Just (nq, naccts), Just (pq, paccts)) ->
          nq == pq && any (/= acct) (if isNeg then paccts else naccts)
        _ -> False

    classifyAt :: Int -> Posting -> Posting
    classifyAt i p
      | not (isReal p) = p  -- skip virtual (parenthesised) postings
      | isClassifiedPosting p = p  -- skip postings already carrying a ptype tag (eg gain postings tagged by transactionTagGainPostings)
      -- A balancer-copied basis posting is normally left unclassified,
      -- except when it can be read as the elided destination or source of
      -- a lot transfer (see isMirroredTransferCandidate).
      | hasBalancerCopiedBasis p =
          let baseAcct = lotBaseAccount (paccount p)
              cbPairs = [(acommodity a, aquantity a) | a <- amountsRaw (pamount p), isJust (acostbasis a)]
              isNeg = any isNegativeAmount (amountsRaw (pamount p))
              hasMatch
                | isNeg     = any (\(c, q) -> hasCounterpart baseAcct True c q) cbPairs
                | otherwise = any (\(c, q) -> hasTransferFromCounterpart baseAcct c q) cbPairs
          in if isMirroredTransferCandidate p && hasMatch
             then addTag (if isNeg then "transfer-from" else "transfer-to") p
             else p
      | i `S.member` sameAcctTransferSet =
          let amts = amountsRaw (pamount p)
              cls = if any isNegativeAmount amts then "transfer-from" else "transfer-to"
          in addTag cls p
      | otherwise =
      case dbg5 ("classifyLotPostings: classifyPosting " ++ show (paccount p) ++ " result") $ shouldClassify p of
        Just classification -> addTag classification p
        Nothing -> p
      where addTag cls = postingAddHiddenAndMaybeVisibleTag True verbosetags (toHiddenTag ("ptype", cls))

    -- Check if posting should be classified and return the classification:
    -- one of acquire, dispose, transfer-from, transfer-to.
    shouldClassify :: Posting -> Maybe Text
    shouldClassify p = do
      let amts = amountsRaw $ pamount p
          baseAcct = lotBaseAccount (paccount p)
      -- Zero-amount postings (eg balance assertion carriers) move no lots and
      -- are left unclassified, consistent with isUnclassifiedLotfulPosting's
      -- zero exemption. (Eg a zero posting beside a transfer must not become
      -- a transfer-to via commodity matching.)
      guard $ any ((/= 0) . aquantity) amts
      guard $ not (optedOut p)
      if isShortPosting p
        then dbg5 ("classifyLotPostings: shouldClassify " ++ show (paccount p) ++ " short") $
             shouldClassifyShort p amts
      else if any (isJust . acostbasis) amts
        -- Cost basis present: classify regardless of account type (fix A)
        then dbg5 ("classifyLotPostings: shouldClassify " ++ show (paccount p) ++ " withCostBasis") $
             shouldClassifyWithCostBasis p amts
        else do
          -- No cost basis: require asset account type
          acctType <- dbg5 ("classifyLotPostings: shouldClassify " ++ show (paccount p) ++ " acctType") $
                      lookupAccountType baseAcct
          guard $ isAssetType acctType
          dbg5 ("classifyLotPostings: shouldClassify " ++ show (paccount p) ++ " lotful/bare") $
            shouldClassifyNegativeLotful p amts <|> shouldClassifyLotful p amts <|> shouldClassifyBareTransferTo p amts <|> shouldClassifyPositiveLotful p amts

    -- True when the transaction has an equity posting with no explicit cost-basis amounts.
    -- This indicates an equity transfer: lots move to/from equity in two parts
    -- (e.g. close --clopen --lots generates a closing txn transferring lots into equity,
    -- and an opening txn transferring them back out), allowing the negative lot postings
    -- to be classified as transfer-from rather than dispose.
    hasEquityCounterpart :: Bool
    hasEquityCounterpart = any isEquityNonLotPosting ps
      where
        isEquityNonLotPosting q =
          maybe False isEquityType (lookupAccountType (lotBaseAccount (paccount q)))
          -- A balancer-copied basis annotation is not user-written
          -- (an elided equity posting still counts as an equity counterpart).
          && (hasBalancerCopiedBasis q || not (any (isJust . acostbasis) (amountsRaw (pamount q))))

    -- Classify a posting that has cost basis: acquire, dispose, transfer-from, or transfer-to.
    shouldClassifyWithCostBasis :: Posting -> [Amount] -> Maybe Text
    shouldClassifyWithCostBasis p amts = do
      let
        baseAcct = lotBaseAccount (paccount p)
        isNeg = any isNegativeAmount amts
        primaryType = if isNeg then "dispose" else "acquire"
        cbAmts = [(acommodity a, aquantity a) | a <- amts, isJust (acostbasis a)]
        -- A transfer counterpart can match by exact quantity, or by commodity
        -- sums when postings don't pair one to one (#2692). The sum fallback
        -- is only for unpriced postings (a priced posting is a deliberate
        -- trade) and not for auto-split fee fragments (which must remain
        -- disposals even though the remaining transfer sums match).
        isTransfer = any (\(c, q) -> hasCounterpart baseAcct isNeg c q) cbAmts
          || (not (any (isJust . acost) amts)
              && not (postingHasTag feesplitPostingTagName p)
              && any (hasSumCounterpart baseAcct isNeg . fst) cbAmts)
        -- Also treat as equity transfer when: no transacted price written,
        -- and an equity counterpart posting is present. This handles lots moving
        -- to/from equity (e.g. close --clopen --lots generates a closing txn with
        -- negative lot postings and an opening txn with positive lot postings).
        isEquityTransfer = not (any (isJust . acost) amts) && hasEquityCounterpart
      if isTransfer || isEquityTransfer
        then return $ if isNeg then "transfer-from" else "transfer-to"
        else do
          -- Don't classify income statement accounts (Revenue, Expense, Gain) as acquire/dispose.
          -- These are flow accounts that should not track lots or get lot subaccounts.
          -- E.g. expenses:fees 0.1 ETSY {$80} @ $90 in a stock-fee disposal.
          guard $ not $ maybe False isIncomeStatementAccountType (lookupAccountType baseAcct)
          return primaryType

    -- Classify a negative lotful posting without cost basis as dispose or transfer-from.
    -- If the posting has no transacted price and another asset account in the same
    -- transaction receives a positive lotful amount of the same commodity (even at
    -- different quantity), skip classification — it's a transfer+fee pattern and
    -- global FIFO will handle the lot reduction when the destination account trades.
    shouldClassifyNegativeLotful :: Posting -> [Amount] -> Maybe Text
    shouldClassifyNegativeLotful p amts = do
      guard $ amountsAreLotful amts
      guard $ any isNegativeAmount amts
      let baseAcct = lotBaseAccount (paccount p)
          hasPrice = any (isJust . acost) amts
          negAmts = [a | a <- amts, isNegativeAmount a]
          negCommodities = S.fromList [acommodity a | a <- negAmts]
          amtPairs = [(acommodity a, aquantity a) | a <- amts]
          isTransfer = any (\(c, q) -> hasCounterpart baseAcct True c q) amtPairs
          -- Check for positive lotful amounts in other asset accounts (same commodity).
          otherAssetReceives = any isOtherAssetWithLotful (filter (/= p) ps)
          isOtherAssetWithLotful q =
            let qAmts = amountsRaw (pamount q)
                qBase = lotBaseAccount (paccount q)
            in qBase /= baseAcct
               && maybe False isAssetType (lookupAccountType qBase)
               && not (optedOut q)
               && amountsAreLotful qAmts
               && any (\a -> aquantity a > 0 && acommodity a `S.member` negCommodities) qAmts
          -- Does a non-asset posting receive exactly this commodity+quantity?
          -- If so, this posting is likely a fee/dispose (e.g. paired with expenses:fees),
          -- not part of a transfer to another asset account.
          hasFeeCounterpart = any isFeeCounterpart (filter (/= p) ps)
          isFeeCounterpart q =
            let qAmts = amountsRaw (pamount q)
                qBase = lotBaseAccount (paccount q)
            in not (maybe False isAssetType (lookupAccountType qBase))
               && any (\a -> aquantity a > 0
                          && any (\na -> acommodity na == acommodity a
                                      && abs (aquantity na) == aquantity a) negAmts) qAmts
      -- The other-asset-receives heuristic (transfer+fee pattern) applies only
      -- to unpriced postings: a transacted price signals dispose intent, eg an
      -- explicit priced fee disposal written alongside a matched transfer pair.
      if isTransfer || (otherAssetReceives && not hasFeeCounterpart && not hasPrice)
        then return "transfer-from"
        else do
          guard $ hasPrice || hasFeeCounterpart || not otherAssetReceives
          return "dispose"

    -- Classify a lotful posting without cost basis.
    -- A positive posting in a lotful commodity/account, with no transacted price,
    -- and with a matching transfer-from counterpart, is classified as transfer-to.
    shouldClassifyLotful :: Posting -> [Amount] -> Maybe Text
    shouldClassifyLotful p amts = do
      guard $ amountsAreLotful amts
      guard $ not $ any isNegativeAmount amts
      guard $ not $ any (isJust . acost) amts
      let baseAcct = lotBaseAccount (paccount p)
          amtPairs = [(acommodity a, aquantity a) | a <- amts]
      guard $ any (\(c, q) -> hasTransferFromCounterpart baseAcct c q) amtPairs
           || any (\(c, _) -> hasTransferFromCommodityMatch baseAcct c) amtPairs
      return "transfer-to"

    -- Classify a bare positive asset posting (no cost basis, not necessarily lotful)
    -- as transfer-to if there's a matching transfer-from counterpart (fix C).
    shouldClassifyBareTransferTo :: Posting -> [Amount] -> Maybe Text
    shouldClassifyBareTransferTo p amts = do
      guard $ not $ any isNegativeAmount amts
      guard $ not $ any (isJust . acost) amts
      let baseAcct = lotBaseAccount (paccount p)
          amtPairs = [(acommodity a, aquantity a) | a <- amts]
      guard $ any (\(c, q) -> hasTransferFromCounterpart baseAcct c q) amtPairs
           || any (\(c, _) -> hasTransferFromCommodityMatch baseAcct c) amtPairs
      return "transfer-to"

    -- Classify a positive lotful posting without cost basis as acquire.
    -- This is the fallback for positive lotful postings that aren't transfer-to.
    -- Requires a plausible cost source: transacted price, different-commodity posting
    -- (for balancer inference), or a transfer-from counterpart (whose lot cost is inherited).
    -- Without any of these, no lot can be created so we skip classification.
    shouldClassifyPositiveLotful :: Posting -> [Amount] -> Maybe Text
    shouldClassifyPositiveLotful p amts = do
      guard $ amountsAreLotful amts
      guard $ any (\a -> aquantity a > 0) amts
      let hasPrice = any (isJust . acost) amts
          baseAcct = lotBaseAccount (paccount p)
          hasTransferFrom = any (\(c, q) -> hasTransferFromCounterpart baseAcct c q)
                              [(acommodity a, aquantity a) | a <- amts]
      guard $ hasPrice || hasOtherCommodityPosting p amts || hasTransferFrom
      return "acquire"

    -- Classify a posting in a Short (liability) account, which holds short
    -- positions: a negative amount opens a short lot (acquire), a positive
    -- one covers it (dispose). Short lots can't be transferred between
    -- accounts yet (see isShortPosting), but can be moved to or from
    -- equity (close --clopen --lots): with no transacted price and an
    -- equity counterpart, it is an equity transfer, like a long posting.
    -- Like a long posting, a bare open needs a cost source (a transacted
    -- price, or another commodity to infer it from); a bare cover without
    -- a price is a priceless disposal.
    shouldClassifyShort :: Posting -> [Amount] -> Maybe Text
    shouldClassifyShort p amts = do
      let hasCB    = any (isJust . acostbasis) amts
          hasPrice = any (isJust . acost) amts
          isInflow = any (isLotInflow Short) amts
          isEquityTransfer = not hasPrice && hasEquityCounterpart
      guard $ hasCB || amountsAreLotful amts
      if isEquityTransfer
        then return $ if isInflow then "transfer-to" else "transfer-from"
      else if isInflow
        then do
          guard $ hasCB || hasPrice || hasOtherCommodityPosting p amts
          return "acquire"
        else return "dispose"

    -- Does another amountful posting in the transaction have a commodity
    -- other than this posting's ? (Then the balancer can infer a cost.)
    hasOtherCommodityPosting :: Posting -> [Amount] -> Bool
    hasOtherCommodityPosting p amts =
      any (\q -> any ((`S.notMember` commodities) . acommodity) (amountsRaw (pamount q)))
          (filter (\q -> q /= p && hasAmount q) ps)
      where commodities = S.fromList [acommodity a | a <- amts]

    -- Check if a posting's amounts are lotful: one of their commodities has a lots: tag.
    amountsAreLotful :: [Amount] -> Bool
    amountsAreLotful = any (commodityIsLotful . acommodity)

-- Lot calculation (pipeline stage 2)

-- | Calculate detailed lot movements by walking transactions in date order.
-- Handles acquire postings (generating lot names as subaccounts),
-- dispose postings (matching to existing lots using FIFO, splitting if needed),
-- and transfer postings (moving lots between accounts, preserving cost basis).
-- The verbosetags parameter controls whether generated-posting tags are made visible in comments.
-- All lot selection/classification failures are hard errors.
-- Same-date transactions are processed in parse order, never reordered.
journalCalculateLots :: Bool -> Journal -> Either String Journal
journalCalculateLots verbosetags j
  | not $ any (any isLotPosting . tpostings) txns = do
      mapM_ checkUnclassified [(t, i, p) | t <- txns, (i, p) <- zip [0..] (tpostings t)]
      Right j
  | otherwise = do
      validateUserLabels txns
      let needsLabels = findDatesNeedingLabels txns
          -- Transactions with no lotful amounts can't affect lots; pass them through untouched.
          -- An error gets a hint if a later transaction might have been meant to come first.
          process acc@(ls, done) t later
            | not $ transactionHasLotfulAmounts lotfulcomms t = Right (ls, t : done)
            | otherwise = first (appendPostingsReadAs t . (++ laterSupplyHint ls t later) . dropWhileEnd (== '\n'))
                        $ processTransaction styles verbosetags j needsLabels acc t
          walk acc []         = Right acc
          walk acc (t:later) = process acc t later >>= \acc' -> walk acc' later
      (_, txns') <- walk (M.empty, []) (sortOn tdate txns)
      Right (journalTieTransactions $ j{jtxns = reverse txns'})
  where
    txns = jtxns j
    lotfulcomms = journalLotfulCommodities j
    -- Journal's canonical commodity styles, used for rendering the cost amount
    -- in lot subaccount names. NoRounding preserves the original decimal digits
    -- while still applying the canonical decimal mark, digit group separators,
    -- and commodity position/spacing.
    styles = journalCommodityStylesWith NoRounding j
    checkUnclassified (t, i, p)
      | isUnclassifiedLotfulPosting j p = Left (appendPostingsReadAs t $ unclassifiedLotWarning j t i p)
      | otherwise                       = Right ()

-- | A hint for a lot error in this transaction, explaining that a later entry
-- on the same date adds the commodity to an account which the transaction takes
-- it from, but which holds none of it yet. Same-date entries are processed in
-- parse order, so the later entry may have been meant to come first (eg the
-- other side of a transfer recorded through a clearing account, or a same-day
-- purchase). Starts with a newline; empty when there is no such entry.
laterSupplyHint :: LotState -> Transaction -> [Transaction] -> String
laterSupplyHint ls t later = case supplies of
  []           -> ""
  (a, c, f) : _ -> printf
    ("\n\nA later entry on the same date adds %s to %s:\n  %s\n"
     ++ "Same-date entries are processed in the order they are read; perhaps that entry should come first.")
    (T.unpack c) (T.unpack a) (txnDbgPrefix f)
  where
    sameDate = takeWhile ((== tdate t) . tdate) later
    unheld = [ (a, acommodity x)
             | p <- tpostings t, isTransferFromPosting p || isDisposePosting p
             , let a = lotBaseAccount (paccount p)
             , x <- amountsRaw (pamount p), aquantity x < 0
             , not $ any (M.member a) (M.findWithDefault M.empty (acommodity x) ls) ]
    supplies = [ (a, c, f) | (a, c) <- unheld, f <- sameDate, any (addsTo a c) (tpostings f) ]
    addsTo a c q = (isAcquirePosting q || isTransferToPosting q)
                && lotBaseAccount (paccount q) == a
                && any ((== c) . acommodity) (amountsRaw (pamount q))

-- Disposal gain postings

-- | Make a generated realised-gain posting with the given account and amount,
-- tagged @_ptype:gain@ and @_generated-posting@ (the latter visible as
-- @generated-posting:@ in @print --verbose-tags@).
mkGeneratedGainPosting :: Bool -> AccountName -> MixedAmount -> Posting
mkGeneratedGainPosting verbosetags acc amt =
    tagGain verbosetags
  $ postingAddHiddenAndMaybeVisibleTag False verbosetags (generatedPostingTagName, "")
  $ nullposting{paccount = acc, pamount = amt}

-- | Tag a posting as a gain posting (@_ptype:gain@).
tagGain :: Bool -> Posting -> Posting
tagGain verbosetags = postingAddHiddenAndMaybeVisibleTag True verbosetags (toHiddenTag ("ptype", "gain"))

-- | Does this posting look like a lot disposal (or transfer source) ?
-- True if it has a lot outflow amount (negative, or positive in a liability
-- account, which holds short lots) with a cost basis annotation, or in a
-- lotful commodity (unless the account opts out with lots: NONE).
-- A shape check, usable before lot classification has run.
postingHasDisposeShape :: (AccountName -> Maybe AccountType) -> (CommoditySymbol -> Bool) -> (AccountName -> Bool) -> Posting -> Bool
postingHasDisposeShape lookupAccountType commodityIsLotful accountUsesNoLots p =
  any (\a -> isLotOutflow dir a
          && (isJust (acostbasis a)
              || (commodityIsLotful (acommodity a)
                  && not (accountUsesNoLots (lotBaseAccount (paccount p))))))
      (amountsRaw (pamount p))
  where dir = fromMaybe Long (lotDirectionOf lookupAccountType (paccount p))

-- | In a disposal transaction, tag the user-written realised gain
-- postings with @_ptype:gain@, so that the transaction balancer sets them
-- aside (see 'Hledger.Data.Balancing.transactionCheckBalanced').
--
-- A disposal balances at cost basis: the dispose posting counts as its
-- quantity times its basis, and the gain posting accounts for the
-- difference from the transacted proceeds. The basis is not known until
-- lot matching, which runs after balancing; but since
-- @q*B + q*(T-B) == q*T@, balancing the non-gain postings at transacted
-- cost is equivalent, and that is what the balancer does. Whether the gain
-- amount is right is checked afterwards by 'journalAddOrCheckGainPostings'.
--
-- Disposal transactions are recognised by shape, since classification has
-- not run yet: a real posting with a negative lotful or cost-basis amount
-- ('postingHasDisposeShape'; this also matches transfer sources, where a
-- gain posting is later rejected by journalAddOrCheckGainPostings, the
-- gain being zero). Gain postings are recognised in one of two ways:
--
-- 1. By account type: real postings on a Gain-typed account. These may be
--    amountless (unless the first argument is false, in lenient --ignore-lots
--    mode, where there'll be no lot matching to fill the amount in): the
--    balancer leaves such a posting alone and 'journalAddOrCheckGainPostings'
--    sets its amount to the calculated gain.
--
-- 2. Heuristically, when there is no Gain-typed posting: real, amountful
--    postings whose account type is not Asset, Liability or Equity (or a
--    subtype), and which don't carry a lotful or cost-basis amount; accepted
--    only if all postings have amounts and the remaining postings sum to
--    zero at transacted cost (a well-formed disposal), or to an unpriced
--    sale: a lot commodity net sold plus one other commodity net received
--    (which balancing cost inference will resolve). A net purchase with a
--    cash fee posting is not mistaken for a disposal with a gain.
--    This lets a gain posting be written on any account without declaring
--    it type:G, for simple entries.
--    It is not used in entries with equity conversion postings: there the
--    whole entry, gain included, nets to zero, so there is no such balance
--    test to tell a gain posting from any other revenue or expense posting.
--
-- Virtual (parenthesised) postings are ignored throughout, as the balancer
-- and the lot machinery ignore them. A transaction which already has a
-- tagged gain posting is returned unchanged, so this is safe to run
-- repeatedly: it runs as a journalFinalise step, and again inside the
-- balancer for callers which balance single entries (hledger add, hledger-web).
transactionTagGainPostings
  :: Bool                                -- ^ also tag amountless Gain-typed postings (not in lenient mode)
  -> Bool                                -- ^ also add visible tags
  -> (AccountName -> Maybe AccountType)  -- ^ account type lookup
  -> (CommoditySymbol -> Bool)           -- ^ is this a lotful commodity ?
  -> (AccountName -> Bool)               -- ^ does this account use lots: NONE ?
  -> Transaction -> Transaction
transactionTagGainPostings tagamountless verbosetags lookupAccountType commodityIsLotful accountUsesNoLots t
  | any isGainPosting realps  = t
  | not (any hasDisposeShape realps) = t
  | any isGainTyped realps     = tagPostings isGainTyped
  | heuristicOk                = tagPostings isCandidate
  | otherwise                  = t
  where
    realps = filter isReal (tpostings t)
    hasDisposeShape = postingHasDisposeShape lookupAccountType commodityIsLotful accountUsesNoLots
    isGainTyped p = (tagamountless || hasAmount p) && lookupAccountType (paccount p) == Just Gain
    hasLotfulOrBasisAmount p =
      any (\a -> isJust (acostbasis a) || commodityIsLotful (acommodity a)) (amountsRaw (pamount p))
    tagPostings isgain = txnTieKnot t{tpostings = map tag (tpostings t)}
      where tag p = if isReal p && isgain p then tagGain verbosetags p else p

    -- Heuristic gain candidates, and whether the other postings balance without them.
    isCandidate p = hasAmount p && notALE p && not (hasLotfulOrBasisAmount p)
      where
        notALE q = case lookupAccountType (paccount q) of
          Just ty -> not (isAssetType ty || isLiabilityType ty || isEquityType ty)
          Nothing -> True
    heuristicOk =
         not (transactionHasCostPostings t)  -- not with equity conversion postings (see above)
      && all hasAmount realps          -- with an elided amount, leave it to the balancer
      && not (null candidates)
      && (mixedAmountIsZero residual   -- well-formed disposal: net zero
          || isPricelessClose nonzeroresidual)  -- unpriced sale: cost inference will resolve
      where
        (candidates, noncandidates) = partition isCandidate realps
        residual = foldMap postingBalancingAmount noncandidates
        nonzeroresidual = filter ((/= 0) . aquantity) (amountsRaw residual)
        -- The residual is a lot commodity net closed (sold; or bought, to
        -- cover a short) and one other commodity net received (or paid).
        -- (A net purchase with a cash fee has the opposite signs; there the
        -- fee is not a gain.)
        isPricelessClose as = case partition (isLotCommodity . acommodity) as of
          ([closed], [other]) -> any (`isLotOutflow` closed) disposedirs
                                 && signum (aquantity other) == negate (signum (aquantity closed))
          _                   -> False
        isLotCommodity c = commodityIsLotful c || c `elem` map acommodity disposeamounts
        disposeshaped = filter hasDisposeShape realps
        disposeamounts = concatMap (amountsRaw . pamount) disposeshaped
        disposedirs = [fromMaybe Long (lotDirectionOf lookupAccountType (paccount p)) | p <- disposeshaped]

-- | Apply 'transactionTagGainPostings' to each transaction. In lenient
-- (--ignore-lots) mode, amountless gain postings are left untagged, for the
-- balancer to infer like any other posting.
journalTagGainPostings :: Bool -> Bool -> Journal -> Either String Journal
journalTagGainPostings lenient verbosetags j = Right $ journalMapTransactions tag j
  where
    tag t
      | not $ transactionHasLotfulAmounts lotfulcomms t = t  -- can't be a disposal
      | otherwise = transactionTagGainPostings (not lenient) verbosetags (journalAccountType j) (`S.member` lotfulcomms) (journalAccountUsesNoLots j) t
    lotfulcomms = journalLotfulCommodities j

-- | Error for a disposal with a gain posting whose amount was inferred by
-- the balancer because the disposal could only be recognised afterwards
-- (eg its amounts came from a balance assignment).
amountlessErr :: Transaction -> String
amountlessErr t =
  txnErrPrefix t
  ++ "This disposal has an amountless gain posting, which can't be inferred here.\n"
  ++ "Write the amount explicitly, or omit the posting entirely\n"
  ++ "(hledger will then infer the realised gain from the cost basis)."

-- | Error for a disposal whose equity conversion postings don't record its cost basis.
-- The amount they do record is shown if known.
conversionBasisErr :: Transaction -> Maybe MixedAmount -> String
conversionBasisErr t mrecorded =
  txnErrPrefix t
  ++ "This disposal's equity conversion postings don't match its cost basis.\n"
  ++ "They should record the disposed units at their cost basis, " ++ basisStr
  ++ maybe "." (const $ ",\nbut they record " ++ recordedStr ++ ".") mrecorded ++ "\n"
  ++ "(Any difference from the sale price is the realised gain, which belongs in a gain posting.)"
  where
    disposed = foldMap pamount $ filter (\p -> postingCostIsRedundant p && isDisposePosting p) (tpostings t)
    (basisStr, recordedStr) =
      showMixedAmountsDistinctly oneLineNoCostFmt{displayZeroCommodity=True}
        (maNegate $ mixedAmountCostBasis disposed) (maybe nullmixedamt maNegate mrecorded)

-- | Error for a disposal with equity conversion postings and a realised gain,
-- but no posting to a Gain account (the gain heuristic is not used there).
noGainPostingErr :: Transaction -> MixedAmount -> String
noGainPostingErr t gain =
  txnErrPrefix t
  ++ "This disposal has a realised gain of " ++ gainStr ++ ", but no gain posting.\n"
  ++ "With equity conversion postings, the gain posting must use a Gain account\n"
  ++ "(declare it with \"type: G\")."
  where gainStr = showMixedAmountOneLine gain

-- | Error for a disposal with more than one amountless gain posting.
multipleAmountlessErr :: Transaction -> String
multipleAmountlessErr t =
  txnErrPrefix t
  ++ "This disposal has more than one amountless gain posting.\n"
  ++ "At most one gain posting can have its amount inferred."

-- | Check that no acquire-shaped posting (a real posting with a positive
-- amount, in an asset account) writes both a per-unit cost basis and a
-- transacted cost which disagree. In an acquisition these are the same
-- thing, what the units cost; a typo in either would silently miscalculate
-- gains. (Real-world cases of a basis differing from what was paid, like a
-- gift with carryover basis, are written with the difference funded by a
-- separate posting.)
--
-- They may agree only at the precision of the written basis: typically a
-- non-terminating unit cost rendered to 8 decimal places by print (as a
-- basis annotation or in a lot subaccount name), re-read alongside its
-- exact @@ total cost. Then the exact transacted unit cost replaces the
-- written basis, so nothing is lost in the round trip.
--
-- This runs before transaction balancing, so that such an entry gets this
-- error rather than an unbalanced-transaction error; it needs only the
-- amounts as written (after 'journalInferPostingsTransactedCost').
journalCheckAcquireBasis :: Journal -> Either String Journal
journalCheckAcquireBasis j = do
  ts <- mapM checkTxn (jtxns j)
  Right j{jtxns = ts}
  where
    checkTxn t = do
      ps <- mapM checkPosting (zip [0..] (tpostings t))
      Right $ txnTieKnot t{tpostings = ps}
      where
        checkPosting (idx, p)
          | isReal p, Just dir <- journalLotDirection j (paccount p) = do
              as <- mapM (checkAmount dir idx) (amountsRaw (pamount p))
              Right p{pamount = mixed as}
          | otherwise = Right p
        checkAmount dir idx a = case (acostbasis a, acost a) of
          (Just cb@CostBasis{cbCost = Just basis}, Just tc)
            | isLotInflow dir a  -- acquire-shaped (a disposal's basis and sale price are expected to differ)
            , let transacted = amountCostToUnitCost (aquantity a) tc
            -> checkBasis cb basis transacted
          _ -> Right a
          where
            checkBasis cb basis transacted
              | aquantity basis == aquantity transacted = Right a
              | roundTo (writtenPlaces basis) (aquantity transacted) == aquantity basis
                  = Right a{acostbasis = Just cb{cbCost = Just transacted}}
              | otherwise = Left (acquireBasisErr t idx basis transacted)
        writtenPlaces = decimalPlaces . aquantity  -- trailing zeros included: {$46.00} is not $45.56

    acquireBasisErr t idx basis transacted =
      printf "%s:%d:\n%s\n" f l (T.unpack ex)
      ++ "This acquire posting's cost basis (" ++ basisStr
      ++ ") differs from its transacted cost (" ++ transactedStr ++ ").\n"
      ++ "Options:\n"
      ++ "  - drop {} or {{}} so basis is inferred from the transacted cost\n"
      ++ "  - drop @ or @@ so transacted cost is inferred from the basis\n"
      ++ "  - use {{TotalCost}} or write the per-unit basis at higher precision\n"
      ++ "  - if the difference is real (gift, NSO, RSU, etc.), fund it via a separate posting"
      where
        (f, l, _mcols, ex) = makePostingAccountErrorExcerpt t idx
        (basisStr, transactedStr) =
          showAmountsDistinctly oneLineNoCostFmt{displayZeroCommodity=True} basis transacted

-- | Check that no posting in an account which doesn't hold lots has a lot
-- annotation or a lot subaccount name. Those are accounts opted out of lot
-- tracking (by their own or a parent's lots: NONE tag), and revenue, expense
-- and equity accounts (lots are held in asset and liability accounts, or
-- accounts of unknown type). Annotations copied there by the transaction
-- balancer ('hasBalancerCopiedBasis') don't count, and virtual postings are
-- ignored, as elsewhere in lot tracking.
journalCheckNoLotsAccounts :: Journal -> Either String Journal
journalCheckNoLotsAccounts j = do
  sequence_ [ Left $ err t i acct why | t <- jtxns j, (i, p) <- zip [0..] (tpostings t), isReal p
            , hasLotNotation p, let acct = lotBaseAccount $ paccount p, Just why <- [noLotsReason acct] ]
  Right j
  where
    lotstags = journalAccountLotsTags j
    hasLotNotation p =
         isJust (lotSubaccountName $ paccount p)
      || (any (isJust . acostbasis) (amountsRaw $ pamount p) && not (hasBalancerCopiedBasis p))
    -- why this account can't hold lots, if it can't, and how to fix that
    noLotsReason :: AccountName -> Maybe (Text, [Text])
    noLotsReason acct
      | accountUsesNoLotsWith lotstags acct = Just
          (case filter (`M.member` lotstags) $ acct : parentAccountNames acct of
             a:_ | a /= acct -> "inherits lots: NONE from " <> a
             _               -> "is declared with lots: NONE"
          ,["Please remove the {} annotation or lot subaccount name here,"
           ,"or remove lots: NONE to track this account's lots."])
      | Just ty <- journalAccountType j acct, Just tyname <- nonLotTypeName ty = Just
          ("is " <> tyname <> " account, which doesn't hold lots"
          ,["Please remove the {} annotation or lot subaccount name here."
           ,"(Lots moved to or from such accounts are recorded at their cost, or at the price you write.)"])
      | otherwise = Nothing
    nonLotTypeName ty
      | isEquityType ty  = Just "an equity"
      | isRevenueType ty = Just "a revenue"
      | isExpenseType ty = Just "an expense"
      | otherwise        = Nothing
    err t i acct (reason, fix) = printf "%s:%d:\n%s\n" f l (T.unpack ex) ++ T.unpack (T.unlines $
      (acct <> " " <> reason <> ", so its postings can't have lot annotations.") : fix)
      where (f, l, _, ex) = makePostingAccountErrorExcerpt t i

-- | Check that in each account (of any type), a commodity's postings are
-- either all lot-tracked or all not. Otherwise the account's lots would
-- disagree with its balance (eg after buying with a lot annotation and selling
-- without one), giving wrong holdings and missing gains.
-- This concerns only commodities without a lots: tag, which are tracked
-- just where there are lot annotations; for the others, see 'isUnclassifiedLotfulPosting'.
-- Must be called after 'journalClassifyLotPostings'.
journalCheckMixedLotPostings :: Journal -> Either String Journal
journalCheckMixedLotPostings j = do
  sequence_ [ Left $ err t i p a tracked | (t, i, p) <- ips, isReal p
            , a <- untrackedAmounts p, Just tracked <- [M.lookup (accountAndCommodity p a) trackedpostings] ]
  Right j
  where
    ips = [ (t, i, p) | t <- jtxns j, (i, p) <- zip [0..] (tpostings t) ]
    accountAndCommodity p a = (lotBaseAccount $ paccount p, acommodity a)
    -- the first lot posting in each account and commodity
    trackedpostings = M.fromListWith (\_ first' -> first')
      [ (accountAndCommodity p a, (t, i)) | (t, i, p) <- ips, a <- journalPostingLotAmounts p
                                          , acommodity a `S.notMember` lotfulcomms ]
    lotfulcomms = journalLotfulCommodities j
    untrackedAmounts p = [ a | a <- amountsRaw $ pamount p, aquantity a /= 0, acommodity a `notElem` lotcomms ]
      where lotcomms = map acommodity $ journalPostingLotAmounts p

    err t i p a (t', i') = postingErrPrefix t i ++ T.unpack (T.unlines
      ["This " <> c <> " posting is not lot-tracked, but others in " <> acct <> " are (eg " <> T.pack trackedpos <> ")."
      ,"An account's postings in a commodity must be all lot-tracked, or all not."
      ,"To track them all, add " <> annotation <> " to this amount, or a lots: tag to the commodity's declaration."
      ,"Or, remove the others' lot annotations, or use a separate (sub)account."
      ])
      where
        (acct, c) = accountAndCommodity p a
        (f,  _,  _, _) = makePostingErrorExcerpt t  i  (\_ _ -> Nothing)
        (f', l', _, _) = makePostingErrorExcerpt t' i' (\_ _ -> Nothing)
        trackedpos = (if f' == f then "on line " else "at " ++ f' ++ ":") ++ show l'
        annotation
          | isNothing (acost a) && isLotInflow (journalLotDirectionOrLong j acct) a = "a cost basis like {COST}"
          | otherwise = "{}"

-- | For each disposal transaction with a transacted price, add a realised-gain
-- posting to a 'Gain'-type account (default @revenues:gain@) with
-- the negated gain amount; or if the transaction already has gain posting(s)
-- (user-written; see 'transactionTagGainPostings'), check that their sum
-- matches the calculated gain.
--
-- With the gain posting present, the disposal balances at cost basis, and
-- no counter posting is needed: hledger records gains by the historical cost
-- convention, in which unrealised gains are not posted (though they can be
-- reported from market prices).
--
-- The gain amount is the disposal gain: for each dispose posting amount with
-- both a cost basis and a transacted cost, contribute @aquantity * (B - T)@
-- (equivalently: cost-basis value minus transacted-cost value). Acquire and
-- other postings do not contribute. Eg for @-5 AAPL {$50} \@ $70@: gain
-- contribution is @-5 * ($50 - $70) = $100@.
--
-- Runs after 'journalCalculateLots' so that cost basis is populated on dispose
-- postings. The generated posting carries the @_generated-posting@ hidden tag,
-- visible as @generated-posting:@ in @print --verbose-tags@.
journalAddOrCheckGainPostings :: Bool -> Journal -> Either String Journal
journalAddOrCheckGainPostings verbosetags j = do
    txns' <- mapM (\t -> first (appendPostingsReadAs t) $ addOrCheck t) (jtxns j)
    Right j{jtxns = txns'}
  where
    atypes = jaccounttypes j
    gainAccount = journalBaseGainAccount j

    -- Within a disposal, gain postings are identified by the _ptype:gain
    -- hidden tag (added by transactionTagGainPostings), or by account type
    -- (declared or inferred from name). Only real postings count, as in
    -- transactionTagGainPostings and the balancer.
    isGainTyped p = isReal p && accountNameType atypes (paccount p) == Just Gain
    isGain p = isReal p && (isGainPosting p || isGainTyped p)
    disposeHasPrice p = isDisposePosting p && any (isJust . acost) (amountsRaw (pamount p))

    addOrCheck t = checkConversionPostings t >> addOrCheckGain t

    -- With equity conversion postings, a disposal's gain posting is not set
    -- aside by the balancer (see 'isSetAsideGainPosting'): the entry sums to
    -- zero with the gain included, so the conversion postings must record the
    -- disposed units at cost basis. The balancer could not check that where
    -- the basis or the gain amount was not yet known, so check it now: the
    -- other postings should sum to the calculated gain (as judged by
    -- isRoundingDifference, as in checkGain).
    -- And when the conversion postings all belong to disposals, check them
    -- against the basis directly: this also catches a wrong amount on a
    -- disposal with no price, which has no gain.
    checkConversionPostings t
      | not (transactionHasCostPostings t) = Right ()
      | not (null disposes), all isDisposePosting costps
      , not (isRoundingDifference t (recorded <> maNegate basis)) = Left (conversionBasisErr t (Just recorded))
      | mixedAmountIsZero gain || isRoundingDifference t (residual <> maNegate gain) = Right ()
      | not (any isGain ps) = Left (noGainPostingErr t gain)
      | otherwise = Left (conversionBasisErr t Nothing)
      where
        ps        = filter isReal (tpostings t)
        gain      = foldMap postingDisposalGain (tpostings t)
        residual  = foldMap postingBalancingAmount (filter (not . isGain) ps)
        -- the postings whose cost is represented by conversion postings, and the disposals among them
        costps    = filter postingCostIsRedundant ps
        disposes  = filter isDisposePosting costps
        -- what the conversion postings say the disposed units cost, and what they did cost
        recorded  = foldMap pamount (filter (postingHasTag conversionPostingTagName) ps)
                    <> foldMap (mixedAmountStripCosts . pamount) disposes
        basis     = foldMap (mixedAmountCostBasis . pamount) disposes

    addOrCheckGain t
      | any isGainPosting ps           = fillOrCheck t  -- tagged gain posting(s), possibly in a non-disposal (then the gain is zero)
      | not (any disposeHasPrice ps)   = Right t
      | any isAmountlessGain ps        = Left (amountlessErr t)
      | any isGainTyped ps             = checkGain t
      | otherwise                      = Right (addGain t)
      where
        ps = tpostings t
        -- An untagged gain posting the user left amountless: the disposal was
        -- not recognisable when the balancer tagged gain postings, so it has
        -- inferred an amount for it by now, which can't be corrected; check
        -- the original posting. (Rare: balance assignments are resolved before
        -- tagging, so the #2686 shape no longer gets here.)
        isAmountlessGain p = isGainTyped p && not (hasAmount (originalPosting p))

    -- With tagged gain postings: if exactly one is amountless, set its amount
    -- to the calculated gain (less any other written gain amounts); otherwise
    -- check the written amount(s).
    fillOrCheck t = case filter (\p -> isGain p && not (hasAmount p)) (tpostings t) of
      []  -> checkGain t
      [_] -> Right (fillGain t)
      _   -> Left (multipleAmountlessErr t)

    fillGain t = txnTieKnot t{tpostings = map fill (tpostings t)}
      where
        ps      = tpostings t
        gain    = foldMap postingDisposalGain ps
        written = foldMap pamount (filter (\p -> isGain p && hasAmount p) ps)
        amt     = setLocalGainPrecision t (maNegate gain <> maNegate written)
        fill p
          | isGain p && not (hasAmount p) = p{pamount = amt, poriginal = Just (originalPosting p)}
          | otherwise                      = p

    addGain t
      | mixedAmountIsZero gain = t
      | otherwise = txnTieKnot t{tpostings = tpostings t ++ [gainP]}
      where
        gain   = foldMap postingDisposalGain (tpostings t)
        gainP = mkGeneratedGainPosting verbosetags gainAccount (setLocalGainPrecision t $ maNegate gain)

    -- Check that the user-written gain amount(s) sum to the calculated
    -- disposal gain (negated). The gain is zero when there is no priced
    -- disposal, eg a gain posting mistakenly written in a lot transfer.
    -- This tolerates a rounding difference (see isRoundingDifference);
    -- the written amounts are then made exact, so the difference isn't left
    -- unaccounted for.
    checkGain t
      | isRoundingDifference t diff = Right exactGain
      | otherwise = Left (mismatchErr t gain writtenGain)
      where
        ps          = tpostings t
        gain        = foldMap postingDisposalGain ps
        writtenGain = foldMap pamount (filter isGain ps)
        diff        = writtenGain <> gain  -- writtenGain should equal -gain
        exactGain = case filter ((/= 0) . aquantity) (amountsRaw diff) of
          [] -> t
          as -> txnTieKnot t{tpostings = foldr subtractFromLastGain ps as}
        -- Subtract a small difference from the last gain posting in its commodity
        -- (or the last gain posting), keeping the written amount for print.
        subtractFromLastGain a qs = reverse $ case break target (reverse qs) of
          (xs, q:ys) -> xs ++ q{pamount = setLocalGainPrecision t (pamount q <> maNegate (mixedAmount a))
                               ,poriginal = Just (originalPosting q)} : ys
          (xs, [])   -> xs
          where
            target = if any inCommodity qs then inCommodity else isGain
            inCommodity q = isGain q && acommodity a `elem` map acommodity (amountsRaw (pamount q))

    -- Is this difference between a written and a calculated amount small enough
    -- to be due to rounding, up or down, at the entry's local precision for the
    -- commodity (or at 2 decimals, if that is 0 or unknown) ?
    -- Ie, is it less than one unit in the last decimal place ?
    -- The difference is first rounded to one more place. Otherwise the tiny
    -- error in a repeating decimal unit cost could tip it over the limit,
    -- in either direction (#2899).
    isRoundingDifference t = all isSmall . amountsRaw
      where
        styles = transactionCommodityStyles t
        isSmall Amount{acommodity = c, aquantity = q} =
          abs (roundTo (min 254 places + 1) q) < Decimal places 1
          where
            places = case asprecision <$> M.lookup c styles of
              Just (Precision n) | n >= 1 -> n
              _                           -> 2

    -- Set each component amount's display precision to the entry's local
    -- precision for that commodity.
    -- Special rule for the 0 decimals case (when the local precision is 0,
    -- or there are no amounts of the commodity present):
    -- display with 2 decimals if either of them is non-zero, otherwise
    -- display with 0 decimals.
    -- The full precision is preserved internally, so reports like
    -- `print -c '$1.0000' --round=soft` can still reveal sub-cent detail.
    setLocalGainPrecision t = mapMixedAmount setOne
      where
        styles = transactionCommodityStyles t
        setOne a@Amount{aquantity = q, astyle = s} =
          case M.lookup (acommodity a) styles of
            Just AmountStyle{asprecision = Precision n} | n >= 1 ->
              a{astyle = s{asprecision = Precision n}}
            _ ->
              let q2 = roundTo 2 q
              in if roundTo 0 q2 == q2
                 then a{astyle = s{asprecision = Precision 0}}
                 else a{astyle = s{asprecision = Precision 2}}

    mismatchErr t gain writtenGain =
      txnErrPrefix t
      ++ "This disposal's realised gain amount is wrong.\n"
      ++ "  written:    " ++ writtenStr ++ "\n"
      ++ "  calculated: " ++ calculatedStr
      where
        (writtenStr, calculatedStr) =
          showMixedAmountsDistinctly oneLineNoCostFmt{displayZeroCommodity=True}
            writtenGain (maNegate gain)

    -- | The realised-capital-gain contribution from a single posting.
    --
    -- Sums 'amountBasisVsTransactedGap' across the posting's amounts,
    -- treating each non-zero gap as realised gain on the lot units changing
    -- hands. Eg @assets:broker -5 AAPL {$50} \@ $70@ contributes
    -- @-5 * ($50 - $70) = $100@ — five shares sold at a $20 profit each.
    --
    -- Acquire postings are excluded: a fresh acquisition with
    -- @basis ≠ transacted@ is a carryover or bookkeeping imbalance, not
    -- realised gain, and is dealt with separately. Every other kind of
    -- posting contributes, including postings the lot classifier did not
    -- explicitly tag as @_ptype:dispose@ (eg a fee paid in lot-tracked
    -- stock — its disposal economics are real even without the tag).
    postingDisposalGain :: Posting -> MixedAmount
    postingDisposalGain p
      | isAcquirePosting p = nullmixedamt
      | not (hasAmount p)  = nullmixedamt
      | otherwise = foldMap amountBasisVsTransactedGap (amountsRaw (pamount p))

    -- | The per-amount cost-basis-vs-transacted-cost gap.
    --
    -- An amount can carry two unit prices: its /cost basis/ from a @{...}@
    -- annotation, and its /transacted cost/ from @\@@ or @\@\@@. When both
    -- are present, this returns @aquantity * (basis - transacted)@,
    -- equivalently the amount's value at cost basis minus its value at
    -- transacted cost. Returns 'nullmixedamt' if either side is missing.
    --
    -- Pure arithmetic; the caller decides what the gap /means/ in context
    -- (realised gain on a disposal, carryover/imbalance on an acquire, etc).
    amountBasisVsTransactedGap :: Amount -> MixedAmount
    amountBasisVsTransactedGap a = case (acostbasis a >>= cbCost, acost a) of
      (Just basisCost, Just transactedCost) ->
        let basisVal      = mixedAmount basisCost{aquantity = multiplyQuantities (aquantity a) (aquantity basisCost)}
            transactedVal = case transactedCost of
              UnitCost  c -> mixedAmount c{aquantity = multiplyQuantities (aquantity a) (aquantity c)}
              TotalCost c -> mixedAmount c
        in basisVal <> maNegate transactedVal
      _ -> nullmixedamt

-- | Collapse lot-tracking detail from a journal for display when --lots is off.
-- Makes these targeted changes to each transaction:
--
-- * drops postings tagged @_lot-parent-assertion@ (synthetic balance-assertion
--   carriers added when splitting a posting into lot subaccounts);
-- * strips any lot subaccount (the trailing @{...}@ component) from each remaining
--   posting's account name;
-- * merges per-lot split fragments back into one posting (see mergeLotSplits).
--
-- Lot-inferred cost basis annotations (@acostbasis@) are kept on the amounts:
-- 'print' shows them, so that lot entries are self-describing and can be
-- re-read without the commodity's @lots:@ declaration (under the default
-- method). A merged multi-lot posting gets an unspecified basis (@{}@),
-- meaning "lots selected by the account's method".
--
-- Postings tagged @_feesplit-posting@ (synthetic fee fragments from auto-split) are
-- retained so transactions stay balanced in reports like 'print'.
--
-- 'print' relies on its existing 'transactionWithMostlyOriginalPostings' logic to
-- revert pamount to 'poriginal' when displaying non-explicit output (carrying
-- the inferred basis over).
--
-- Journals with no lot content are returned unchanged.
journalCollapseLotDetail :: Journal -> Journal
journalCollapseLotDetail j
  | any (any needsCollapse . tpostings) (jtxns j) = journalMapTransactions collapseTransaction j
  | otherwise                                      = j
  where
    needsCollapse p = postingHasTag feesplitPostingTagName p
                   || postingHasTag lotsplitPostingTagName p
                   || postingHasTag lotParentAssertionTagName p
                   || isJust (lotSubaccountName (paccount p))

    collapseTransaction t =
      txnTieKnot t{tpostings = mergeLotSplits (mapMaybe collapsePosting (tpostings t))}

    collapsePosting p
      | postingHasTag lotParentAssertionTagName p = Nothing
      | otherwise = Just p
          { paccount          = newAcct
          -- An assertion originally written on the base account (eg by CSV
          -- balanceN rules) targets the parent, which is what this collapsed
          -- posting shows again; keep it, so writing out the collapsed view
          -- (eg by import) preserves it. But an assertion the user wrote on
          -- the lot subaccount itself asserts that lot's balance, which was
          -- checked against the pre-collapse paccount during journalFinalise;
          -- drop it here so the collapsed view isn't re-validated against
          -- the parent total.
          , pbalanceassertion =
              if newAcct == paccount p || originalAcct == newAcct
              then pbalanceassertion p
              else Nothing
          }
      where
        newAcct = lotBaseAccount (paccount p)
        -- The account the user actually wrote (before lot processing).
        originalAcct = paccount (originalPosting p)

    -- Merge consecutive lotsplit-tagged postings that share the same original
    -- (poriginal) into one. The survivor's pamount is taken from its
    -- 'poriginal' (the user's full original amount); the lotsplit tag (and
    -- its visible copy, if --verbose-tags added one) is removed, so the rest
    -- of the pipeline sees a normal single posting.
    -- Sharing 'poriginal' identifies siblings from the same per-lot split,
    -- distinguishing them from unrelated lotsplit postings (eg the from- and
    -- to-side runs of a same-account transfer).
    mergeLotSplits = go
      where
        go [] = []
        go (p:ps)
          | postingHasTag lotsplitPostingTagName p =
              let sameRun q = postingHasTag lotsplitPostingTagName q && poriginal q == poriginal p
                  (run, rest) = span sameRun ps
                  -- The merged posting's amount is the sum of the run's
                  -- (already-collapsed) fragment amounts. This equals the
                  -- original's amount, except when the original had no amount
                  -- (elided or a balance assignment - using the original would
                  -- lose the amount entirely) or when a fee portion was split
                  -- off (using the original would double-count the retained
                  -- feesplit posting's amount). (#2692)
                  -- Summing several fragments drops their cost bases; show
                  -- instead the basis fields on which all the fragments'
                  -- lots agree (eg the date and cost, when only the labels
                  -- differ), as a selector which re-reads equivalently: it
                  -- is at least as specific as the user's, and the method
                  -- still picks the same lots first (#2843).
                  -- Fragments with different unit costs (eg an in-kind disposal
                  -- priced at each lot's cost basis) are summed at their exact
                  -- total costs, so they merge into one amount.
                  fragmentAmts = map pamount (p:run)
                  -- So are fragments whose common unit cost would be shown rounded
                  -- (eg a total price divided among several lots), which would not re-read exactly.
                  merged = case [acost a | ma <- fragmentAmts, a <- amountsRaw ma] of
                    c:cs | any (/= c) cs  -> maSum (map (mapMixedAmount amountUnitCostToTotal) fragmentAmts)
                         | shownRounded c -> mapMixedAmount tidyTotalCost $ maSum (map (mapMixedAmount amountUnitCostToTotal) fragmentAmts)
                    _                     -> maSum fragmentAmts
                  shownRounded mc = case mc of
                    Just (UnitCost c) -> amountInternalPrecision c > amountDisplayPrecision c
                    _ -> False
                  -- Such a total is the unit cost (a quotient) multiplied up again; round off the
                  -- division's leftover in its last digits, giving the total that was divided (eg $100).
                  tidyTotalCost a = case acost a of
                    Just (TotalCost c) -> a{acost = Just $ TotalCost $ amountSetPrecision (Precision $ amountInternalPrecision c') c'}
                      where c' = c{aquantity = roundTo defaultMaxDisplayPrecision (aquantity c)}
                    _ -> a
                  amountUnitCostToTotal a = case acost a of
                    Just (UnitCost c) -> a{acost = Just (TotalCost (amountSetFullPrecisionUpTo Nothing c{aquantity = multiplyQuantities (aquantity a) (aquantity c)}))}
                    _ -> a
                  cbs = [cb | a <- concatMap (amountsRaw . pamount) (p:run), Just cb <- [acostbasis a]]
                  survivor = (postingRemoveHiddenAndVisibleTag (lotsplitPostingTagName, "") p){pamount = if null run || null cbs then merged else mapMixedAmount commonBasis merged}
                  commonBasis a = a{acostbasis = Just CostBasis
                    { cbDate  = agreed cbDate
                    , cbLabel = agreed cbLabel
                    , cbCost  = agreed cbCost
                    }}
                  agreed f = case map f cbs of
                    (v:vs) | all (== v) vs -> v
                    _ -> Nothing
              in survivor : go rest
          | otherwise = p : go ps

-- Posting type predicates

-- | When an implicit-lot-subaccount posting (one whose account was a plain account,
-- not already a lot subaccount) is converted to explicit lot subaccount posting(s),
-- and it had a balance assertion, move the assertion to a new zero-amount generated
-- posting on the original parent account, making it subaccount-inclusive (=* style).
-- This preserves the assertion's meaning when the output is re-read without --lots:
-- the assertion checks the total of all lot subaccounts rather than the (empty)
-- direct balance of the parent.
-- If the original account was already a lot subaccount, the split postings are
-- returned unchanged (the assertion already targets the right account).
preserveParentAssertion :: Bool -> AccountName -> Maybe BalanceAssertion -> [Posting] -> [Posting]
preserveParentAssertion _           _        Nothing  ps = ps
preserveParentAssertion _           origAcct (Just _) ps
    | lotBaseAccount origAcct /= origAcct = ps  -- already an explicit lot subaccount; leave as-is
preserveParentAssertion verbosetags origAcct (Just ba) ps =
    map (\p -> p{pbalanceassertion = Nothing}) ps
    ++ [ postingAddHiddenAndMaybeVisibleTag False verbosetags (lotParentAssertionTagName, "")
       $ postingAddHiddenAndMaybeVisibleTag False verbosetags (generatedPostingTagName, "")
           nullposting
             { paccount          = origAcct
             , pamount           = mixedAmount (baamount ba){aquantity = 0}
             , pbalanceassertion = Just ba{bainclusive = True}
             } ]

-- | Check if a posting has any lot-related ptype tag.
isLotPosting :: Posting -> Bool
isLotPosting p = isAcquirePosting p || isDisposePosting p
             || isTransferFromPosting p || isTransferToPosting p
             || isGainPosting p

-- | The amounts by which this posting adds, removes or transfers lots, if it is a
-- lot posting (in an account of any type).
-- (When some of its amounts have a cost basis, any others are not lot movements;
-- eg when an elided amount receives both lots and cash.)
journalPostingLotAmounts :: Posting -> [Amount]
journalPostingLotAmounts p
  | isLotPosting p && not (isGainPosting p) =
      if null basisamts then amts else basisamts
  | otherwise = []
  where
    amts      = amountsRaw $ pamount p
    basisamts = filter (isJust . acostbasis) amts

-- | True if this posting has any _ptype tag (was classified by lot classification,
-- or is a generated gain posting).
isClassifiedPosting :: Posting -> Bool
isClassifiedPosting p = any ((== "_ptype") . fst) (ptags p)

-- | Check if a posting is a transfer-from posting (has _ptype:transfer-from tag).
isTransferFromPosting :: Posting -> Bool
isTransferFromPosting p = ("_ptype", "transfer-from") `elem` ptags p

-- | Check if a posting is a transfer-to posting (has _ptype:transfer-to tag).
isTransferToPosting :: Posting -> Bool
isTransferToPosting p = ("_ptype", "transfer-to") `elem` ptags p

-- | Check if a posting is a gain posting (has _ptype:gain tag):
-- user-written and tagged by transactionTagGainPostings, or generated by
-- journalAddOrCheckGainPostings.
-- | Is this a gain posting which the transaction balancer should set aside ?
-- A disposal's gain posting is set aside so that the entry, with the disposal
-- counted at transacted cost, balances at cost basis (see
-- 'transactionTagGainPostings'). But when the entry has equity conversion
-- postings (a posting tagged as a cost posting), the disposal's cost is
-- ignored and the conversion postings carry the cost basis instead, so the
-- gain posting counts like any other.
isSetAsideGainPosting :: Transaction -> Posting -> Bool
isSetAsideGainPosting t = \p -> isGainPosting p && not hascostpostings  -- partially applied, the scan is shared
  where hascostpostings = transactionHasCostPostings t

-- | Does this transaction have a posting tagged as a cost posting,
-- ie one whose cost is represented by equity conversion postings ?
transactionHasCostPostings :: Transaction -> Bool
transactionHasCostPostings = any postingCostIsRedundant . tpostings

-- | This posting's amount as the transaction balancer counts it: at
-- transacted cost, unless that cost is represented by equity conversion postings.
postingBalancingAmount :: Posting -> MixedAmount
postingBalancingAmount p
  | postingCostIsRedundant p = mixedAmountStripCosts (pamount p)
  | otherwise                = mixedAmountCost (pamount p)

-- | Does this posting carry a cost basis annotation that was copied into it
-- by the transaction balancer, rather than written by the user ?
-- True when the posting's amount was wholly inferred (its original had no
-- amount) yet carries a cost basis annotation: the balancer fills elided
-- postings with the negated sum of the other postings' amounts, and any
-- basis annotation rides along incidentally.
--
-- Such an annotation is not a lot selector - a cost basis annotation is
-- posting-specific user intent - but we deliberately keep it until lot
-- classification has run, when it identifies the elided destination or
-- source of a lot transfer (see 'isMirroredTransferCandidate' - the
-- mirrored posting of eg @stocks -5 AAPL {$50} / cash@ could equally be
-- the artifact of a sale missing its price, but the dispose reading would
-- fail for lack of a price, so the transfer reading is preferred).
-- Mirrored postings which can't be a transfer counterpart stay
-- unclassified and invisible to counterpart detection; afterwards
-- 'journalStripBalancerCopiedBases' removes their annotations, so
-- downstream code and reports only ever see user-written or
-- lot-machinery-derived cost bases.
hasBalancerCopiedBasis :: Posting -> Bool
hasBalancerCopiedBasis p =
  not (hasAmount (originalPosting p)) && any (isJust . acostbasis) (amountsRaw (pamount p))

-- | Remove balancer-copied cost basis annotations (see
-- 'hasBalancerCopiedBasis') from postings that lot classification left
-- unclassified, now that lot processing has used them as evidence.
-- Lot-processed (classified) postings are left alone: lot calculation
-- legitimately gives machinery-derived cost bases to postings whose amounts
-- were inferred, eg the per-lot fragments of an elided transfer source.
journalStripBalancerCopiedBases :: Journal -> Journal
journalStripBalancerCopiedBases = journalMapPostings strip
  where
    strip p
      | hasBalancerCopiedBasis p && not (isClassifiedPosting p) =
          p{pamount = mapMixedAmount (\a -> a{acostbasis = Nothing}) (pamount p)}
      | otherwise = p

-- | True if this posting involves a lotful commodity in an asset account
-- but has no _ptype tag (wasn't classified as acquire/dispose/transfer/gain).
-- Postings with zero amount in the lotful commodity are exempt (no lot tracking needed).
isUnclassifiedLotfulPosting :: Journal -> Posting -> Bool
isUnclassifiedLotfulPosting j p =
  isReal p
  && hasAmount p
  && not (isLotPosting p)
  && isJust (journalLotDirection j (paccount p))  -- an asset or liability account
  -- lots: NONE accounts' postings are exempt (not lot-tracked).
  && not (journalAccountUsesNoLots j (lotBaseAccount (paccount p)))
  && hasNonzeroLotfulAmount
  -- Postings with balancer-copied basis annotations are deliberately left
  -- unclassified (see 'hasBalancerCopiedBasis'); the posting they mirror
  -- produces the relevant error.
  && not (hasBalancerCopiedBasis p)
  where
    lotfulAmts = filter (journalCommodityUsesLots j . acommodity) (amountsRaw (pamount p))
    -- Flag only when the lotful commodity itself has nonzero quantity.
    hasNonzeroLotfulAmount = any ((/= 0) . aquantity) lotfulAmts

-- | Build an error message for an unclassified lotful posting.
-- Takes the transaction and the 0-based posting index for precise source location.
-- The excerpt shows the transaction as the user wrote it: postings are
-- reverted to their original (parse time) form and generated postings are
-- dropped, so it matches the journal file rather than the processed
-- in-memory entry (#2686). When the problem posting's amount was inferred
-- (and so is not visible in the excerpt), it is mentioned in the message.
unclassifiedLotWarning :: Journal -> Transaction -> Int -> Posting -> String
unclassifiedLotWarning j t idx p =
  let amts = amountsRaw (pamount p)
      lotfulCommodities = [acommodity a | a <- amts, journalCommodityUsesLots j (acommodity a)]
      source = case lotfulCommodities of
        (c:_) -> T.unpack c ++ " is declared lotful (commodity lots: tag)"
        []    -> "this posting involves a lotful commodity"
      inferrednote = if hasAmount (originalPosting p) then "" else
        " (with inferred amount " ++ showMixedAmountOneLine (pamount p) ++ ")"
      (f, line, _, ex) = makePostingErrorExcerpt t idx (\_ _ -> Nothing)
      shortnote
        | journalLotDirection j (paccount p) == Just Short =
            "\n(Liability accounts hold short positions, and transferring those between\n"
            ++ "accounts is not supported yet: cover the position in one account and\n"
            ++ "open it in the other, with prices.)"
        | otherwise = ""
  in printf "%s:%d:\n%s\n" f line ex
     ++ source ++ " but this posting" ++ inferrednote ++ " was not classified as\n"
     ++ "acquire, dispose, or transfer. Lot state will not be updated.\n"
     ++ "Possible fixes: add a cost basis ({$X}), a price (@ $X),\n"
     ++ "or check the account type declaration."
     ++ shortnote

-- Validation and label generation

-- | Validate that user-provided labels don't create duplicate lot ids.
validateUserLabels :: [Transaction] -> Either String ()
validateUserLabels txns =
    case M.toList duplicates of
      [] -> Right ()
      (((c, d, l), t2:_):_) ->
        let (f, line, _, ex) = makeTransactionErrorExcerpt t2 (const Nothing)
        in Left $ printf (unlines [
              "%s:%d:"
             ,"%s"
             ,"lot id is not unique: commodity %s, date %s, label \"%s\""
             ]) f line ex (T.unpack c) (show d) (T.unpack l)
      _ -> Right ()  -- shouldn't happen
  where
    labeled = [ ((acommodity a, getLotDate t cb, l), t)
              | t <- txns
              , p <- tpostings t
              , isAcquirePosting p
              , a <- amountsRaw (pamount p)
              , Just cb <- [acostbasis a]
              , Just l  <- [cbLabel cb]
              ]
    txnsByKey = foldl' (\m (k, t) -> M.insertWith (++) k [t] m) M.empty labeled
    duplicates = M.filter (\ts -> length ts > 1) txnsByKey

-- | Find (commodity, date) pairs where there are multiple unlabeled
-- acquisitions, and thus need auto-generated labels to disambiguate.
-- Acquisitions with a user-provided label are already unique by that label,
-- so they don't force unlabeled siblings on the same date to be labelled.
-- (Duplicate user labels on the same date are caught later by the
-- duplicate-lot-id check in 'processAcquirePosting'.)
-- Bare acquire postings (no acostbasis) use the transaction date.
findDatesNeedingLabels :: [Transaction] -> S.Set (CommoditySymbol, Day)
findDatesNeedingLabels txns =
    M.keysSet $ M.filter (> 1) counts
  where
    counts = foldl' countAcquire M.empty
      [ (acommodity a, acquireDate t a)
      | t <- txns
      , p <- tpostings t
      , isAcquirePosting p
      , a <- amountsRaw (pamount p)
      , isNothing (acostbasis a >>= cbLabel)   -- only count unlabeled
      ]
    countAcquire m (c, d) = M.insertWith (+) (c, d) (1 :: Int) m
    acquireDate t a = case acostbasis a of
      Just cb -> getLotDate t cb
      Nothing -> tdate t

-- | A one-line summary of how lot classification read a transaction's
-- postings, to include at the end of error messages about it (see 'appendPostingsReadAs'):
-- each non-generated posting's classification ("_ptype" tag value, or
-- "unclassified") in posting order, plus a count of any generated postings.
-- Returns "" when classification hasn't run yet (no posting has a ptype
-- tag), eg for errors raised at earlier pipeline stages.
-- The excerpt always shows what the user wrote; this line shows how
-- hledger interpreted it, since the interpretation (and any error arising
-- from it) may not be obvious from the entry alone.
postingsReadAs :: Transaction -> String
postingsReadAs t
  | not (any isClassifiedPosting ps) = ""
  | otherwise =
      "Postings were read as: " ++ intercalate ", " (map readAs written)
      ++ (case generated of
            [] -> ""
            gs -> "; and generated: " ++ intercalate ", " (map readAs gs))
      ++ "."
  where
    ps = tpostings t
    generated = filter isGeneratedPosting ps
    written = writtenPostings t
    readAs p = case lookup "_ptype" (ptags p) of
      Just ptype -> T.unpack ptype
      Nothing | postingHasTag lotParentAssertionTagName p -> "balance-assertion"
              | otherwise -> "unclassified"

-- | Append a summary of how a transaction's postings were classified ('postingsReadAs'),
-- if they were, as the last line of a lot error message about that transaction.
-- (It goes last, so the explanation comes first, eg as the first line of a flycheck message.)
appendPostingsReadAs :: Transaction -> String -> String
appendPostingsReadAs t msg = case postingsReadAs t of
  "" -> msg
  r  -> dropWhileEnd (== '\n') msg ++ "\n\n" ++ r

-- | Format a verbose error prefix for a transaction: "file:line:\nexcerpt\n\n".
-- Prepend to an error message to show source position and a transaction excerpt,
-- rendered as the user wrote it ('transactionAsWritten').
txnErrPrefix :: Transaction -> String
txnErrPrefix t = printf "%s:%d:\n%s\n" f line ex
  where (f, line, _, ex) = makeTransactionErrorExcerpt (transactionAsWritten t) (const Nothing)

-- | Like 'txnErrPrefix', but showing and marking the line of
-- the posting at this 0-based index in the transaction.
postingErrPrefix :: Transaction -> Int -> String
postingErrPrefix t i = printf "%s:%d:\n%s\n" f line ex
  where (f, line, _, ex) = makePostingErrorExcerpt t i (\_ _ -> Nothing)

-- | Emit a dbg5 trace for a lot operation: "lots: FILE:LINE DATE DESC: message".
lotDbg :: Transaction -> String -> a -> a
lotDbg t msg = dbg5With (\_ -> "lots: " ++ txnDbgPrefix t ++ ": " ++ msg)

-- | Format a one-line transaction summary for debug traces: "FILE:LINE DATE DESC".
txnDbgPrefix :: Transaction -> String
txnDbgPrefix t = printf "%s:%d %s %s" f line (show (tdate t)) (T.unpack (tdescription t))
  where (f, line, _, _) = makeTransactionErrorExcerpt t (const Nothing)

-- | Get the lot date from cost basis, falling back to the transaction date.
getLotDate :: Transaction -> CostBasis -> Day
getLotDate t cb = fromMaybe (tdate t) (cbDate cb)

-- | Generate a label for a lot that needs one (due to same-date collision).
-- Uses the smallest sequence number, formatted as four (or more) digits
-- ("0001", "0002", ...), that isn't already a label of an existing same-date
-- lot. Skipping used numbers avoids colliding with user-provided labels
-- that happen to be in the same format. Fully disposed lots remain visible
-- here as tombstones (see 'reduceLotState'), so their labels are not reused.
generateLabel :: CommoditySymbol -> Day -> LotState -> T.Text
generateLabel commodity date lotState = nextFree 1
  where
    existingLots = M.findWithDefault M.empty commodity lotState
    -- Use takeWhileAntitone/dropWhileAntitone for O(log n) range extraction.
    -- LotId is ordered by date first, so same-date lots form a contiguous range.
    sameDate = M.takeWhileAntitone (\(LotId d _) -> d == date)
             $ M.dropWhileAntitone (\(LotId d _) -> d < date) existingLots
    usedLabels = S.fromList $ mapMaybe (\(LotId _ ml) -> ml) (M.keys sameDate)
    nextFree :: Int -> T.Text
    nextFree n =
      let l = T.pack (printf "%04d" n)
      in if S.notMember l usedLabels then l else nextFree (n + 1)

-- Transaction dispatch

-- | Process a single transaction: transform its acquire, dispose, and transfer postings.
-- Transfer pairs are processed first (so that transferred lots are available for
-- subsequent disposals in the same transaction), then acquire and dispose postings.
-- Accumulates (LotState, [Transaction]) — transactions in reverse order.
processTransaction :: M.Map CommoditySymbol AmountStyle -> Bool -> Journal -> S.Set (CommoditySymbol, Day) -> (LotState, [Transaction]) -> Transaction
                       -> Either String (LotState, [Transaction])
processTransaction styles verbosetags j needsLabels (ls, acc) t = do
    -- Partition postings into transfer pairs and others
    let (transferFroms, transferTos, otherPs) = partitionTransferPostings (tpostings t)
        hasEquityOther = any (isEquityPosting j) otherPs
    -- Closing equity transfer: transfer-from postings with no transfer-to counterpart,
    -- where an equity posting receives the lots (e.g. close --clopen --lots).
    -- Reduce lots from state, and rewrite each transfer-from posting onto the
    -- selected lots' subaccounts; pass other postings through unchanged (equity does not track lots).
    if not (null transferFroms) && null transferTos && hasEquityOther
      then do
        (ls', allPsR) <- foldM (\(st, qs) (i, p) ->
            if isTransferFromPosting p
            then do
              (st', ps') <- reduceLotTransferToEquity styles verbosetags j t st i p
              return (st', reverse ps' ++ qs)
            else return (st, p : qs)
          ) (ls, []) (zip [0..] (tpostings t))
        finish ls' $ transactionPriceEquityTransfers j t{tpostings = reverse allPsR}
    -- Opening equity transfer: transfer-to postings with no transfer-from counterpart,
    -- where an equity posting is the source (e.g. opening balances from close --clopen --lots).
    -- Process transfer-to postings as acquires to add lots to the state.
    else if null transferFroms && not (null transferTos) && hasEquityOther
      then do
        -- Build map of processed transfer-to postings, then reconstruct in original order.
        let indexedTos = [(i, p) | (i, p) <- zip [0..] (tpostings t), isTransferToPosting p]
        (ls', toMap) <- foldM (\(st, m) (i, p) -> do
            (st', p') <- processAcquirePosting styles j needsLabels txnDate t st i p
            return (st', M.insert i p' m)
          ) (ls, M.empty) indexedTos
        let allPs = [maybe p id (M.lookup i toMap) | (i, p) <- zip [0..] (tpostings t)]
        finish ls' $ transactionPriceEquityTransfers j t{tpostings = allPs}
    else do
        let indexedFroms = [(i, p) | (i, p) <- zip [0..] (tpostings t), isTransferFromPosting p]
            indexedTos   = [(i, p) | (i, p) <- zip [0..] (tpostings t), isTransferToPosting p]
            -- Fee-split dispose postings, which are by construction in the
            -- transfer source account (where the lots already exist).
            indexedFeeDisposes =
              [(i, p) | (i, p) <- zip [0..] (tpostings t)
                      , isDisposePosting p, postingHasTag feesplitPostingTagName p]
        -- Process fee-split disposes before the transfer pairs, so the
        -- disposal method in effect (FIFO, LIFO, ...) selects from the full
        -- pre-transfer lot set - eg under FIFO a transfer fee consumes the
        -- oldest lot - and the transfer carries the remainder. (#2692)
        (ls0, disposeMap) <- foldM processOneFeeDispose (ls, M.empty) indexedFeeDisposes
        groups <- groupIndexedTransferPostings t indexedFroms indexedTos
        -- Then walk all postings in original order, processing each transfer
        -- group when its first posting is reached, and substituting expanded results.
        let groupsByFirst = M.fromList [(i, g) | g@(_, ifroms, itos) <- groups, i <- take 1 (sort (map fst (ifroms ++ itos)))]
        (ls'', allPs) <- foldMPostings ls0 [] (zip [0..] (tpostings t)) disposeMap groupsByFirst
        finish ls'' t{tpostings = reverse allPs}
  where
    txnDate = tdate t

    -- Finish the processed transaction: record its in-kind disposals at cost, and accumulate it.
    finish ls' t' = (\t'' -> (ls', t'' : acc)) <$> transactionPriceInKindDisposals verbosetags j t t'

    -- Process a fee-split dispose posting; record expanded postings keyed by original index.
    processOneFeeDispose (st, m) (i, p) = do
      (st', newPs) <- processDisposePosting styles verbosetags j t st i p
      return (st', M.insert i newPs m)

    -- Walk postings in original order, looking up already-processed results,
    -- processing a transfer group when its first posting is reached, or
    -- processing the posting normally.
    foldMPostings :: LotState -> [Posting] -> [(Int, Posting)] -> M.Map Int [Posting] -> M.Map Int (CommoditySymbol, [(Int, Posting)], [(Int, Posting)])
                  -> Either String (LotState, [Posting])
    foldMPostings st acc' [] _ _ = Right (st, acc')
    foldMPostings st acc' ips@((i,p):ps) tmap groups
      | Just g <- M.lookup i groups = do
          (st', m') <- processTransferGroup styles verbosetags j t st g
          foldMPostings st' acc' ips (M.union tmap m') (M.delete i groups)
      | Just expanded <- M.lookup i tmap =
          foldMPostings st (reverse expanded ++ acc') ps tmap groups
      | isAcquirePosting p = do
          (st', p') <- processAcquirePosting styles j needsLabels txnDate t st i p
          foldMPostings st' (p':acc') ps tmap groups
      | isDisposePosting p = do
          (st', newPs) <- processDisposePosting styles verbosetags j t st i p
          foldMPostings st' (reverse newPs ++ acc') ps tmap groups
      | isUnclassifiedLotfulPosting j p =
          Left (unclassifiedLotWarning j t i p)
      | otherwise =
          foldMPostings st (p:acc') ps tmap groups

-- | Find these postings' in-kind outflow of a lot commodity, if any: their priceless
-- dispose postings of it, and their uncosted receipts of it by non-lot accounts
-- (not asset or liability, or opted out with lots: NONE), when the two total quantities
-- are equal. Eg a transfer fee paid in kind, a gift, or inventory used.
-- Equity conversion postings are not receipts (they represent a sale's cost).
-- Each is returned with its index in the postings, and its amount.
inKindOutflow :: Journal -> CommoditySymbol -> [Posting] -> Maybe ([(Int, (Posting, Amount))], [(Int, (Posting, Amount))])
inKindOutflow j c ps
  | total receipts > 0 && total receipts == negate (total disposals) = Just (disposals, receipts)
  | otherwise = Nothing
  where
    total = sum . map (aquantity . snd . snd)
    disposals = amountsWhere (\p a -> isDisposePosting p && aquantity a < 0)
    receipts  = amountsWhere (\p a -> not (isClassifiedPosting p) && not (journalAccountHoldsLots j (paccount p))
                                      && not (postingHasTag conversionPostingTagName p) && aquantity a > 0)
    amountsWhere f = [ (i, (p, a)) | (i, p) <- zip [0..] ps, isReal p, [a] <- [amountsRaw (pamount p)]
                     , acommodity a == c, isNothing (acost a), f p a ]

-- | Record a lot-processed transaction's in-kind outflows - disposals without a price,
-- whose units are received by non-lot accounts, such as a transfer fee paid in kind,
-- a gift, or inventory used - as disposals at cost basis (see SPEC-lots.md).
--
-- For each lot commodity with an in-kind outflow (see 'inKindOutflow'):
-- each dispose fragment gets a total transacted cost equal to its cost basis
-- (so its gain is zero), and each receiving posting gets a total cost equal to the basis
-- of the lots it received, distributing the fragments across the receiving postings
-- in posting order. So the entry balances at cost, as it does in its own commodity.
-- These postings are marked with the @_atcost-disposal@ hidden tag, so they can be reviewed.
-- The receiving postings' original amounts are kept, so print shows the entry as written.
--
-- An error (citing the entry as read, t0) if a receiving posting receives lots whose bases are in different commodities.
-- Covering a short position in kind is not handled.
transactionPriceInKindDisposals :: Bool -> Journal -> Transaction -> Transaction -> Either String Transaction
transactionPriceInKindDisposals verbosetags j t0 t =
  (\ps -> t{tpostings = ps}) <$> foldM priceCommodity (tpostings t) commodities
  where
    commodities = S.toList $ S.fromList [acommodity a | p <- tpostings t, isDisposePosting p, a <- amountsRaw (pamount p)]
    tag = postingAddHiddenAndMaybeVisibleTag False verbosetags (atcostDisposalTagName, "")

    priceCommodity ps c
      | Just (disposals, receipts) <- inKindOutflow j c ps
      -- after lot selection each dispose fragment is from one lot, and has its unit cost basis
      , Just fragments <- mapM (\(i, (_, a)) -> (\b -> (i, (a, b))) <$> (acostbasis a >>= cbCost)) disposals = do
          receiptCosts <- M.fromList <$> distribute (map snd fragments) receipts
          let fragmentBases = M.fromList fragments
              price i p
                | Just (a, b) <- M.lookup i fragmentBases =
                    tag p{pamount = mixedAmount a{acost = Just (fragmentCost a b)}}
                | Just (a, cost) <- M.lookup i receiptCosts =
                    tag p{pamount = mixedAmount a{acost = Just (TotalCost cost)}, poriginal = Just (originalPosting p)}
                | otherwise = p
          Right $ zipWith price [0..] ps
      | otherwise = Right ps
      where
        -- A fragment's total cost: its (signed) quantity times its unit basis. A total cost is exact,
        -- where a unit cost's display could be rounded (eg an average cost), and not re-read as balanced.
        fragmentCost a b = TotalCost $ amountSetFullPrecisionUpTo Nothing
          b{aquantity = multiplyQuantities (aquantity a) (aquantity b), acost = Nothing, acostbasis = Nothing}

        -- Give each receipt, in order, the total basis of the next fragment quantities it received
        -- (splitting a fragment at receipt boundaries).
        distribute :: [(Amount, Amount)] -> [(Int, (Posting, Amount))] -> Either String [(Int, (Amount, Amount))]
        distribute _ [] = Right []
        distribute queue ((i, (p, a)) : rest) = do
          let (pieces, queue') = takeQty (aquantity a) queue
          cost <- piecesCost p pieces
          ((i, (a, cost)) :) <$> distribute queue' rest

        -- Take this (positive) quantity from the front of a queue of
        -- (negative) fragment amounts and their unit bases, as (quantity, unit basis) pieces.
        takeQty :: Quantity -> [(Amount, Amount)] -> ([(Quantity, Amount)], [(Amount, Amount)])
        takeQty r queue | r <= 0 = ([], queue)
        takeQty _ [] = ([], [])
        takeQty r ((a, b) : queue)
          | q <= r    = first ((q, b) :) (takeQty (r - q) queue)
          | otherwise = ([(r, b)], (a{aquantity = negate (q - r)}, b) : queue)
          where q = negate (aquantity a)

        -- The total cost of some received pieces: exactly the sum of their quantities times their unit bases.
        piecesCost p pieces = case pieces of
          (_, b) : _ | all ((== acommodity b) . acommodity . snd) pieces ->
            Right $ amountSetFullPrecisionUpTo Nothing
                      b{aquantity = sum [multiplyQuantities q (aquantity b') | (q, b') <- pieces], acost = Nothing, acostbasis = Nothing}
          _ -> Left $ txnErrPrefix t0
                 ++ T.unpack (paccount p) ++ " receives " ++ T.unpack c ++ " without a price,\n"
                 ++ "so it is recorded at the cost basis of the lots it receives;\n"
                 ++ "but their bases are in different commodities ("
                 ++ intercalate ", " (S.toList $ S.fromList [T.unpack (acommodity b) | (_, b) <- pieces])
                 ++ "), and a posting can have only one cost.\n"
                 ++ "Please write the price of this disposal (with @ or @@)."

-- | Record a lot-processed equity transfer - lots moved to or from equity accounts, which
-- don't hold lots, as in closing and opening balances entries - at cost basis:
-- each lot posting gets a total transacted cost equal to its lots' cost basis, and each equity
-- amount gets a total cost equal to the basis of the lots it represents, distributing the lots
-- across the equity amounts in order. So the entry balances at cost, as it does in its own
-- commodity, and cost reports (-B) balance even when just one of a closing/opening pair is present.
-- The equity postings' original amounts are kept, so print shows the entry as written;
-- print -x shows the costs, and that re-reads as acquisitions or disposals at cost, with the same lots.
--
-- This is like 'transactionPriceInKindDisposals', for lots moving in either direction.
-- A commodity is left as it was if its equity amounts don't add up to its lot amounts,
-- or if an equity amount would represent lots whose bases are in different commodities.
transactionPriceEquityTransfers :: Journal -> Transaction -> Transaction
transactionPriceEquityTransfers j t = t{tpostings = foldl' priceCommodity (tpostings t) commodities}
  where
    isTransfer p = isTransferFromPosting p || isTransferToPosting p
    commodities = S.toList $ S.fromList [acommodity a | p <- tpostings t, isTransfer p, a <- amountsRaw (pamount p)]

    priceCommodity ps c
      | lotqty /= 0, sum (map (aquantity . snd) equityamts) == negate lotqty
      , Just costs <- mapM piecesCost $ distribute lots (map (abs . aquantity . snd) equityamts) =
          zipWith (price $ M.fromList $ zip (map fst equityamts) costs) [0..] ps
      | otherwise = ps
      where
        -- the unpriced lot amounts, with their unit cost bases
        lots = [ (a, b) | p <- ps, isReal p, isTransfer p, a <- amountsRaw (pamount p)
                        , acommodity a == c, isNothing (acost a), Just b <- [acostbasis a >>= cbCost] ]
        lotqty = sum $ map (aquantity . fst) lots
        -- the unpriced equity amounts opposite them, keyed by posting and amount index
        equityamts = [ ((i, k), a) | (i, p) <- zip [0 :: Int ..] ps, isReal p, isEquityPosting j p, not (isClassifiedPosting p)
                                   , not (postingHasTag conversionPostingTagName p)
                                   , (k, a) <- zip [0 :: Int ..] (amountsRaw $ pamount p)
                                   , acommodity a == c, isNothing (acost a), signum (aquantity a) == negate (signum lotqty) ]

        price costs i p
          | isReal p, isTransfer p = p{pamount = mapMixedAmount priceLot (pamount p)}
          | any ((== i) . fst) (M.keys costs) =
              p{pamount = mixed $ zipWith (priceEquity i) [0..] (amountsRaw $ pamount p), poriginal = Just (originalPosting p)}
          | otherwise = p
          where
            priceLot a = case acostbasis a >>= cbCost of
              Just b | acommodity a == c, isNothing (acost a) -> a{acost = Just $ totalCost (aquantity a) b}
              _ -> a
            priceEquity i' k a = maybe a (\cost -> a{acost = Just $ totalCost (signum $ aquantity a) cost}) $ M.lookup (i', k) costs
            -- A total cost of this (signed) quantity times this amount. Total costs are exact,
            -- where a unit cost's display could be rounded (eg a non-terminating average cost).
            totalCost q b = TotalCost $ amountSetFullPrecisionUpTo Nothing
              b{aquantity = multiplyQuantities q (aquantity b), acost = Nothing, acostbasis = Nothing}

    -- Give each of these quantities, in order, the next lot quantities, as (quantity, unit basis) pieces
    -- (splitting lots where needed).
    distribute :: [(Amount, Amount)] -> [Quantity] -> [[(Quantity, Amount)]]
    distribute lots = snd . mapAccumL takeQty [ (abs (aquantity a), b) | (a, b) <- lots ]
      where
        takeQty queue r | r <= 0 = (queue, [])
        takeQty [] _ = ([], [])
        takeQty ((q, b) : queue) r
          | q <= r    = ((q, b) :) <$> takeQty queue (r - q)
          | otherwise = ((q - r, b) : queue, [(r, b)])

    -- The total cost of some pieces, if their bases are in one commodity:
    -- exactly the sum of their quantities times their unit bases.
    piecesCost pieces = case pieces of
      (_, b) : _ | all ((== acommodity b) . acommodity . snd) pieces ->
        Just $ amountSetFullPrecisionUpTo Nothing
                 b{aquantity = sum [multiplyQuantities q (aquantity b') | (q, b') <- pieces], acost = Nothing, acostbasis = Nothing}
      _ -> Nothing

-- | True if the posting is in an equity account.
isEquityPosting :: Journal -> Posting -> Bool
isEquityPosting j p = maybe False isEquityType (journalAccountType j (lotBaseAccount (paccount p)))

-- | Reduce lots from the lot state for a transfer-from posting going to an equity account.
-- Used when lots are transferred to equity (e.g. close --clopen --lots): reduces the lots
-- without requiring a matching transfer-to posting, since equity does not track lots.
-- Like a paired transfer's source, the posting is rewritten onto the full name(s)
-- of the lot(s) it selects, so that account balances agree with the lot state
-- even when it was written with a partial lot subaccount name (eg without a label).
reduceLotTransferToEquity :: M.Map CommoditySymbol AmountStyle -> Bool -> Journal -> Transaction -> LotState -> Int -> Posting
                          -> Either String (LotState, [Posting])
reduceLotTransferToEquity styles verbosetags j t ls i p =
    case [(a, cb) | a <- amountsRaw (pamount p), Just cb <- [acostbasis a], isLotOutflow dir a] of
      [(a, cb)] -> do
        let commodity = acommodity a
            qty       = abs (aquantity a)
            acct      = lotBaseAccount (paccount p)
            (method, methodSource) = resolveReductionMethodWithSource j p commodity
        selected <- selectLots (method, methodSource) t i "transfer" (tdate t) dir acct commodity qty cb
                      (lotStateForDirection j dir commodity ls)
        ps <- mapM (mkLotPosting acct a method) selected
        let consumed = [(lotId, qty') | (lotId, _, qty') <- selected]
            ps' = case ps of
              [_] -> ps
              _   -> map (postingAddHiddenAndMaybeVisibleTag False verbosetags (lotsplitPostingTagName, "")) ps
        return $ lotDbg t ("equity-transfer " ++ show qty ++ " " ++ T.unpack commodity
                           ++ " from " ++ T.unpack acct
                           ++ " (lots: " ++ showSelectedLots selected ++ ")")
               (reduceLotState acct commodity consumed ls
               ,preserveParentAssertion verbosetags (paccount p) (pbalanceassertion p) ps')
      _ -> Right (ls, [p])  -- no single lot amount (e.g. cash posting): pass through
  where
    -- a liability account's short lots are sent to equity by a positive posting
    dir = journalLotDirectionOrLong j (paccount p)
    mkLotPosting acct a method (lotId, storedAmt, qty) = case acostbasis storedAmt >>= cbCost of
      Nothing -> Left $ txnErrPrefix t ++ "lot " ++ show lotId
                          ++ " for commodity " ++ T.unpack (acommodity a)
                          ++ " has no cost basis (internal error)"
      Just c  ->
        let lotCb = CostBasis{cbDate = Just (lotDate lotId), cbLabel = lotLabel lotId, cbCost = Just c}
            lotName = showLotNameForMethod method (styleLotCbCost styles lotCb)
        in Right p{ paccount  = acct <> ":" <> lotName
                  , pamount   = mixedAmount (amountSetQuantity (negate (lotDirectionSign dir) * qty) a){acostbasis = Just lotCb}
                  , poriginal = Just (originalPosting p)
                  }

-- | Partition a transaction's postings into transfer-from, transfer-to, and others.
partitionTransferPostings :: [Posting] -> ([Posting], [Posting], [Posting])
partitionTransferPostings = go [] [] []
  where
    go froms tos others [] = (reverse froms, reverse tos, reverse others)
    go froms tos others (p:ps)
      | isTransferFromPosting p = go (p:froms) tos others ps
      | isTransferToPosting p   = go froms (p:tos) others ps
      | otherwise               = go froms tos (p:others) ps

-- | Group indexed transfer-from and transfer-to postings by commodity, and
-- check each group's consistency: both sides present, and total from/to
-- quantities equal (#2692). Transfer postings need not pair up one to one:
-- one source posting can feed several destinations, or several sources one
-- destination, as long as the totals match. Within each group, froms and
-- tos keep their posting order: sources select their lots in that order,
-- and destinations receive the selected lots in that order.
-- Cost basis mismatches are caught later by validation, not here.
groupIndexedTransferPostings :: Transaction -> [(Int, Posting)] -> [(Int, Posting)]
  -> Either String [(CommoditySymbol, [(Int, Posting)], [(Int, Posting)])]
groupIndexedTransferPostings _ [] [] = Right []
groupIndexedTransferPostings t froms tos = do
    fromGroups <- groupByCommodity "transfer-from" froms
    toGroups   <- groupByCommodity "transfer-to" tos
    let allComms = S.union (M.keysSet fromGroups) (M.keysSet toGroups)
    mapM (checkCommodityGroup fromGroups toGroups) (S.toList allComms)
  where
    showPos = txnErrPrefix t

    -- Group indexed postings by their lotful commodity.
    groupByCommodity :: String -> [(Int, Posting)] -> Either String (M.Map CommoditySymbol [(Int, Posting)])
    groupByCommodity label ips = do
      tagged <- mapM (\ip -> (,ip) <$> postingCommodity label ip) ips
      Right $ M.map reverse $ M.fromListWith (++) [(c, [ip]) | (c, ip) <- tagged]

    postingCommodity :: String -> (Int, Posting) -> Either String CommoditySymbol
    postingCommodity label (i, p) =
      case partition (isJust . acostbasis) (amountsRaw (pamount p)) of
        -- Any other amounts would be lost (eg cash, when an elided amount receives both lots and cash).
        ([a], others) | all ((== 0) . aquantity) others -> Right $ acommodity a
        -- Transfer-to postings without {} have no cost basis; use the raw commodity.
        _   -> case [acommodity a | a <- amountsRaw (pamount p)] of
                 [c] -> Right c
                 _   -> Left $ postingErrPrefix t i
                          ++ "This " ++ label ++ " posting has amounts in several commodities ("
                          ++ showMixedAmountOneLine (pamount p) ++ ").\n"
                          ++ "In a lot transfer, each posting should have just one commodity;\n"
                          ++ "please write these amounts on separate postings."

    checkCommodityGroup fromGroups toGroups comm = do
      let fs = M.findWithDefault [] comm fromGroups
          ts = M.findWithDefault [] comm toGroups
      case (fs, ts) of
        ([], _) -> Left $ showPos ++ "transfer-to posting for " ++ T.unpack comm
                            ++ " has no matching transfer-from posting"
        (_, []) -> Left $ showPos ++ "transfer-from posting for " ++ T.unpack comm
                            ++ " has no matching transfer-to posting"
        _ -> do
          -- The total from/to quantities must agree; a difference indicates an
          -- analysis failure or an unrecorded fee (#2692). (Transfer fees
          -- should be recorded as their own posting(s) in the same commodity;
          -- hledger then splits off matching disposal(s) automatically.)
          let qtyTotal ips = sum [ abs (aquantity a)
                                 | (_, p) <- ips, a <- amountsRaw (pamount p)
                                 , acommodity a == comm ]
              fromTotal = qtyTotal fs
              toTotal   = qtyTotal ts
          when (fromTotal /= toTotal) $
            Left $ showPos ++ "Mismatched transfer quantities for lot-tracked commodity " ++ T.unpack comm
                       ++ ": " ++ show fromTotal ++ " transferred out but "
                       ++ show toTotal ++ " received.\n"
                       ++ if toTotal > fromTotal
                          then "More was received than sent, which a fee can't explain;\n"
                            ++ "check the entry for sign errors or rounding adjustments."
                          else "If the difference is a fee, you can either\n"
                            ++ "- record the fee expense in the lot-tracked commodity, with posting(s)\n"
                            ++ "  adding up to the missing quantity\n"
                            ++ "- or split the sending posting into a transfer part and fee part(s)\n"
                            ++ "  matching the fee expense(s)."
          Right (comm, fs, ts)

-- | Extract a per-unit cost Amount from an AmountCost, normalising TotalCost by quantity.
-- (A TotalCost carries the amount's sign, so dividing by the signed quantity
-- gives a positive unit cost for a negative posting too.)
-- If quantity is zero, returns the TotalCost amount as-is (avoiding division by zero).
-- Uses 'divideAmountAndUpdatePrecision' so the derived unit cost renders with the
-- quotient's digits rather than inheriting the total cost's narrower display style.
amountCostToUnitCost :: Quantity -> AmountCost -> Amount
amountCostToUnitCost _   (UnitCost c)  = c
amountCostToUnitCost qty (TotalCost c) = divideAmountAndUpdatePrecision qty c

-- | Normalize an amount's transacted cost to UnitCost form (converting TotalCost by dividing by quantity).
-- Returns Nothing if the amount has no transacted cost.
amountNormalizeCostToUnit :: Amount -> Maybe AmountCost
amountNormalizeCostToUnit a = fmap (UnitCost . amountCostToUnitCost (aquantity a)) (acost a)


-- Per-type posting processing

-- | Process a single acquire posting (at this index in the transaction): generate a lot name and append it as a subaccount.
processAcquirePosting :: M.Map CommoditySymbol AmountStyle -> Journal -> S.Set (CommoditySymbol, Day) -> Day -> Transaction -> LotState -> Int -> Posting
                      -> Either String (LotState, Posting)
processAcquirePosting styles j needsLabels txnDate t lotState idx p = do
    let lotAmts = [(a, cb) | a <- amountsRaw (pamount p), Just cb <- [acostbasis a]]
        -- Long (asset) accounts' lots are opened by positive postings,
        -- Short (liability) accounts' by negative ones.
        dir = journalLotDirectionOrLong j (paccount p)
    (lotAmt, cb, isBare) <- case lotAmts of
      [x] -> Right (fst x, snd x, False)
      _   -> do
        let bareAmts = [a | a <- amountsRaw (pamount p), not (isLotOutflow dir a)]
        case bareAmts of
          [a] -> Right (a, CostBasis Nothing Nothing Nothing, True)
          _   -> Left $ postingErrPrefix t idx ++ "acquire posting has no cost basis"

    let commodity = acommodity lotAmt
        date      = fromMaybe txnDate (cbDate cb)

    -- Get the original (pre-balancing) amount to check for explicit transacted price.
    -- A unit cost on the original can be used directly as the cost basis;
    -- a total cost on the balanced amount is normalised to a per-unit cost basis.
    let origAmt = case poriginal p of
          Just orig -> case [a | a <- amountsRaw (pamount orig), acommodity a == commodity] of
                         (a:_) -> a
                         []    -> lotAmt
          Nothing   -> lotAmt

    let maybeLotBasis = case cbCost cb of
          Just c  -> Just c
          Nothing
            | Just (UnitCost c) <- acost origAmt -> Just c
            | Just cost <- acost lotAmt -> Just $ amountCostToUnitCost (aquantity lotAmt) cost
            | otherwise                 -> Nothing

    case maybeLotBasis of
      Nothing | isBare    -> Left $ postingErrPrefix t idx ++ T.unpack commodity
                                      ++ " is lotful but this acquire posting has no cost basis or price.\n"
                                      ++ "No lot will be created."
              | otherwise -> Left $ postingErrPrefix t idx
                                      ++ "This posting creates a new " ++ T.unpack commodity ++ " lot, but its lot annotation "
                                      ++ T.unpack (showLotName cb) ++ " has no cost,\n"
                                      ++ "and there is no price (@ or @@) to infer one from.\n"
                                      ++ "Please add a per-unit cost to the annotation, eg " ++ withExampleCost (showLotName cb) ++ "."
      Just lotBasis -> do
        let cbInferred = isNothing (cbCost cb)
            needsLabel = S.member (commodity, date) needsLabels
            lotLabel'  = cbLabel cb <|> if needsLabel then Just (generateLabel commodity date lotState) else Nothing
            -- If the lot id already exists (e.g. an equity transfer-to on the same date
            -- as a regular acquire, not predicted by findDatesNeedingLabels), auto-generate
            -- a label to disambiguate. Unless this posting restores that same lot.
            existingLots = M.findWithDefault M.empty commodity lotState
            lotId0     = LotId date lotLabel'
            -- A transfer from equity (an opening balance, eg from close --clopen --lots)
            -- restores a lot rather than creating one, so it keeps the id as written
            -- when that is a lot seen before: either one fully consumed earlier (a tombstone,
            -- whose cost is no longer known and so can't be compared), or one held in other
            -- accounts with the same cost - another part of the same lot, as after a transfer.
            -- (Under AVERAGE methods costs are pool costs, which can differ between accounts.)
            restoresLot = isTransferToPosting p && case M.lookup lotId0 existingLots of
              Nothing    -> False
              Just accts -> M.notMember baseAcct accts && all sameCost accts
            sameCost a = methodIsAverage method
              || fmap costKey (acostbasis a >>= cbCost) == Just (costKey lotBasis)
            costKey c = (acommodity c, aquantity c)
            (lotId, lotLabel'')
              | restoresLot = (lotId0, lotLabel')
              | isNothing (cbLabel cb) && M.member lotId0 existingLots
                = let l = generateLabel commodity date lotState
                  in (LotId date (Just l), Just l)
              | otherwise = (lotId0, lotLabel')
            baseAcct = lotBaseAccount (paccount p)
            (method, _methodSource) = resolveReductionMethodWithSource j p commodity
            -- AVERAGEALL pools all same-direction accounts' lots, AVERAGE this account's.
            inPool acct | methodIsGlobal method = journalLotDirectionOrLong j acct == dir
                        | otherwise             = acct == baseAcct

        -- Under AVERAGE/AVERAGEALL, merge this acquisition into the running pool
        -- (returns the new shared per-unit cost and an updated LotState where
        -- every existing pool lot's cbCost has been rewritten to that new cost).
        (lotBasisStored, lotState0) <-
          if methodIsAverage method
          then updatePoolOnAcquire (postingErrPrefix t idx) inPool
                 commodity (abs (aquantity lotAmt)) lotBasis lotState
          else Right (lotBasis, lotState)

        let -- For an inferred cost, widen precision to the commodity style's
            -- declared minimum (eg 2.5 -> 2.50 with 'commodity €1.00'); for
            -- a user-written explicit cost, preserve their formatting.
            widenIfInferred = if cbInferred then widenLotCbCost styles else id
            -- The stored cost basis is styled/widened the same way as the lot
            -- subaccount name, so that later renderings of this lot's name
            -- (on dispose and transfer postings) match the acquire's.
            fullCb     = widenIfInferred $ styleLotCbCost styles
                           CostBasis{cbDate = Just date, cbLabel = lotLabel'', cbCost = Just lotBasisStored}
            lotName    = showLotNameForMethod method fullCb
            -- When cost basis was inferred, fill it in on the user's original cb
            -- so that print shows {$50} not {}. Style it the same way as the
            -- lot subaccount name.
            filledCb   = widenIfInferred $ styleLotCbCost styles cb{cbCost = Just lotBasis}
            -- The lot state stores the full cost basis (date/label/cost).
            -- Under AVERAGE this is the running pool cost; under other methods
            -- it is the original per-acquisition cost.
            -- Lot quantities are stored unsigned (a short lot's posting is
            -- negative; the account's direction supplies the sign).
            lotStateAmt = lotAmt{aquantity = abs (aquantity lotAmt), acostbasis = Just fullCb}
            -- The displayed posting amount preserves the user's literal cost
            -- annotation (filling in only when they wrote `{}`). Under AVERAGE
            -- the running pool cost is a derived state — surfaced via bal -B
            -- and visible on disposal postings (where the user wrote `{}`
            -- and the system fills in the lot's stored cost).
            -- It also shows any generated label (with the date, which a label needs),
            -- so that print -x defines the lot ids its disposals and transfers refer to.
            -- An implicit date (the transaction's) is otherwise left implicit.
            cbShown     = if cbInferred then filledCb else cb
            shownCb     = cbShown{cbLabel = lotLabel''
                                 ,cbDate  = cbDate cbShown <|> (date <$ lotLabel'')}
            postingAmt  = lotAmt{acostbasis = Just shownCb}

        let hasExplicitLotAcct = baseAcct /= paccount p
            expectedAcct = baseAcct <> ":" <> lotName

        -- If the user wrote an explicit lot subaccount, check that its parsed
        -- CostBasis is compatible with the resolved lot's.
        when hasExplicitLotAcct $
          case mergeCostBasisForMethod method cb fullCb of
            Right _ -> Right ()
            Left _  -> Left $ postingErrPrefix t idx ++ "lot subaccount " ++ T.unpack (paccount p)
                              ++ " does not match the resolved lot " ++ T.unpack expectedAcct

        -- Only a live lot (with account entries) is a duplicate; a tombstone
        -- (fully disposed lot, see 'reduceLotState') may be revived by an
        -- explicitly-labelled acquisition, eg re-opening balances after
        -- close --clopen --lots. And an opening balance may restore another
        -- part of a lot held in other accounts (see restoresLot).
        when (not restoresLot && maybe False (not . M.null) (M.lookup lotId existingLots)) $
          Left $ postingErrPrefix t idx ++ "duplicate lot id: " ++ T.unpack lotName
                  ++ " for commodity " ++ T.unpack commodity

        let p' = p{paccount = expectedAcct
                   ,pamount  = mixedAmount postingAmt
                   ,poriginal = Just (originalPosting p)}
        let lotState' = addLotState commodity lotId baseAcct lotStateAmt lotState0
        return $ lotDbg t ("acquired " ++ show (aquantity lotAmt) ++ " "
                           ++ T.unpack commodity ++ " " ++ T.unpack lotName
                           ++ " on " ++ T.unpack baseAcct)
               (lotState', p')
  where
    -- A lot name with an example cost added (cost is shown last), eg {2026-01-01} -> {2026-01-01, $50}.
    withExampleCost name
      | name == "{}" = "{$50}"
      | otherwise    = T.unpack (T.dropEnd 1 name) ++ ", $50}"

-- | Process a dispose posting: match to existing lots using the resolved reduction method,
-- split into multiple postings if the disposal spans multiple lots.
-- Returns the list of resulting postings (one per matched lot).
processDisposePosting :: M.Map CommoditySymbol AmountStyle -> Bool -> Journal -> Transaction -> LotState -> Int -> Posting
                      -> Either String (LotState, [Posting])
processDisposePosting styles verbosetags j t lotState i p = do
    -- Extract lotful amount and lot selector. When cost basis is present, use it directly.
    -- When absent (bare dispose on a lotful commodity), use a wildcard selector.
    let lotAmts = [(a, cb) | a <- amountsRaw (pamount p), Just cb <- [acostbasis a]]
        -- Long (asset) accounts' lots are closed by negative postings,
        -- Short (liability) accounts' by positive ones (covering a short).
        dir = journalLotDirectionOrLong j (paccount p)
        -- The sign of this posting's lot-closing quantities.
        closesign = negate (lotDirectionSign dir)
    (lotAmt, cb, isBare) <- case lotAmts of
      [x] -> Right (fst x, snd x, False)
      _   -> do
        let bareAmts = [a | a <- amountsRaw (pamount p), isLotOutflow dir a]
        case bareAmts of
          [a] -> Right (a, CostBasis Nothing Nothing Nothing, True)
          _   -> Left $ showPos ++ "dispose posting has no cost basis"

    let commodity = acommodity lotAmt

    -- Non-bare dispose (explicit {}) without price is an error - unless the
    -- entry has an in-kind outflow of this commodity (a transfer fee, a donation, etc;
    -- see inKindOutflow): then it
    -- proceeds as a priceless disposal, like a bare one; both are then recorded
    -- at cost basis, with no gain (see transactionPriceInKindDisposals).
    -- This also lets print --lots output of unpriced-fee
    -- transfers (whose fee dispose fragment carries an explicit lot
    -- reference) round-trip (#2692).
    -- Bare dispose without price proceeds to lot matching (but skips gain generation).
    let isInKindOutflow = isJust $ inKindOutflow j commodity (tpostings t)
    case acost lotAmt of
      Nothing | not isBare && not isInKindOutflow ->
        Left $ showPos ++ "dispose posting has no transacted price ("
               ++ (if dir == Short then "buying price, to cover the short" else "selling price")
               ++ ") for " ++ T.unpack commodity
      _ -> do

        unless (isLotOutflow dir lotAmt) $
          Left $ showPos ++ "dispose posting has "
                 ++ (if dir == Short then "non-positive quantity (a short position is covered by a positive posting)"
                                     else "non-negative quantity")
                 ++ " for " ++ T.unpack commodity

        let posQty = abs (aquantity lotAmt)
            (method, methodSource) = resolveReductionMethodWithSource j p commodity
            -- All methods are per-account, scoped to the posting's base account
            -- (stripping any explicit lot subaccount the user may have written).
            scopeAcct = lotBaseAccount (paccount p)

        when (isBare && method == SPECID) $
          Left $ showPos ++ "SPECID requires a lot selector on dispose postings"
                 ++ "\nUsing SPECID (" ++ methodSource ++ ")."

        selected <- selectLots (method, methodSource) t i "disposal" (tdate t) dir scopeAcct commodity posQty cb
                      (lotStateForDirection j dir commodity lotState)

        let baseAcct = lotBaseAccount (paccount p)
            hasExplicitLotAcct = baseAcct /= paccount p
            -- Is the written price just the selected lots' cost basis, rounded ? Ie: it has 8 or more
            -- decimal places (hledger shows an infinite decimal with 8), and equals the basis rounded
            -- to that many places: as a unit price, the lots' common unit basis; as a total price,
            -- their total basis. Such a price is what print -x shows for a disposal at cost (eg an
            -- in-kind one) whose basis is an infinite decimal. It is replaced by the exact basis,
            -- so that re-reading it gives a disposal at cost, not one with a tiny gain.
            priceIsRoundedBasis = fromMaybe False $ do
              cost  <- acost lotAmt
              bases <- mapM (\(_, storedAmt, q) -> (,) q <$> (acostbasis storedAmt >>= cbCost)) selected
              let c = case cost of {UnitCost a -> a; TotalCost a -> a}
                  n = amountDisplayPrecision c
                  exact = case (cost, map (aquantity . snd) bases) of
                    (UnitCost _, b:bs) | all (== b) bs -> Just b
                    (TotalCost _, _) -> Just $ sum [multiplyQuantities q (aquantity b) | (q, b) <- bases]
                    _ -> Nothing
              Just $ n >= defaultMaxDisplayPrecision
                  && all ((== acommodity c) . acommodity . snd) bases
                  && maybe False (\e -> e /= abs (aquantity c) && roundTo n e == abs (aquantity c)) exact
            mkPosting (lotId, storedAmt, consumedQty) = do
              -- Under AVERAGE/AVERAGEALL the stored cost is already the running
              -- pool cost (maintained in lock-step on each acquisition); for
              -- other methods it's the per-acquisition cost. Either way, just
              -- read it from the stored lot.
              origBasis <- case acostbasis storedAmt >>= cbCost of
                Just c  -> Right c
                Nothing -> Left $ showPos ++ "lot " ++ T.unpack (T.pack (show lotId))
                                    ++ " for commodity " ++ T.unpack commodity
                                    ++ " has no cost basis (internal error)"
              let lotCb = CostBasis
                    { cbDate  = Just (lotDate lotId)
                    , cbLabel = lotLabel lotId
                    , cbCost  = Just origBasis
                    }
                  lotName = showLotNameForMethod method (styleLotCbCost styles lotCb)
                  expectedAcct = baseAcct <> ":" <> lotName
              -- If the user wrote an explicit lot subaccount, check that its
              -- parsed CostBasis is compatible with the resolved lot's.
              when hasExplicitLotAcct $
                case mergeCostBasisForMethod method cb lotCb of
                  Right _ -> Right ()
                  Left _  -> Left $ showPos ++ "lot subaccount " ++ T.unpack (paccount p)
                                    ++ " does not match the resolved lot " ++ T.unpack expectedAcct
              let acctWithLot = expectedAcct
                  -- Build the dispose amount: the consumed quantity with the
                  -- closing sign (negative; positive when covering a short),
                  -- keeping the original amount's commodity, style, cost, and cost basis.
                  disposeAmt = (amountSetQuantity (closesign * consumedQty) lotAmt){acostbasis = Just lotCb}
              let -- For disposes without a price (e.g. fee deductions), keep no cost here;
                  -- an in-kind one gets its cost basis later (transactionPriceInKindDisposals).
                  -- When splitting across multiple lots, normalize TotalCost to UnitCost
                  -- (since TotalCost would be wrong for the split quantity) (#2839).
                  -- A price which is the rounded basis becomes each fragment's exact basis, as a total cost.
                  disposeAmt' | isNothing (acost lotAmt) = disposeAmt{acost = Nothing}
                              | priceIsRoundedBasis = disposeAmt{acost = Just $ TotalCost $ amountSetFullPrecisionUpTo Nothing
                                  origBasis{aquantity = multiplyQuantities (aquantity disposeAmt) (aquantity origBasis), acost = Nothing, acostbasis = Nothing}}
                              | length selected > 1 = disposeAmt{acost = amountNormalizeCostToUnit lotAmt}
                              | otherwise = disposeAmt
              Right p{ paccount  = acctWithLot
                     , pamount   = mixedAmount disposeAmt'
                     , poriginal = Just (originalPosting p)
                     }

        newPostings0 <- mapM mkPosting selected
        -- For multi-lot disposals, tag each fragment as a per-lot split so
        -- journalCollapseLotDetail can merge them back to a single posting
        -- (when --lots is off). Single-lot disposals need no tag — they
        -- already represent the user's original posting.
        -- See also [better lot splitting].
        let taggedPostings = case newPostings0 of
              [_] -> newPostings0
              _   -> map (postingAddHiddenAndMaybeVisibleTag False verbosetags (lotsplitPostingTagName, "")) newPostings0
        let consumed  = [(lotId, qty) | (lotId, _, qty) <- selected]
            lotState' = reduceLotState scopeAcct commodity consumed lotState
            -- A single-fragment dispose with no other lots remaining for this
            -- commodity on scopeAcct doesn't need the =* parent-assertion
            -- synthetic: the lot subaccount balance equals the parent balance,
            -- so the user's assertion is correct as-is on the single fragment.
            noOtherLots = all (M.notMember scopeAcct) $ M.elems
                        $ M.findWithDefault M.empty commodity lotState'
            finalPostings = case taggedPostings of
              [_] | noOtherLots -> taggedPostings
              _ -> preserveParentAssertion verbosetags (paccount p) (pbalanceassertion p) taggedPostings

        return $ lotDbg t ("disposed " ++ show posQty ++ " " ++ T.unpack commodity
                           ++ " from " ++ T.unpack scopeAcct
                           ++ " (" ++ show method ++ ", lots: " ++ showSelectedLots selected ++ ")")
               (lotState', finalPostings)
  where
    showPos = txnErrPrefix t

-- [better lot splitting]
-- "If you want it bulletproof: the robust fix is a per-call group ID.
-- In processDisposePosting / the transfer caller, mint a small unique tag value 
-- (e.g. the source position string of p, or a counter, or T.pack (show (psourcepos p)))
-- and store it on each fragment as (lotsplitPostingTagName, groupId).
-- Then mergeLotSplits groups by tag value, not poriginal equality.
-- That removes the "Eq Posting must include something distinguishing" invariant entirely.

-- | Process one commodity's transfer group: select lots from each source
-- (transfer-from) posting's account, in group order, then distribute the
-- selected lots across the destination (transfer-to) postings in group
-- order, splitting lots at destination boundaries. Sources and destinations
-- need not pair up one to one; the group's total from/to quantities have
-- already been checked equal by 'groupIndexedTransferPostings'.
-- Returns the updated LotState and each original posting index's expanded postings.
processTransferGroup :: M.Map CommoditySymbol AmountStyle -> Bool -> Journal -> Transaction -> LotState
                     -> (CommoditySymbol, [(Int, Posting)], [(Int, Posting)])
                     -> Either String (LotState, M.Map Int [Posting])
processTransferGroup styles verbosetags j t lotState0 (commodity, ifroms, itos) = do
    -- Select lots for each transfer-from posting, reducing the lot state.
    (lotState1, fromDoneR) <- foldM doFrom (lotState0, []) ifroms
    let fromDone = reverse fromDoneR
        -- All selected lot fragments, in group order, available for distribution.
        queue0 = [ (lotId, storedAmt, qty, fromAmt)
                 | (_, _, fromAmt, selected) <- fromDone
                 , (lotId, storedAmt, qty) <- selected ]
    -- Distribute the fragments across the transfer-to postings.
    (lotState2, toDoneR, rest) <- foldM doTo (lotState1, [], queue0) itos
    -- The group's totals are equal, so distribution must come out exact.
    unless (null rest) $
      Left $ showPos ++ "could not distribute transferred lots exactly (internal error)"
    fromEntries <- mapM mkFromEntry fromDone
    Right (lotState2, M.fromList (fromEntries ++ reverse toDoneR))
  where
    showPos = txnErrPrefix t

    -- Extract a from posting's lotful amount and lot selector, validate it,
    -- and select the lots it consumes from its account.
    doFrom (st, acc) (i, fromP) = do
      -- When cost basis is present, use it directly as the lot selector.
      -- When absent (bare transfer on a lotful commodity), use a wildcard selector.
      (fromAmt, fromCb) <- case [(a, cb) | a <- amountsRaw (pamount fromP), Just cb <- [acostbasis a]] of
        [x] -> Right x
        _   -> case [a | a <- amountsRaw (pamount fromP), isNegativeAmount a] of
                 [a] -> Right (a, CostBasis Nothing Nothing Nothing)
                 _   -> Left $ showPos ++ "transfer-from posting has no cost basis"
      checkNoTransactedPrice fromP
      when (aquantity fromAmt >= 0) $
        Left $ showPos ++ "transfer-from posting has non-negative quantity for " ++ T.unpack commodity
      let fromQty = negate (aquantity fromAmt)
          -- Transfers are always per-account (scoped to source), but ordering follows the method.
          (method, methodSource) = resolveReductionMethodWithSource j fromP commodity
          fromBaseAcct = lotBaseAccount (paccount fromP)
      selected <- selectLots (method, methodSource) t i "transfer" (tdate t) Long fromBaseAcct commodity fromQty fromCb
                    (lotStateForDirection j Long commodity st)
      let st' = reduceLotState fromBaseAcct commodity [(lid, qty) | (lid, _, qty) <- selected] st
      return $ lotDbg t ("transferred out " ++ show fromQty ++ " " ++ T.unpack commodity
                          ++ " from " ++ T.unpack fromBaseAcct
                          ++ " (lots: " ++ showSelectedLots selected ++ ")")
             (st', (i, fromP, fromAmt, selected) : acc)

    -- Generate a from posting's per-lot display fragments.
    mkFromEntry (i, fromP, fromAmt, selected) = do
      ps <- mapM mk selected
      Right (i, preserveParentAssertion verbosetags (paccount fromP) (pbalanceassertion fromP) (tagIfMulti ps))
      where
        mk (lotId, storedAmt, qty) = do
          lotCb <- lotCbOf lotId storedAmt
          let (fromMethod, _) = resolveReductionMethodWithSource j fromP commodity
              lotName = showLotNameForMethod fromMethod (styleLotCbCost styles lotCb)
              -- Use base accounts to avoid double-appending lot subaccounts.
              fromAcct = lotBaseAccount (paccount fromP) <> ":" <> lotName
              fromAmt' = (amountSetQuantity (negate qty) fromAmt){acostbasis = Just lotCb}
          -- poriginal preserves the user's original annotations, unmodified.
          Right fromP{ paccount = fromAcct
                     , pamount  = mixedAmount fromAmt'
                     , poriginal = Just (originalPosting fromP)
                     }

    -- Give a to posting its share of the selected lot fragments, generating
    -- its display fragments and re-adding the lots under its account.
    doTo (st, acc, queue) (i, toP) = do
      checkNoTransactedPrice toP
      toQty <- case [aquantity a | a <- amountsRaw (pamount toP), acommodity a == commodity, aquantity a > 0] of
        [q] -> Right q
        _   -> Left $ showPos ++ "transfer-to posting has no single positive "
                        ++ T.unpack commodity ++ " amount"
      -- Extract the transfer-to cost basis for optional validation.
      let toCb = case [(a, cb) | a <- amountsRaw (pamount toP), Just cb <- [acostbasis a]] of
                   [(_, cb)] -> Just cb
                   _         -> Nothing
          (portions, queue') = drawFromQueue toQty queue
          (toMethod, _) = resolveReductionMethodWithSource j toP commodity
          toBaseAcct = lotBaseAccount (paccount toP)
      when (sum [qty | (_, _, qty, _) <- portions] /= toQty) $
        Left $ showPos ++ "could not distribute transferred lots exactly (internal error)"
      toPs <- mapM (mkToPosting toMethod toP toCb) portions
      st' <- foldM (addTransferredLot toMethod toBaseAcct) st
                   [(lid, amt, qty) | (lid, amt, qty, _) <- portions]
      return $ lotDbg t ("transferred in " ++ show toQty ++ " " ++ T.unpack commodity
                          ++ " to " ++ T.unpack toBaseAcct)
             (st', (i, preserveParentAssertion verbosetags (paccount toP) (pbalanceassertion toP) (tagIfMulti toPs)) : acc, queue')

    mkToPosting toMethod toP toCb (lotId, storedAmt, qty, fromAmt) = do
      lotCb <- lotCbOf lotId storedAmt
      -- Validate transfer-to cost basis if it has specific fields
      validateToCb toMethod toCb lotCb
      let lotName = showLotNameForMethod toMethod (styleLotCbCost styles lotCb)
          toAcct = lotBaseAccount (paccount toP) <> ":" <> lotName
          toAmt' = (amountSetQuantity qty fromAmt){acostbasis = Just lotCb}
      Right toP{ paccount = toAcct
               , pamount  = mixedAmount toAmt'
               , poriginal = Just (originalPosting toP)
               }

    -- Take fragments totalling the given quantity from the front of the
    -- queue, splitting the boundary fragment if needed.
    drawFromQueue :: Quantity -> [(LotId, Amount, Quantity, Amount)]
                  -> ([(LotId, Amount, Quantity, Amount)], [(LotId, Amount, Quantity, Amount)])
    drawFromQueue 0 queue = ([], queue)
    drawFromQueue _ [] = ([], [])
    drawFromQueue need ((lid, amt, qty, fa):rest)
      | need >= qty = let (taken, rest') = drawFromQueue (need - qty) rest
                      in ((lid, amt, qty, fa):taken, rest')
      | otherwise   = ([(lid, amt, need, fa)], (lid, amt, qty - need, fa):rest)

    -- Check that a transfer posting has no user-written transacted price (@ or @@).
    -- Use originalPosting to distinguish user-written @ from pipeline-inferred acost.
    checkNoTransactedPrice p =
      when (any (isJust . acost) (amountsRaw $ pamount $ originalPosting p)) $
        Left $ showPos ++ "lot transfers should have no transacted price"

    -- For multi-fragment postings, tag each fragment as a per-lot split so
    -- journalCollapseLotDetail can merge them back to a single posting when
    -- --lots is off. Single-fragment postings need no tag.
    tagIfMulti ps = case ps of
      [_] -> ps
      _   -> map (postingAddHiddenAndMaybeVisibleTag False verbosetags (lotsplitPostingTagName, "")) ps

    -- Reconstruct a lot's full cost basis from its id and stored amount.
    lotCbOf lotId storedAmt = case acostbasis storedAmt >>= cbCost of
      Just c  -> Right CostBasis{cbDate = Just (lotDate lotId), cbLabel = lotLabel lotId, cbCost = Just c}
      Nothing -> Left $ showPos ++ "lot " ++ show lotId
                          ++ " for commodity " ++ T.unpack commodity
                          ++ " has no cost basis (internal error)"

    -- If the transfer-to posting has any attributes specified in a lot annotation,
    -- make sure they correspond to the source lot's attributes.
    -- Transfers are not allowed to change a lot's identity.
    -- Under an AVERAGE destination method the cost check is skipped:
    -- the pool's running cost legitimately differs from any written cost
    -- (cf mergeCostBasisForMethod).
    validateToCb _ Nothing _ = Right ()
    validateToCb method (Just toCb') lotCb =
        when (dateMismatch || labelMismatch || costMismatch) $
          Left $ showPos <> unlines
            ["Destination lot info " <> T.unpack (showLotName toCb') <> " does not match the source lot " <> T.unpack (showLotName lotCb) <> "."
            ,"Transfers must preserve the source lot's identity."
            ,"Remove the destination lot annotation, or make it match the source lot's info."
            ]

      where
        dateMismatch  = case cbDate toCb' of
          Just d  -> cbDate lotCb /= Just d
          Nothing -> False
        labelMismatch = case cbLabel toCb' of
          Just l  -> cbLabel lotCb /= Just l
          Nothing -> False
        costMismatch  = not (methodIsAverage method) &&
          case (cbCost toCb', cbCost lotCb) of
            (Just c, Just lc) -> not (lotCostsMatch c lc)
            _                 -> False

    -- Re-add a transferred lot to LotState under the destination account.
    -- If the destination uses an AVERAGE method, first re-average its pool
    -- with the incoming quantity at its carried cost, like an acquisition;
    -- the incoming lot is then stored at the new pool cost. (Under
    -- AVERAGEALL this is a no-op: the lot never left the global pool, so
    -- the carried cost equals the pool cost.)
    addTransferredLot method destAcct ls (lotId, storedAmt, consumedQty)
      | methodIsAverage method = do
          lotCb <- lotCbOf lotId storedAmt
          carried <- maybe (Left $ showPos ++ "lot " ++ show lotId
                              ++ " has no carried cost (internal error)") Right (cbCost lotCb)
          -- (transfers are of long lots only, so AVERAGEALL pools the Long accounts)
          let inPool acct | methodIsGlobal method = journalLotDirectionOrLong j acct == Long
                          | otherwise             = acct == destAcct
          (newAvg, ls') <- updatePoolOnAcquire showPos inPool commodity consumedQty carried ls
          let amt = storedAmt{aquantity = consumedQty, acostbasis = Just lotCb{cbCost = Just newAvg}}
          Right $ addLotState commodity lotId destAcct amt ls'
      | otherwise =
          let amt = storedAmt{aquantity = consumedQty}
          in Right $ addLotState commodity lotId destAcct amt ls

-- Lot state operations

-- | Add an amount to LotState for a specific account/commodity/lot.
-- If the lot already exists on that account, quantities are summed (not overwritten).
-- This can happen when the same lot is transferred to the same destination account
-- by multiple transactions (e.g. two transfers on the same date both move portions
-- of the same lot).
addLotState :: CommoditySymbol -> LotId -> AccountName -> Amount -> LotState -> LotState
addLotState commodity lotId account amt =
  M.insertWith (M.unionWith (M.unionWith addQty)) commodity
    (M.singleton lotId (M.singleton account amt))
  where addQty a1 a2 = a1{aquantity = aquantity a1 + aquantity a2}


-- | Restrict one commodity's lots in a lot state to the accounts with the
-- given lot direction. Long lots (in asset accounts) and short lots (in
-- liability accounts) are separate pools: the global (*ALL) methods and the
-- "other accounts" error summaries should see only one of them.
lotStateForDirection :: Journal -> LotDirection -> CommoditySymbol -> LotState -> LotState
lotStateForDirection j dir commodity =
  M.adjust (M.map (M.filterWithKey (\acct _ -> journalLotDirectionOrLong j acct == dir))) commodity

-- | Select lots to consume using the given reduction method.
-- All methods select from the specified account only.
-- Ordering: FIFO\/FIFOALL oldest-first; LIFO\/LIFOALL newest-first;
-- HIFO\/HIFOALL highest per-unit cost first; AVERAGE\/AVERAGEALL FIFO order;
-- SPECID requires an explicit selector matching one lot.
-- The *ALL variants additionally validate that the selected lots would also be
-- chosen first if all accounts' lots were considered together (see 'validateGlobalCompliance').
-- The lot selector filters which lots are eligible: each non-Nothing field
-- in the selector must match the corresponding field in the lot's cost basis.
-- An all-Nothing selector (from @{}@) matches all lots.
-- Returns a list of (lot id, lot amount, quantity consumed from this lot).
-- Errors if total available quantity in matching lots is insufficient.
-- The lot direction is that of the account (the lot state should already be
-- restricted to that direction, see 'lotStateForDirection'); it is used to
-- suggest a liability account when a long account has no lots to dispose of.
selectLots :: (ReductionMethod, String) -> Transaction -> Int -> String -> Day -> LotDirection -> AccountName -> CommoditySymbol
           -> Quantity -> CostBasis -> LotState
           -> Either String [(LotId, Amount, Quantity)]
selectLots (method, methodSource) t idx operation date direction account commodity qty selector lotState = do
    when (method == SPECID && isWildcardSelector selector) $
      Left $ posStr ++ "SPECID requires an explicit lot selector" ++ methodline
    let allLots = M.findWithDefault M.empty commodity lotState
        -- Flatten to (LotId, Amount) pairs, taking only the specified account's balance.
        flatLots = M.mapMaybe (M.lookup account) allLots
        matchingLots = M.filter (lotMatchesSelector selector) flatLots
    when (M.null matchingLots) $
      Left $ posStr ++
        if M.null flatLots
        then "no " ++ T.unpack commodity
              ++ " lots available for " ++ operation
              ++ " from account " ++ T.unpack account
              ++ " on " ++ show date
              ++ showOtherAccountLots allLots
              ++ shorthint
        else "no lots matching " ++ T.unpack (showLotName selector)
              ++ " for commodity " ++ T.unpack commodity
              ++ " in account " ++ T.unpack account
              ++ " on " ++ show date
              ++ "\nAvailable lots in this account:" ++ showLotList flatLots
    when (method == SPECID && M.size matchingLots > 1) $
      Left $ posStr ++ "lot selector is ambiguous, matches " ++ show (M.size matchingLots)
              ++ " lots in account " ++ T.unpack account ++ ":"
              ++ showLotList matchingLots ++ methodline
    let available = sum [aquantity a | a <- M.elems matchingLots]
    when (available < qty) $
      Left $ posStr ++ "Insufficient lots for commodity " ++ T.unpack commodity
              ++ " in account " ++ T.unpack account
              ++ ": need " ++ show qty ++ " but only " ++ show available ++ " available"
              -- with an explicit lot selector, show what it matched;
              -- for a generic outflow the lot details wouldn't help
              ++ (if isWildcardSelector selector then ""
                  else "\nLots matching " ++ T.unpack (showLotName selector) ++ ":"
                        ++ showLotList matchingLots ++ earlierPostingHint)
              ++ showOtherAccountLots allLots
    let base = methodBaseOrdering method
        orderedLots = case base of
          FIFO    -> M.toAscList matchingLots
          LIFO    -> M.toDescList matchingLots
          HIFO    -> sortOn (Down . lotPerUnitCost) (M.toList matchingLots)
          AVERAGE -> M.toAscList matchingLots
          SPECID  -> M.toAscList matchingLots
          _       -> M.toAscList matchingLots  -- unreachable after methodBaseOrdering
        selected = go qty orderedLots
    when (methodIsGlobal method) $
      first (++ methodline) $
      validateGlobalCompliance method posStr account commodity qty selector lotState selected
    Right selected
  where
    posStr = postingErrPrefix t idx

    -- Postings select their lots in the order written, so an earlier posting in
    -- this transaction may have taken lots which this posting's selector needed.
    earlierPostingHint
      | any takesFromHere (take idx (tpostings t)) =
          "\nAn earlier posting in this transaction also takes " ++ T.unpack commodity ++ " from this account."
          ++ "\nPostings select their lots in the order written; to let this one select first, write it first."
      | otherwise = ""
      where
        takesFromHere p = (isDisposePosting p || isTransferFromPosting p)
          && lotBaseAccount (paccount p) == account
          && any ((== commodity) . acommodity) (amountsRaw (pamount p))

    -- The reduction method and where it came from; appended to the errors
    -- where the method matters (the availability errors omit it).
    methodline = "\nUsing " ++ show method ++ " (" ++ methodSource ++ ")."

    -- A sale from an asset account holding none of the commodity may be a
    -- short sale, which belongs in a liability account.
    shorthint
      | direction == Long && operation == "disposal" =
          "\n(To record a short position, use a liability account.)"
      | otherwise = ""

    go 0 _ = []
    go _ [] = []  -- shouldn't happen after the check above
    go remaining ((lotId, lotAmt):rest)
      | remaining >= lotBal = (lotId, lotAmt, lotBal) : go (remaining - lotBal) rest
      | otherwise           = [(lotId, lotAmt, remaining)]
      where lotBal = aquantity lotAmt

    -- Show lots one per line, at most 10; a final line counts any more,
    -- and another shows the total quantity.
    showLotList :: M.Map LotId Amount -> String
    showLotList lots = concatMap fmt shown ++ more ++ totalline
      where
        (shown, rest) = splitAt 10 (M.toAscList lots)
        fmt (lid, a) = "\n  " ++ T.unpack (showLotName (lotIdToCb lid a))
                        ++ "  " ++ show (aquantity a)
        more = case length rest of
          0 -> ""
          1 -> "\n  ...and 1 more lot"
          n -> "\n  ...and " ++ show n ++ " more lots"
        totalline = "\n  Total: " ++ show (sum (map aquantity (M.elems lots)))
                     ++ " " ++ T.unpack commodity

    -- Summarise this commodity's lots in accounts other than the specified
    -- one: for each account, the total quantity and number of lots; and
    -- when there are several accounts, the total quantity overall.
    showOtherAccountLots :: M.Map LotId (M.Map AccountName Amount) -> String
    showOtherAccountLots allLots' =
      let others = [(acct, a) | (_, acctMap) <- M.toAscList allLots'
                              , (acct, a) <- M.toList acctMap, acct /= account]
          byAcct = M.fromListWith (\(q1, n1) (q2, n2) -> (q1 + q2, n1 + n2))
                     [(acct, (aquantity a, 1 :: Int)) | (acct, a) <- others]
          totalline
            | M.size byAcct < 2 = ""
            | otherwise = "\n  Total: " ++ show (sum [q | (q, _) <- M.elems byAcct])
                           ++ " " ++ T.unpack commodity
      in if M.null byAcct then ""
         else "\nLots of " ++ T.unpack commodity ++ " in other accounts:"
           ++ concatMap fmtAcct (M.toAscList byAcct)
           ++ totalline
      where fmtAcct (acct, (q, n)) = "\n  " ++ T.unpack acct ++ ": "
              ++ show q ++ " " ++ T.unpack commodity
              ++ " in " ++ show n ++ (if n == 1 then " lot" else " lots")

-- | Extract the per-unit cost quantity from a lot entry, for HIFO sorting.
lotPerUnitCost :: (LotId, Amount) -> Quantity
lotPerUnitCost (_, a) = maybe 0 aquantity (acostbasis a >>= cbCost)

-- | Whether a reduction method uses weighted average cost basis for disposals.
methodIsAverage :: ReductionMethod -> Bool
methodIsAverage AVERAGE    = True
methodIsAverage AVERAGEALL = True
methodIsAverage _          = False

-- | Whether a reduction method requires global validation across all accounts.
methodIsGlobal :: ReductionMethod -> Bool
methodIsGlobal FIFOALL    = True
methodIsGlobal LIFOALL    = True
methodIsGlobal HIFOALL    = True
methodIsGlobal AVERAGEALL = True
methodIsGlobal _          = False

-- | Map a *ALL method to its base ordering, or return the method unchanged.
methodBaseOrdering :: ReductionMethod -> ReductionMethod
methodBaseOrdering FIFOALL    = FIFO
methodBaseOrdering LIFOALL    = LIFO
methodBaseOrdering HIFOALL    = HIFO
methodBaseOrdering AVERAGEALL = AVERAGE
methodBaseOrdering m          = m

-- | Flatten lots across all accounts, summing quantities for shared lot IDs.
-- From @Map LotId (Map AccountName Amount)@ to @Map LotId Amount@,
-- combining quantities across accounts (taking the first Amount's metadata).
flattenAllAccountLots :: M.Map LotId (M.Map AccountName Amount) -> M.Map LotId Amount
flattenAllAccountLots = M.mapMaybe flattenAccts
  where
    flattenAccts acctMap =
      case M.elems acctMap of
        []       -> Nothing
        (a:rest) -> Just a{aquantity = aquantity a + sum (map aquantity rest)}

-- | Validate that the per-account selected lots would also be chosen first
-- under a global ordering across all accounts. Errors if lots on other accounts
-- have higher priority than the selected lots.
validateGlobalCompliance :: ReductionMethod -> String -> AccountName -> CommoditySymbol
                         -> Quantity -> CostBasis -> LotState
                         -> [(LotId, Amount, Quantity)] -> Either String ()
validateGlobalCompliance method posStr account commodity qty selector lotState selected = do
    let allLots = M.findWithDefault M.empty commodity lotState
        globalFlat = flattenAllAccountLots allLots
        globalMatching = M.filter (lotMatchesSelector selector) globalFlat
        base = methodBaseOrdering method
        globalOrdered = case base of
          FIFO    -> M.toAscList globalMatching
          LIFO    -> M.toDescList globalMatching
          HIFO    -> sortOn (Down . lotPerUnitCost) (M.toList globalMatching)
          AVERAGE -> M.toAscList globalMatching
          _       -> M.toAscList globalMatching
        -- Greedily consume qty from the globally-ordered list
        globalSelectedIds = S.fromList $ map fst3 $ goConsume qty globalOrdered
        selectedIds = S.fromList [lid | (lid, _, _) <- selected]
        -- Lot IDs that would be globally selected but are NOT in the per-account selection
        -- (i.e. they exist on other accounts and have higher priority)
        higherPriorityElsewhere = S.difference globalSelectedIds selectedIds
    unless (S.null higherPriorityElsewhere) $ do
      -- Build detailed error showing which accounts hold the higher-priority lots
      let otherLots = [(acct, lid, a)
                      | lid <- S.toList higherPriorityElsewhere
                      , Just acctMap <- [M.lookup lid allLots]
                      , (acct, a) <- M.toList acctMap]
          byAcct = M.fromListWith (++) [(acct, [(lid, a)]) | (acct, lid, a) <- otherLots]
          fmtAcct (acct, lots) = "\n  " ++ T.unpack acct ++ ": "
            ++ intercalate ", " [T.unpack (showLotName (lotIdToCb lid a)) ++ "  " ++ show (aquantity a)
                                | (lid, a) <- lots]
          fmtSelected = concatMap (\(lid, a, q) -> "\n  " ++ T.unpack (showLotName (lotIdToCb lid a))
                                                    ++ "  " ++ show q) selected
      Left $ posStr ++ show method ++ ": lot(s) on other account(s) have higher priority than the lots in "
              ++ T.unpack account ++ ":"
              ++ concatMap fmtAcct (M.toAscList byAcct)
              ++ "\nSelected from " ++ T.unpack account ++ ":"
              ++ fmtSelected
              ++ "\nConsider disposing from the account(s) listed above first, or use "
              ++ show (methodBaseOrdering method) ++ " for per-account scope."
  where
    goConsume 0 _ = []
    goConsume _ [] = []
    goConsume remaining ((lotId, lotAmt):rest)
      | remaining >= aquantity lotAmt = (lotId, lotAmt, aquantity lotAmt) : goConsume (remaining - aquantity lotAmt) rest
      | otherwise = [(lotId, lotAmt, remaining)]
    fst3 (x, _, _) = x

-- | Under AVERAGE / AVERAGEALL: integrate a new acquisition into the running
-- pool and return (new shared per-unit cost, lot state with every existing
-- pool lot's stored cbCost updated to that new cost).
--
-- @inPool@ says which accounts' lots make up the pool: for AVERAGEALL, all
-- accounts holding this commodity in the same lot direction (long lots in
-- asset accounts, or short lots in liability accounts); for AVERAGE, just
-- the acquiring account, other accounts having their own independent pools.
updatePoolOnAcquire
  :: String                 -- ^ error-message position prefix
  -> (AccountName -> Bool)  -- ^ inPool: do this account's lots belong to the pool ?
  -> CommoditySymbol
  -> Quantity         -- ^ this acquisition's quantity
  -> Amount           -- ^ this acquisition's per-unit cost
  -> LotState
  -> Either String (Amount, LotState)
updatePoolOnAcquire posStr inPool commodity acqQty acqCost lotState = do
    let commLots = M.findWithDefault M.empty commodity lotState
        -- The per-LotId Amounts belonging to the pool.
        poolAmts accts = M.elems (M.filterWithKey (\acct _ -> inPool acct) accts)
        existingEntries = [(aquantity a, c) | accts <- M.elems commLots
                                            , a     <- poolAmts accts
                                            , Just cb <- [acostbasis a]
                                            , Just c  <- [cbCost cb]]
    -- All pool entries (including this acquisition) must agree on cost commodity.
    case listToMaybe existingEntries of
      Just (_, firstCost) | acommodity firstCost /= acommodity acqCost ->
        Left $ posStr ++ "cannot average lots with different cost commodities"
      _ -> Right ()
    let totalQty  = acqQty + sum [q | (q, _) <- existingEntries]
        totalCost = multiplyQuantities acqQty (aquantity acqCost)
                  + sum [multiplyQuantities q (aquantity c) | (q, c) <- existingEntries]
    when (totalQty == 0) $
      Left $ posStr ++ "cannot average lots with zero total quantity"
    let newAvg = acqCost{aquantity = totalCost / totalQty}
        rewriteAmt a = case acostbasis a of
          Nothing -> a
          Just cb -> a{acostbasis = Just cb{cbCost = Just newAvg}}
        rewriteAccts = M.mapWithKey (\acct a -> if inPool acct then rewriteAmt a else a)
        lotState' = M.insert commodity (M.map rewriteAccts commLots) lotState
    return (newAvg, lotState')

-- | Is this an all-Nothing (wildcard) lot selector, i.e. from @{}@?
isWildcardSelector :: CostBasis -> Bool
isWildcardSelector (CostBasis Nothing Nothing Nothing) = True
isWildcardSelector _ = False

-- | Does a lot match a lot selector?
-- Each non-Nothing field in the selector must match the lot's stored cost basis.
lotMatchesSelector :: CostBasis -> Amount -> Bool
lotMatchesSelector selector a =
    case acostbasis a of
      Nothing    -> False
      Just lotCb -> matchCost (cbCost selector) (cbCost lotCb)
                 && matchField cbDate selector lotCb
                 && matchField cbLabel selector lotCb
  where
    matchField :: Eq b => (CostBasis -> Maybe b) -> CostBasis -> CostBasis -> Bool
    matchField f sel lot = case f sel of
      Nothing -> True   -- selector doesn't constrain this field
      Just v  -> f lot == Just v
    -- Compare costs by commodity and quantity, ignoring style differences
    -- (but accepting a display-rounded rendering, see 'lotCostsMatch').
    matchCost :: Maybe Amount -> Maybe Amount -> Bool
    matchCost Nothing    _          = True
    matchCost (Just _)   Nothing    = False
    matchCost (Just sel) (Just lot) = lotCostsMatch sel lot

-- | Subtract consumed quantities from LotState for a specific account.
-- Removes lot-account entries whose balance reaches zero.
-- A fully consumed lot's id is kept as a tombstone (a lot with no account
-- entries), so that its label is never reused by a later same-date
-- acquisition ('generateLabel'), keeping lot histories unambiguous.
-- Tombstones are invisible elsewhere: lot selection, transfers, and pool
-- updates all look only at lots' per-account amounts.
reduceLotState :: AccountName -> CommoditySymbol -> [(LotId, Quantity)] -> LotState -> LotState
reduceLotState account commodity consumed = M.adjust adjustCommodity commodity
  where
    adjustCommodity lots = foldl' reduceLot lots consumed
    reduceLot lots (lotId, qty) = M.adjust shrinkLot lotId lots
      where
        shrinkLot = M.update (shrinkAmt qty) account
        shrinkAmt q a
          | aquantity a <= q = Nothing
          | otherwise        = Just a{aquantity = aquantity a - q}

-- Debug trace helpers

-- | Reconstruct a CostBasis from a LotId and a stored Amount (for display in trace messages).
lotIdToCb :: LotId -> Amount -> CostBasis
lotIdToCb lid a = CostBasis (Just (lotDate lid)) (lotLabel lid) (acostbasis a >>= cbCost)

-- | Show selected lots for trace messages: "{2026-01-15, $50} 5, {2026-02-01, $60} 3"
showSelectedLots :: [(LotId, Amount, Quantity)] -> String
showSelectedLots = intercalate ", " . map fmt
  where fmt (lid, a, qty) = T.unpack (showLotName (lotIdToCb lid a)) ++ " " ++ show qty
