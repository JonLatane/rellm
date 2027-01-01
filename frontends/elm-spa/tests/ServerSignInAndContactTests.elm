module ServerSignInAndContactTests exposing (suite)

{-| An admin on the server information page's Sign In & Contact tab: what each setting shows, and what editing, saving and a refused save leave on screen.
-}

import Components.Pages.ServerInformationPage as ServerInformationPage
import Components.Pages.ServerInformationPage.SignInAndContactTab exposing (Msg(..))
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Proto.Rellm exposing (ContactIntegrationsStatus, ServerConfiguration, defaultApnsConfig, defaultApnsKey, defaultBirdConfig, defaultContactIntegrationsStatus, defaultDmarcStatus, defaultEmailDomainStatus, defaultFcmConfig, defaultMailgunConfig, defaultPostmarkConfig, defaultProviderStatus, defaultSendgridConfig, defaultStalwartConfig, defaultStatusCheck, defaultStatusMetric, defaultTelnyxConfig, defaultTwilioConfig, defaultWebPushConfig)
import Proto.Rellm.AuthenticationFeature exposing (AuthenticationFeature(..))
import Proto.Rellm.ContactProtocol exposing (ContactProtocol(..))
import Proto.Rellm.ContactVerificationAPI exposing (ContactVerificationAPI(..))
import Proto.Rellm.EmailVerificationAPI exposing (EmailVerificationAPI(..))
import Proto.Rellm.StatusLevel exposing (StatusLevel(..))
import Support.App as App exposing (App)
import Support.ServerEditor as ServerEditor exposing (Editor, Reply, answer, refusal)
import Support.World as World
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


configured : ServerConfiguration
configured =
    let
        plain : ServerConfiguration
        plain =
            ServerEditor.configured
    in
    { plain
        | supportedContactProtocols = [ CONTACTPROTOCOLTEL, CONTACTPROTOCOLMAILTO ]
        , authenticationFeatures = [ CREATEACCOUNTWITHPASSWORD, LOGINWITHPASSWORD, LOGINWITHSMS ]
        , telnyxConfig = Just { defaultTelnyxConfig | telnyxEnabled = True, telnyxFromNumber = "+15550001", telnyxMessagingProfileId = "profile-7" }
        , twilioConfig = Just { defaultTwilioConfig | twilioAccountSid = "AC42", twilioApiKeySid = "SK42", twilioFromNumber = "+15550002" }
        , birdConfig = Just { defaultBirdConfig | birdFrom = "+15550003", birdRegion = "eu1" }
        , postmarkConfig = Just { defaultPostmarkConfig | postmarkEnabled = True, postmarkFromAddress = "post@rellm.test", postmarkFromName = "Postie", postmarkMessageStream = "codes" }
        , sendgridConfig = Just { defaultSendgridConfig | sendgridFromAddress = "grid@rellm.test", sendgridRegion = "eu" }
        , mailgunConfig = Just { defaultMailgunConfig | mailgunDomain = "mg.rellm.test", mailgunFromAddress = "gun@rellm.test", mailgunRegion = "eu" }
        , stalwartConfig = Just { defaultStalwartConfig | stalwartSmtpHost = "smtp.rellm.test", stalwartSmtpPort = 2525, stalwartSmtpUsername = "mailer", stalwartFromAddress = "wart@rellm.test", stalwartManagementUrl = "http://manage.test" }
        , webPushConfig = Just { defaultWebPushConfig | publicVapidKey = "public-key-1" }
        , apnsConfig = Just { defaultApnsConfig | shared = Just { defaultApnsKey | teamId = "TEAM567890", keyId = "KEY4567890", privateKeySet = True } }
        , fcmConfig = Just { defaultFcmConfig | serviceAccountSet = True, projectId = "rellm-project", clientEmail = "push@rellm-project.test" }
    }


{-| The tab as an admin sees it once the server's settings have been read.
-}
loaded : () -> App
loaded () =
    ServerEditor.admin configured "sign-in-and-contact"
        |> send (GotAuthenticatedServerConfiguration (answer configured))


