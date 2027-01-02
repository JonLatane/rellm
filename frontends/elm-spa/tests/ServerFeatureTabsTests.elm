module ServerFeatureTabsTests exposing (suite)

{-| An admin on the server information page's Settings, Federation, CDN, Market and Cluster tabs.
-}

import Components.Pages.ServerInformationPage as ServerInformationPage exposing (Msg(..))
import Components.Pages.ServerInformationPage.CdnTab as CdnTab
import Components.Pages.ServerInformationPage.ClusterTab as ClusterTab
import Components.Pages.ServerInformationPage.FederationTab as FederationTab
import Components.Pages.ServerInformationPage.MarketTab as MarketTab
import Components.Pages.ServerInformationPage.SettingsTab as SettingsTab exposing (FeatureSettingsSet(..), ServerPermissionsSet(..))
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Proto.Rellm exposing (ServerConfiguration, defaultAppStoreApp, defaultAppStoreConnectConfig, defaultAppleConfig, defaultBlueskyServer, defaultClusterConductorState, defaultClusterResourceLimit, defaultClusterResourceLock, defaultClusterResources, defaultEventSettings, defaultExternalCDNConfig, defaultFacebookAuthConfig, defaultFeatureSettings, defaultFederatedServer, defaultFederationInfo, defaultMarketSettings, defaultMastodonServer, defaultMediaSettings, defaultPostSettings, defaultSearchSettings, defaultSetUpAppStoreResponse, defaultStripeConfig, defaultXTwitterAuthConfig)
import Proto.Rellm.CalendarDisplayMode exposing (CalendarDisplayMode(..))
import Proto.Rellm.ClusterResource exposing (ClusterResource(..))
import Proto.Rellm.DefaultPostsSort exposing (DefaultPostsSort(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Permission exposing (Permission(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Shared.AccountsPanel.RellmServers as RellmServers
import Support.App as App exposing (App)
import Support.ServerEditor as ServerEditor exposing (Reply, answer, configured, editorTests, refusal)
import Support.World as World
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "The server information page's feature tabs"
        [ describe "Settings" settingsTests
        , describe "Federation" federationTests
        , describe "CDN" cdnTests
        , describe "Market" marketTests
        , describe "Cluster" clusterTests
        ]


send : ServerInformationPage.Msg -> App -> App
send =
    Gen.Msg.About >> App.page


{-| A change that is saved at once: what a refusal shows, and what the server's yes does.
-}
savesAtOnce : String -> (() -> App) -> (App -> App) -> (Reply -> ServerInformationPage.Msg) -> ServerConfiguration -> List String -> Test
savesAtOnce name start change result saved savedShows =
    test name <|
        \_ ->
            start ()
                |> change
                |> Expect.all
                    [ send (result refusal) >> App.shows [ "not today" ]
                    , send (result (answer saved)) >> Expect.all [ App.hides [ "not today" ], App.shows savedShows ]
                    ]



-- SETTINGS


settingsTests : List Test
settingsTests =
    let
        start : () -> App
        start () =
            ServerEditor.admin configured "settings"

        toPage : SettingsTab.Msg -> ServerInformationPage.Msg
        toPage =
            SettingsTabMsg

        fields : List ( String, String )
        fields =
            [ ( "Alias (Singular)", "Thing" ), ( "Alias (Plural)", "Things" ) ]
    in
    [ editorTests start
        { opensWith = "Edit People Settings"
        , opensAfter = 0
        , startsWith = [ ( "Alias (Singular)", "" ) ]
        , fields = fields
        , switches = []
        , result = SettingsTab.GotFeatureSettingsSaveResult PeopleFeatureSettings >> toPage
        , saved = { configured | peopleSettings = Just { defaultFeatureSettings | visible = True, defaultModeration = PENDING, defaultVisibility = GLOBALPUBLIC, aliasSingular = Just "Neighbor", aliasPlural = Just "Neighbors" } }
        , savedShows = [ "Pending", "Global Public", "Neighbor", "Neighbors" ]
        }
    , editorTests start
        { opensWith = "Edit Posts Settings"
        , opensAfter = 0
        , startsWith = [ ( "Alias (Plural)", "" ) ]
        , fields = fields
        , switches = [ "Enable Replies", "Count Stars Without an Account (Posts and Events)" ]
        , result = SettingsTab.GotFeatureSettingsSaveResult PostFeatureSettings >> toPage
        , saved = { configured | postSettings = Just { defaultPostSettings | visible = True, aliasPlural = Just "Notices", defaultSort = DEFAULTPOSTSSORTFOLLOWING } }
        , savedShows = [ "Notices", "Following Posts" ]
        }
    , editorTests start
        { opensWith = "Edit Events Settings"
        , opensAfter = 0
        , startsWith = [ ( "Calendar Lookback (Days)", "" ) ]
        , fields = ( "Calendar Lookback (Days)", "14" ) :: fields
        , switches = [ "Show Started/Long Events by Default" ]
        , result = SettingsTab.GotFeatureSettingsSaveResult EventFeatureSettings >> toPage
        , saved = { configured | eventSettings = Just { defaultEventSettings | visible = True, aliasPlural = Just "Gigs", calendarLookbackDays = Just 21, defaultCalendarDisplayMode = CALENDARDISPLAYMONTH } }
        , savedShows = [ "Gigs", "21", "Month" ]
        }
    , editorTests start
        { opensWith = "Edit Media Settings"
        , opensAfter = 0
        , startsWith = []
        , fields = [ ( "Default User Media Allocation", "12" ) ]
        , switches = [ "Licensed Media Visible Globally", "Block CORS Anonymous Media Access", "HLS Video Streaming", "Generate Link Preview Images", "Prefer Metadata for Link Preview Images" ]
        , result = SettingsTab.GotFeatureSettingsSaveResult MediaFeatureSettings >> toPage
        , saved = { configured | mediaSettings = Just { defaultMediaSettings | visible = True, defaultVisibility = LIMITED } }
        , savedShows = [ "Limited" ]
        }
    , editorTests start
        { opensWith = "Edit Groups Settings"
        , opensAfter = 0
        , startsWith = []
        , fields = fields
        , switches = []
        , result = SettingsTab.GotFeatureSettingsSaveResult GroupFeatureSettings >> toPage
        , saved = { configured | groupSettings = Just { defaultFeatureSettings | visible = True, aliasPlural = Just "Clubs" } }
        , savedShows = [ "Clubs" ]
        }
    , describe "permissions"
        (List.map
            (\( name, set, saved ) ->
                test name <|
                    \_ ->
                        start ()
                            |> App.clickText ("Edit " ++ name)
                            |> Expect.all
                                [ App.clickTitled "Remove View Events" >> App.lacks [ Selector.attribute (Attributes.title "Remove View Events") ]
                                , send (toPage (SettingsTab.PermissionAddSelectionChanged set "Join Groups")) >> App.clickText "Add Permission" >> App.sees [ Selector.attribute (Attributes.title "Remove Join Groups") ]
                                , App.clickText "Cancel" >> App.hides [ "Cancel" ]
                                , App.clickText "Save"
                                    >> Expect.all
                                        [ App.shows [ "Saving" ]
                                        , send (toPage (SettingsTab.GotPermissionsSaveResult set refusal)) >> App.shows [ "not today" ]
                                        , send (toPage (SettingsTab.GotPermissionsSaveResult set (answer saved))) >> App.shows [ "Moderate Posts" ]
                                        ]
                                ]
            )
            [ ( "Anonymous User Permissions", AnonymousPermissions, { configured | anonymousUserPermissions = [ MODERATEPOSTS ] } )
            , ( "Default User Permissions", DefaultPermissions, { configured | defaultUserPermissions = [ MODERATEPOSTS ] } )
            , ( "Basic User Permissions", BasicPermissions, { configured | basicUserPermissions = [ MODERATEPOSTS ] } )
            ]
        )
    , savesAtOnce "semantic search is switched off"
        start
        (App.flip "Semantic Search")
        (SettingsTab.GotSemanticSearchSaveResult >> toPage)
        { configured | searchSettings = Just { defaultSearchSettings | semanticSearchEnabled = False, embeddingModel = "small-model" } }
        [ "Embedding Model" ]
    , test "a section folds" <|
        \_ ->
            start () |> send (toPage (SettingsTab.FeatureSettingsSectionToggled PeopleFeatureSettings)) |> App.sees [ Selector.class "is-closed", Selector.containing [ Selector.text "Edit People Settings" ] ]
    , test "deleting unowned media says how it went" <|
        \_ ->
            start ()
                |> App.clickText "Delete Unowned Media"
                |> Expect.all
                    [ send (toPage (SettingsTab.GotDeleteUnownedMediaResult (Ok ( Nothing, () )))) >> App.shows [ "Unowned media deleted." ]
                    , send (toPage (SettingsTab.GotDeleteUnownedMediaResult (Err (World.refused "not today")))) >> App.shows [ "not today" ]
                    ]
    , test "deleting link preview images asks first" <|
        \_ ->
            start () |> App.clickText "Delete Link Preview Images" |> App.sees [ Selector.text "Delete Link Preview Images?" ]
    ]



-- FEDERATION


federated : ServerConfiguration
federated =
    { configured
        | federationInfo =
            Just
                { defaultFederationInfo
                    | servers = [ { defaultFederatedServer | host = World.otherHost, configuredByDefault = Just True }, { defaultFederatedServer | host = "elm.test" } ]
                    , mastodonServers = [ { defaultMastodonServer | domain = "masto.test", appId = "app-1" }, { defaultMastodonServer | domain = "toot.test" } ]
                    , blueskyServers = [ { defaultBlueskyServer | host = "sky.test" } ]
                    , facebookAuthConfig = Just { defaultFacebookAuthConfig | appId = "fb-1" }
                    , xTwitterAuthConfig = Just { defaultXTwitterAuthConfig | clientId = "x-1" }
                }
    }


federationTests : List Test
federationTests =
    let
        start : () -> App
        start () =
            ServerEditor.admin federated "federation"

        toPage : FederationTab.Msg -> ServerInformationPage.Msg
        toPage =
            FederationTabMsg

        sendAll : List FederationTab.Msg -> App -> App
        sendAll messages app =
            List.foldl (toPage >> send) app messages

        credential : String -> Int -> List ( String, String ) -> String -> (Reply -> FederationTab.Msg) -> Test
        credential name opensAfter startsWith label result =
            describe name
                [ editorTests start
                    { opensWith = "Edit"
                    , opensAfter = opensAfter
                    , startsWith = startsWith
                    , fields = [ ( label, "typed-1" ) ]
                    , switches = []
                    , result = result >> toPage
                    , saved = { federated | federationInfo = Just { defaultFederationInfo | facebookAuthConfig = Just { defaultFacebookAuthConfig | appId = "fb-2" }, xTwitterAuthConfig = Just { defaultXTwitterAuthConfig | clientId = "x-2" } } }
                    , savedShows = [ "fb-2", "x-2" ]
                    }
                ]
    in
    [ test "lists what the server federates with" <|
        \_ -> start () |> App.shows [ "Oak City", "elm.test", "masto.test", "App ID: app-1", "toot.test", "App ID not set", "sky.test", "fb-1", "x-1" ]
    , test "a new server federates with nobody" <|
        \_ -> ServerEditor.admin configured "federation" |> App.shows [ "This server doesn't federate with any other servers.", "No Mastodon instances are configured.", "No Bluesky servers are configured." ]
    , credential "Facebook app ID" 3 [ ( "App ID", "fb-1" ) ] "App ID" FederationTab.GotFacebookAppIdSaveResult
    , credential "Facebook app secret" 4 [ ( "App Secret", "" ) ] "App Secret" FederationTab.GotFacebookAppSecretSaveResult
    , credential "X client ID" 5 [ ( "Client ID", "x-1" ) ] "Client ID" FederationTab.GotXTwitterClientIdSaveResult
    , credential "X client secret" 6 [ ( "Client Secret", "" ) ] "Client Secret" FederationTab.GotXTwitterClientSecretSaveResult
    , savesAtOnce "sign-in from localhost is allowed"
        start
        (send (toPage (FederationTab.UnsecureLocalhostToggled True)))
        (FederationTab.GotUnsecureLocalhostSaveResult >> toPage)
        federated
        [ "Developer Access" ]
    , test "a server is looked up before it is listed" <|
        \_ ->
            start ()
                |> App.clickText "Edit Federation"
                |> App.type_ "pine.test" [ Selector.attribute (Attributes.placeholder "example.com") ]
                |> App.clickText "Add Server"
                |> Expect.all
                    [ send (toPage (FederationTab.GotFederatedServerAddResult "pine.test" (Err (World.refused "not today")))) >> App.shows [ "not today" ]
                    , \app ->
                        case App.state app |> Result.map (.accounts >> .servers >> (\servers -> RellmServers.knownConnectedRellmServer servers World.otherHost)) of
                            Ok (Just server) ->
                                app |> send (toPage (FederationTab.GotFederatedServerAddResult "pine.test" (Ok { server | frontendHost = "pine.test" }))) |> App.shows [ "pine.test" ]

                            _ ->
                                Expect.fail "oak.test isn't connected"
                    ]
    , test "federated servers are removed, marked and saved" <|
        \_ ->
            start ()
                |> App.clickText "Edit Federation"
                |> Expect.all
                    [ sendAll [ FederationTab.FederatedServerRemoveClicked "elm.test", FederationTab.FederatedServerRemoved "elm.test" ] >> App.hides [ "elm.test" ]
                    , sendAll [ FederationTab.FederatedServerConfiguredByDefaultToggled "elm.test", FederationTab.FederatedServerPinnedByDefaultToggled "elm.test" ] >> App.settingIsOn "Enabled by Default" >> Expect.equal (Ok False)
                    , App.clickText "Cancel" >> App.shows [ "elm.test", "Edit Federation" ]
                    , App.clickText "Save"
                        >> Expect.all
                            [ App.shows [ "Saving" ]
                            , send (toPage (FederationTab.GotFederationSaveResult refusal)) >> App.shows [ "not today" ]
                            , send (toPage (FederationTab.GotFederationSaveResult (answer configured))) >> App.shows [ "This server doesn't federate with any other servers." ]
                            ]
                    ]
    , test "Mastodon instances are added, given an app, removed and saved" <|
        \_ ->
            start ()
                |> App.clickText "Edit Mastodon Servers"
                |> Expect.all
                    [ App.type_ "new.masto.test" [ Selector.attribute (Attributes.placeholder "mastodon.world") ] >> App.clickText "Add Instance" >> App.shows [ "new.masto.test" ]
                    , App.fill "App ID" "app-9" >> App.holds "App ID" "app-9"
                    , sendAll [ FederationTab.MastodonAppSecretEditClicked "masto.test", FederationTab.MastodonAppSecretChanged "masto.test" "secret" ] >> App.shows [ "The Client Secret from your app at masto.test" ]
                    , sendAll [ FederationTab.MastodonAppSecretEditClicked "masto.test", FederationTab.MastodonAppSecretChanged "masto.test" "secret", FederationTab.MastodonAppSecretCancelClicked "masto.test" ] >> App.lacks [ Selector.attribute (Attributes.value "secret") ]
                    , sendAll [ FederationTab.MastodonServerRemoveClicked "toot.test", FederationTab.MastodonServerRemoved "toot.test" ] >> App.hides [ "toot.test" ]
                    , sendAll [ FederationTab.MastodonServerConfiguredByDefaultToggled "masto.test", FederationTab.MastodonServerPinnedByDefaultToggled "masto.test" ] >> App.sees [ Selector.checked True ]
                    , App.clickText "Cancel" >> App.shows [ "Edit Mastodon Servers" ]
                    , App.clickText "Save"
                        >> Expect.all
                            [ send (toPage (FederationTab.GotMastodonServersSaveResult refusal)) >> App.shows [ "not today" ]
                            , send (toPage (FederationTab.GotMastodonServersSaveResult (answer configured))) >> App.shows [ "No Mastodon instances are configured." ]
                            ]
                    ]
    , test "Bluesky servers are added, given a logo, removed and saved" <|
        \_ ->
            start ()
                |> App.clickText "Edit Bluesky Servers"
                |> Expect.all
                    [ App.type_ "view.test" [ Selector.attribute (Attributes.placeholder "bsky.app") ] >> App.clickText "Add AppView" >> App.shows [ "view.test" ]
                    , sendAll [ FederationTab.BlueskyServerLogoUrlChanged "sky.test" "https://sky.test/logo.png" ] >> App.sees [ Selector.attribute (Attributes.value "https://sky.test/logo.png") ]
                    , sendAll [ FederationTab.BlueskyServerConfiguredByDefaultToggled "sky.test", FederationTab.BlueskyServerPinnedByDefaultToggled "sky.test" ] >> App.shows [ "sky.test" ]
                    , sendAll [ FederationTab.BlueskyServerRemoveClicked "sky.test" ] >> App.hides [ "sky.test" ]
                    , App.clickText "Cancel" >> App.shows [ "Edit Bluesky Servers" ]
                    , App.clickText "Save"
                        >> Expect.all
                            [ send (toPage (FederationTab.GotBlueskyServersSaveResult refusal)) >> App.shows [ "not today" ]
                            , send (toPage (FederationTab.GotBlueskyServersSaveResult (answer configured))) >> App.shows [ "No Bluesky servers are configured." ]
                            ]
                    ]
    ]



-- CDN


cdnTests : List Test
cdnTests =
    let
        toPage : CdnTab.Msg -> ServerInformationPage.Msg
        toPage =
            CdnTabMsg

        behindCdn : ServerConfiguration
        behindCdn =
            { configured | externalCdnConfig = Just { defaultExternalCDNConfig | frontendHost = "front.test", backendHost = "back.test" } }

        start : () -> App
        start () =
            ServerEditor.admin behindCdn "cdn"
    in
    [ editorTests start
        { opensWith = "Edit"
        , opensAfter = 0
        , startsWith = [ ( "Frontend Host", "front.test" ), ( "Backend Host", "back.test" ) ]
        , fields = [ ( "Frontend Host", "www.test" ), ( "Backend Host", "api.test" ) ]
        , switches = [ "External CDN HTTP Support" ]
        , result = CdnTab.GotCdnSaveResult >> toPage
        , saved = { configured | externalCdnConfig = Just { defaultExternalCDNConfig | frontendHost = "www.test", backendHost = "api.test" } }
        , savedShows = [ "www.test", "api.test" ]
        }
    , test "the DNS steps are about the typed hosts" <|
        \_ -> start () |> App.clickText "Edit" |> App.fill "Backend Host" "typed.test" |> App.shows [ "curl https://front.test/backend_host", "It should answer with typed.test" ]
    , test "copying says so for a while" <|
        \_ ->
            start ()
                |> App.clickText "Edit"
                |> send (toPage (CdnTab.CopyClicked "front.test"))
                |> Expect.all
                    [ App.shows [ "Copied" ]
                    , send (toPage (CdnTab.CopiedReset "other")) >> App.shows [ "Copied" ]
                    , send (toPage (CdnTab.CopiedReset "front.test")) >> App.hides [ "Copied" ]
                    ]
    , test "a server with no CDN" <|
        \_ -> ServerEditor.admin configured "cdn" |> App.settingIsOn "External CDN HTTP Support" |> Expect.equal (Ok False)
    ]



-- MARKET


marketTests : List Test
marketTests =
    let
        toPage : MarketTab.Msg -> ServerInformationPage.Msg
        toPage =
            MarketTabMsg

        selling : ServerConfiguration
        selling =
            { configured
                | stripeConfig = Just { defaultStripeConfig | stripeEnabled = True, stripePublishableKey = "pk_1" }
                , marketSettings = Just { defaultMarketSettings | enabled = True, appleConfig = Just { defaultAppleConfig | appleEnabled = True, appleBundleId = "test.app" } }
                , appStoreConnectConfig = Just { defaultAppStoreConnectConfig | connectIssuerId = "issuer-1", connectKeyId = "key-1", connectPrivateKeySet = True }
            }

        start : () -> App
        start () =
            ServerEditor.admin selling "market" |> send (toPage (MarketTab.GotAuthenticatedServerConfiguration (answer selling)))
    in
    [ test "is loading until its settings are read" <|
        \_ -> ServerEditor.admin selling "market" |> App.shows [ "Loading…" ]
    , test "says why its settings couldn't be read" <|
        \_ ->
            start () |> send (toPage (MarketTab.GotAuthenticatedServerConfiguration refusal)) |> App.shows [ "not today" ]
    , editorTests start
        { opensWith = "Edit Market Settings"
        , opensAfter = 0
        , startsWith = []
        , fields = []
        , switches = [ "Market Enabled" ]
        , result = MarketTab.GotMarketSaveResult >> toPage
        , saved = configured
        , savedShows = [ "Edit Market Settings" ]
        }
    , editorTests start
        { opensWith = "Edit Stripe Settings"
        , opensAfter = 0
        , startsWith = [ ( "Publishable Key", "pk_1" ), ( "Secret Key", "" ) ]
        , fields = [ ( "Publishable Key", "pk_2" ), ( "Secret Key", "sk_2" ), ( "Webhook Signing Secret", "wh_2" ) ]
        , switches = [ "Stripe Enabled" ]
        , result = MarketTab.GotStripeSaveResult >> toPage
        , saved = { selling | stripeConfig = Just { defaultStripeConfig | stripePublishableKey = "pk_2" } }
        , savedShows = [ "pk_2" ]
        }
    , editorTests start
        { opensWith = "Edit App Store Settings"
        , opensAfter = 0
        , startsWith = [ ( "App Bundle ID", "test.app" ), ( "Connect Issuer ID", "issuer-1" ), ( "Connect Key ID", "key-1" ) ]
        , fields = [ ( "App Bundle ID", "test.app2" ), ( "Connect Issuer ID", "issuer-2" ), ( "Connect Key ID", "key-2" ), ( "Connect Private Key", "-----BEGIN" ) ]
        , switches = [ "App Store Enabled", "Accept Sandbox Purchases" ]
        , result = MarketTab.GotAppleSaveResult >> toPage
        , saved = { selling | marketSettings = Just { defaultMarketSettings | appleConfig = Just { defaultAppleConfig | appleBundleId = "test.app2" } } }
        , savedShows = [ "test.app2" ]
        }
    , test "connecting to App Store Connect lists the key's apps, and warns before taking an address over" <|
        \_ ->
            start ()
                |> App.clickText "Connect to App Store Connect"
                |> Expect.all
                    [ send (toPage (MarketTab.GotAppStoreSetup (Err (World.refused "not today")))) >> App.shows [ "not today" ]
                    , send
                        (toPage
                            (MarketTab.GotAppStoreSetup
                                (Ok
                                    ( Nothing
                                    , { defaultSetUpAppStoreResponse
                                        | apps =
                                            [ { defaultAppStoreApp | name = "Oak App", bundleId = "test.oak", appId = "1", notificationUrl = "https://else.test/webhooks/apple" }
                                            , { defaultAppStoreApp | name = "New App", bundleId = "test.new", appId = "2" }
                                            ]
                                      }
                                    )
                                )
                            )
                        )
                        >> Expect.all
                            [ App.shows [ "Oak App (test.oak)", "Its notifications go to https://else.test/webhooks/apple.", "Use This App, Moving Its Notifications Here", "New App (test.new)" ]
                            , App.clickText "Use This App"
                                >> send (toPage (MarketTab.GotAppStoreSetup (Ok ( Nothing, { defaultSetUpAppStoreResponse | configuredBundleId = "test.oak", notificationUrl = "https://rellm.test/webhooks/apple" } ))))
                                >> App.shows [ "test.oak" ]
                            ]
                    ]
    ]



-- CLUSTER


clusterTests : List Test
clusterTests =
    let
        toPage : ClusterTab.Msg -> ServerInformationPage.Msg
        toPage =
            ClusterTabMsg

        conductor : ServerConfiguration
        conductor =
            { configured
                | clusterResources =
                    Just
                        { defaultClusterResources
                            | namespaceId = "ns-1"
                            , conductorHost = "conductor.test"
                            , conductorState =
                                Just
                                    { defaultClusterConductorState
                                        | locks = [ { defaultClusterResourceLock | lockHolderNamespaceId = "ns-2", resources = [ CLUSTERRESOURCEBROWSER ], acquiredAt = Just (World.timestamp (World.hours -1)) } ]
                                        , limits = [ { defaultClusterResourceLimit | resource = [ CLUSTERRESOURCEBROWSER ], limit = [ 3 ] } ]
                                    }
                        }
            }

        started : ServerConfiguration -> App
        started config =
            ServerEditor.admin config "cluster"
                |> send (toPage (ClusterTab.GotAuthenticatedServerConfiguration (answer config)))

        start : () -> App
        start () =
            started conductor
    in
    [ test "says why its settings couldn't be read" <|
        \_ -> start () |> send (toPage (ClusterTab.GotAuthenticatedServerConfiguration refusal)) |> App.shows [ "Failed to load cluster settings: not today" ]
    , test "a server that isn't the conductor has no locks or limits, and links to the one that is" <|
        \_ ->
            started { configured | clusterResources = Just { defaultClusterResources | namespaceId = "ns-9", conductorHost = "conductor.test" } }
                |> Expect.all
                    [ App.shows [ "ns-9", "conductor.test" ]
                    , App.hides [ "Held Locks", "Browser Instance Limit" ]
                    , App.sees [ Selector.attribute (Attributes.href "https://conductor.test/about?tab=cluster") ]
                    ]
    , editorTests start
        { opensWith = "Edit Cluster Settings"
        , opensAfter = 0
        , startsWith = [ ( "Namespace ID", "ns-1" ), ( "Conductor Host", "conductor.test" ) ]
        , fields = [ ( "Namespace ID", "ns-3" ), ( "Conductor Host", "c3.test" ), ( "Shared Secret", "shh" ) ]
        , switches = [ "Cluster Resource Sharing" ]
        , result = ClusterTab.GotClusterSaveResult >> toPage
        , saved = { configured | clusterResources = Just { defaultClusterResources | namespaceId = "ns-3" } }
        , savedShows = [ "ns-3" ]
        }
    , editorTests start
        { opensWith = "Edit Limits"
        , opensAfter = 0
        , startsWith = [ ( "Browser Instance Limit", "3" ), ( "FFMPEG Process Limit", "1" ) ]
        , fields = [ ( "Browser Instance Limit", "5" ), ( "FFMPEG Process Limit", "6" ), ( "ImageMagick Process Limit", "7" ) ]
        , switches = []
        , result = ClusterTab.GotLimitsSaveResult >> toPage
        , saved = conductor
        , savedShows = [ "Browser Instance Limit" ]
        }
    , test "a held lock can be freed" <|
        \_ ->
            start ()
                |> App.clickText "Free"
                |> Expect.all
                    [ App.shows [ "ns-2: " ]
                    , send (toPage (ClusterTab.GotFreeLockResult (Err (World.refused "not today")))) >> App.shows [ "Failed to free lock: not today" ]
                    , send (toPage (ClusterTab.GotFreeLockResult (Ok ( Nothing, {} )))) >> App.hides [ "Failed to free lock" ]
                    ]
    ]
