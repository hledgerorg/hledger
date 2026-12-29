{-|
Turning reports into charts ("Hledger.Write.Chart"), and the --chart option.

Each adapter here chooses a useful default chart for its report,
so that charts just work without configuration (see doc/SPEC-charts.md, "Smart defaults").
-}

{-# LANGUAGE CPP #-}
{-# LANGUAGE OverloadedStrings #-}

module Hledger.Cli.Chart (
  chartFlag,
  balanceChartFlag,
  compoundChartFlag,
  chartWidthFlag,
  ChartArg(..),
  parseChartArg,
  chartArg,
  chartArgFor,
  chartRequested,
  chartAsTextForOpts,
  writeChart,
  multiBalanceReportAsChart,
  balanceReportAsChart,
  compoundBalanceReportAsChart,
  accountTransactionsReportAsChart,
  postingsReportAsChart,
  unitAmount,
) where

import Data.List (elemIndex, find, intercalate, isPrefixOf, nub, partition, sort, sortOn, transpose)
import Data.List.Extra (nubSort, splitOn, trim)
#if !MIN_VERSION_base(4,20,0)
import Data.List (foldl')
#endif
import Data.Map qualified as M
import Data.Maybe (fromMaybe, isJust, mapMaybe)
import Data.Ord (Down(..))
import Data.Set qualified as S
import Control.Applicative ((<|>))
import Control.Monad (when)
import Data.Char (isDigit, toUpper)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Lazy qualified as TL
import Data.Time (Day)
import GHC.IO.Encoding (getLocaleEncoding, textEncodingName)
import Safe (atMay, headMay, readMay)
import System.Console.CmdArgs.Explicit (Flag, flagOpt, flagReq)
import Text.Printf (printf)

import Hledger
import Hledger.Cli.CliOptions (CliOpts(..), outputFormatFromOpts, outputFormats)
import Hledger.Cli.Utils (unsupportedOutputFormatError, writeOutputLazyText)
import Hledger.Utils.I18n qualified as I18n
import Hledger.Write.Chart
import Hledger.Write.Chart.Svg (chartAsSvg, chartAsSvgWith)
import Hledger.Write.Chart.Text
import Hledger.Write.Csv (printCSV, printTSV)
import Hledger.Write.Html (htmlAsLazyText, nl)
import Text.Blaze.Html5 ((!))
import Text.Blaze.Html5 qualified as H
import Text.Blaze.Html5.Attributes qualified as A


-- | The chart kinds that --chart accepts: auto (the default chart for the report),
-- or diverging or grouped (the bar layout for reports with several groups of accounts, ie compound reports' sections;
-- diverging is the default). A kind that doesn't apply to a report is ignored.
chartKinds :: [String]
chartKinds = ["auto", "diverging", "grouped"]

-- | The words that --chart accepts before its SCALE amounts, in any order: a chart kind (see 'chartKinds'),
-- and net, which draws the total or net (as a line or marks), which charts otherwise leave out (text charts still show it as a number).
chartWords :: [String]
chartWords = chartKinds ++ ["net"]

-- | What --chart's value says: a chart kind, whether to draw the total or net, and scale amounts.
data ChartArg = ChartArg
  { caKind   :: String
  , caNet    :: Bool
  , caScales :: [Amount]
  }

-- | The --chart[=net,SCALE] option, for commands that can show a chart.
-- It also accepts a KIND, like 'compoundChartFlag', but it is ignored, so not mentioned.
chartFlag :: Flag RawOpts
chartFlag = chartFlagWith "net,SCALE" ""

-- | The --chart[=KIND,net,SCALE] option, for the balance command, whose charts can group accounts by type.
balanceChartFlag :: Flag RawOpts
balanceChartFlag = chartFlagWith "KIND,net,SCALE"
  "KIND: grouped (a bar per account type, side by side). "

-- | The --chart[=KIND,net,SCALE] option, for compound balance commands, whose sections a chart can arrange.
compoundChartFlag :: Flag RawOpts
compoundChartFlag = chartFlagWith "KIND,net,SCALE"
  "KIND: diverging (sections above and below zero; the default) or grouped (sections side by side). "

chartFlagWith :: String -> String -> Flag RawOpts
chartFlagWith metavar kindhelp = flagOpt "auto" ["chart"] setchart metavar $
  "show a chart: instead of the table (txt), above it (html), or as data (csv, tsv, json). "
  ++ kindhelp
  ++ "net: also draw the net total (a line, or marks in text charts). "
  ++ "SCALE: the amount that fills the chart (eg 1000 or 1000 USD; one per commodity), for comparable charts."
  where
    setchart s opts = either Left (const $ Right $ setopt "chart" s opts) $ parseChartArg M.empty s

-- | Parse the value of --chart: comma-separated parts, which are optional words (an optional chart kind, default auto,
-- and net, in any order), followed by optional scale amounts (see 'setChartScales'), read with these commodity styles
-- (so that eg 10.000 EUR is ten thousand when EUR is written with a decimal comma).
-- Since commas separate the parts, a comma between digits (a decimal comma, or a digit group mark) is an error.
parseChartArg :: M.Map CommoditySymbol AmountStyle -> String -> Either String ChartArg
parseChartArg styles s
  | or [isDigit a && b == ',' && isDigit c | (a, b, c) <- zip3 s (drop 1 s) (drop 2 s)] = Left $
      "--chart's SCALE amounts should be written without a comma (commas separate them; use . as decimal mark, eg 2.5 BTC,"
      ++ " and leave out digit group marks or use spaces, eg 10000 EUR or 10 000 EUR), but this was not: " ++ s
  | otherwise = do
      let (ws, rest) = span (`elem` chartWords) $ filter (not . null) $ map trim $ splitOn "," s
      kind <- case filter (`elem` chartKinds) ws of
        []  -> Right "auto"
        [k] -> Right k
        ks  -> Left $ "--chart's KIND should be given once, but these were given: " ++ intercalate ", " ks
      scales <- mapM scale rest
      Right ChartArg{caKind = kind, caNet = "net" `elem` ws, caScales = scales}
  where
    scale p
      | p `elem` chartWords = Left $ "--chart's KIND and net should come before any SCALE amounts, but this did not: " ++ p
      | Right a <- parseamountWithStyles styles p, aquantity a /= 0 = Right a
      | otherwise = Left $ "--chart's value should be a chart KIND (" ++ intercalate ", " chartKinds
          ++ ") and/or net, and/or non-zero SCALE amounts after them, separated by commas (and written without digit group marks), but this part was not: " ++ p

-- | What --chart's value says, reading its amounts with these commodity styles (by default, an auto chart).
chartArg :: M.Map CommoditySymbol AmountStyle -> CliOpts -> ChartArg
chartArg styles = either (const $ ChartArg "auto" False []) id . parseChartArg styles . fromMaybe "" . maybestringopt "chart" . rawopts_

-- | What --chart's value says for this chart, reading its amounts with the chart's commodity styles.
chartArgFor :: CliOpts -> Chart -> ChartArg
chartArgFor opts chart = chartArg (M.fromList [(acommodity u, astyle u) | Panel{pnUnit = u} <- chPanels chart]) opts

-- | Was a chart requested, with --chart or an output format that can only show charts (svg) ?
chartRequested :: CliOpts -> Bool
chartRequested opts = isJust (maybestringopt "chart" $ rawopts_ opts) || outputFormatFromOpts opts == "svg"

-- | The --width option, for commands that can show a chart.
chartWidthFlag :: Flag RawOpts
chartWidthFlag = flagReq ["width","w"] setwidth "N"
  "with --chart: draw the chart N characters wide (default: the terminal width)"
  where
    setwidth s opts = case readMay s :: Maybe Int of
      Just n | n > 0 -> Right $ setopt "width" s opts
      _              -> Left "--width should be a positive whole number"

-- | Draw a chart as text, as the command line options say:
-- --width characters wide or the terminal width, with colour if enabled
-- (exact 24-bit colours, like SVG charts', if the terminal advertises support for them, otherwise the terminal's basic colours),
-- and with unicode block characters if the system's text encoding is UTF-8 (otherwise ASCII).
-- Also warns if the chart has many panels (one per commodity).
chartAsTextForOpts :: CliOpts -> Chart -> IO TL.Text
chartAsTextForOpts CliOpts{width_, available_width_, reportspec_} chart = do
  unicode <- ("UTF-8" `isPrefixOf`) . map toUpper . textEncodingName <$> getLocaleEncoding
  let npanels = length $ chPanels chart
  when (npanels > maxPanels) $ warnIO $ printf
    ("this chart has %d panels, one per commodity. To show fewer, convert to one commodity (eg -X USD)\n"
    <> "or select some (eg cur:USD).")
    npanels
  truecolour <- supportsTrueColor
  let colourmode
        | not $ color_ $ _rsReportOpts reportspec_ = NoColour
        | truecolour = RgbColour (terminalIsLight == Just False)  -- light variants unless the background is known to be dark
        | otherwise  = BasicColour
  return $ styledLinesAsText colourmode $ chartAsStyledLines (TextChartOpts width unicode) chart
  where
    width = fromMaybe available_width_ (width_ >>= readMay)
    maxPanels = 8 :: Int

-- | Write a chart in the output format and to the destination selected by the command line options:
-- as text (txt), as an SVG image (svg), as the chart's data (csv, tsv, json),
-- or as an SVG image above the report's html, collapsed, if that is provided (html).
-- Other formats give an error (before the chart is computed).
writeChart :: CliOpts -> Maybe TL.Text -> Chart -> IO ()
writeChart opts mreporthtml chart = do
  render <- case fmt of
    "txt"  -> return $ chartAsTextForOpts opts . withnet
    "svg"  -> return $ return . chartAsSvg . withnet
    "html" | Just reporthtml <- mreporthtml ->
      -- without the dark variant, since our html is always light
      return $ \c -> return $ chartAsSvgWith False (withnet c) <> collapsedHtml (I18n.tr trans "Report details") reporthtml
    "csv"  -> return $ return . printCSV . chartAsCsv
    "tsv"  -> return $ return . printTSV . chartAsCsv
    "json" -> return $ return . (<>"\n") . toJsonText
    _ | fmt `elem` outputFormats -> error' $ "--chart does not yet support " ++ fmt ++ " output; try txt, svg, html, csv, tsv or json"  -- PARTIAL:
      | otherwise -> error' $ unsupportedOutputFormatError fmt  -- PARTIAL:
  render (setChartLayout barlayout $ setChartScales scales chart) >>= writeOutputLazyText opts
  where
    fmt = outputFormatFromOpts opts
    trans = translations_ $ _rsReportOpts $ reportspec_ opts
    ChartArg{caKind = kind, caNet = net, caScales = scales} = chartArgFor opts chart
    -- charts draw the total or net only with --chart=net (otherwise text charts show it only as a number, and chart data always has it)
    withnet = if net then id else chartWithoutTotalMarks
    barlayout = case kind of
      "grouped"   -> Just Grouped
      "diverging" -> Just Diverging
      _           -> Nothing

-- | Some html (eg a report's table) in a collapsed section with the given label, which can be clicked to show it.
-- Its report title is hidden, since the chart above shows the same title.
collapsedHtml :: Text -> TL.Text -> TL.Text
collapsedHtml label html = htmlAsLazyText $ do
  H.style $ H.preEscapedText $ T.concat
    [ "details.hledger-details{font:14px/1.5 system-ui,-apple-system,\"Segoe UI\",sans-serif;font-variant-numeric:tabular-nums}"
    , "details.hledger-details>summary{width:fit-content;margin:8px 0;padding:2px 10px;border:1px solid #e1e0d9;border-radius:6px;color:#52514e;cursor:pointer}"
    , "details.hledger-details>summary:hover{background:#f3f2ee;color:#0b0b0b}"
    , "details.hledger-details .report-title{display:none}"
    ]
  nl
  H.details ! A.class_ "hledger-details" $ do
    H.summary $ H.toHtml label
    nl
    H.preEscapedLazyText html
  nl

-- | The most series to show in each section of a compound report chart: four accounts and "other"
-- (fewer than the type's 'maxTints', to keep these charts simple).
maxSectionSeries :: Int
maxSectionSeries = 5

-- | The most series to show in one panel. Beyond this, the smallest series are combined into one "other" series.
maxSeries :: Int
maxSeries = 8

-- | Chart a multi-period balance report.
--
-- Period changes (flows) are drawn as stacked bars, end balances (stocks, with --cumulative or --historical) as lines;
-- either way, the total is a line.
-- There is one panel per commodity, most-used commodity first.
-- In tree mode, each account's own amounts are charted, excluding its displayed subaccounts', so nothing is counted twice.
-- The total is omitted with -N, with --percent (where it is always 100), and when there is only one series.
-- Each series' group is its main account type (assets, liabilities, equity, revenues, expenses; then accounts of no known type),
-- so that the grouped layout (--chart=grouped) draws a bar per type, side by side, with the amounts' own signs.
multiBalanceReportAsChart :: (AccountName -> Maybe AccountType) -> ReportOpts -> Text -> MultiBalanceReport -> Chart
multiBalanceReportAsChart accttype ropts@ReportOpts{balanceaccum_, balancecalc_, accountlistmode_, no_total_, percent_, translations_} title
  (PeriodicReport spans rows totals) =
  Chart
    { chTitle  = title
    -- with no report interval (a grouped chart of the whole report period), the title names the period
    , chXAxis  = XPeriods [(s, if interval_ ropts == NoInterval then "" else reportPeriodName ropts spans s) | s <- spans]
    , chPanels = mapMaybe panel $ commoditiesByUse cells
    , chNotes  = []
    }
  where
    flow = balanceaccum_ == PerPeriod
    mark = if flow then MarkBar else MarkLine
    rows' = if accountlistmode_ == ALTree then ownAmountRows rows else rows
    cells = concatMap prrAmounts rows
    allamts = concatMap amountsRaw cells
    panel c
      | null series = Nothing
      | otherwise = Just Panel
          { pnUnit      = unit
          , pnSeries    = [s{seGroup = fromMaybe 0 $ elemIndex (seriestype s) types} | s <- series] ++ total
          , pnGroupNames = map typename types
          , pnScale = Nothing
          , pnLayout = Diverging
          , pnCounts = balanceCalcIsCount balancecalc_
          , pnSummary = rowSummaries ropts unit totals
          , pnValueLabels = []
          }
      where
        unit = unitAmount c allamts
        series = limitSeries maxSeries translations_ mark
          [ (accountLabel accttype $ prrName r, qs) | r <- rows', let qs = map (quantityIn c) (prrAmounts r), any (/= 0) qs ]
        totalqs = map (quantityIn c) $ prrAmounts totals
        total =
          [ Series (plainLabel $ I18n.tr translations_ "Total") SeriesTotal MarkLine (map Just totalqs) 0 0
          | length series > 1, not no_total_, not percent_ ]
        -- the main account types of this panel's series, in the usual order, with no known type last
        seriestype = fmap mainAccountType . lbType . seLabel
        types = [t | t <- map Just [Asset, Liability, Equity, Revenue, Expense] ++ [Nothing], t `elem` map seriestype series]
        typename t = case t of
          Just Asset     -> tr "Assets"
          Just Liability -> tr "Liabilities"
          Just Equity    -> tr "Equity"
          Just Revenue   -> tr "Revenues"
          Just Expense   -> tr "Expenses"
          -- TRANSLATORS: in a balance chart grouped by account type, the group of accounts with no known type.
          _              -> tr "Other"
        tr = I18n.tr translations_

-- | Chart a single-period balance report, as one bar per account (horizontal, since the accounts are categories).
-- There is one panel per commodity, most-used commodity first;
-- accounts with no amount in a panel's commodity have no value (a gap) there.
-- Unlike stacked charts, all rows are shown, with the report's indentation in tree mode.
-- The total, which belongs to no row (so is not drawn, even with --chart=net), is shown below the chart, as in the table;
-- not with -N or --percent.
balanceReportAsChart :: (AccountName -> Maybe AccountType) -> ReportOpts -> Text -> BalanceReport -> Chart
balanceReportAsChart accttype ReportOpts{balancecalc_, no_total_, percent_, translations_} title (items, total) =
  Chart
    { chTitle  = title
    , chXAxis  = XCategories [ChartLabel full short indent (accttype full) True [] | (full, short, indent, _) <- items]
    , chPanels = map panel $ commoditiesByUse cells
    , chNotes  = []
    }
  where
    cells = [ma | (_, _, _, ma) <- items]
    allamts = concatMap amountsRaw cells
    panel c = Panel
      { pnUnit      = unit
      , pnSeries    = [Series (plainLabel $ I18n.tr translations_ "Balance") SeriesItem MarkBar
                        [ if any ((== c) . acommodity) (amountsRaw ma) then Just (quantityIn c ma) else Nothing
                        | (_, _, _, ma) <- items ] 0 0]
      , pnGroupNames = []
      , pnScale = Nothing
      , pnLayout = Diverging
      , pnCounts = balanceCalcIsCount balancecalc_
      , pnSummary = [Summary SummaryTotal (I18n.trc translations_ "column heading" "Total") (summaryAmount unit total) | not no_total_, not percent_]
      , pnValueLabels = []
      }
      where unit = unitAmount c allamts

-- | Chart a compound balance report (balancesheet, incomestatement, cashflow..): its sections' accounts, and the net total.
--
-- Amounts are shown as their contribution to the net total: positive for sections that add to it (eg revenues, assets),
-- negative for sections that subtract from it (eg expenses, liabilities). (The report's tables show both as positive.)
-- So bars above zero increase the net and bars below zero reduce it; eg a refund, which is a negative expense, is drawn above zero.
-- At each period, all sections' accounts are stacked in one diverging bar, positive amounts above zero and negative ones below
-- (the diverging layout, the default); or with --chart=grouped, each section's accounts are stacked in a bar of their own, side by side.
-- See 'setChartLayout', which also re-signs the data for the grouped layout.
-- Each series has its section (as its group) and the section's usual sign, so that renderers can show contra amounts (eg a refund) distinctly.
-- The net total is a line, for changes (eg incomestatement) as well as end balances (eg balancesheet),
-- so that all charts show their totals the same way.
-- A single-period report is drawn the same way, with one period. With -1 (depth 1), each section is a single bar.
-- There is one panel per commodity, most-used commodity first. Each section has at most 'maxSectionSeries' series,
-- the smallest accounts being combined into an "other" series. In tree mode, each account's own amounts are charted.
-- The net total is omitted with -N and with --percent.
--
-- The second argument gives each section's account type, if known (eg from the report's query for it); accounts with no
-- type of their own get their section's, for colouring. An account shown as "..." (eg with depth 0) is labelled with its section's title.
compoundBalanceReportAsChart :: (AccountName -> Maybe AccountType) -> [Maybe AccountType] -> ReportOpts -> CompoundPeriodicReport DisplayName MixedAmount -> Chart
compoundBalanceReportAsChart accttype sectiontypes ropts@ReportOpts{balancecalc_, accountlistmode_, no_total_, percent_, translations_}
  (CompoundPeriodicReport title spans subreports totals) =
  Chart
    { chTitle  = title
    , chXAxis  = XPeriods [(s, if length spans == 1 then "" else reportPeriodName ropts spans s) | s <- spans]  -- the title names a single period
    , chPanels = mapMaybe panel $ commoditiesByUse cells
    , chNotes  = []
    }
  where
    -- each section's sign (1 if it adds to the net total, -1 if it subtracts from it), and its account rows
    -- (in tree mode, with only their own amounts, so that nothing is counted twice)
    sections = [ ((t, sectype), if increasestotal then 1 else -1, if accountlistmode_ == ALTree then ownAmountRows (prRows r) else prRows r)
               | ((t, r, increasestotal), sectype) <- zip subreports (sectiontypes ++ repeat Nothing) ]
    -- an account's label, with its section's type if it has none, or its section's title if it's "..."
    sectionAccountLabel (t, sectype) r
      | lbFull l == "..." = ChartLabel t t 0 sectype True []
      | otherwise         = l{lbType = lbType l <|> sectype}
      where l = accountLabel accttype $ prrName r
    -- a section's usual sign, for showing contra amounts; cash (cf's section) has none, since it flows both ways as usual
    usualSign (_, sectype) sign = if sectype == Just Cash then 0 else round sign
    nettotals = prrAmounts totals
    showtotal = not no_total_ && not percent_
    -- the table's "Net:" label, without the colon
    netlabel = T.dropWhileEnd (`elem` [':', '\xff1a']) $ I18n.tr translations_ "Net:"
    cells = concat [concatMap prrAmounts rows | (_, _, rows) <- sections] ++ nettotals
    allamts = concatMap amountsRaw cells
    panel c
      | null series = Nothing
      | otherwise = Just Panel
          { pnUnit   = unit
          , pnSeries = series ++
              [ Series (plainLabel netlabel) SeriesTotal MarkLine (map Just netqs) 0 0
              | showtotal ]
          , pnGroupNames = [t | (t, _, _) <- subreports]
          , pnScale = Nothing
          , pnLayout = Diverging
          , pnCounts = balanceCalcIsCount balancecalc_
          , pnSummary = rowSummaries ropts unit totals
          , pnValueLabels = []
          }
      where
        unit = unitAmount c allamts
        netqs = map (quantityIn c) nettotals
        series = concat
          [ [ s{seGroup = k, seSign = usualSign section sign} | s <- limitSeries maxSectionSeries translations_ MarkBar accts ]
          | (k, (section, sign, rows)) <- zip [0 ..] sections
          , let accts = [ (sectionAccountLabel section r, qs) | r <- rows, let qs = map ((* sign) . quantityIn c) (prrAmounts r), any (/= 0) qs ]
          ]

-- | Chart an account register (aregister): the balance after each transaction
-- (or the running total or average, as the report shows), as a line over time.
-- The arguments are the title, the account's name, and a function giving a transaction's date in the register.
-- There is one panel per commodity, most-used commodity first.
accountTransactionsReportAsChart :: (AccountName -> Maybe AccountType) -> Text -> AccountName -> (Transaction -> Day) -> AccountTransactionsReport -> Chart
accountTransactionsReportAsChart accttype title acct txndate items =
  Chart
    { chTitle  = title
    , chXAxis  = XDates [txndate t | (t, _, _, _, _, _) <- items]
    , chPanels = map panel $ commoditiesByUse bals
    , chNotes  = []
    }
  where
    bals = [b | (_, _, _, _, _, b) <- items]
    allamts = concatMap amountsRaw bals
    panel c = Panel
      { pnUnit      = unitAmount c allamts
      , pnSeries    = [Series (ChartLabel acct acct 0 (accttype acct) True []) SeriesItem MarkLine (map (Just . quantityIn c) bals) 0 0]
      , pnGroupNames = []
      , pnScale = Nothing
      , pnLayout = Diverging
      , pnCounts = False
      , pnSummary = []
      , pnValueLabels = []
      }

-- | Chart a postings report (register).
-- With a report interval, each account's amount in each period is drawn as stacked bars, with the period's total as a line
-- (like a multi-period balance report; at most 'maxSeries' series, the smallest combined into "other").
-- Otherwise, the running total (or average) after each posting is drawn as a line over time;
-- and with postings to several accounts (and not --average), each account's own running total (from the report start) is drawn too,
-- in its account type's colour, with the overall running total in ink.
-- There is one panel per commodity, most-used commodity first.
--
-- The second argument gives the accounts' balances before the report period, if the running total includes them
-- (with --historical; see 'postingsReportStartBalances'), so that each account's running total starts from its balance.
postingsReportAsChart :: (AccountName -> Maybe AccountType) -> M.Map AccountName MixedAmount -> ReportOpts -> Text -> PostingsReport -> Chart
postingsReportAsChart accttype startbals ropts@ReportOpts{average_, translations_} title items
  | null periods =
      let totals = [t | (_, _, _, _, t) <- items]
          totalamts = concatMap amountsRaw totals
          totalseries c role = Series ((plainLabel $ I18n.tr translations_ "Total"){lbType = commontype}) role MarkLine (map (Just . quantityIn c) totals) 0 0
          -- with postings to several accounts (and not --average), each account's running total as a line, and the overall running total;
          -- otherwise just the running total (labelled with the account, if there's one, so that it has the account's colour)
          linespanel c
            | average_ = Panel (unitAmount c totalamts) [totalseries c SeriesItem] [] Nothing Diverging False [] []
            | [a] <- runningTotalAccounts c = Panel (unitAmount c totalamts) [(totalseries c SeriesItem){seLabel = ChartLabel a a 0 (accttype a) True []}] [] Nothing Diverging False [] []
            | length (runningTotalAccounts c) < 2 = Panel (unitAmount c totalamts) [totalseries c SeriesItem] [] Nothing Diverging False [] []
            | otherwise = Panel (unitAmount c totalamts) (accountRunningTotals c ++ [totalseries c SeriesTotal]) [] Nothing Diverging False [] []
      in Chart
        { chTitle  = title
        , chXAxis  = XDates [postingDateOrDate2 (whichDate ropts) p | p <- postings]
        , chPanels = map linespanel $ commoditiesByUse totals
        , chNotes  = []
        }
  | otherwise =
      Chart
        { chTitle  = title
        , chXAxis  = XPeriods [(s, reportPeriodName ropts{balanceaccum_ = PerPeriod} spans s) | s <- spans]
        , chPanels = mapMaybe panel $ commoditiesByUse cells
        , chNotes  = []
        }
  where
    postings = [p | (_, _, _, p, _) <- items]
    -- Running totals (from the report start) of the postings' accounts in one commodity, as lines:
    -- for at most 'maxSeries' accounts, the largest by total absolute posting amount (in name order), and the rest combined as "other".
    -- (Only these are computed, since there can be many accounts and postings.)
    -- Each account starts from its balance before the report period, if any.
    accountRunningTotals c =
      [ Series (ChartLabel a a 0 (accttype a) True []) SeriesItem MarkLine (runningTotal (== a)) 0 0 | a <- kept ]
      ++ [ Series (otherLabel translations_ (length othergroups) grp){lbType = accttype . fst =<< headMay grp} SeriesOther MarkLine
             (runningTotal (`S.member` S.fromList (map fst grp))) 0 0
         | grp <- othergroups ]
      where
        sizes = M.toList $ accountSizes c
        (keptis, othergroupis) = chooseSeries maxSeries [(mainAccountType <$> accttype a, q) | (a, q) <- sizes]
        kept = map fst $ mapMaybe (atMay sizes) keptis
        othergroups = map (mapMaybe (atMay sizes)) othergroupis
        runningTotal match =
          map Just $ drop 1 $ scanl (+) (sum [startIn c a | a <- M.keys startbals, match a])
            [if match (paccount p) then quantityIn c (pamount p) else 0 | p <- postings]
    -- the accounts with postings, or a starting balance, in this commodity, with their total absolute amount (for ranking)
    accountSizes c = M.filter (/= 0) $ M.unionWith (+)
      (M.fromListWith (+) [(paccount p, abs $ quantityIn c $ pamount p) | p <- postings])
      (M.fromList [(a, abs q) | a <- M.keys startbals, let q = startIn c a, q /= 0])
    runningTotalAccounts c = M.keys $ accountSizes c
    startIn c a = maybe 0 (quantityIn c) $ M.lookup a startbals
    -- the main account type of all the postings' accounts, if they have one
    commontype = case nubSort [mainAccountType t | (_, _, _, p, _) <- items, Just t <- [accttype $ paccount p]] of
      [t] | all (isJust . accttype . paccount) [p | (_, _, _, p, _) <- items] -> Just t
      _ -> Nothing
    periods = nubSort [prd | (_, Just prd, _, _, _) <- items]
    spans = map periodAsDateSpan periods
    -- each account's amount in each period
    acctamts :: M.Map AccountName (M.Map Period MixedAmount)
    acctamts = M.fromListWith (M.unionWith (<>)) [(paccount p, M.singleton prd (pamount p)) | (_, Just prd, _, p, _) <- items]
    rows = [(a, [M.findWithDefault nullmixedamt prd m | prd <- periods]) | (a, m) <- M.toList acctamts]
    cells = concatMap snd rows
    allamts = concatMap amountsRaw cells
    panel c
      | null series = Nothing
      | otherwise = Just Panel{pnUnit = unitAmount c allamts, pnSeries = series ++ total, pnGroupNames = [], pnScale = Nothing, pnLayout = Diverging, pnCounts = False, pnSummary = [], pnValueLabels = []}
      where
        series = limitSeries maxSeries translations_ MarkBar
          [ (ChartLabel a a 0 (accttype a) True [], qs) | (a, amts) <- rows, let qs = map (quantityIn c) amts, any (/= 0) qs ]
        totalqs = map sum $ transpose [map (quantityIn c) amts | (_, amts) <- rows]
        total =
          [ Series (plainLabel $ I18n.tr translations_ "Total") SeriesTotal MarkLine (map Just totalqs) 0 0
          | length series > 1 ]

-- Helpers

-- | Keep at most this many series. If there are more, keep the largest (by total absolute value) in their original order,
-- and combine the rest into a final "other" series.
limitSeries :: Int -> I18n.Translations -> Mark -> [(ChartLabel, [Quantity])] -> [Series]
limitSeries maxn t mark items =
  [ Series l SeriesItem mark (map Just qs) 0 0 | i <- kept, Just (l, qs) <- [items `atMay` i] ]
  ++ [ Series (otherLabel t (length othergroups) [(lbFull l, sum $ map abs qs) | (l, qs) <- grp]){lbType = lbType . fst =<< headMay grp} SeriesOther mark
         (map (Just . sum) $ transpose $ map snd grp) 0 0
     | grp <- map (mapMaybe (items `atMay`)) othergroups ]
  where
    (kept, othergroups) = chooseSeries maxn [(mainAccountType <$> lbType l, sum $ map abs qs) | (l, qs) <- items]

-- | Choose which of these items (given as their account type, if known, and size) to show as series of their own,
-- when at most n series can be shown: all of them if they fit; otherwise the largest, but at least the largest of each
-- account type, with the rest of each type to be combined into an "other" series (so accounts of different types,
-- eg assets and liabilities, are never combined). A type with just one item left over shows that item instead.
-- Returns the positions of the items to show (in order), and of each type's items to combine (each at least two).
chooseSeries :: Int -> [(Maybe AccountType, Quantity)] -> ([Int], [[Int]])
chooseSeries n items
  | length items <= n = (positions, [])
  | otherwise = (sort $ S.toList keptset ++ concat singles, multiples)
  where
    positions = [0 .. length items - 1]
    typeAt i = maybe Nothing fst (items `atMay` i)
    sizeAt i = maybe 0 snd (items `atMay` i)
    types = nub $ map typeAt positions
    ranked = sortOn (Down . sizeAt) positions
    -- the largest of each type, then more by size while they fit, with a series for each type's leftovers
    guaranteed = S.fromList [i | ty <- types, Just i <- [find ((== ty) . typeAt) ranked]]
    keptset = foldl' (\ks i -> let ks' = S.insert i ks in if fits ks' then ks' else ks) guaranteed ranked
    fits ks = S.size ks + length (filter (not . null) $ leftovers ks) <= n
    leftovers ks = [[i | i <- positions, typeAt i == ty, i `S.notMember` ks] | ty <- types]
    (singles, multiples) = partition ((== 1) . length) $ filter (not . null) $ leftovers keptset

-- | The label for an "other" series combining these accounts (given with their sizes), whose tooltips list them,
-- largest first, up to ten. When there are several "other" series, it names the accounts' common parent,
-- if they have one, to tell them apart.
otherLabel :: I18n.Translations -> Int -> [(AccountName, Quantity)] -> ChartLabel
otherLabel t nothers sized = label{lbTipLines = take maxlisted members ++ more}
  where
    maxlisted = 10
    members = map fst $ sortOn (Down . snd) sized
    nmore = length members - maxlisted
    -- TRANSLATORS: after the accounts listed in the tooltip of a chart's "other accounts" series, how many more it combines.
    more = [I18n.trn t nmore "…and {n} more" "…and {n} more" | nmore > 0]

    label
      | nothers > 1, not (T.null parent) = plainLabel $ T.replace "{parent}" parent $ I18n.trn t n "other {parent} ({n} account)" "other {parent} ({n} accounts)"
      | otherwise = plainLabel $ I18n.trn t n "other ({n} account)" "other ({n} accounts)"
    accts = map fst sized
    n = length accts
    parent = case map accountNameComponents accts of
      []     -> ""
      p : ps -> T.intercalate ":" $ foldl' commonPrefix p ps
    commonPrefix a b = map fst $ takeWhile (uncurry (==)) $ zip a b

-- | In tree mode, a parent account's row includes the amounts of its displayed subaccounts' rows.
-- Subtract those, leaving each row with only its own amounts.
ownAmountRows :: [MultiBalanceReportRow] -> [MultiBalanceReportRow]
ownAmountRows rows = map own rows
  where
    fullname = displayFull . prrName
    names = S.fromList $ map fullname rows
    displayedParent r = find (`S.member` names) $ parentAccountNames $ fullname r
    children = M.fromListWith (++) [(p, [r]) | r <- rows, Just p <- [displayedParent r]]
    own r = case M.lookup (fullname r) children of
      Nothing -> r
      Just cs -> r{prrAmounts = foldl' (zipWith maMinus) (prrAmounts r) (map prrAmounts cs)}

-- | The commodities with non-zero quantities in these report cells,
-- those in the most cells first, then alphabetically.
-- (Cells are counted, not amounts, since a cell can hold several amounts of one commodity with different costs.)
commoditiesByUse :: [MixedAmount] -> [CommoditySymbol]
commoditiesByUse cells =
  map fst $ sortOn (\(c, n) -> (Down n, c)) $ M.toList $
  M.fromListWith (+) [(c, 1 :: Int) | ma <- cells, c <- S.toList $ maCommodities ma, quantityIn c ma /= 0]

-- | A unit for values in this commodity: an amount of it from the list (for its display style),
-- with zero quantity and no cost.
unitAmount :: CommoditySymbol -> [Amount] -> Amount
unitAmount c as = case find ((== c) . acommodity) as of
  Just a  -> a{aquantity = 0, acost = Nothing, acostbasis = Nothing}
  Nothing -> nullamt{acommodity = c}

-- | With -T or -A: the total (in a chart of changes per period) and the average per period of the report's totals row,
-- in the given unit's commodity, labelled like the report table's columns.
-- In a chart of end balances, the average is of the period-end balances, and the total (the last balance) is left out.
-- Each keeps its own display style, eg an average of counts has a decimal place.
rowSummaries :: ReportOpts -> Amount -> PeriodicReportRow a MixedAmount -> [Summary]
rowSummaries ReportOpts{balanceaccum_, row_total_, average_, percent_, translations_} unit totals
  | percent_ = []
  | otherwise =
      [Summary SummaryTotal (heading "Total") (summaryAmount unit $ prrTotal totals) | row_total_, balanceaccum_ == PerPeriod]
      ++ [Summary SummaryAverage (heading "Average") (summaryAmount unit $ prrAverage totals) | average_]
  where
    heading = I18n.trc translations_ "column heading"

-- | A mixed amount's quantity in the given unit's commodity, as that unit, with the amount's own display style if it has one.
summaryAmount :: Amount -> MixedAmount -> Amount
summaryAmount unit ma = case [a | a <- amountsRaw ma, acommodity a == c] of
  a:_ -> unit{aquantity = quantityIn c ma, astyle = astyle a}
  []  -> unit
  where c = acommodity unit

-- | The total quantity of this commodity in a mixed amount, ignoring costs.
quantityIn :: CommoditySymbol -> MixedAmount -> Quantity
quantityIn c ma = sum [aquantity a | a <- amountsRaw ma, acommodity a == c]

-- | A label for an account (or accounts, eg a depth-clipped one), from a report row's name.
-- A "..." row (all accounts, eg with depth 0) is labelled as not an account, like a total, so that alone it is drawn neutral.
accountLabel :: (AccountName -> Maybe AccountType) -> DisplayName -> ChartLabel
accountLabel accttype DisplayName{displayFull, displayName, displayIndent} =
  ChartLabel displayFull displayName displayIndent (accttype displayFull) (displayFull /= "...") []

-- | A label for something other than an account, eg a total.
plainLabel :: Text -> ChartLabel
plainLabel t = ChartLabel t t 0 Nothing False []