send : Msg -> App -> App
send =
    toPage >> Gen.Msg.About >> App.page


toPage : Msg -> ServerInformationPage.Msg
toPage =
    ServerInformationPage.SignInAndContactTabMsg


editors : List Editor
editors =
    [ { opensWith = "Edit Telnyx Settings"
      , opensAfter = 0
      , switches = [ "Telnyx Enabled" ]
      , fields = [ ( "API Key", "key-9" ), ( "From Number", "+15559999" ), ( "Messaging Profile ID", "profile-9" ), ( "Webhook Signing Key", "hook-9" ) ]
      , startsWith = [ ( "From Number", "+15550001" ), ( "Messaging Profile ID", "profile-7" ), ( "API Key", "" ) ]
      , result = GotTelnyxSaveResult >> toPage
      , saved = { configured | telnyxConfig = Just { defaultTelnyxConfig | telnyxFromNumber = "+15559999", telnyxMessagingProfileId = "profile-9", useTelnyxWebhookSigningKey = True } }
      , savedShows = [ "+15559999", "profile-9" ]
      }
    , { opensWith = "Edit Twilio Settings"
      , opensAfter = 0
      , switches = [ "Twilio Enabled" ]
      , fields = [ ( "Account SID", "AC99" ), ( "API Key SID", "SK99" ), ( "API Key Secret", "secret-9" ), ( "From Number", "+15559998" ), ( "Webhook Signing Key", "hook-8" ) ]
      , startsWith = [ ( "Account SID", "AC42" ), ( "API Key SID", "SK42" ), ( "From Number", "+15550002" ) ]
      , result = GotTwilioSaveResult >> toPage
      , saved = { configured | twilioConfig = Just { defaultTwilioConfig | twilioAccountSid = "AC99", twilioApiKeySid = "SK99", twilioFromNumber = "+15559998" } }
      , savedShows = [ "AC99", "SK99", "+15559998" ]
      }
    , { opensWith = "Edit Bird Settings"
      , opensAfter = 0
      , switches = [ "Bird Enabled" ]
      , fields = [ ( "Access Key", "bird-9" ), ( "From", "+15559997" ), ( "Webhook Signing Key", "whsec_9" ) ]
      , startsWith = [ ( "From", "+15550003" ) ]
      , result = GotBirdSaveResult >> toPage
      , saved = { configured | birdConfig = Just { defaultBirdConfig | birdFrom = "+15559997" } }
      , savedShows = [ "+15559997", "us1 (default)" ]
      }
    , { opensWith = "Edit Postmark Settings"
      , opensAfter = 0
      , switches = [ "Postmark Enabled" ]
      , fields = [ ( "Server API Token", "t1" ), ( "Account API Token", "t2" ), ( "From Address", "new@rellm.test" ), ( "From Name", "New Post" ), ( "Message Stream", "broadcast" ) ]
      , startsWith = [ ( "From Address", "post@rellm.test" ), ( "From Name", "Postie" ), ( "Message Stream", "codes" ), ( "Server API Token", "" ) ]
      , result = GotPostmarkSaveResult >> toPage
      , saved = { configured | postmarkConfig = Just { defaultPostmarkConfig | postmarkFromAddress = "new@rellm.test", postmarkFromName = "New Post" } }
      , savedShows = [ "New Post", "new@rellm.test", "outbound (default)" ]
      }
    , { opensWith = "Edit SendGrid Settings"
      , opensAfter = 0
      , switches = [ "SendGrid Enabled" ]
      , fields = [ ( "API Key", "sg-9" ), ( "From Address", "sg@rellm.test" ), ( "From Name", "Grid" ) ]
      , startsWith = [ ( "From Address", "grid@rellm.test" ), ( "API Key", "" ) ]
      , result = GotSendgridSaveResult >> toPage
      , saved = { configured | sendgridConfig = Just { defaultSendgridConfig | sendgridFromAddress = "sg@rellm.test" } }
      , savedShows = [ "sg@rellm.test", "Global (default)" ]
      }
    , { opensWith = "Edit Mailgun Settings"
      , opensAfter = 0
      , switches = [ "Mailgun Enabled" ]
      , fields = [ ( "API Key", "mg-9" ), ( "Sending Domain", "mail.rellm.test" ), ( "From Address", "mg@rellm.test" ), ( "From Name", "Gun" ) ]
      , startsWith = [ ( "Sending Domain", "mg.rellm.test" ), ( "From Address", "gun@rellm.test" ) ]
      , result = GotMailgunSaveResult >> toPage
      , saved = { configured | mailgunConfig = Just { defaultMailgunConfig | mailgunDomain = "mail.rellm.test" } }
      , savedShows = [ "mail.rellm.test", "US (default)" ]
      }
    , { opensWith = "Edit Sending Settings"
      , opensAfter = 0
      , switches = [ "Sending Enabled" ]
      , fields = [ ( "SMTP Host", "smtp9.test" ), ( "SMTP Port", "26" ), ( "SMTP Username", "me9" ), ( "SMTP Password", "pw9" ), ( "From Address", "sw@rellm.test" ), ( "From Name", "Wart" ), ( "Management URL", "http://m9.test" ), ( "Management Token", "tok9" ) ]
      , startsWith = [ ( "SMTP Host", "smtp.rellm.test" ), ( "SMTP Port", "2525" ), ( "SMTP Username", "mailer" ), ( "Management URL", "http://manage.test" ), ( "SMTP Password", "" ) ]
      , result = GotStalwartSaveResult >> toPage
      , saved = { configured | stalwartConfig = Just { defaultStalwartConfig | stalwartSmtpHost = "smtp9.test", stalwartSmtpUsername = "me9" } }
      , savedShows = [ "smtp9.test", "me9" ]
      }
    , { opensWith = "Edit Apple Push Keys"
      , opensAfter = 0
      , switches = []
      , fields = [ ( "Team ID", "TEAM000000" ), ( "Key ID", "KEY0000000" ), ( "Private Key", "-----BEGIN" ) ]
      , startsWith = [ ( "Team ID", "TEAM567890" ), ( "Key ID", "KEY4567890" ), ( "Private Key", "" ) ]
      , result = GotApnsSaveResult >> toPage
      , saved = { configured | apnsConfig = Just { defaultApnsConfig | shared = Just { defaultApnsKey | teamId = "TEAM000000", keyId = "KEY0000000", privateKeySet = True } } }
      , savedShows = [ "TEAM000000", "KEY0000000" ]
      }
    ]


