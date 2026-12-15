-- | /journal handlers.

{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE QuasiQuotes #-}
{-# LANGUAGE TemplateHaskell #-}

module Hledger.Web.Handler.JournalR where

import Data.Text qualified as T
import Hledger.Utils.I18n (tr, trf)
import Hledger
import Hledger.Cli.CliOptions
import Hledger.Web.Import
import Hledger.Web.Paging
import Hledger.Web.WebOptions
import Hledger.Web.Widget.AddForm (addModal)
import Hledger.Web.Param (Param)
import Hledger.Web.ReportPage (StickyOpts(..), amountModeOf, calcParam, chartParam, deepestDepth, depthParams, emptyParam, inferParam, intervalLinks, listParam, lotsParam, optionsSummary, parseInterval, pctParam, removeAttributes, setAmountMode, sortParam, stickyParams, stickyRow)
import Hledger.Web.Widget.Common
            (accountParams, amountLinks, columnsLinks, commodityLinks,
             controlsHint, controlsToggle, searchHeading,
             depthLinks, inertControls, mixedAmountAsHtml, realLinks,
             statusLinks, typeLinks,
             transactionFragment, journalDayQuery)

-- | The formatted journal view, with sidebar.
getJournalR :: Handler Html
getJournalR = do
  checkServerSideUiEnabled
  VD{perms, j, jHasLots, q, opts, qparam, account, today, trs, sticky, controlsOpen, commoditiesOpen} <- getViewData
  require ViewPermission
  pagereq <- pageRequest
  let title = case account of
        Nothing         -> tr trs "General Journal"
        Just (a, True)  -> trf trs "Transactions in {account}" [("account", a)]
        Just (a, False) -> trf trs "Transactions in {account} (excluding subaccounts)" [("account", a)]
      title' = searchHeading trs (date2_ (_rsReportOpts (reportspec_ (cliopts_ opts))) || soDate2 sticky) q title
      -- An account's register, opened on the page holding this transaction.
      acctlink a t = (RegisterR, [("q", qparam) | not (T.null qparam)] ++ accountParams True a ++ ("txn", T.pack $ show $ tindex t) : carried)
      q' = filterQuery (not . queryIsDepth) q
      rspec = (reportspec_ $ cliopts_ opts){_rsQuery = q'}
      -- The matching transactions, newest first; this page shows one page of them.
      alltxns = reverse $
        styleAmounts (journalCommodityStylesWith HardRounding j) $
        entriesReport rspec j
      (page, items) = pageOf pagereq tindex alltxns
      -- The years the search matches in, ignoring any date term in it.
      years = map tdate $
        maybe alltxns (\dq -> entriesReport rspec{_rsQuery = filterQuery (not . queryIsDepth) dq} j) $
        datelessQuery today qparam
      transactionFrag = transactionFragment j
      -- Links staying on this page keep the sticky state (the journal's
      -- entries always show as written, but the sidebar follows the
      -- amounts and accounts modes, zero balances, inferred prices and
      -- lots), and the depth.
      roptsStartup = _rsReportOpts $ reportspec_ $ cliopts_ opts
      carried = dbg1 "journal carried params" $ stickyParams roptsStartup sticky ++ depthParams q
      qps = [("q", qparam) | not (T.null qparam)]
      -- An entry's date link: the journal on that date, same modes.
      dayParams t = ("q", journalDayQuery qparam (tdate t)) : carried
      -- the rows of links above the entries: the filters (status,
      -- realness, type, tag, commodity, and depth), and the sidebar's
      -- accounts and amounts modes
      statusRow = statusLinks trs JournalR carried qparam
      realRow = realLinks trs JournalR carried qparam
      typeRow = typeLinks trs JournalR carried qparam j
      -- TRANSLATORS: the hint below the account type filter row.
      typeHintRow = controlsHint $ tr trs "Shift-click selects several types."
      commodityRow = commodityLinks trs JournalR carried qparam commoditiesOpen
        -- TRANSLATORS: the hint below the commodity filter row.
        (tr trs "Shift-click selects several commodities.") j
      -- The depth and the accounts mode take effect on the report pages
      -- (the sidebar has a depth of its own, and is always a tree), so
      -- they are shown dimmed, carried there.
      deepest = deepestDepth j
      depthRow = inertControls trs $ depthLinks trs JournalR carried qparam deepest
      listRow = inertControls trs $ option listParam soList
      -- The amounts mode converts the sidebar's amounts; the journal's
      -- entries always show as written.
      amountsRow = amountLinks trs JournalR (qps ++ removeAttributes ["value"] carried)
        (amountModeOf roptsStartup) (amountModeOf $ maybe id setAmountMode (soValue sticky) roptsStartup)
      pricesRow = option inferParam soInfer
      zeroRow = option emptyParam soEmptyHidden
      -- Lot detail shows in the entries and the sidebar; row hidden
      -- when the journal has no lots.
      lotsRow = if jHasLots
        then option lotsParam soLots
        else const mempty
      -- The report-shaping controls, operative on the report pages,
      -- shown dimmed with the url's state marked.
      rpInterval = maybe NoInterval (either (const NoInterval) id . parseInterval) (soInterval sticky)
      -- The years row; its links rewrite the search's date narrowing themselves.
      yearsNav = yearsRow trs JournalR qparam today carried years
      intervalRow = inertControls trs $
        intervalLinks trs JournalR (removeAttributes ["interval"] carried) qparam rpInterval
      inertRows = inertControls trs $ mconcat $
        columnsLinks trs JournalR (qps ++ removeAttributes ["total", "avg"] carried) (soTotal sticky) (soAvg sticky) :
        [option sortParam soSort, option pctParam soPct, option calcParam soCalc, option chartParam soChart]
      -- a row of links for one of the sticky options
      option :: Eq a => Param a -> (StickyOpts -> a) -> HtmlUrl AppRoute
      option = stickyRow trs JournalR (qps ++ carried) roptsStartup sticky
      -- All of them behind the controls disclosure, closed by default,
      -- in the same order as on the report pages.
      controlsRows = controlsToggle trs controlsOpen (optionsSummary trs deepest carried) $ mconcat $
        [intervalRow, yearsNav, statusRow, realRow, typeRow, typeHintRow, commodityRow] ++ [depthRow | deepest > 1] ++
        [listRow, amountsRow, pricesRow, zeroRow, lotsRow, inertRows]

  defaultLayout $ do
    -- TRANSLATORS: the browser tab title of this page.
    setTitleI (HMsg "journal - hledger-web")
    $(widgetFile "journal")
