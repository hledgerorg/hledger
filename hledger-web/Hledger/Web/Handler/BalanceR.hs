-- | /balance handlers.

{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

module Hledger.Web.Handler.BalanceR where

import Text.Blaze.Html5 qualified as H
import Yesod qualified

import Hledger
import Hledger.Cli.Chart (balanceReportAsChart, multiBalanceReportAsChart)
import Hledger.Write.Chart (BarLayout(..), setChartLayout)
import Hledger.Cli.CliOptions
import Hledger.Cli.Commands.Balance qualified as Balance
import Data.Text qualified as T
import Hledger.Utils.I18n (tr, trc, trf)

import Hledger.Web.Import
import Hledger.Web.Widget.AddForm (addModal)
import Hledger.Web.Paging (yearsRow)
import Hledger.Web.Param (Param(..), paramLinks, paramSettings)
import Hledger.Web.ReportPage
import Hledger.Web.WebOptions
import Hledger.Web.Widget.Chart (reportChart)
import Hledger.Web.Widget.Common
  (amountLinks, columnsLinks, commodityLinks, controlsHint, controlsToggle,
   depthLinks, lotsLinks,
   percentLinks, pricesLinks, realLinks,
   statusLinks, typeLinks, zeroBalanceLinks)


-- | The balance or multi-period balance view, with sidebar.
getBalanceR :: Handler Html
getBalanceR = do
  checkServerSideUiEnabled
  VD{perms, j, jHasLots, lotsShown, q, qopts, qparam, opts, today, trs, hideEmpty, controlsOpen, commoditiesOpen} <- getViewData
  require ViewPermission
  params <- reqGetParams <$> getRequest
  urlrender <- getUrlRenderParams
  -- the title names the dates, and the depth limit is an option, not a filter
  let dateless = filterQuery (\x -> not (queryIsDateOrDate2 x || queryIsDepth x))
      withFilter t = if dateless q /= Any then trf trs "{title}, filtered" [("title", t)] else t
      rspecOrig = reportspec_ $ cliopts_ opts
      roptsOrig = _rsReportOpts rspecOrig
      deepest = deepestDepth j

  defaultLayout $ do
    -- the add form, which the a key opens
    when (AddPermission `elem` perms) $ addModal AddR j today
    -- TRANSLATORS: the browser tab title of this page.
    setTitleI (HMsg "balance - hledger-web")
    case reportParams rspecOrig (journalDateSpan False j) qparam q qopts hideEmpty params of
      Left err -> Yesod.toWidget $ do
        H.h2 $ H.toHtml $ withFilter $ reportTitle roptsOrig $ tr trs "All accounts"
        paramError trs err
      Right ReportParams{rpRopts, rpRspec, rpInterval, rpAccum, rpValue, rpChartLayout} -> do
        let -- The page shows balance changes unless another mode was asked for.
            accum = fromMaybe PerPeriod rpAccum
            ropts = rpRopts{balanceaccum_ = accum}
            rspec = rpRspec{_rsReportOpts = ropts}
            styles = journalCommodityStylesWith HardRounding j
            mbrAsked = styleAmounts styles $ multiBalanceReport rspec j
        -- Percentages divide each amount by its column's total, which
        -- needs them in one commodity; whether they are is in the data,
        -- so the report, not reportParams, raises the error. Probe for
        -- it, and show plain amounts with an explanation instead of an
        -- error page. Only the report falls back: the links and the
        -- Numbers row keep the url's percent state.
        pctErr <- if percent_ ropts then liftIO $ reportProbe mbrAsked else pure Nothing
        let roptsR = if isJust pctErr then ropts{percent_ = False} else ropts
            rspecR = rspec{_rsReportOpts = roptsR}
            mbr | isJust pctErr = styleAmounts styles $ multiBalanceReport rspecR j
                | otherwise = mbrAsked
            br = styleAmounts styles $ balanceReport rspecR j
            -- The chart, as balance --chart draws it, of the report clipped at
            -- any depth limit the table folds at. Its total (for all accounts, only
            -- what conversions or valuation leave over) is hidden until the N key shows it.
            clipped report rpt = maybe rpt (\rs -> styleAmounts styles $ report rs j) $ chartReportSpec q rspecR
            brClipped = clipped balanceReport br
            mbrClipped = clipped multiBalanceReport mbr
            -- With no interval, a bar per account; but grouped, the whole period as one, with a bar per account type,
            -- as balance --chart=grouped draws it.
            chart = setChartLayout (Just rpChartLayout) $ case (rpInterval, rpChartLayout) of
              (NoInterval, Diverging) -> balanceReportAsChart (journalAccountType j) roptsR "" brClipped
              _ -> multiBalanceReportAsChart (journalAccountType j) roptsR "" mbrClipped
            colspans = prDates mbr
            -- What links staying on this page keep: the period as given, and each
            -- report-shaping parameter that is not at its default.
            -- (only a chosen interval: the automatic one follows the report's span),
            -- and the holdings page's own interval, carried along for it
            intervalParams = [p | p@(k, _) <- params, k `elem` ["interval", "hinterval"]]
            accumParams = paramSettings accumParam PerPeriod accum
            valParams = valueParams roptsOrig rpValue
            listParams  = paramSettings listParam (accountlistmode_ roptsOrig) (accountlistmode_ ropts)
            totalParams = [("total", "1") | row_total_ ropts]
            avgParams   = [("avg", "1") | average_ ropts]
            sortParams  = paramSettings sortParam False (sort_amount_ ropts)
            pctParams   = [("pct", "1") | percent_ ropts]
            calcParams  = paramSettings calcParam CalcChange (balancecalc_ ropts)
            chartParams = paramSettings chartParam Diverging rpChartLayout
            inferParams = [("infer", "1") | infer_prices_ ropts, not (infer_prices_ roptsOrig)]
            date2Params = [("date2", "1") | date2_ ropts, not (date2_ roptsOrig)]
            emptyParams = [("empty", if hideEmpty then "0" else "1") | hideEmpty /= empty_ roptsOrig]
            lotsParams  = [("lots", "1") | lotsShown]
            pageParams =
              dbg1 "balance pageParams" $
              intervalParams ++ accumParams ++ valParams ++ listParams ++
              totalParams ++ avgParams ++ sortParams ++ pctParams ++ calcParams ++
              inferParams ++ date2Params ++ emptyParams ++ lotsParams ++ chartParams ++ depthParams q
            qParams = [("q", qparam) | not (T.null qparam)]
            -- The figures' registers convert amounts as the report does. One
            -- showing them as recorded must say so when the register's
            -- default, the startup options', converts them. The sticky
            -- report state travels along too; the link rewrites only the
            -- search's dates.
            registerParams =
              [("value", "none") | amountModeOf ropts == Just AsRecorded, amountModeOf roptsOrig /= Just AsRecorded] ++
              removeAttributes [paramName accumParam, "value"] pageParams
            -- TRANSLATORS: the name of a depth 0 report's one row, all accounts in one.
            relink = map (map (labelAllAccounts (trc trs "accounts" "All") . addLinkParams registerParams))
            headinglink = urlrender BalanceR . headingParams qparam params
            -- The heading, and the report's rows in three parts, for the
            -- table's thead, tbody, and tfoot.
            (title, header, body, totals) = case rpInterval of
              NoInterval ->
                let (h, b, t) =
                      Balance.balanceReportAsSpreadsheetParts oneLineNoCostFmt roptsR br
                    -- The plain page has its own name; one narrowed to a
                    -- period, or showing ending balances, says so like the
                    -- multi-period page does.
                    dflt | queryDateSpan (date2_ ropts) (_rsQuery rspec) == nulldatespan && accum == PerPeriod = tr trs "All accounts"
                         | otherwise = trimColon $ Balance.multiBalanceReportTitle roptsR mbr
                in (reportTitle ropts dflt, [toList h], relink $ map toList b, relink $ map toList t)
              _ ->
                let (h, b, t) = Balance.multiBalanceReportAsSpreadsheetParts oneLineNoCostFmt roptsR mbr
                in ( reportTitle ropts $ trimColon $ Balance.multiBalanceReportTitle roptsR mbr
                   , map (relinkDateHeaders trs (columnHeading ropts colspans) headinglink colspans) h, relink b, relink t)
            -- The depth 0 report's rows, which a tree folded at depth 0
            -- shows above the full tree.
            allRows = relink $ case rpInterval of
              NoInterval -> let (_, b, _) = Balance.balanceReportAsSpreadsheetParts oneLineNoCostFmt roptsR brClipped in map toList b
              _ -> let (_, b, _) = Balance.multiBalanceReportAsSpreadsheetParts oneLineNoCostFmt roptsR mbrClipped in b
        let isTree = accountlistmode_ ropts == ALTree
            mfold = fold_depth_ ropts
            -- Beside the account heading: the list/tree switch, and the depth
            -- limit's - and + steps (in tree mode, they fold or open a level
            -- of the whole tree).
            stepper =
              paramSwitch listParam trs (urlrender BalanceR) (qParams ++ pageParams) (accountlistmode_ roptsOrig) (accountlistmode_ ropts)
              <> (if deepest > 1 then depthStepper trs (urlrender BalanceR) (qParams ++ pageParams) deepest else mempty)
            -- In flat mode the account names' shared prefix is shown once,
            -- as a group heading, and each row shows only the rest, its
            -- remaining parent path dimmed (see splitAccountNames).
            (acctsPrefix, body')
              | mfold == Just 0 = (Nothing, nestUnderAll allRows body)
              | isTree = (Nothing, body)
              | otherwise = splitAccountNames body
            -- The years the search matches in, ignoring all date
            -- narrowing, as a row of links among the controls; the year
            -- links rewrite the search's date narrowing themselves.
            yearsDays = map tdate $
              entriesReport rspecOrig{_rsQuery = filterQuery (\x -> not (queryIsDateOrDate2 x || queryIsDepth x)) q} j
            yearsNav = yearsRow trs BalanceR qparam today pageParams yearsDays
            controlRows = controlsToggle trs controlsOpen (optionsSummary trs deepest $ withIntervalInEffect rpInterval pageParams) $ \render -> foldMap ($ render) $
              [ paramLinks accumParam trs BalanceR (qParams ++ pageParams) PerPeriod accum
              , intervalLinks trs BalanceR (removeAttributes ["interval"] pageParams) qparam rpInterval
              , yearsNav
              , statusLinks trs BalanceR pageParams qparam
              , realLinks trs BalanceR pageParams qparam
              , typeLinks trs BalanceR pageParams qparam j
              -- TRANSLATORS: the hint below the account type filter row.
              , controlsHint $ tr trs "Shift-click selects several types."
              , commodityLinks trs BalanceR pageParams qparam commoditiesOpen
                  -- TRANSLATORS: the hint below the commodity filter row.
                  (tr trs "Shift-click selects several commodities.") j ] ++
              [ depthLinks trs BalanceR pageParams qparam deepest | deepest > 1 ] ++
              [ paramLinks listParam trs BalanceR (qParams ++ pageParams) (accountlistmode_ roptsOrig) (accountlistmode_ ropts)
              , amountLinks trs BalanceR (qParams ++ removeAttributes ["value"] pageParams) (amountModeOf roptsOrig) (amountModeOf ropts)
              , pricesLinks trs BalanceR (qParams ++ removeAttributes ["infer"] pageParams) (infer_prices_ ropts)
              , zeroBalanceLinks trs BalanceR (qParams ++ removeAttributes ["empty"] pageParams) (empty_ roptsOrig) hideEmpty ] ++
              [ lotsLinks trs BalanceR (qParams ++ removeAttributes ["lots"] pageParams) lotsShown | jHasLots ] ++
              [ columnsLinks trs BalanceR (qParams ++ removeAttributes ["total", "avg"] pageParams) (row_total_ ropts) (average_ ropts)
              | rpInterval /= NoInterval ] ++
              [ paramLinks sortParam trs BalanceR (qParams ++ pageParams) False (sort_amount_ ropts)
              , percentLinks trs BalanceR (qParams ++ removeAttributes ["pct"] pageParams) (percent_ ropts)
              , paramLinks calcParam trs BalanceR (qParams ++ pageParams) CalcChange (balancecalc_ ropts)
              , paramLinks chartParam trs BalanceR (qParams ++ pageParams) Diverging rpChartLayout ]
        Yesod.toWidget controlRows
        Yesod.toWidget $ H.h2 $ H.toHtml $ withFilter title
        for_ pctErr $ Yesod.toWidget . pctError trs
        reportChart trs (withFilter title) chart
        Yesod.toWidget $ reportTable isTree mfold stepper header [(acctsPrefix, body', [])] totals

-- | The heading for a report: --title if one was given, otherwise the
-- given default.
reportTitle :: ReportOpts -> Text -> Text
reportTitle ropts dflt = fromMaybe dflt $ title_ ropts

-- | Drop the trailing colon of a command line report title, which a heading
-- does not want. A translation of it may end in " :" or "：" instead,
-- so drop whichever is there.
trimColon :: Text -> Text
trimColon = T.dropWhileEnd (`elem` (":\65306 " :: String))