suite : Test
suite =
    describe "Sign In & Contact"
        [ describe "editors" (List.map (ServerEditor.editorTests loaded) editors)
        , describe "provider order" orderTests
        , describe "switches" switchTests
        , describe "push keys" pushKeyTests
        , describe "live status" statusTests
        , describe "reading the settings" readingTests
        ]


orderTests : List Test
orderTests =
    let
        ordered : () -> App
        ordered () =
            loaded ()
                |> send (GotPreferredProvidersSaveResult (answer { configured | preferredVerificationApis = [ CONTACTVERIFICATIONAPIBIRD, CONTACTVERIFICATIONAPITELNYX ] }))
                |> App.clickText "Change order"

        inOrder : List String -> App -> Expectation
        inOrder names app =
            case app of
                Ok model ->
                    App.html model
                        |> Query.findAll [ Selector.class "sc-order-item" ]
                        |> Expect.all
                            (Query.count (Expect.equal (List.length names))
                                :: List.indexedMap (\index name -> Query.index index >> Query.has [ Selector.text name ]) names
                            )

                Err problem ->
                    Expect.fail problem
    in
    [ test "no preference is explained" <|
        \_ -> loaded () |> App.shows [ "No preference set -- the first enabled provider (Telnyx, Bird, Twilio) is used.", "No preference set -- the first enabled provider (Postmark, SendGrid, Mailgun, Stalwart) is used." ]
    , test "text message providers are moved, removed and added" <|
        \_ ->
            ordered ()
                |> Expect.all
                    [ inOrder [ "Bird", "Telnyx" ]
                    , App.clickTitled "Move down" >> inOrder [ "Telnyx", "Bird" ]
                    , App.clickTitled "Move up" >> inOrder [ "Bird", "Telnyx" ]
                    , App.clickTitled "Remove Bird" >> inOrder [ "Telnyx" ]
                    , App.clickText "Add provider" >> inOrder [ "Bird", "Telnyx", "Twilio" ]
                    , App.clickText "Cancel" >> Expect.all [ App.hides [ "Add provider" ], inOrder [ "Bird", "Telnyx" ] ]
                    ]
    , test "the provider to add is chosen from those not listed" <|
        \_ ->
            ordered ()
                |> App.clickTitled "Remove Telnyx"
                |> Expect.all
                    [ App.clickText "Add provider" >> inOrder [ "Bird", "Twilio" ]
                    , App.type_ "telnyx" [ Selector.attribute (Attributes.attribute "aria-label" "Provider to add") ] >> App.clickText "Add provider" >> App.lacks [ Selector.text "not today" ]
                    ]
    , test "the order is saved, or refused" <|
        \_ ->
            ordered ()
                |> App.clickText "Save"
                |> Expect.all
                    [ App.shows [ "Saving" ]
                    , send (GotPreferredProvidersSaveResult refusal) >> App.shows [ "not today" ]
                    , send (GotPreferredProvidersSaveResult (answer configured)) >> App.shows [ "No preference set -- the first enabled provider (Telnyx, Bird, Twilio) is used." ]
                    ]
    , test "email providers have an order of their own" <|
        \_ ->
            loaded ()
                |> App.clickNth 1 "Change order"
                |> App.clickText "Add provider"
                |> Expect.all
                    [ inOrder [ "Postmark" ]
                    , App.clickText "Save" >> send (GotPreferredEmailProvidersSaveResult refusal) >> App.shows [ "not today" ]
                    , App.clickText "Save"
                        >> send (GotPreferredEmailProvidersSaveResult (answer { configured | preferredEmailApis = [ EMAILVERIFICATIONAPISENDGRID, EMAILVERIFICATIONAPIMAILGUN, EMAILVERIFICATIONAPISTALWART ] }))
                        >> App.hides [ "No preference set -- the first enabled provider (Postmark" ]
                    ]
    ]


