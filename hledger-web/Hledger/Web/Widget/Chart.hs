-- | The report pages' charts: hledger's SVG charts, as the commands'
-- --chart draws them (see "Hledger.Cli.Chart"), drawn by the server and
-- styled by /chart.css (ChartCssR), since the Content-Security-Policy
-- allows no inline styles.

{-# LANGUAGE OverloadedStrings #-}

module Hledger.Web.Widget.Chart (
  chartWidths,
  chartAtWidths,
  reportChart,
  chartWithScales,
  chartLegend,
  chartToggle,
  dataToggle,
) where

import Data.Text qualified as T
import Safe (atMay, readMay)
import Text.Blaze ((!), (!?))
import Text.Blaze.Html5 qualified as H
import Text.Blaze.Html5.Attributes qualified as A

import Hledger.Data.Types (Amount(..))
import Hledger.Cli.CliOptions (CliOpts)
import Hledger.Cli.Chart (ChartArg(..), chartArgFor)
import Hledger.Utils.I18n (Translations, tr)
import Hledger.Write.Chart (Chart(..), Panel(..), setChartLayout, setChartScales)
import Hledger.Write.Chart.Svg (SvgOptions(..), chartPanelsSvgMarkupWith, chartSvgMarkupWith, defaultSvgOptions)
import Hledger.Web.Import
import Hledger.Web.WebOptions (WebOpts(..))

-- | The widths to draw a page's charts at: as wide as the page's main
-- column, which the browser measures and keeps in cookies (hledger.js),
-- from 320 to 2400 pixels, or by default 880. When the column's width
-- with the sidebar shown and with it hidden differ (chartwidths), both,
-- each with the sidebar state it is for, so that showing or hiding the
-- sidebar needs no redraw (see 'chartAtWidths'); otherwise its width as
-- it is (chartwidth).
chartWidths :: Handler [(Maybe Text, Double)]
chartWidths = do
  mw <- (>>= width) <$> uiCookie "chartwidth"
  mboth <- (>>= widthPair) <$> uiCookie "chartwidths"
  return $ case mboth of
    Just (shown, hidden) | shown /= hidden -> [(Just "shown", shown), (Just "hidden", hidden)]
    _ -> [(Nothing, fromMaybe (svgWidth defaultSvgOptions) mw)]
  where
    width = fmap (fromIntegral . max 320 . min (2400 :: Int)) . readMay . T.unpack
    widthPair t = case T.splitOn "," t of
      [a, b] -> (,) <$> width a <*> width b
      _      -> Nothing

-- | A chart drawn at each of the given widths (see 'chartWidths'), by a
-- function drawing it at a width, with its ids (see 'svgIds') ending in
-- the given suffix, which differs for each width. At several widths, each
-- is in an element that hledger.css shows only while the sidebar is in the
-- state it is for.
chartAtWidths :: [(Maybe Text, Double)] -> (Text -> Double -> Html) -> Html
chartAtWidths ws draw = forM_ ws $ \(mstate, w) -> case mstate of
  Nothing    -> draw "" w
  Just state -> H.div ! A.class_ "chart-width" ! H.dataAttribute "sidebar" (H.toValue state) $ draw ("-" <> state) w

-- | A report's chart, to go between its heading and its table: as wide
-- as the page's main column, in the layout its report prefers, untitled,
-- since the heading names it, and named for screen readers by the given
-- label. Nothing when the chart has nothing to show. With several
-- commodities, a legend chooses the one charted, as on the register
-- (see 'chartLegend'). The c key hides it, and the d key the table
-- (hledger.js, hledger.css), as do the buttons of 'chartToggle' and 'dataToggle'.
reportChart :: Translations -> Text -> Chart -> Widget
reportChart trs label chart = do
  copts <- cliopts_ . appOpts <$> getYesod
  -- without the title, which the page's heading shows, or the notes, which
  -- the page shows below its table (and which each panel's svg would repeat)
  let chart' = chartWithScales copts $ setChartLayout Nothing chart{chTitle = "", chNotes = []}
      panels = chPanels chart'
  unless (null panels) $ do
    ws <- liftHandler chartWidths
    addStylesheet ChartCssR
    let opts sfx w = defaultSvgOptions{svgStyles = False, svgWidth = w, svgPlotHeight = 200, svgIds = "report-chart" <> sfx}
        -- each panel's chart, at a width
        panelsAt sfx w = chartPanelsSvgMarkupWith (opts sfx w) chart'
    toWidget $ (\c -> chartToggle trs <> c <> dataToggle trs) $ case panels of
      [_] -> H.div ! A.class_ "report-chart" $ chartAtWidths ws $ \sfx w ->
               chartSvgMarkupWith (opts sfx w) chart' ! H.customAttribute "aria-label" (H.toValue label)
      _   -> H.div ! A.class_ "report-chart with-legend" $
               chartLegend "report-chart" legendlabel
                 [ (name, chartAtWidths ws $ \sfx w ->
                      forM_ (panelsAt sfx w `atMay` k) (! H.customAttribute "aria-label" (H.toValue $ label <> ": " <> name)))
                 | (k, p) <- zip [0 ..] panels
                 , let c = acommodity $ pnUnit p
                 , let name = if T.null c then nosymbol else c
                 ]
  where
    -- TRANSLATORS: in a report page's chart, before the commodities that can be charted.
    legendlabel = tr trs "Commodity"
    -- TRANSLATORS: a chart legend's entry for amounts written without a commodity symbol.
    nosymbol = tr trs "no symbol"

-- | A chart with the scales fixed by --chart's SCALE amounts at startup, if any,
-- as the commands' --chart fixes them (read with the chart's commodity styles).
chartWithScales :: CliOpts -> Chart -> Chart
chartWithScales copts chart = setChartScales (caScales $ chartArgFor copts chart) chart

-- | A legend choosing which of several charts is shown, with no javascript:
-- its name, then for each chart, a radio button (named and numbered with
-- the given prefix, which should be unique on the page), its label, and the
-- chart, which /chart.css shows while its button is checked. The first is
-- checked at first. It goes in an element of class with-legend.
chartLegend :: Text -> Text -> [(Text, Html)] -> Html
chartLegend prefix legendlabel charts = do
  H.span ! A.class_ "chart-legend-label" $ H.toHtml legendlabel <> ":"
  forM_ (zip [0 :: Int ..] charts) $ \(k, (name, chart)) -> do
    let i = H.toValue $ prefix <> "-" <> T.pack (show k)
    H.input ! A.type_ "radio" ! A.name (H.toValue prefix) ! A.id i !? (k == 0, A.checked "")
    H.label ! A.for i $ H.toHtml name
    H.div ! A.class_ "chart-panel" $ chart

-- | The disclosure-like buttons showing or hiding a report's chart and its
-- table, like the c and d keys: "Chart", to go right before the
-- .report-chart element, and "Data", right after it, before the table.
-- hledger.css puts them at the right margin, over the chart's top right
-- corner and just above the table's, with a caret showing whether their
-- part is shown, and while it is hidden, on a line of their own.
chartToggle, dataToggle :: Translations -> Html
chartToggle trs =
  partToggle "chart"
    -- TRANSLATORS: a tooltip; c is the keyboard shortcut, which is not translated.
    (tr trs "Show or hide the chart (c)")
    -- TRANSLATORS: a small disclosure button above a report page's chart, showing or hiding it.
    (tr trs "Chart")
dataToggle trs =
  partToggle "table"
    -- TRANSLATORS: a tooltip; d is the keyboard shortcut, which is not translated.
    (tr trs "Show or hide the data (d)")
    -- TRANSLATORS: a small disclosure button above a report page's data table, showing or hiding it.
    (tr trs "Data")

partToggle :: Text -> Text -> Text -> Html
partToggle part title label =
  H.div ! A.class_ (H.toValue $ "part-toggle-row " <> part <> "-toggle-row") $
    H.button ! A.type_ "button" ! A.class_ "part-toggle" ! H.dataAttribute "report-part" (H.toValue part)
      ! A.title (H.toValue title)
      $ H.toHtml label
