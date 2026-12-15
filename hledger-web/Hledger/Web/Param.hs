{-|
The report pages' rows of links, and the generic part of their
multiple-choice URL parameters: a parameter's name, modes, URL words,
and labels, written once (the parameters themselves are in
"Hledger.Web.ReportPage"), from which its parser, its row of links, the
parameters that carry it, and its name in the options summary are made.
-}

{-# LANGUAGE LambdaCase        #-}
{-# LANGUAGE OverloadedStrings #-}

module Hledger.Web.Param
  ( RowLink(..)
  , linksRow
  , linksRowClass
  , linksRowGroups
  , Param(..)
  , parseParam
  , lookupParam
  , paramSetting
  , paramSettings
  , paramLinks
  , paramLinksExplicit
  , paramPhrase
  ) where

import Control.Monad (unless)
import Data.Foldable (find, for_)
import Data.Text (Text)
import Data.Text qualified as T
import Text.Blaze ((!), (!?))
import Text.Blaze.Html5 qualified as H
import Text.Blaze.Html5.Attributes qualified as A
import Yesod (HtmlUrl, MonadHandler, lookupGetParam)

import Hledger.Utils.I18n (Translations)

-- | One of a row's links: a word naming it in its row, its label and
-- title, its target, and whether it is the one being shown.
-- The word is the url word the link sets, where it sets one; it becomes
-- the link's data-word attribute, by which hledger.js's keyboard
-- shortcuts find it, whatever its position. Empty for none.
data RowLink r = RowLink Text Text Text (r, [(Text, Text)]) Bool

-- | A row of links above a report: a label, then the links.
-- Each label and title is a whole phrase, not a word slotted into a
-- sentence: an adjective that fits one language's sentence does not fit
-- another's, so a translation cannot be assembled from parts.
linksRow :: Text -> [RowLink r] -> HtmlUrl r
linksRow = linksRowClass ""

-- | 'linksRow' with an extra class on the row: with the links' words, a
-- hook for hledger.js's keyboard shortcuts.
linksRowClass :: Text -> Text -> [RowLink r] -> HtmlUrl r
linksRowClass cls rowlabel items = linksRowGroups cls rowlabel [items]

-- | 'linksRowClass' with the links in groups, shown a little apart.
linksRowGroups :: Text -> Text -> [[RowLink r]] -> HtmlUrl r
linksRowGroups cls rowlabel groups renderUrl =
    H.p ! A.class_ (H.toValue $ T.unwords $ "report-links" : [cls | not (T.null cls)]) $ do
      unless (T.null rowlabel) $ H.span ! A.class_ "row-label" $ H.toHtml rowlabel
      for_ (zip [0 :: Int ..] groups) $ \(g, items) ->
        for_ (zip [0 :: Int ..] items) $ \(i, RowLink word label title link current) ->
          let classes = ["current" | current] ++ ["group-start" | g > 0, i == 0]
          in H.a !? (not (null classes), A.class_ (H.toValue $ T.unwords classes))
                 ! A.href (H.toValue $ uncurry renderUrl link)
                 ! A.title (H.toValue title)
                 !? (not (T.null word), H.dataAttribute "word" (H.toValue word)) $
               H.toHtml label

-- | A multiple-choice URL parameter, and its row of links.
-- Where the parameter offers every constructor of its type, write
-- 'paramWord' and 'paramLabel' as case expressions naming every
-- constructor, with no catch-all case: then a constructor added to the
-- type gives a missing-case warning until it has a word and a label.
data Param a = Param
  { paramName     :: Text
    -- ^ The URL parameter's name, eg "calc". Also the class of its row
    -- of links, which hledger.js's keyboard shortcuts look for.
  , paramModes    :: [a]
    -- ^ The modes the page offers, in the order of the row's links.
    -- Can be a subset of the type's constructors.
  , paramWord     :: a -> Text
    -- ^ The URL word naming a mode, eg "gain". Each mode's must differ.
  , paramRowLabel :: Translations -> Text
    -- ^ The label before the row of links, eg "Calculate:".
  , paramLabel    :: Translations -> a -> (Text, Text)
    -- ^ A mode's link text and tooltip. The link text is also how the
    -- closed options disclosure names the mode.
  }

-- | Read a parameter's value: one of its modes' words, or, when it is
-- empty or absent, Nothing, for the page's default. An unknown word is
-- returned on the Left.
parseParam :: Param a -> Maybe Text -> Either Text (Maybe a)
parseParam p = \case
  Nothing -> Right Nothing
  Just "" -> Right Nothing
  Just w  -> maybe (Left w) (Right . Just) $ find ((== w) . paramWord p) (paramModes p)

-- | A parameter's value in the request, if it names one of its modes.
-- For pages that ignore an unknown value rather than report it.
lookupParam :: MonadHandler m => Param a -> m (Maybe a)
lookupParam p = either (const Nothing) id . parseParam p <$> lookupGetParam (paramName p)

-- | The URL parameter selecting a mode.
paramSetting :: Param a -> a -> (Text, Text)
paramSetting p a = (paramName p, paramWord p a)

-- | The URL parameter selecting a mode, if needed: not for the page's
-- default mode, or a mode the parameter does not offer.
paramSettings :: Eq a => Param a -> a -> a -> [(Text, Text)]
paramSettings p dflt a = [paramSetting p a | a /= dflt, a `elem` paramModes p]

-- | A parameter's row of links, one per mode, each replacing the
-- parameter among the given ones; the page's default mode needs none.
-- The mode being shown is marked. The row's class is the parameter's
-- name, a hook for hledger.js's keyboard shortcuts.
paramLinks :: Eq a => Param a -> Translations -> r -> [(Text, Text)] -> a -> a -> HtmlUrl r
paramLinks p trs route kept dflt = paramLinksBy (paramSettings p dflt) p trs route kept

-- | 'paramLinks' for a parameter whose absence means something other
-- than a mode, so that every link names its mode: the balance sheet's
-- equity parameter, absent, follows a remembered choice.
paramLinksExplicit :: Eq a => Param a -> Translations -> r -> [(Text, Text)] -> a -> HtmlUrl r
paramLinksExplicit p = paramLinksBy (\a -> [paramSetting p a]) p

-- | A parameter's row of links, given the parameters selecting each mode.
paramLinksBy :: Eq a => (a -> [(Text, Text)]) -> Param a -> Translations -> r -> [(Text, Text)] -> a -> HtmlUrl r
paramLinksBy settings p trs route kept current =
  linksRowClass (paramName p) (paramRowLabel p trs)
    [ RowLink (paramWord p a) label title (route, kept' ++ settings a) (a == current)
    | a <- paramModes p, let (label, title) = paramLabel p trs a ]
  where kept' = filter ((/= paramName p) . fst) kept

-- | The link text of the mode a URL word names, if it names one: how
-- the closed options disclosure lists it.
paramPhrase :: Param a -> Translations -> Text -> Maybe Text
paramPhrase p trs w = fst . paramLabel p trs <$> find ((== w) . paramWord p) (paramModes p)