switchTests : List Test
switchTests =
    let
        saves : String -> Msg -> (Reply -> Msg) -> ServerConfiguration -> List String -> Test
        saves name flipped result after afterShows =
            test name <|
                \_ ->
                    loaded ()
                        |> send flipped
                        |> Expect.all
                            [ send (result refusal) >> App.shows [ "not today" ]
                            , send (result (answer after)) >> Expect.all [ App.shows afterShows, App.hides [ "not today" ] ]
                            ]
    in
    [ saves "text messages are switched off" SmsContactProtocolToggled GotSmsContactProtocolSaveResult { configured | supportedContactProtocols = [] } [ "Enable SMS Sending" ]
    , saves "email is switched off" EmailContactProtocolToggled GotEmailContactProtocolSaveResult { configured | supportedContactProtocols = [] } [ "Enable Email Sending" ]
    , saves "incoming mail is switched on" StalwartReceivingToggled GotStalwartReceivingSaveResult configured [ "Receive Emails from Stalwart" ]
    , saves "email sign-in is switched on" (AuthFeatureToggled LOGINWITHEMAIL) GotAuthFeatureSaveResult { configured | authenticationFeatures = [ LOGINWITHEMAIL ] } [ "A code sent to a verified email address." ]
    , test "a sign-in switch waits for the save before it" <|
        \_ ->
            loaded ()
                |> send (AuthFeatureToggled LOGINWITHEMAIL)
                |> Expect.all
                    [ App.state >> Result.map (always ()) >> Expect.equal (Ok ())
                    , \app -> send (AuthFeatureToggled LOGINWITHSMS) app |> Expect.equal app
                    ]
    ]


