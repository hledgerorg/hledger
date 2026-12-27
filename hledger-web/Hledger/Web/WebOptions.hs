{-# LANGUAGE CPP #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}
{-# LANGUAGE LambdaCase #-}

module Hledger.Web.WebOptions where

import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.UTF8 (fromString)
import Data.Default (Default(def))
import Data.Map qualified as M
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import System.Environment (getArgs)
import Network.HTTP.Types (hContentType, status403)
import Network.Wai as WAI
import Network.Wai.Middleware.Cors
import Safe (lastMay)

import Hledger.Cli hiding (packageversion, progname, prognameandversion)
import Hledger.Cli.Chart (ChartArg(..), chartArg, parseChartArg)
import Hledger.Cli.GitInfo (gitInfo)
import Hledger.Web.ReportPage (startupUrlState)
import Hledger.Web.Settings (defhost, defport, defbaseurl)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8Lenient)
import Data.Char (isDigit, toLower)
import Data.List (intercalate, isPrefixOf)
import Data.Either (fromRight)

-- cf Hledger.Cli.Version

packageversion :: PackageVersionString
packageversion =
#ifdef VERSION
  VERSION
#else
  ""
#endif

-- | The name of this program's executable.
progname :: ProgramName
progname = "hledger-web"

-- | Generate the version string for this program.
prognameandversion :: String
prognameandversion =
  versionStringWith
  gitInfo
#ifdef GHCDEBUG
  True
#else
  False
#endif
  progname
  packageversion

binaryinfo :: HledgerBinaryInfo
binaryinfo = fromRight nullbinaryinfo $ parseHledgerVersion prognameandversion

webflags :: [Flag RawOpts]
webflags =
  [ flagNone
      ["serve-browse"]
      (setboolopt "serve-browse")
      (serveprefix ++ "serve the web UI and JSON API, and open a browser, and exit if inactive for 15m (default)")
  , flagNone
      ["serve"]
      (setboolopt "serve")
      (serveprefix ++ "just serve the web UI and JSON API")
  , flagNone
      ["serve-api"]
      (setboolopt "serve-api")
      (serveprefix ++ "just serve the JSON API")
  , flagReq
      ["allow"]
      (\s opts -> Right $ setopt "allow" s opts)
      "view|add|edit"
      ("set the user's access level for changing data (default: `add` on a local-only address, `view` otherwise)." ++
      " It also accepts `sandstorm` for that platform (reading from the `X-Sandstorm-Permissions` request header).")
  , flagReq
      ["cors"]
      (\s opts -> Right $ setopt "cors" s opts)
      "ORIGIN"
      ("allow cross-origin requests from the specified origin; setting ORIGIN to \"*\" allows requests from any origin")
  , flagReq
      ["host"]
      (\s opts -> Right $ setopt "host" s opts)
      "IPADDR"
      ("listen on this IP address (default: " ++ defhost ++ ")")
  , flagReq
      ["port"]
      (\s opts -> Right $ setopt "port" s opts)
      "PORT"
      ("listen on this TCP port (default: " ++ show defport ++ "); 0 means a free port chosen by the OS")
  , flagReq
      ["socket"]
      (\s opts -> Right $ setopt "socket" s opts)
      "SOCKET"
      "listen on the given unix socket instead of an IP address and port (only on unix)"
  , flagReq
      ["base-url"]
      (\s opts -> Right $ setopt "base-url" s opts)
      "BASEURL"
      "set the base url (default: http://IPADDR:PORT)"
  , flagOpt "auto"
      ["chart"]
      (\s opts -> setopt "chart" s opts <$ parseChartArg M.empty s)
      "KIND,net,SCALE"
      ("set the charts' defaults, as the commands' --chart does. "
        ++ "KIND: lay out the statements' charts with each period's sections in one bar, above and below zero (diverging, the default), or side by side (grouped). "
        ++ "net: show the net total lines by default (the N key toggles them, and the browser remembers that). "
        ++ "SCALE: the amount that fills the charts (eg 1000 or 1000 USD; one per commodity), for comparable charts.")
  , flagReq
      ["lang"]
      (\s opts -> Right $ setopt "lang" s opts)
      "LANG"
      ("show the web UI in this language (" ++ intercalate ", " (map T.unpack builtinLanguageCodes) ++ ");"
      ++ " or with auto, use each viewer's browser language if available, otherwise the server's."
      ++ " (Default: the browser's language if available, otherwise en.)")
  -- XXX #2139
  -- , flagReq
  --     ["file-url"]
  --     (\s opts -> Right $ setopt "file-url" s opts)
  --     "FILEURL"
  --     "set a different base url for static files (default: `BASEURL/static/`)"
  ]
  where
    serveprefix = "server mode: "

webmode :: Mode RawOpts
webmode =
  (mode
     "hledger-web"
     (setopt "command" "web" def)
     "start serving the hledger web interface"
     (argsFlag "[PATTERNS]")
     [])
  { modeGroupFlags =
      Group
      { groupUnnamed = webflags
      , groupHidden = hiddenflags
          ++
          [flagNone ["server"] (setboolopt "serve") "old flag, use --serve instead"]
      -- hledger-web's --lang (in webflags) works differently from the other tools'
      , groupNamed = mkgeneralflagsgroups1 $ filter ((`notElem` [["lang"], ["write-lang"]]) . flagNames) helpflags
      }
  , modeHelpSuffix = []
  }

data ServerMode = ServeBrowse | Serve | ServeJson deriving (Show, Eq)

-- hledger-web options, used in hledger-web and above
data WebOpts = WebOpts
  { server_mode_        :: !ServerMode
  , cors_               :: !(Maybe String)
  , host_               :: !String
  , port_               :: !Int
  , base_url_           :: !String
  , file_url_           :: !(Maybe String)
  , allow_              :: !AccessLevel
  , cliopts_            :: !CliOpts
  , socket_             :: !(Maybe String)
  , startup_params_     :: ![(Text, Text)]
      -- ^ the startup report options and query arguments as url
      --   parameters, for the url browse mode opens and --serve prints.
      --   The server itself keeps stock report options (see
      --   'startupUrlState').
  } deriving (Show)

defwebopts :: WebOpts
defwebopts = WebOpts
  { server_mode_        = ServeBrowse
  , cors_               = Nothing
  , host_               = ""
  , port_               = def
  , base_url_           = ""
  , file_url_           = Nothing
  , allow_              = ViewAccess
  , cliopts_            = def
  , socket_             = Nothing
  , startup_params_     = []
  }

instance Default WebOpts where def = defwebopts

rawOptsToWebOpts :: RawOpts -> IO WebOpts
rawOptsToWebOpts rawopts =
  checkWebOpts <$> do
    cliopts <- rawOptsToCliOpts rawopts
    let
      -- Startup report options and query arguments become url state
      -- (the url browse mode opens, --serve prints); the server itself
      -- runs with stock report options, so that a url fully describes
      -- its view and a bare url shows the stock view.
      (startupparams, stockrspec) = startupUrlState $ reportspec_ cliopts
      h = fromMaybe defhost $ maybestringopt "host" rawopts
      p = fromMaybe defport $ maybeposintopt "port" rawopts
      -- Always set a base-url, constructing it from host and port if not specified.
      -- This will be used when opening a web browser, eg.
      -- App.hs approot will use it if it was specified by --base-url,
      -- otherwise it will infer a better one from the request, which browsers prefer.
      b = maybe (defbaseurl h p) stripTrailingSlash $ maybestringopt "base-url" rawopts
      sock = stripTrailingSlash <$> maybestringopt "socket" rawopts
      -- Is this a local-only listen address (loopback or unix socket) ?
      -- If so, we'll allow add access by default.
      isLocalOnly = case sock of
        Just _  -> True
        Nothing -> h `elem` ["127.0.0.1", "::1", "localhost"]
      access =
        case lastMay $ listofstringopt "allow" rawopts of
          Nothing -> if isLocalOnly then AddAccess else ViewAccess
          Just t ->
            case parseAccessLevel t of
              Right al -> al
              Left err -> error' ("Unknown access level: " ++ err)  -- PARTIAL:
    return
      defwebopts
      { server_mode_ = servermodeopt rawopts
      , cors_ = maybestringopt "cors" rawopts
      , host_ = h
      , port_ = p
      , base_url_ = b
      , file_url_ = stripTrailingSlash <$> maybestringopt "file-url" rawopts
      , allow_ = access
      , cliopts_ = cliopts{reportspec_ = stockrspec}
      , socket_ = sock
      , startup_params_ = startupparams ++ [("chart", "grouped") | caKind (chartArg M.empty cliopts) == "grouped"]
      }
  where
    stripTrailingSlash = reverse . dropWhile (== '/') . reverse -- yesod don't like it

servermodeopt :: RawOpts -> ServerMode
servermodeopt =
  fromMaybe ServeBrowse . choiceopt parse
 where
  parse = \case
    "serve-browse" -> Just ServeBrowse
    "serve"        -> Just Serve
    "serve-api"    -> Just ServeJson
    _ -> Nothing

checkWebOpts :: WebOpts -> WebOpts
checkWebOpts wopts@WebOpts{..}
  | not $ null base_url_ || "http://" `isPrefixOf` base_url_ || "https://" `isPrefixOf` base_url_ =
      error' "please begin the --base-url value with http:// or https://"
  | otherwise = wopts

getHledgerWebOpts :: IO WebOpts
getHledgerWebOpts = do
  args <- fmap (ensureDebugFlagHasVal . replaceNumericFlags) . expandArgsAt =<< getArgs
  rawOptsToWebOpts . either usageError id $ process webmode args

data Permission
  = ViewPermission  -- ^ allow viewing things (read only)
  | AddPermission   -- ^ allow adding transactions, or more generally allow appending text to input files 
  | EditPermission  -- ^ allow editing input files
  deriving (Eq, Ord, Bounded, Enum, Show)

parsePermission :: ByteString -> Either Text Permission
parsePermission "view" = Right ViewPermission
parsePermission "add"  = Right AddPermission
parsePermission "edit" = Right EditPermission
parsePermission x = Left $ T.pack $ BC.unpack x

-- | Convert to the lower case permission name.
showPermission :: Permission -> String
showPermission p = map toLower $ reverse $ drop 10 $ reverse $ show p

-- | For the --allow option: how much access to allow to hledger-web users ?
data AccessLevel =
    ViewAccess       -- ^ view permission only
  | AddAccess        -- ^ view and add permissions
  | EditAccess       -- ^ view, add and edit permissions
  | SandstormAccess  -- ^ the permissions specified by the X-Sandstorm-Permissions HTTP request header
  deriving (Eq, Ord, Bounded, Enum, Show)

parseAccessLevel :: String -> Either String AccessLevel
parseAccessLevel "view"      = Right ViewAccess
parseAccessLevel "add"       = Right AddAccess
parseAccessLevel "edit"      = Right EditAccess
parseAccessLevel "sandstorm" = Right SandstormAccess
parseAccessLevel s = Left $ s <> ", should be one of: view, add, edit, sandstorm"

-- | Convert an --allow access level to the permissions used internally.
-- SandstormAccess generates an empty list, to be filled in later.
accessLevelToPermissions :: AccessLevel -> [Permission]
accessLevelToPermissions ViewAccess      = [ViewPermission]
accessLevelToPermissions AddAccess       = [ViewPermission, AddPermission]
accessLevelToPermissions EditAccess      = [ViewPermission, AddPermission, EditPermission]
accessLevelToPermissions SandstormAccess = []  -- detected from request header

simplePolicyWithOrigin :: Origin -> CorsResourcePolicy
simplePolicyWithOrigin origin =
    simpleCorsResourcePolicy { corsOrigins = Just ([origin], False) }

corsPolicyFromString :: String -> WAI.Middleware
corsPolicyFromString origin =
  let
    policy = case origin of
        "*" -> simpleCorsResourcePolicy
        url -> simplePolicyWithOrigin $ fromString url
  in
    cors (const $ Just policy)

corsPolicy :: WebOpts -> (Application -> Application)
corsPolicy opts =
  maybe id corsPolicyFromString $ cors_ opts

-- | Refuse requests whose Host header names a host which isn't ours (see 'hostAllowed').
-- This stops DNS rebinding, in which a malicious web page points its own domain name
-- at this server's address, so that the browser lets it read our responses and
-- send us changes, as if we were the page's own site.
-- There's no need for this when listening on a unix socket, which browsers can't
-- connect to, or in Sandstorm, which gives each instance its own changing host name.
hostCheck :: WebOpts -> WAI.Middleware
hostCheck wopts app req respond =
  case requestHeaderHost req of
    Just h | not $ exempt || hostAllowed wopts (decodeUtf8Lenient h) ->
      respond $ responseLBS status403 [(hContentType, "text/plain; charset=utf-8")] $ refusal $ BL.fromStrict h
    _ -> app req respond
  where
    exempt = socket_ wopts /= Nothing || allow_ wopts == SandstormAccess
    refusal h = BL.concat
      [ "hledger-web does not recognise the host name in this request: ", h, "\n"
      , "For security, it answers only to IP addresses, local names, and the host in its base url.\n"
      , "If this is your server, please restart it with --base-url set to the url you are using, eg:\n"
      , "--base-url=http://", h, "\n"
      ]

-- | Is this Host header value one that we should answer to ? Ie, ignoring any port, is it
-- an IP address, or a name that can't be in the public DNS (so can't be a malicious
-- web site's), or the host in --base-url or --host ?
hostAllowed :: WebOpts -> Text -> Bool
hostAllowed WebOpts{base_url_, host_} hostheader =
  isipaddress || islocalname || h `elem` map hostname [urlauthority $ T.pack base_url_, T.pack host_]
  where
    h = hostname hostheader
    isipaddress = "[" `T.isPrefixOf` h || T.all (\c -> isDigit c || c == '.') h
    islocalname = not (T.any (== '.') h) || any (`T.isSuffixOf` h) [".localhost", ".local", ".internal", ".home.arpa"]
    urlauthority = T.takeWhile (/= '/') . snd . T.breakOnEnd "://"
    -- lower case, without the port or a final dot; an IPv6 address keeps its opening bracket
    hostname t
      | "[" `T.isPrefixOf` t = T.toLower $ T.takeWhile (/= ']') t
      | otherwise            = T.dropWhileEnd (== '.') $ T.toLower $ T.takeWhile (/= ':') t
