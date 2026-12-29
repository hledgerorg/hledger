{-|
What hledger-web's report pages share: resolving their parameters into
report options, translating the startup options into url state, and
rendering a report's cells as the page's table.
-}

{-# LANGUAGE LambdaCase        #-}
{-# LANGUAGE NamedFieldPuns    #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards   #-}

module Hledger.Web.ReportPage (
  ReportParams(..),
  ReportParamError(..),
  StickyOpts(..),
  stickyParamNames,
  stickyDefaults,
  parseStickyOpts,
  stickyParams,
  stickyRow,
  reportParams,
  startupUrlState,
  intervalPeriodExpr,
  autoInterval,
  paramSwitch,
  paramError,
  reportProbe,
  pctError,
  AmountMode(..),
  parseValue,
  readParam,
  accumParam,
  calcParam,
  chartParam,
  listParam,
  sortParam,
  flagParam,
  pctParam,
  inferParam,
  costsParam,
  lotsParam,
  equityParam,
  emptyParam,
  closedParam,
  optionsSummary,
  optionsSummaryWith,
  withIntervalInEffect,
  registerKeptParams,
  valueWord,
  amountModeOf,
  setAmountMode,
  addLinkParams,
  labelAllAccounts,
  nestUnderAll,
  deepestDepth,
  parseInterval,
  depthParams,
  columnHeading,
  headingParams,
  removeAttributes,
  relinkDateHeaders,
  reportLinks,
  intervalLinks,
  intervalLinksWith,
  reportTable,
  depthStepper,
  chartReportSpec,
  splitAccountNames,
) where

import Control.Exception qualified as E
import Control.Monad (mfilter, unless)
import Data.Foldable (find, for_, traverse_)
import Data.List (elemIndex, mapAccumL, sortOn, stripPrefix)
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import Data.Text.Encoding qualified as TE
import Data.Time.Calendar (diffDays)
import Network.HTTP.Types.URI (urlEncode)
import Safe (readMay)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Set qualified as Set
import Text.Blaze.Html5 ((!))
import Text.Blaze.Html5 qualified as H
import Text.Blaze.Html5.Attributes qualified as A
import Text.Megaparsec (eof)
import Text.Megaparsec.Error (errorBundlePretty)

import Yesod (HtmlUrl)

import Hledger.Utils.I18n (Translations, tr, trc, trf)
import Hledger
import Hledger.Cli.Anchor (dateTerm, renderPeriodHeading)
import Hledger.Web.Param (Param(..), RowLink(..), linksRowClass, paramPhrase, paramSettings, paramLinks, parseParam)
import Hledger.Web.Widget.Common (AmountMode(..), depthParam, depthTitle, removeDates, valueWord)
import Hledger.Query qualified as Query
import Hledger.Write.Chart (BarLayout(..))
import Hledger.Write.Html (Html, formatCell, nl)
import Hledger.Write.Spreadsheet (Cell(..), Class(..), NumLines, textFromClass)

-- | A report page's parameters, resolved.
data ReportParams = ReportParams {
    rpRopts    :: ReportOpts,
      -- ^ The startup report options with the page's search, period, interval,
      --   and zero-item setting applied, and links made relative. The
      --   accumulation mode is left for the page to set.
    rpRspec    :: ReportSpec,
      -- ^ The startup report spec with those options and the page's query.
    rpInterval :: Interval,
      -- ^ The reporting interval: from the interval parameter, else none.
    rpAccum    :: Maybe BalanceAccumulation,
      -- ^ The accum parameter, if one was given.
    rpValue    :: Maybe AmountMode,
      -- ^ The value parameter, if one was given. rpRopts converts amounts
      --   as it says.
    rpChartLayout :: BarLayout
      -- ^ The chart parameter: the bar layout of a chart with sections
      --   (the statements'), diverging by default.
}

-- | A parameter the page cannot use, with what was given; or a
-- combination of parameters that contradict each other.
data ReportParamError
  = BadInterval String | BadValue Text | BadParamValue Text Text
  | ValuechangeNeedsEnd | GainNotCost | ValueThenUnsupported

-- | The sticky report state: the options in a page's url that every page
-- keeps in its links, even where they shape nothing (the journal and
-- register show the report-shaping ones dimmed), so that a link changes
-- only the control it names. Each page reads it from its url once
-- (getViewData), and writes it into its links with 'stickyParams'.
-- The depth limit is sticky too, but lives in the page's query
-- ('depthParams'). The page-local options (each page's accumulation
-- mode, the register's account and costs, the holdings page's closed
-- positions, the balance sheet's equity) are not here.
data StickyOpts = StickyOpts {
    soInterval    :: Maybe Text,        -- ^ the interval parameter, as given (see 'reportParams')
    soHInterval   :: Maybe Text,        -- ^ the holdings page's own interval parameter, as given
    soValue       :: Maybe AmountMode,  -- ^ the value parameter; none for the startup options' conversion
    soList        :: AccountListMode,
    soTotal       :: Bool,
    soAvg         :: Bool,
    soSort        :: Bool,
    soPct         :: Bool,
    soCalc        :: BalanceCalculation,
    soInfer       :: Bool,
    soDate2       :: Bool,
    soEmptyHidden :: Bool,
    soLots        :: Bool,
    soChart       :: BarLayout
  } deriving (Show)

-- | The sticky state's parameters, in the order 'stickyParams' writes them.
stickyParamNames :: [Text]
stickyParamNames =
  ["interval", "hinterval", "depth", "value", paramName listParam, "total", "avg", paramName sortParam,
   paramName pctParam, paramName calcParam, paramName inferParam, "date2", paramName emptyParam,
   paramName lotsParam, paramName chartParam]

-- | The sticky state of a url with none of its parameters, given the
-- startup report options: their accounts mode and zero balances, and
-- the stock settings for the rest (the server runs with otherwise stock
-- options, see 'startupUrlState').
stickyDefaults :: ReportOpts -> StickyOpts
stickyDefaults ropts = StickyOpts {
    soInterval    = Nothing,
    soHInterval   = Nothing,
    soValue       = Nothing,
    soList        = accountlistmode_ ropts,
    soTotal       = False,
    soAvg         = False,
    soSort        = False,
    soPct         = False,
    soCalc        = CalcChange,
    soInfer       = False,
    soDate2       = False,
    soEmptyHidden = empty_ ropts,
    soLots        = False,
    soChart       = Diverging
  }

-- | Read the sticky state from a page's parameters, given the startup
-- report options. A value the page cannot use leaves that option at its
-- default, and is reported, for the report pages to show (the other
-- pages ignore it). Unknown empty and lots values were never reported,
-- and are not.
parseStickyOpts :: ReportOpts -> [(Text, Text)] -> ([ReportParamError], StickyOpts)
parseStickyOpts ropts params = do
  soValue       <- either (\e -> ([e], Nothing)) pure $ parseValue (param "value")
  soList        <- opt listParam soList
  soTotal       <- flag "total" soTotal
  soAvg         <- flag "avg" soAvg
  soSort        <- opt sortParam soSort
  soPct         <- opt pctParam soPct
  soCalc        <- opt calcParam soCalc
  soInfer       <- opt inferParam soInfer
  soDate2       <- flag "date2" soDate2
  soChart       <- opt chartParam soChart
  pure StickyOpts{
    soInterval    = text "interval",
    soHInterval   = text "hinterval",
    soEmptyHidden = lenient emptyParam soEmptyHidden,
    soLots        = lenient lotsParam soLots,
    ..}
  where
    d = stickyDefaults ropts
    param k = lookup k params
    text = mfilter (not . T.null) . param
    checked dflt = either (\e -> ([e], dflt)) (pure . fromMaybe dflt)
    opt p field = checked (field d) $ readParam p (param $ paramName p)
    flag name field = checked (field d) $ Just <$> parseFlag name (param name)
    lenient p field = fromMaybe (field d) $ either (const Nothing) id $ parseParam p (param $ paramName p)

-- | The parameters for a page's links that keep the sticky state: those
-- of its options not at their defaults (see 'stickyDefaults'), given
-- the startup report options.
stickyParams :: ReportOpts -> StickyOpts -> [(Text, Text)]
stickyParams ropts so =
  [("interval", w)  | Just w <- [soInterval so]] ++
  [("hinterval", w) | Just w <- [soHInterval so]] ++
  [("value", valueWord m) | Just m <- [soValue so], Just m /= amountModeOf ropts] ++
  setting listParam soList ++
  [("total", "1") | soTotal so] ++
  [("avg", "1")   | soAvg so] ++
  setting sortParam soSort ++
  setting pctParam soPct ++
  setting calcParam soCalc ++
  setting inferParam soInfer ++
  [("date2", "1") | soDate2 so] ++
  setting emptyParam soEmptyHidden ++
  setting lotsParam soLots ++
  setting chartParam soChart
  where
    setting :: Eq a => Param a -> (StickyOpts -> a) -> [(Text, Text)]
    setting p field = paramSettings p (field $ stickyDefaults ropts) (field so)

-- | The row of links for one of the sticky options, given its Param and
-- its field of the state, keeping the given parameters; its default is
-- the startup report options' ('stickyDefaults').
stickyRow :: Eq a => Translations -> r -> [(Text, Text)] -> ReportOpts -> StickyOpts -> Param a -> (StickyOpts -> a) -> HtmlUrl r
stickyRow trs route kept ropts so p field =
  paramLinks p trs route kept (field $ stickyDefaults ropts) (field so)

-- | Resolve a report page's parameters: the startup report spec, the
-- search parameter and its parsed query and options, and the page's
-- other parameters: the sticky state (see 'parseStickyOpts'), and accum.
--
-- The interval parameter is a reporting interval as in a period
-- expression ("monthly", "every 2 weeks"), with no dates: the report's
-- dates are the search's date: terms (App.normaliseUrlState moves the
-- intervals typed there to this parameter). "none" is no interval, said
-- explicitly. Without the parameter (or a startup interval), the page
-- picks one to suit the span it reports on, the search's dates within
-- the given journal span (see autoInterval); it is not added to the
-- page's links, so it follows the span as that changes.
reportParams ::
  ReportSpec -> DateSpan -> Text -> Query -> [QueryOpt] -> [(Text, Text)] ->
  Either ReportParamError ReportParams
reportParams rspecOrig jspan qparam q qopts params = do
  let roptsOrig = _rsReportOpts rspecOrig
  StickyOpts{soInterval, soValue = rpValue, soChart = rpChartLayout, soList, soTotal, soAvg,
             soSort, soPct, soCalc = calc, soInfer, soDate2 = dat2, soEmptyHidden} <-
    case parseStickyOpts roptsOrig params of
      (e:_, _) -> Left e
      ([], so) -> Right so
  mivl <- case soInterval of
    Nothing -> Right Nothing
    Just "none" -> Right (Just NoInterval)
    Just t  -> either (Left . BadInterval . errorBundlePretty) (Right . Just) $ parseInterval t
  rpAccum <- readParam accumParam (lookup (paramName accumParam) params)
  let ivl = case (mivl, interval_ roptsOrig) of
        (Just i, _)           -> i
        (Nothing, NoInterval) -> autoInterval $ spanIntersect jspan $ queryDateSpan dat2 q
        (Nothing, startupivl) -> startupivl
      rpInterval = fromMaybe ivl $ intervalFromQueryOpts qopts
      ropts1 =
        maybe id setAmountMode rpValue roptsOrig {
          -- -E means the opposite in hledger-ui and hledger-web: hide
          -- zero items, which are shown by default, as the sidebar does.
          empty_ = not soEmptyHidden,
          balance_base_url_ = Just "",
          date2_ = date2_ roptsOrig || dat2,
          infer_prices_ = infer_prices_ roptsOrig || soInfer,
          querystring_ = filter (not . T.null) (Query.words'' queryprefixes qparam),
          interval_ = rpInterval
        }
      tree = soList == ALTree
  -- The combinations the command line rejects too, judged on the
  -- effective conversion: the value parameter, or startup's options.
  let isEnd (AtEnd _) = True
      isEnd _         = False
      atCost = conversionop_ ropts1 == Just ToCost
      offEnd = rpValue == Just AsRecorded || maybe False (not . isEnd) (value_ ropts1)
  case calc of
    CalcGain | atCost -> Left GainNotCost
    _ | calc `elem` [CalcValueChange, CalcGain], atCost || offEnd -> Left ValuechangeNeedsEnd
    _ -> Right ()
  let
      -- Value changes and gains are figured from period-end market
      -- values; default to that valuation, as the commands do.
      value' | calc `elem` [CalcValueChange, CalcGain], Nothing <- value_ ropts1 = Just $ AtEnd Nothing
             | otherwise = value_ ropts1
      rpRopts = ropts1 {
          value_           = value',
          accountlistmode_ = soList,
          depth_           = if tree then mempty else depth_ ropts1,
          fold_depth_      = if folding then dsFlatDepth (queryDepth q) else Nothing,
          row_total_       = soTotal,
          average_         = soAvg,
          sort_amount_     = soSort,
          percent_         = soPct,
          balancecalc_     = calc
        }
      -- Unlike the journal and register pages, keep any depth limit:
      -- the report reads it from the query, and it is how a balance
      -- report gets summarized (--depth at startup, or depth: in the
      -- search). In tree mode the report is computed without the flat
      -- depth limit instead, and the page folds it to that limit, with
      -- each deeper group openable in place (see reportTable and
      -- hledger.js); fold_depth_ keeps boring parents from being elided
      -- across it. Per-account depth limits still clip, as on the
      -- command line. Depth 0, a single total, has no account to fold
      -- at, so its page puts the clipped report's one row above the
      -- whole tree, folded under it (see nestUnderAll).
      folding = tree
      rpRspec =
        rspecOrig {
          _rsQuery = if folding then simplifyQuery $ filterQuery (not . queryIsFlatDepth) q else q,
          _rsReportOpts = rpRopts
        }
  Right ReportParams{..}

-- | The startup report options and query arguments, expressed as url
-- state: the parameters for the url that browse mode opens and --serve
-- prints. Query arguments and query-expressible options
-- (periods, per-account depths, statuses, -R) become the q parameter's
-- search terms; the other options the pages know, a flat --depth
-- among them, become their parameters.
-- Display preferences without a url spelling (the language, period
-- title style, report titles) stay in the spec; report options the web
-- ui has no vocabulary for (--invert, --transpose, ...) are dropped.
startupUrlState :: ReportSpec -> ([(Text, Text)], ReportSpec)
startupUrlState rspec@ReportSpec{_rsReportOpts = ropts} = (params, rspec')
  where
    params =
      [("interval", p)        | Just p <- [intervalPeriodExpr $ interval_ ropts]] ++
      [("depth", T.pack (show n)) | Just n <- [dsFlatDepth $ depth_ ropts]] ++
      paramSettings accumParam PerPeriod (balanceaccum_ ropts) ++
      [("value", valueWord m) | Just m <- [amountModeOf ropts], m /= AsRecorded] ++
      paramSettings listParam ALFlat (accountlistmode_ ropts) ++
      [("total", "1")         | row_total_ ropts] ++
      [("avg", "1")           | average_ ropts] ++
      paramSettings sortParam False (sort_amount_ ropts) ++
      [("pct", "1")           | percent_ ropts] ++
      paramSettings calcParam CalcChange (balancecalc_ ropts) ++
      [("costs", "1")         | show_costs_ ropts] ++
      [("infer", "1")         | infer_prices_ ropts] ++
      [("date2", "1")         | date2_ ropts] ++
      -- -E means the opposite here: hide the zero balances the web ui
      -- shows by default (cf hideEmptyAccounts).
      [("empty", "0")         | empty_ ropts] ++
      [("q", T.unwords qterms) | not (null qterms)]
    qterms =
      map textQuoteIfNeeded (querystring_ ropts) ++
      dateTerm (date2_ ropts) (periodAsDateSpan $ period_ ropts) ++
      map statusTerm (statuses_ ropts) ++
      ["real:1" | real_ ropts] ++
      depthTerms (depth_ ropts)
    statusTerm s = "status:" <> case s of
      Unmarked -> ""
      Pending  -> "!"
      Cleared  -> "*"
    depthTerms (DepthSpec _ regexps) =
      -- quoted when the regexp has a space, like the query terms
      [textQuoteIfNeeded $ "depth:" <> reString r <> "=" <> T.pack (show n) | (r, n) <- regexps]
    rspec' = rspec{
      _rsQuery = Any,
      _rsQueryOpts = [],
      _rsReportOpts = defreportopts{
        -- startup display preferen
        format_           = format_ ropts,
        balance_base_url_ = balance_base_url_ ropts,
        pretty_           = pretty_ ropts,
        sortspec_         = sortspec_ ropts,
        color_            = color_ ropts,
        layout_           = layout_ ropts,
        period_titles_    = period_titles_ ropts,
        title_            = title_ ropts,
        subreport_titles_ = subreport_titles_ ropts,
        translations_     = translations_ ropts
      }
    }

-- | Parse a reporting interval as in a period expression ("monthly",
-- "every 2 weeks"), with nothing else.
parseInterval :: Text -> Either HledgerParseErrors Interval
parseInterval = parsewith (skipNonNewlineSpaces *> reportingintervalp <* skipNonNewlineSpaces <* eof) . T.toLower

-- | The reporting interval a report page uses when none is chosen, to
-- suit the span it reports on: monthly for up to two years, quarterly
-- for up to six, yearly beyond, which keeps the table to about two dozen
-- columns. Monthly when the span is unknown.
autoInterval :: DateSpan -> Interval
autoInterval spn = case (spanStart spn, spanEnd spn) of
  (Just b, Just e)
    | days > 6 * 366 -> Years 1
    | days > 2 * 366 -> Quarters 1
    where days = diffDays e b
  _ -> Months 1

-- | A parameter's modes as a compact inline switch, eg "List | Tree"
-- beside a report table's account heading: paramLinks' links, given a
-- url maker and the parameters to keep, with the mode shown marked.
paramSwitch :: Eq a => Param a -> Translations -> ([(Text, Text)] -> Text) -> [(Text, Text)] -> a -> a -> Html
paramSwitch p trs url kept dflt current =
  H.span ! A.class_ (H.textValue $ "param-switch " <> paramName p <> "-switch") $
    for_ (paramModes p) $ \a ->
      let (label, title) = paramLabel p trs a
      in if a == current
           then H.span ! A.class_ "current" $ H.toHtml label
           else H.a ! A.href (H.textValue $ url $ kept' ++ paramSettings p dflt a) ! A.title (H.textValue title) $ H.toHtml label
  where kept' = filter ((/= paramName p) . fst) kept

-- | A period expression naming the given reporting interval, none for
-- NoInterval: the inverse of parseInterval.
intervalPeriodExpr :: Interval -> Maybe Text
intervalPeriodExpr = \case
  NoInterval -> Nothing
  Days 1     -> Just "daily"
  Weeks 1    -> Just "weekly"
  Months 1   -> Just "monthly"
  Quarters 1 -> Just "quarterly"
  Years 1    -> Just "yearly"
  Days n     -> Just $ every n "days"
  Weeks n    -> Just $ every n "weeks"
  Months n   -> Just $ every n "months"
  Quarters n -> Just $ every n "quarters"
  Years n    -> Just $ every n "years"
  MonthDay n             -> Just $ "every " <> ordinal n <> " day of month"
  NthWeekdayOfMonth n wd -> (\name -> "every " <> ordinal n <> " " <> name <> " of month") <$> weekdayName wd
  MonthAndDay m d        -> Just $ "every " <> T.pack (show m) <> "/" <> T.pack (show d)
  DaysOfWeek [1,2,3,4,5] -> Just "every weekday"
  DaysOfWeek [6,7]       -> Just "every weekendday"
  DaysOfWeek []          -> Nothing
  DaysOfWeek ds          -> ("every " <>) . T.intercalate "," <$> traverse weekdayName ds
  where
    every n unit = "every " <> T.pack (show n) <> " " <> unit
    ordinal n = T.pack (show n) <> suffix
      where
        suffix | n `mod` 100 `elem` [11, 12, 13] = "th"
               | otherwise = case n `mod` 10 of 1 -> "st"; 2 -> "nd"; 3 -> "rd"; _ -> "th"
    -- The period parser accepts any day number in "every Nth day of
    -- week", so days outside 1-7 arrive here: they have no name, and
    -- their interval yields no period expression.
    weekdayName d = lookup d $ zip [1..] ["monday","tuesday","wednesday","thursday","friday","saturday","sunday"]

-- | Links to the report pages, given as route, label, and title, keeping
-- the given parameters; the page being shown is marked. Unlike the other
-- rows of links, this one needs no label: it is the pages' navigation.
reportLinks :: Eq r => Translations -> r -> [(Text, Text)] -> [(r, Text, Text)] -> HtmlUrl r
reportLinks trs here kept items =
  linksRowClass "reports" ""
    [ RowLink "" (tr trs label) (tr trs title) (route, kept) (route == here) | (route, label, title) <- items ]

-- | Links to the same report page for each reporting interval, keeping
-- the search (and its dates) and the given parameters; the interval
-- being shown is marked.
intervalLinks :: Translations -> r -> [(Text, Text)] -> Text -> Interval -> HtmlUrl r
intervalLinks = intervalLinksWith "interval"

-- | 'intervalLinks' setting this parameter, eg the holdings page's own
-- interval (hinterval).
intervalLinksWith :: Text -> Translations -> r -> [(Text, Text)] -> Text -> Interval -> HtmlUrl r
intervalLinksWith ivlparam trs route kept qparam current =
  -- The D, W, M, Q, and Y keys follow these links, by their words
  -- (hledger.js).
  -- TRANSLATORS: the label before a report's interval links.
  linksRowClass "interval" (tr trs "Interval:")
    [ RowLink (fromMaybe "" mword) label title (link mword) (ivl == current) | (label, title, mword, ivl) <- intervals ]
  where
    -- TRANSLATORS: the interval links above a report: each link's text, and its tooltip.
    intervals :: [(Text, Text, Maybe Text, Interval)]
    intervals =
      [ (trc trs "interval" "None", tr trs "Show one column for the whole period", Just "none",      NoInterval)
      , (tr trs "Yearly",    tr trs "Show a column per year",               Just "yearly",    Years 1)
      , (tr trs "Quarterly", tr trs "Show a column per quarter",            Just "quarterly", Quarters 1)
      , (tr trs "Monthly",   tr trs "Show a column per month",              Just "monthly",   Months 1)
      , (tr trs "Weekly",    tr trs "Show a column per week",               Just "weekly",    Weeks 1)
      , (tr trs "Daily",     tr trs "Show a column per day",                Just "daily",     Days 1)
      ]
    link mword =
      (route, [("q", qparam) | not (T.null qparam)] ++ kept ++ [(ivlparam, w) | Just w <- [mword]])

-- | A parameter that turns something on: "1", or "0" or nothing for off.
parseFlag :: Text -> Maybe Text -> Either ReportParamError Bool
parseFlag name = \case
  Nothing    -> Right False
  Just ""    -> Right False
  Just "0"   -> Right False
  Just "1"   -> Right True
  Just other -> Left $ BadParamValue name other

-- | Read a multiple-choice parameter's value (see 'parseParam'),
-- naming the parameter if the value is unknown.
readParam :: Param a -> Maybe Text -> Either ReportParamError (Maybe a)
readParam p = either (Left . BadParamValue (paramName p)) Right . parseParam p

-- | The accum parameter: whether a report shows balance changes, ending
-- balances, or cumulative totals; absent for the page's own default.
-- The links follow the command line's order: --change, --cumulative,
-- --historical. The H key toggles Ending balances (hledger.js).
accumParam :: Param BalanceAccumulation
accumParam = Param
  { paramName  = "accum"
  , paramModes = [PerPeriod, Cumulative, Historical]
  , paramWord  = \case
      PerPeriod  -> "change"
      Cumulative -> "cumulative"
      Historical -> "historical"
  -- TRANSLATORS: the label before a report's accumulation mode links, and the links' text and tooltips.
  , paramRowLabel = \trs -> tr trs "Show:"
  , paramLabel = \trs -> \case
      PerPeriod  -> (tr trs "Balance changes", tr trs "Show how much each balance changed in each period")
      Cumulative -> (tr trs "Cumulative totals", tr trs "Show each balance's change since the start of the report (--cumulative)")
      Historical -> (tr trs "Ending balances", tr trs "Show each balance at the end of each period, including everything before it")
  }

-- | The calc parameter: what a report's cells calculate, as the balance
-- commands' --valuechange, --gain, and --count flags choose.
calcParam :: Param BalanceCalculation
calcParam = Param
  { paramName  = "calc"
  , paramModes = [CalcChange, CalcValueChange, CalcGain, CalcPostingsCount]
  , paramWord  = \case
      CalcChange        -> "change"
      CalcValueChange   -> "valuechange"
      CalcGain          -> "gain"
      CalcPostingsCount -> "count"
      -- Not offered (not in paramModes), so never in a url.
      _                 -> ""
  -- TRANSLATORS: the label before a report's calculation links, and the links' text and tooltips.
  , paramRowLabel = \trs -> tr trs "Calculate:"
  , paramLabel = \trs -> \case
      CalcChange        -> (trc trs "calculation" "Sums", tr trs "Show sums of postings")
      CalcValueChange   -> (tr trs "Value change", tr trs "Show how period-end market values changed (--valuechange)")
      CalcGain          -> (tr trs "Unrealized gain", tr trs "Show unrealized capital gains: market value minus cost (--gain)")
      CalcPostingsCount -> (tr trs "Posting counts", tr trs "Count the postings instead of summing them (--count)")
      _                 -> ("", "")
  }

-- | The list parameter: show accounts as a flat list or a tree; absent
-- for the page's default, the startup one. The t key toggles them
-- (hledger.js).
listParam :: Param AccountListMode
listParam = Param
  { paramName  = "list"
  , paramModes = [ALFlat, ALTree]
  , paramWord  = \case
      ALFlat -> "flat"
      ALTree -> "tree"
  -- TRANSLATORS: the label before a report's list/tree links, and the links' text and tooltips.
  , paramRowLabel = \trs -> tr trs "Accounts:"
  , paramLabel = \trs -> \case
      ALFlat -> (trc trs "accounts" "List", tr trs "Show accounts as a flat list (--flat)")
      ALTree -> (trc trs "accounts" "Tree", tr trs "Show accounts as a tree (--tree)")
  }

-- | The sort parameter: whether rows are sorted by amount, rather than
-- by account display order (declaration order, otherwise name).
-- The S key toggles By amount (hledger.js).
sortParam :: Param Bool
sortParam = Param
  { paramName  = "sort"
  , paramModes = [False, True]
  , paramWord  = \case
      False -> "account"
      True  -> "amount"
  -- TRANSLATORS: the label before a report's sort links, and the links' text and tooltips.
  , paramRowLabel = \trs -> tr trs "Sort:"
  , paramLabel = \trs -> \case
      False -> (tr trs "By account", tr trs "Sort rows by account display order")
      True  -> (tr trs "By amount", tr trs "Sort rows by their amounts, largest first (-S)")
  }

-- | The chart parameter: how a report's chart lays out each period's amounts:
-- all in one bar above and below zero (the default), or a bar per account type
-- (a statement's sections), side by side.
chartParam :: Param BarLayout
chartParam = Param
  { paramName  = "chart"
  , paramModes = [Diverging, Grouped]
  , paramWord  = \case
      Diverging -> "diverging"
      Grouped   -> "grouped"
  -- TRANSLATORS: the label before a report's chart layout links, and the links' text and tooltips.
  , paramRowLabel = \trs -> tr trs "Chart:"
  , paramLabel = \trs -> \case
      Diverging -> (tr trs "Diverging", tr trs "Chart each period's amounts in one bar, above and below zero (--chart=diverging)")
      Grouped   -> (tr trs "Grouped", tr trs "Chart each period's account types in bars side by side (--chart=grouped)")
  }

-- | A parameter for an option that is off or on, as a command line flag
-- turns it on: "1" is on, "0" (or none, the usual default) off. Given its
-- name, the label before its row of links, and its links' labels.
flagParam :: Text -> (Translations -> Text) -> (Translations -> Bool -> (Text, Text)) -> Param Bool
flagParam name rowlabel label = Param
  { paramName     = name
  , paramModes    = [False, True]
  , paramWord     = \case
      False -> "0"
      True  -> "1"
  , paramRowLabel = rowlabel
  , paramLabel    = label
  }

-- | The pct parameter: whether a report's numbers are shown as
-- percentages of their column's total, as -% does.
pctParam :: Param Bool
pctParam = flagParam "pct"
  -- TRANSLATORS: the label before a report's amounts/percentages links, and the links' text and tooltips.
  (\trs -> tr trs "Numbers:")
  (\trs -> \case
    False -> (trc trs "numbers" "Amounts", tr trs "Show the amounts")
    True  -> (tr trs "Percentages", tr trs "Show each amount as a percentage of its column's total (-%)"))

-- | The infer parameter: whether market prices are inferred from
-- transaction costs too, as --infer-market-prices does, or come only
-- from P directives.
inferParam :: Param Bool
inferParam = flagParam "infer"
  -- TRANSLATORS: the label before a page's market price source links, and the links' text and tooltips.
  (\trs -> tr trs "Prices:")
  (\trs -> \case
    False -> (tr trs "Declared", tr trs "Value amounts using declared market prices (P directives) only")
    True  -> (tr trs "Inferred too", tr trs "Infer market prices from transaction costs too (--infer-market-prices)"))

-- | The costs parameter: whether a register's amounts show the costs
-- recorded with them (10 AAPL @ $95).
costsParam :: Param Bool
costsParam = flagParam "costs"
  -- TRANSLATORS: the label before the register's cost links, and the links' text and tooltips.
  (\trs -> tr trs "Costs:")
  (\trs -> \case
    False -> (trc trs "costs" "Hidden", tr trs "Show amounts without their costs")
    True  -> (trc trs "costs" "Shown", tr trs "Show amounts with the costs recorded in the journal"))

-- | The lots parameter: whether lot detail is shown, each holding's
-- individual lots as lot subaccounts. The L key toggles it (hledger.js).
lotsParam :: Param Bool
lotsParam = flagParam "lots"
  -- TRANSLATORS: the label before a report's lot detail links, and the links' text and tooltips.
  (\trs -> tr trs "Lots:")
  (\trs -> \case
    False -> (trc trs "lots" "Hidden", tr trs "Aggregate each account's lots")
    True  -> (trc trs "lots" "Shown", tr trs "Show each lot separately (--lots)"))

-- | The balance sheet's equity parameter: whether it shows an equity
-- section, as the balancesheetequity command does, or not, as
-- balancesheet does. Absent, the page follows the remembered choice, so
-- its links always name one ('paramLinksExplicit').
equityParam :: Param Bool
equityParam = flagParam "equity"
  -- TRANSLATORS: the label before the balance sheet's links that hide or show equity, and the links' tooltips.
  (\trs -> tr trs "Equity:")
  (\trs -> \case
    False -> (tr trs "Hidden", tr trs "Show assets, liabilities, and net worth, as the balancesheet command does")
    True  -> (tr trs "Shown",  tr trs "Show assets, liabilities, and equity, as the balancesheetequity command does"))

-- | The empty parameter: whether accounts with zero balances are hidden
-- (True). Its words go the direction of the command line's -E: 1 shows
-- them, 0 hides them; without it, the page follows the startup options
-- (see hideEmptyAccounts). The z key follows the other link (hledger.js).
emptyParam :: Param Bool
emptyParam = Param
  { paramName  = "empty"
  , paramModes = [True, False]
  , paramWord  = \case
      True  -> "0"
      False -> "1"
  -- TRANSLATORS: the label before the links that show or hide zero balances, and the links' text and tooltips.
  , paramRowLabel = \trs -> tr trs "Zero balances:"
  , paramLabel = \trs -> \case
      True  -> (tr trs "Hidden", tr trs "Hide accounts whose balances are zero")
      False -> (tr trs "Shown", tr trs "Show accounts whose balances are zero")
  }

-- | The holdings page's closed parameter: whether fully closed positions
-- (commodities no longer held, with realized gains to show) are hidden
-- (True), with words going the direction of -E, like the empty parameter,
-- which keeps meaning zero balances. On this page the z key follows the
-- other link (hledger.js).
closedParam :: Param Bool
closedParam = Param
  { paramName  = "closed"
  , paramModes = [True, False]
  , paramWord  = \case
      True  -> "0"
      False -> "1"
  -- TRANSLATORS: the label before the holdings page's closed-position links, and the links' text and tooltips.
  , paramRowLabel = \trs -> tr trs "Closed positions:"
  , paramLabel = \trs -> \case
      True  -> (trc trs "closed" "Hidden", tr trs "Show only open positions")
      False -> (trc trs "closed" "Shown", tr trs "Also show fully disposed positions and their realized gains (-E)")
  }

-- | Of the parameters the page links keep, those the sidebar's register
-- links keep: the states the register reads, ie the depth limit (which
-- clips its sidebar), the amounts mode, the accounts mode, inferred
-- prices, zero balances, and lot detail. Each such link rewrites the
-- search itself.
registerKeptParams :: [(Text, Text)] -> [(Text, Text)]
registerKeptParams ps = [p | p@(k, _) <- ps, k `elem` ["depth", "value", paramName listParam, "infer", "empty", "lots"]]

-- | The report options a page's parameters set, as short phrases for the
-- closed controls disclosure: the controls' own words where those stand
-- alone ("Monthly", "Tree"), a phrase where a control's word would not
-- ("Shown"). The pages' links carry only the options not at their
-- defaults, so these are the options in effect, listed in the order of
-- the controls' rows. The filters are not here: they are search terms,
-- shown in the search box. The depth is the exception, always listed,
-- since nothing else on the page says it: no depth limit, or one at or
-- beyond the given deepest account's depth, as "Depth all".
optionsSummary :: Translations -> Int -> [(Text, Text)] -> [Text]
optionsSummary = optionsSummaryWith accumParam

-- | Parameters for 'optionsSummary': the given ones, and the interval in
-- effect if none was chosen, ie the one picked to suit the report's span
-- (see 'autoInterval'), which the interval links show marked, so that
-- the summary lists it too.
withIntervalInEffect :: Interval -> [(Text, Text)] -> [(Text, Text)]
withIntervalInEffect ivl ps
  | any ((== "interval") . fst) ps = ps
  | otherwise = ps ++ [("interval", w) | Just w <- [intervalPeriodExpr ivl]]

-- | 'optionsSummary' for a page whose accum parameter's links have
-- their own labels (the holdings page's gains), given by this Param.
optionsSummaryWith :: Param BalanceAccumulation -> Translations -> Int -> [(Text, Text)] -> [Text]
optionsSummaryWith accumP trs deepest = mapMaybe phrase . sortOn (rowOrder . fst)
  where
    -- TRANSLATORS: the depth limit, in the list of options in effect; {depth} is a number, or "all" (translated separately) for no limit.
    depthPhrase n = trf trs "Depth {depth}" [("depth", n)]
    -- TRANSLATORS: no depth limit, as {depth} in "Depth {depth}" in the list of options in effect.
    depthAll = depthPhrase $ trc trs "depth" "all"

    rowOrder k = fromMaybe maxBound $ elemIndex k
      ["equity", "interval", paramName accumParam, "depth", paramName listParam, "value", "infer", "empty", "lots", "closed",
       "total", "avg", "costs", paramName sortParam, "pct", paramName calcParam, "date2", paramName chartParam]
    phrase = \case
      ("interval", "none") -> Nothing
      ("interval", w)     -> Just $ fromMaybe w $ lookup w
        [ ("yearly", tr trs "Yearly"), ("quarterly", tr trs "Quarterly"), ("monthly", tr trs "Monthly")
        , ("weekly", tr trs "Weekly"), ("daily", tr trs "Daily") ]
      -- The depth is always listed, the default too: this is where the
      -- page says what depth it shows. No limit is all, or a depth at or
      -- beyond the deepest.
      ("depth", "all")    -> Just depthAll
      ("depth", n)        -> do
        d <- readMay (T.unpack n) :: Maybe Int
        Just $ if d >= deepest then depthAll else depthPhrase n
      (k, w) | k == paramName accumP -> paramPhrase accumP trs w
      ("value", "none")   -> Just $ tr trs "As recorded"
      ("value", "cost")   -> Just $ trc trs "amounts" "Cost"
      ("value", _)        -> Just $ trc trs "amounts" "Value"
      (k, w) | k == paramName listParam -> paramPhrase listParam trs w
      (k, w) | k == paramName sortParam -> paramPhrase sortParam trs w
      ("pct", "1")        -> Just $ tr trs "Percentages"
      -- TRANSLATORS: the grouped chart layout, in the list of options in effect.
      ("chart", "grouped") -> Just $ tr trs "Grouped chart"
      (k, w) | k == paramName calcParam -> paramPhrase calcParam trs w
      -- TRANSLATORS: options in effect, listed on the closed options disclosure.
      ("total", "1")      -> Just $ trc trs "column" "Total"
      ("avg", "1")        -> Just $ trc trs "column" "Average"
      ("infer", "1")      -> Just $ tr trs "Inferred prices"
      ("empty", "0")      -> Just $ tr trs "Zero balances hidden"
      ("empty", "1")      -> Just $ tr trs "Zero balances shown"
      ("lots", "1")       -> Just $ tr trs "Lots shown"
      ("costs", "1")      -> Just $ tr trs "Costs shown"
      ("closed", "1")     -> Just $ tr trs "Closed positions shown"
      ("closed", "0")     -> Just $ tr trs "Closed positions hidden"
      ("date2", "1")      -> Just $ tr trs "Secondary dates"
      ("equity", "1")     -> Just $ tr trs "Equity shown"
      _                   -> Nothing

-- | The value parameter, mirroring --value's WHEN[,COMM] syntax:
-- "none", "cost", or a valuation "end", "then", "now", or a date, each
-- optionally with a commodity to convert to (end,EUR = -X EUR). None
-- for the startup options' conversion.
parseValue :: Maybe Text -> Either ReportParamError (Maybe AmountMode)
parseValue = \case
  Nothing -> Right Nothing
  Just "" -> Right Nothing
  Just v ->
    let (w, c) = T.break (== ',') v
        mc = mfilter (not . T.null) $ Just $ T.drop 1 c
        ok = Right . Just
    in case (w, mc) of
      ("none", Nothing) -> ok AsRecorded
      ("cost", Nothing) -> ok AtCost
      ("end",  _)       -> ok $ AtVal $ AtEnd mc
      ("then", _)       -> ok $ AtVal $ AtThen mc
      ("now",  _)       -> ok $ AtVal $ AtNow mc
      _ | Just d <- parsedate (T.unpack w) -> ok $ AtVal $ AtDate d mc
      _ -> Left $ BadValue v

-- | Which amount mode report options convert amounts by, if any: only
-- cost combined with a valuation, or conversion to transacted cost, are
-- none of them.
amountModeOf :: ReportOpts -> Maybe AmountMode
amountModeOf ropts =
  case (conversionop_ ropts, value_ ropts) of
    (Just ToCost,           Nothing) -> Just AtCost
    (Just ToCost,           _)       -> Nothing
    (Just ToTransactedCost, _)       -> Nothing
    (_,                     Nothing) -> Just AsRecorded
    (_,                     Just vt) -> Just $ AtVal vt

-- | Report options converting amounts by the given mode, and no other way.
setAmountMode :: AmountMode -> ReportOpts -> ReportOpts
setAmountMode mode ropts =
  case mode of
    AsRecorded -> ropts{conversionop_ = Just NoConversionOp, value_ = Nothing}
    AtCost     -> ropts{conversionop_ = Just ToCost,         value_ = Nothing}
    AtVal vt   -> ropts{conversionop_ = Just NoConversionOp, value_ = Just vt}

-- | Add query parameters to a cell's link, if it has one. The values
-- are url-encoded (interval words like "every 2 weeks", and value
-- parameters carrying a commodity, are not url-safe); the keys are our
-- own constant names.
addLinkParams :: [(Text, Text)] -> Cell b Text -> Cell b Text
addLinkParams [] c = c
addLinkParams params c
  | T.null (cellAnchor c) = c
  | otherwise = c {cellAnchor = cellAnchor c <> sep <> T.intercalate "&" [k <> "=" <> enc v | (k, v) <- params]}
  where
    enc = TE.decodeUtf8 . urlEncode True . TE.encodeUtf8
    sep = if "?" `T.isInfixOf` cellAnchor c then "&" else "?"

-- | Label a depth 0 report's "..." row, all accounts in one, with the
-- given word, as hledger-ui does.
labelAllAccounts :: Text -> Cell b Text -> Cell b Text
labelAllAccounts lbl c
  | "account" `elem` T.words (textFromClass (cellClass c))
  , T.dropWhile (== '\160') (cellContent c) == "..." = c {cellContent = lbl}
  | otherwise = c

-- | A tree-mode table section folded at depth 0: the depth 0 report's
-- rows (its one row, all accounts in one) for that section, then the
-- full tree's rows, each indented one level more, beneath it. The
-- table then folds them all away under that row, whose caret opens
-- them (see reportTable and hledger.js).
nestUnderAll :: [[Cell b Text]] -> [[Cell b Text]] -> [[Cell b Text]]
nestUnderAll allRows rows = allRows ++ map (map deeper) rows
  where
    deeper c = c{cellClass = Class $ T.unwords $ map deeperWord $ T.words $ textFromClass $ cellClass c}
    deeperWord w
      | Just n <- readMay . T.unpack =<< T.stripPrefix "indent-" w = "indent-" <> T.pack (show (n + 1 :: Int))
      | otherwise = w

-- | Force a report enough to surface the error a percentage report
-- raises when its amounts span commodities: that depends on the data,
-- not the parameters, so reportParams cannot catch it. Nothing when
-- the report calculates.
reportProbe :: Show r => r -> IO (Maybe String)
reportProbe r =
  E.handle (\(E.ErrorCall e) -> pure $ Just e) $
    Nothing <$ E.evaluate (length $ show r)

-- | Explain percentages falling back to plain amounts, showing the
-- report's own message.
pctError :: Translations -> String -> Html
pctError trs e =
  H.div ! A.class_ "alert alert-danger" $ do
    H.toHtml $ tr trs "Could not calculate percentages:"
    H.pre $ H.toHtml $ fromMaybe e $ stripPrefix "Error: " e

-- | Explain a parameter the page could not use.
paramError :: Translations -> ReportParamError -> Html
paramError trs = \case
  BadInterval err ->
    H.div ! A.class_ "alert alert-danger" $ do
      H.toHtml $ tr trs "Could not parse the reporting interval:"
      H.pre $ H.toHtml err
  BadValue v ->
    H.div ! A.class_ "alert alert-danger" $ do
      H.toHtml $ tr trs "Unknown amount conversion:"
      H.pre $ H.toHtml v
  BadParamValue name v ->
    H.div ! A.class_ "alert alert-danger" $ do
      H.toHtml $ trf trs "The {name} parameter has a value this page does not know:" [("name", name)]
      H.pre $ H.toHtml v
  ValuechangeNeedsEnd ->
    H.div ! A.class_ "alert alert-danger" $
      H.toHtml $ tr trs "Value changes and gains are figured from period-end market values: leave the value parameter off, or use value=end."
  GainNotCost ->
    H.div ! A.class_ "alert alert-danger" $
      H.toHtml $ tr trs "Gains compare market value against cost, so they do not combine with value=cost."
  ValueThenUnsupported ->
    H.div ! A.class_ "alert alert-danger" $
      H.toHtml $ tr trs "This report is at a single date, so value=then does not apply: use value=end, value=now, or a date."

-- | The depth parameter for the query's depth limit, for links keeping
-- it: depth=all when it has none, since no parameter means the default
-- depth (see App.getViewData). (Only a depth:REGEX=N term can be in the
-- search, which keeps it there: see App.setDepthFromSearch.)
depthParams :: Query -> [(Text, Text)]
depthParams q = [("depth", maybe "all" (T.pack . show) $ dsFlatDepth $ queryDepth q)]

-- | The deepest account depth a report page can show: that of the
-- journal's deepest account. The journal as displayed with lots shown
-- includes the lot subaccounts, which are ordinary accounts here, so
-- the Depth row extends to them, as in hledger-ui.
deepestDepth :: Journal -> Int
deepestDepth j = maximum (0 : map accountNameLevel (journalAccountNames j))

-- | A column's heading: its period, or for ending balances and
-- cumulative totals the period's end date, which is what those are at.
columnHeading :: ReportOpts -> [DateSpan] -> DateSpan -> Text
columnHeading ropts colspans spn =
  case balanceaccum_ ropts of
    PerPeriod -> renderPeriodHeading (period_titles_ ropts) spn
    _         -> reportPeriodName ropts colspans spn

-- A column heading opens this report for that column's period, in
-- place of any date terms in the search, which the column narrows
-- anyway. A chosen interval is kept (the drilled view is one column of
-- it), so the report's subdivision survives navigating on from there.
headingParams :: Text -> [(Text, Text)] -> DateSpan -> [(Text, Text)]
headingParams qparam params spn =
  [("q", T.unwords qt) |
      let qt = dateTerm False spn ++ removeDates qparam,
      not (null qt)] ++
  removeAttributes ["q"] params

removeAttributes :: [Text] -> [(Text, Text)] -> [(Text, Text)]
removeAttributes attrs =
  let attrSet = Set.fromList attrs
  in filter (flip Set.notMember attrSet . fst)

-- | Give a report's heading row this page's column headings and links:
-- the cells that link (the columns' periods) get the given heading text
-- and link for their span.
relinkDateHeaders ::
  Translations -> (DateSpan -> Text) -> (DateSpan -> Text) -> [DateSpan] -> [Cell NumLines Text] -> [Cell NumLines Text]
relinkDateHeaders trs heading link = go
  where
    go (spn:spns) (c:cs)
      | not (T.null $ cellAnchor c) =
          c {cellContent = heading spn, cellAnchor = link spn, cellTitle = tr trs "Show this report for this period"} : go spns cs
    go spns (c:cs) = c : go spns cs
    go _ [] = []

-- | In a flat report's body rows, strip what the account names share
-- above their leaf names, and mark the account cells for path-dimmed
-- rendering (acct-split; see reportTable and .acct-path in hledger.css):
-- the least interesting parents stop repeating down the page. The
-- register links keep the full names, which also head each cell's
-- tooltip. Returns the shared prefix, for showing once in a heading.
splitAccountNames :: [[Cell b Text]] -> (Maybe AccountName, [[Cell b Text]])
splitAccountNames rws = (mprefix, map (map split) rws)
  where
    isAcct c = textFromClass (cellClass c) == "account"
    names = [cellContent c | r <- rws, c <- r, isAcct c]
    prefix = case map accountNameComponents names of
      []    -> []
      comps -> foldl1 commonPrefix (map init comps)  -- init: each leaf stays in its row
    commonPrefix (x:xs) (y:ys) | x == y = x : commonPrefix xs ys
    commonPrefix _ _ = []
    mprefix = if null prefix then Nothing else Just (accountNameFromComponents prefix)
    split c
      | isAcct c = c
          { cellContent = accountNameFromComponents $ drop (length prefix) $ accountNameComponents $ cellContent c
          , cellClass = Class "account acct-split"
          , cellTitle = cellContent c <> "\n" <> cellTitle c
          }
      | otherwise = c

-- | A small control beside a report table's account heading, stepping
-- the depth limit one level down or up as the - and + keys do: the Depth
-- row's links, which are tucked away among the options, where the eye is
-- when reading the table. Given a url maker, the parameters the links
-- keep (the search and the page's own, any depth among them), and the
-- deepest account depth, at which there is no limit. It stops at 0 and
-- at the deepest; each step's tooltip says the depth it leads to. In
-- tree mode, where the limit is the depth the tree is folded to, the
-- steps fold or open a level of the whole tree.
depthStepper :: Translations -> ([(Text, Text)] -> Text) -> [(Text, Text)] -> Int -> Html
depthStepper trs url kept deepest =
  H.span ! A.class_ "depth-stepper" $ do
    step (current - 1) "\x2212"
    step (current + 1) "+"
  where
    current = maybe deepest (min deepest) $ readMay . T.unpack =<< lookup "depth" kept
    step n glyph
      | n < 0 || n > deepest = H.span ! A.class_ "depth-step disabled" $ glyph
      | otherwise =
          H.a ! A.class_ "depth-step" ! A.title (H.textValue $ depthTitle trs deepest n)
              ! A.href (H.textValue $ url $ filter ((/= "depth") . fst) kept ++ [depthParam deepest n]) $
            glyph

-- | Where a report page folds its tree at the depth limit (see
-- reportParams), the report spec for its chart, given the page's search:
-- one clipping the tree there instead, as the command line does, since a
-- chart can't fold. Otherwise the chart's report is the page's own.
chartReportSpec :: Query -> ReportSpec -> Maybe ReportSpec
chartReportSpec q rspec@ReportSpec{_rsReportOpts = ropts} =
  rspec{_rsQuery = q, _rsReportOpts = ropts{fold_depth_ = Nothing}} <$ fold_depth_ ropts

-- | A report as a table in the page's own style: the heading rows, then
-- a table section per report section (a titled row, its rows, then its
-- subtotal rows), then the total rows as the table's footer. It scrolls
-- sideways within the page when it is wider (see .report-table in
-- hledger.css; bootstrap's .table-responsive does that only on a phone).
-- In tree mode the rows carry indent and depth classes, the indent
-- becomes css padding so hledger.js can put a fold caret at each group,
-- and the table says what depth to fold to initially, if any.
-- The given html is shown beside the account column's heading (eg
-- depthStepper).
reportTable ::
  Bool -> Maybe Int -> Html ->
  [[Cell NumLines Text]] -> [(Maybe Text, [[Cell NumLines Text]], [[Cell NumLines Text]])] -> [[Cell NumLines Text]] -> Html
reportTable isTree mfold headingExtra header sections footer =
  H.div ! A.class_ "table-responsive report-table" $
    maybe id (\n t -> t ! H.dataAttribute "depth-fold" (H.toValue n)) mfold
      (H.table ! A.class_ "balancereport table table-condensed") $ do
      H.thead $ case header of
        (c:cs) : hs -> do
          tr' Nothing $ do
            formatCell (cellHtml c){cellContent = H.toHtml (cellContent c) <> headingExtra}
            traverse_ (formatCell . cellHtml) cs
          rows Nothing hs
        _ -> rows Nothing header
      traverse_ section sections
      unless (null footer) $ H.tfoot $ rows Nothing footer
  where
    ncols = maybe 1 length $ listToMaybe header
    section (mtitle, body, subtotals) =
      H.tbody $ do
        for_ mtitle $ \t ->
          H.tr ! A.class_ "section" $
            H.th ! A.colspan (H.toValue ncols) ! H.customAttribute "scope" "rowgroup" $ H.toHtml t
        traverse_ (uncurry row) $ zip (foldClasses body) body
        rows (Just "subtotal") subtotals
    rows mcls = traverse_ (row mcls)
    row mcls r = tr' mcls $ traverse_ (formatCell . cellHtml) (stripIndents r)
    tr' mcls cells = maybe id (\c -> (! A.class_ c)) mcls H.tr cells <> nl
    -- With a depth limit, the rows below it are served already folded,
    -- so the table paints at its folded height and nothing moves after
    -- paint; hledger.js's carets toggle the same class from there.
    -- A row is folded when one of its ancestor rows (the nearest row at
    -- each lesser indent-N) is an account at or below the limit (its
    -- depth-N). The limit counts account name levels, not indents,
    -- which differ where boring parents are elided into a row.
    foldClasses body = case mfold of
      Nothing -> map (const Nothing) body
      Just d -> snd $ mapAccumL (foldStep d) [] body
    -- The ancestors stack holds the (indent, level) of the current
    -- row's ancestor rows, nearest first.
    foldStep d ancestors r = case (rowClassNum "indent-" r, rowClassNum "depth-" r) of
      (Just dep, Just lvl) ->
        let ancestors' = dropWhile ((>= dep) . fst) ancestors
        in ((dep, lvl) : ancestors', "tree-fold-hide" <$ find ((>= d) . snd) ancestors')
      _ -> (ancestors, Nothing)
    rowClassNum prefix r = listToMaybe
      [ n | c <- r, cls <- T.words $ textFromClass $ cellClass c
          , Just ns <- [T.stripPrefix prefix cls]
          , ((n, "") : _) <- [reads (T.unpack ns) :: [(Int, String)]] ]
    -- An account cell marked acct-split renders as two spans, the parent
    -- path and the leaf name, so css can dim the path and shorten it from
    -- the left (.acct-path in hledger.css). The inner span is a bidi
    -- isolate there, keeping that css left-shortening trick
    -- (direction: rtl) from reordering the name.
    cellHtml c
      | "acct-split" `elem` T.words (textFromClass (cellClass c))
      , let path = parentAccountName (cellContent c)
      , not (T.null path)
      = (H.toHtml <$> c)
          { cellContent =
              (H.span ! A.class_ "acct-path") (H.span $ H.toHtml path)
              <> H.toHtml (":" :: Text)
              <> (H.span ! A.class_ "acct-leaf") (H.toHtml $ accountLeafName (cellContent c)) }
      | otherwise = H.toHtml <$> c
    -- The nbsp indent the renderer gives tree-mode account names, as
    -- padding instead (hledger.css indents by the depth class), so the
    -- caret sits at the name.
    stripIndents | isTree = map stripCell
                 | otherwise = id
    stripCell c
      | "indent-" `T.isInfixOf` textFromClass (cellClass c) = c{cellContent = T.dropWhile (== '\160') (cellContent c)}
      | otherwise = c