pushKeyTests : List Test
pushKeyTests =
    [ test "the public web push key is shown, edited and refused" <|
        \_ ->
            loaded ()
                |> Expect.all
                    [ App.shows [ "public-key-1", "Never shown" ]
                    , send WebPushPublicKeyEditClicked
                        >> Expect.all
                            [ App.holds "Public VAPID Key" "public-key-1"
                            , App.fill "Public VAPID Key" "public-key-2"
                                >> App.clickText "Save"
                                >> Expect.all
                                    [ App.shows [ "Saving" ]
                                    , send (GotWebPushPublicKeySaveResult refusal) >> App.shows [ "not today" ]
                                    , send (GotWebPushPublicKeySaveResult (answer configured)) >> App.hides [ "Saving" ]
                                    ]
                            , App.clickText "Cancel" >> App.shows [ "public-key-1" ]
                            ]
                    ]
    , test "the private web push key starts blank" <|
        \_ ->
            loaded ()
                |> send WebPushPrivateKeyEditClicked
                |> Expect.all
                    [ App.holds "Private VAPID Key" ""
                    , App.clickText "Cancel" >> App.shows [ "Never shown" ]
                    , App.fill "Private VAPID Key" "secret"
                        >> App.clickText "Save"
                        >> Expect.all
                            [ send (GotWebPushPrivateKeySaveResult refusal) >> App.shows [ "not today" ]
                            , send (GotWebPushPrivateKeySaveResult (answer configured)) >> App.shows [ "Never shown" ]
                            ]
                    ]
    , test "Apple keys whose IDs the server did not take stay open with a reason" <|
        \_ ->
            loaded ()
                |> App.clickText "Edit Apple Push Keys"
                |> App.fill "Key ID" "KEY0000000"
                |> App.clickText "Save"
                |> send (GotApnsSaveResult (answer configured))
                |> App.shows [ "change only together with its private key", "Save" ]
    , test "the Firebase account is named, replaced and removed" <|
        \_ ->
            loaded ()
                |> Expect.all
                    [ App.shows [ "rellm-project", "push@rellm-project.test" ]
                    , App.clickText "Edit Firebase Push Key"
                        >> Expect.all
                            [ App.clickText "Cancel" >> App.shows [ "Edit Firebase Push Key" ]
                            , send (FcmFileChanged "{}")
                                >> App.clickText "Save"
                                >> Expect.all
                                    [ App.shows [ "Saving" ]
                                    , send (GotFcmSaveResult refusal) >> App.shows [ "not today" ]
                                    , send (GotFcmSaveResult (answer { configured | fcmConfig = Just { defaultFcmConfig | serviceAccountSet = True, projectId = "project-2" } })) >> App.shows [ "project-2" ]
                                    ]
                            ]
                    , send FcmRemoveClicked
                        >> Expect.all
                            [ send (GotFcmRemoveResult refusal) >> App.shows [ "not today" ]
                            , send (GotFcmRemoveResult (answer { configured | fcmConfig = Nothing })) >> App.hides [ "rellm-project" ]
                            ]
                    ]
    ]


{-| What the providers say of themselves, as the server found it.
-}
report : ContactIntegrationsStatus
report =
    { defaultContactIntegrationsStatus
        | checkedAt = Just (World.timestamp 0)
        , smsProviders =
            [ { defaultProviderStatus
                | provider = "telnyx"
                , displayName = "Telnyx"
                , enabled = True
                , configured = True
                , level = STATUSLEVELWARNING
                , summary = "Low balance"
                , checks =
                    [ { defaultStatusCheck | name = "API credentials", level = STATUSLEVELOK, detail = "Works" }
                    , { defaultStatusCheck | name = "Balance", level = STATUSLEVELWARNING, detail = "Under $5", fixHint = Just "Top it up" }
                    ]
                , metrics = [ { defaultStatusMetric | label = "Balance", value = "$4.20", detail = Just "USD" } ]
                , dashboardUrl = Just "https://telnyx.test/dash"
              }
            ]
        , emailProviders = [ { defaultProviderStatus | provider = "postmark", displayName = "Postmark", enabled = True, configured = True, level = STATUSLEVELERROR, summary = "Token refused" } ]
        , emailDomains =
            [ { defaultEmailDomainStatus
                | domain = "mail.rellm.test"
                , usedBy = [ "Postmark" ]
                , level = STATUSLEVELERROR
                , summary = "No SPF"
                , dmarc = Just { defaultDmarcStatus | recordFound = True, rawRecord = "v=DMARC1; p=none", policy = "none", percentage = 100, level = STATUSLEVELINFO, summary = "Only watching" }
                , checks = [ { defaultStatusCheck | name = "SPF", level = STATUSLEVELERROR, detail = "No record", fixHint = Just "Publish v=spf1 include:x -all" } ]
              }
            ]
    }


