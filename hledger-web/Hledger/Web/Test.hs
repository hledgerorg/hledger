{-|
Test suite for hledger-web.

Dev notes:

http://hspec.github.io/writing-specs.html

https://hackage.haskell.org/package/yesod-test-1.6.10/docs/Yesod-Test.html

"The best way to see an example project using yesod-test is to create a scaffolded Yesod project:
stack new projectname yesodweb/sqlite
(See https://github.com/commercialhaskell/stack-templates/wiki#yesod for the full list of Yesod templates)"


These tests don't exactly match the production code path, eg these bits are missing:

  withJournal copts (web wopts)  -- extra withJournal logic (journalTransform..)
  ...
  -- query logic, more options logic
  let depthlessinitialq = filterQuery (not . queryIsDepth) . _rsQuery . reportspec_ $ cliopts_ wopts
      j' = filterJournalTransactions depthlessinitialq j
      h = host_ wopts
      p = port_ wopts
      u = base_url_ wopts
      staticRoot = T.pack <$> file_url_ wopts
      appconfig = AppConfig{appEnv = Development
                           ,appHost = fromString h
                           ,appPort = p
                           ,appRoot = T.pack u
                           ,appExtra = Extra "" Nothing staticRoot
                           }

The production code path, when called in this test context, which I guess is using
yesod's dev mode, needs to read ./config/settings.yml and fails without it (loadConfig).

-}

{-# LANGUAGE OverloadedStrings #-}

module Hledger.Web.Test (
  hledgerWebTest
) where

import Data.String (fromString)
import Data.Aeson (encode)
import Data.Function ((&))
import Data.Text qualified as T
import Data.Text.IO qualified as TIO
import Network.HTTP.Types (status200, status403)
import Network.Wai (defaultRequest, requestHeaderHost, responseLBS)
import Network.Wai.Test (simpleStatus)
import Network.Wai.Test qualified as WT
import System.Directory (getTemporaryDirectory)
import System.FilePath ((</>))
import Test.Hspec (describe, hspec, it, shouldBe)
import Yesod.Default.Config
import Yesod.Test

import Hledger.Web.Application ( makeAppWith )
import Hledger.Web.WebOptions  -- ( WebOpts(..), defwebopts, prognameandversion )
import Hledger.Web.Import hiding (get, j)
import Hledger.Cli hiding (prognameandversion)


-- | Given a tests description, zero or more raw option name/value pairs,
-- a journal and some hspec tests, parse the options and configure the
-- web app more or less as we normally would (see details above), then run the tests.
--
-- Raw option names are like the long flag without the --, eg "file" or "base-url".
--
-- The journal and raw options should correspond enough to not cause problems.
-- Be cautious - without a [("file", "somepath")], perhaps journalReload could load
-- the user's default journal.
--
runTests :: String -> [(String,String)] -> Journal -> YesodSpec App -> IO ()
runTests testsdesc rawopts j tests = do
  wopts <- rawOptsToWebOpts $ mkRawOpts rawopts
  let yconf = AppConfig{  -- :: AppConfig DefaultEnv Extra
          appEnv = Testing
        -- https://hackage.haskell.org/package/conduit-extra/docs/Data-Conduit-Network.html#t:HostPreference
        -- ,appHost = "*4"  -- "any IPv4 or IPv6 hostname, IPv4 preferred"
        -- ,appPort = 3000  -- force a port for tests ?
        -- Test with the host and port from opts. XXX more fragile, can clash with a running instance ?
        ,appHost = host_ wopts & fromString
        ,appPort = port_ wopts
        ,appRoot = base_url_ wopts & T.pack  -- XXX not sure this or extraStaticRoot get used
        ,appExtra = Extra
                    { extraCopyright  = ""
                    , extraAnalytics  = Nothing
                    , extraStaticRoot = T.pack <$> file_url_ wopts
                    }
        }
  app <- makeAppWith j yconf wopts
  hspec $ yesodSpec app $ ydescribe testsdesc tests    -- https://hackage.haskell.org/package/yesod-test/docs/Yesod-Test.html

-- | Run hledger-web's built-in tests using the hspec test runner.
hledgerWebTest :: IO ()
hledgerWebTest = do
  putStrLn $ "Running tests for " ++ prognameandversion -- ++ " (--test --help for options)"
  let d = fromGregorian 2000 1 1

  -- Which Host headers are answered, with various options. This is a middleware
  -- added in makeApplication, which runTests' apps don't have, so it's tested on its own.
  hspec $ describe "hostCheck" $ do
    let
      statusFor rawopts mhost = do
        wopts <- rawOptsToWebOpts $ mkRawOpts rawopts
        let app = hostCheck wopts $ \_ send -> send $ responseLBS status200 [] ""
        simpleStatus <$> WT.runSession (WT.request defaultRequest{requestHeaderHost = mhost}) app
      allows  rawopts = mapM_ $ \h -> (,) h <$> statusFor rawopts (Just h) >>= (`shouldBe` (h, status200))
      refuses rawopts = mapM_ $ \h -> (,) h <$> statusFor rawopts (Just h) >>= (`shouldBe` (h, status403))
      publicnames = ["example.com", "example.com:5000"]
    it "allows IP addresses, names not in the public DNS, and a missing Host" $ do
      allows [] ["127.0.0.1", "127.0.0.1:5000", "192.168.1.2:5000", "[::1]", "[::1]:5000", "[::ffff:127.0.0.1]:5000"
                ,"localhost", "LocalHost:5000", "localhost.:5000", "mybox:5000"
                ,"a.localhost", "mybox.local:5000", "mybox.internal", "mybox.home.arpa"]
      statusFor [] Nothing >>= (`shouldBe` status200)
    it "refuses other names, including ones resembling those" $
      refuses [] $ publicnames ++ ["example.com.", "127.0.0.1.example.com", "localhost.example.com:5000", "local.example.com", "notlocal.com"]
    it "refuses them on any listen address, and when serving only the API" $ do
      refuses [("host", "0.0.0.0")] publicnames
      refuses [("host", "192.168.1.2")] publicnames
      refuses [("serve-api", "")] publicnames
    it "allows the host in --base-url, with any port or case, and only that" $ do
      let opts = [("base-url", "https://Example.com:8443/hledger/")]
      allows opts $ publicnames ++ ["EXAMPLE.COM", "127.0.0.1:5000"]
      refuses opts ["www.example.com", "example.com.example.org", "example.org"]
    it "allows a name given to --host, even with another --base-url" $ do
      allows [("host", "example.com")] publicnames
      allows [("host", "example.com"), ("base-url", "https://example.org")] $ "example.org" : publicnames
    it "allows any name with --socket or --allow=sandstorm" $ do
      allows [("socket", "/tmp/hledger-web.sock")] publicnames
      allows [("allow", "sandstorm"), ("base-url", "")] publicnames

  runTests "hledger-web" [] nulljournal $ do

    yit "serves a reasonable-looking journal page" $ do
      get JournalR
      statusIs 200
      bodyContains "Add a transaction"

    yit "serves a reasonable-looking register page" $ do
      get RegisterR
      statusIs 200
      bodyContains "accounts"

    yit "hyperlinks use a base url made from the default host and port" $ do
      get JournalR
      statusIs 200
      let defaultbaseurl = defbaseurl defhost defport
      bodyContains ("href=\"" ++ defaultbaseurl)
      bodyContains ("src=\"" ++ defaultbaseurl)

    -- WIP
    -- yit "shows the add form" $ do
    --   get JournalR
    --   -- printBody
    --   -- let addbutton = "button:contains('add')"
    --   -- bodyContains addbutton
    --   -- htmlAnyContain "button:visible" "add"
    --   printMatches "div#addmodal:visible"
    --   htmlCount "div#addmodal:visible" 0

    --   -- clickOn "a#addformlink"
    --   -- printBody
    --   -- bodyContains addbutton

    -- yit "can add transactions" $ do

  usecolor <- useColorOnStdout
  let
    rawopts = [("forecast","")]
    iopts = rawOptsToInputOpts d usecolor True $ mkRawOpts rawopts
    f = "fake"  -- need a non-null filename so forecast transactions get index 0
  pj <- readJournal'' (T.pack $ unlines  -- PARTIAL: readJournal'' should not fail
    ["~ monthly"
    ,"    assets    10"
    ,"    income"
    ])
  j <- fmap (either error' id) . runExceptT $ journalFinalise iopts f "" pj  -- PARTIAL: journalFinalise should not fail
  runTests "hledger-web with --forecast" rawopts j $ do

    yit "shows forecasted transactions" $ do
      get JournalR
      statusIs 200
      bodyContains "id=\"transaction-2-1\""
      bodyContains "id=\"transaction-2-2\""

  -- Submitting an unbalanced transaction produces an error message that
  -- echoes the entry (account names, amounts). Those values must be rendered
  -- as text, not raw html. Note this echo happens on the FormFailure path,
  -- which yesod does not gate with the CSRF token, so no token is sent here -
  -- the vector is reachable cross-origin.
  aj <- fmap (either error' id) . runExceptT . journalFinalise iopts "add.journal" "" =<<
          readJournal'' (T.pack $ unlines  -- PARTIAL: readJournal'' should not fail
            ["2025-01-01 opening"
            ,"    assets:bank:checking   100"
            ,"    equity:opening"])
  runTests "hledger-web add form" [("allow","add")] aj $ do

    yit "escapes submitted values in an add-form error message" $ do
      get JournalR
      statusIs 200
      -- Payloads in the two fields that reach the excerpt: the account name,
      -- and the (unvalidated) description. Distinct payloads so that escaping
      -- one field but not the other is caught. The entry parses but does not
      -- balance, so its excerpt - which includes both fields - is echoed.
      -- (Date and amount are validated and cannot carry raw html into it.)
      request $ do
        setMethod "POST"
        setUrl AddR
        addPostParam "_formid" "identify-add"
        addPostParam "date" "2025-02-02"
        addPostParam "description" "d<img src=x onerror=alert(1)>"
        addPostParam "account" "a<img src=x onerror=alert(2)>"
        addPostParam "amount" "5"
        addPostParam "account" "equity:opening"
        addPostParam "amount" "-3"
      bodyContains "d&lt;img src=x onerror=alert(1)&gt;"   -- description, escaped
      bodyContains "a&lt;img src=x onerror=alert(2)&gt;"   -- account, escaped
      bodyNotContains "<img src=x onerror"                 -- neither as raw html

  -- A newline in a transaction sent to the JSON API must not add another line,
  -- eg an include directive, to the journal file.
  -- These use a journal in its own temp file, which the first test changes.
  tmpdir <- getTemporaryDirectory
  let
    jfile = tmpdir </> "hledger-web-test-1.52.journal"
    jtext = T.pack $ unlines
      ["2025-01-01 gift"
      ,"    assets:bank:checking      10"
      ,"    income:gifts"
      ]
  TIO.writeFile jfile jtext
  wj <- fmap (either error' id) . runExceptT . journalFinalise iopts jfile jtext =<<
          readJournal'' jtext  -- PARTIAL: readJournal'' should not fail
  runTests "hledger-web JSON API" [("file",jfile), ("allow","add")] wj $ do
    let
      include = "include /etc/passwd"
      putTransaction desc amt1 amt2 = request $ do
        setMethod "PUT"
        setUrl AddR
        addRequestHeader ("Content-Type", "application/json")
        setRequestBody $ encode nulltransaction
          { tdate = fromGregorian 2025 4 4
          , tdescription = desc
          , tpostings =
            [ nullposting{paccount = "income:gifts",         pamount = mixedAmount amt1}
            , nullposting{paccount = "assets:bank:checking", pamount = mixedAmount amt2}
            ]
          }
      journalFileHas t expected = do
        txt <- liftIO $ TIO.readFile jfile
        assertEq ("journal file contains " ++ T.unpack t) (T.isInfixOf t txt) expected

    yit "writes a description containing a newline on one line" $ do
      putTransaction ("JsonNewline\n" <> include) (num (-1)) (num 1)
      statusIs 201
      journalFileHas ("\n2025-04-04 JsonNewline " <> include <> "\n") True

    let
      inject = "\"\n" <> include <> "\n;"
      lotlabel = CostBasis{cbDate = Nothing, cbLabel = Just inject, cbCost = Nothing}
      digitgroups = amountstyle{asdigitgroups = Just $ DigitGroups '\n' [3]}
    forM_
      [ ("commodity symbol",  "JsonCommodity",  num (-1), (num 1){acommodity = "X" <> inject})
      , ("cost's commodity",  "JsonCost",       num (-1), (num 1){acost = Just $ UnitCost (num 1){acommodity = "X" <> inject}})
      , ("lot label",         "JsonLotLabel",   num (-1), (num 1){acostbasis = Just lotlabel})
      , ("digit group mark",  "JsonDigitGroup", num (-1000), (num 1000){astyle = digitgroups})
      ] $ \(fld, desc, amt1, amt2) ->
      yit ("refuses a newline in a " ++ fld) $ do
        putTransaction desc amt1 amt2
        statusIs 400
        bodyContains "single journal entry"
        journalFileHas desc False

  -- #2127
  -- XXX I'm pretty sure this test lies, ie does not match production behaviour.
  -- (test with curl -s http://localhost:5000/journal | rg '(href)="[\w/].*?"' -o )
  -- App root setup is a maze of twisty passages, all alike.
  -- runTests "hledger-web with --base-url"
  --   [("base-url","https://base")] nulljournal $ do
  --   yit "hyperlinks respect --base-url" $ do
  --     get JournalR
  --     statusIs 200
  --     bodyContains "href=\"https://base"
  --     bodyContains "src=\"https://base"

  -- #2139
  -- XXX Not passing.
  -- Static root setup is a maze of twisty passages, all different.
  -- runTests "hledger-web with --base-url, --file-url"
  --   [("base-url","https://base"), ("file-url","https://files")] nulljournal $ do
  --   yit "static file hyperlinks respect --file-url, others respect --base-url" $ do
  --     get JournalR
  --     statusIs 200
  --     bodyContains "href=\"https://base"
  --     bodyContains "src=\"https://files"

