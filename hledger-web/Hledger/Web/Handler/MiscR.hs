{-# OPTIONS_GHC -fno-warn-orphans #-}

{-# LANGUAGE FlexibleInstances   #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}
{-# LANGUAGE TemplateHaskell #-}

module Hledger.Web.Handler.MiscR
  ( getVersionR
  , getAccountnamesR
  , getTransactionsR
  , getPricesR
  , getCommoditiesR
  , getAccountsR
  , getAccounttransactionsR
  , getChartCssR
  , getDownloadR
  , getFaviconR
  , getManageR
  , getRobotsR
  , getRootR
  , getOpenApiR
  ) where

import Data.Map qualified as M
import Data.Text qualified as T
import Data.Yaml qualified as Yaml
import Data.ByteString qualified as BS
import Data.FileEmbed (embedFile)
import Text.Printf (printf)

import Hledger
import Hledger.Write.Chart.Svg (chartStylesheet)
import Hledger.Web.Import
import Hledger.Web.WebOptions (packageversion)
import Hledger.Web.Widget.Common (journalFile404)

-- | Serve the favicon and robots.txt from copies of config/favicon.ico and
-- config/robots.txt embedded in this executable at build time, so that they
-- are served whatever directory hledger-web is run from.
getFaviconR :: Handler TypedContent
getFaviconR = return $ TypedContent "image/x-icon" $ toContent $(embedFile "config/favicon.ico")

getRobotsR :: Handler TypedContent
getRobotsR = return $ TypedContent typePlain $ toContent $(embedFile "config/robots.txt")

-- | The chart stylesheet (see "Hledger.Write.Chart.Svg"), which the
-- register page links rather than embedding it in its chart, since the
-- Content-Security-Policy allows no inline styles. Its dark colors apply
-- on screen only, like hledger.css's, so that a page prints light.
-- The ETag, a checksum of the stylesheet, lets browsers keep it until a
-- new build changes it.
getChartCssR :: Handler TypedContent
getChartCssR = do
  setEtag $ T.pack $ printf "%x" $ T.foldl' (\h c -> h * 33 + fromIntegral (fromEnum c)) (5381 :: Word) css
  return $ TypedContent typeCss $ toContent css
  where
    css = T.replace "@media (prefers-color-scheme:dark)" "@media screen and (prefers-color-scheme:dark)" $ chartStylesheet True

getRootR :: Handler Html
getRootR = do
  checkServerSideUiEnabled
  redirect BalancesheetR

getManageR :: Handler Html
getManageR = do
  checkServerSideUiEnabled
  VD{j} <- getViewData
  require EditPermission
  defaultLayout $ do
    setTitleI (HMsg "Edit journal")
    $(widgetFile "manage")

getDownloadR :: FilePath -> Handler TypedContent
getDownloadR f = do
  checkServerSideUiEnabled
  VD{j} <- getViewData
  require EditPermission
  (f', txt) <- journalFile404 f j
  addHeader "Content-Disposition" ("attachment; filename=\"" <> T.pack f' <> "\"")
  sendResponse ("text/plain" :: ByteString, toContent txt)

-- hledger-web equivalents of the old hledger-api's handlers

getVersionR :: Handler TypedContent
getVersionR = do
  require ViewPermission
  selectRep $ provideJson $ packageversion

getAccountnamesR :: Handler TypedContent
getAccountnamesR = do
  VD{j} <- getViewData
  require ViewPermission
  selectRep $ provideJson $ journalAccountNames j

getTransactionsR :: Handler TypedContent
getTransactionsR = do
  VD{j} <- getViewData
  require ViewPermission
  selectRep $ provideJson $ jtxns j

getPricesR :: Handler TypedContent
getPricesR = do
  VD{j} <- getViewData
  require ViewPermission
  selectRep $
    provideJson $ map priceDirectiveToMarketPrice $ jpricedirectives j

getCommoditiesR :: Handler TypedContent
getCommoditiesR = do
  VD{j} <- getViewData
  require ViewPermission
  selectRep $ do
    provideJson $ (M.keys . jinferredcommoditystyles) j

getAccountsR :: Handler TypedContent
getAccountsR = do
  VD{j} <- getViewData
  require ViewPermission
  selectRep $ do
    provideJson $
      styleAmounts (journalCommodityStylesWith HardRounding j) $
      flattenAccounts $ mapAccounts (accountSetDeclarationInfo j) $ ledgerRootAccount $ ledgerFromJournal Any j

getAccounttransactionsR :: Text -> Handler TypedContent
getAccounttransactionsR a = do
  VD{j} <- getViewData
  require ViewPermission
  let
    rspec = defreportspec
    thisacctq = Acct $ accountNameToAccountRegex a -- includes subs
  selectRep $ do
    provideJson $
      styleAmounts (journalCommodityStylesWith HardRounding j) $
      accountTransactionsReport rspec{_rsQuery=Any} j thisacctq

openApiYaml :: BS.ByteString
openApiYaml = $(embedFileRelative "config/openapi.yaml")

getOpenApiR :: Handler Value
getOpenApiR =
  case Yaml.decodeEither' openApiYaml of
    Left _ -> notFound
    Right openapi -> do
      addHeader "Content-Type" "application/json"
      return openapi