statusTests : List Test
statusTests =
    let
        gotReport : Int -> Msg
        gotReport requestId =
            GotLiveStatus requestId (Ok ( Nothing, Time.millisToPosix World.now, report ))
    in
    [ test "is being checked until the report arrives" <|
        \_ -> loaded () |> App.shows [ "Checking" ]
    , test "the report says what is wrong, and how to fix it" <|
        \_ ->
            loaded ()
                |> send (gotReport 1)
                |> App.shows [ "Checked just now", "Low balance", "$4.20", "API credentials", "Under $5", "Top it up", "Open Telnyx dashboard", "1 provider needs attention", "Token refused", "1 provider has a problem", "mail.rellm.test", "v=DMARC1; p=none", "Publish v=spf1 include:x -all" ]
    , test "its age keeps up with the clock" <|
        \_ ->
            loaded ()
                |> send (gotReport 1)
                |> send (StatusTick (Time.millisToPosix (World.now + World.hours 2)))
                |> App.shows [ "Checked 2 hours ago" ]
    , test "a failed check says so and keeps the last report" <|
        \_ ->
            loaded ()
                |> send (gotReport 1)
                |> App.clickText "Refresh"
                |> send (GotLiveStatus 2 (Err (World.refused "not today")))
                |> App.shows [ "not today", "Low balance" ]
    , test "a late answer does not replace a newer one" <|
        \_ ->
            loaded ()
                |> send (gotReport 1)
                |> App.clickText "Refresh"
                |> send (GotLiveStatus 2 (Ok ( Nothing, Time.millisToPosix World.now, { report | smsProviders = [] } )))
                |> send (gotReport 1)
                |> App.hides [ "Low balance" ]
    , test "copying a record says so, until it is forgotten" <|
        \_ ->
            loaded ()
                |> send (gotReport 1)
                |> send (CopyClicked "v=DMARC1; p=none")
                |> Expect.all
                    [ App.shows [ "Copied" ]
                    , send (CopiedReset "something else") >> App.shows [ "Copied" ]
                    , send (CopiedReset "v=DMARC1; p=none") >> App.hides [ "Copied" ]
                    ]
    ]


readingTests : List Test
readingTests =
    [ test "a refused read says so" <|
        \_ ->
            ServerEditor.admin configured "sign-in-and-contact"
                |> send (StatusTick (Time.millisToPosix World.now))
                |> send (GotAuthenticatedServerConfiguration refusal)
                |> App.shows [ "not today" ]
    , test "a provider's card folds and unfolds" <|
        \_ ->
            let
                openCards : App -> Int
                openCards app =
                    case app of
                        Ok model ->
                            List.range 0 7
                                |> List.filter (\n -> (App.html model |> Query.findAll [ Selector.class "sc-card-header", Selector.attribute (Attributes.attribute "aria-expanded" "true") ] |> Query.count (Expect.equal n)) == Expect.pass)
                                |> List.sum

                        Err _ ->
                            -1
            in
            loaded ()
                |> Expect.all
                    [ openCards >> Expect.equal 7
                    , App.clickIn [ Selector.class "sc-card" ] [ Selector.class "sc-card-header" ] >> openCards >> Expect.equal 6
                    , App.clickIn [ Selector.class "sc-card" ] [ Selector.class "sc-card-header" ] >> App.clickIn [ Selector.class "sc-card" ] [ Selector.class "sc-card-header" ] >> openCards >> Expect.equal 7
                    ]
    ]
