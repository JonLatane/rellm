module AccountsSyncTests exposing (suite)

{-| What reaches the Accounts panel from elsewhere: the server of this site, other tabs, renewed sessions, and refusals in words
people can read.
-}

import Browser.Dom as Dom
import Expect exposing (Expectation)
import Gen.Msg
import Grpc
import Html.Attributes as Attributes
import Json.Encode as Encode
import Pages.About
import Proto.Rellm exposing (ServerConfiguration, ServerInfo, User, defaultBlueskyServer, defaultExternalCDNConfig, defaultFederatedServer, defaultFederationInfo, defaultMastodonServer, defaultServerInfo, defaultWebPushConfig)
import Shared
import Shared.AccountsPanel as AccountsPanel exposing (AccountOrServerFormType(..), FormStatus(..), Msg(..))
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "What reaches the Accounts panel"
        [ describe "from this site's server" siteTests
        , describe "from another tab" tabTests
        , describe "with a renewed session" sessionTests
        , describe "about push notifications" pushTests
        , describe "its forms and menus" formTests
        , describe "a refusal says" (List.map refusalTest refusals)
        ]


panel : App.Area
panel =
    App.within [ Selector.class "accounts-panel" ]


send : Msg -> App -> App
send =
    Shared.AccountsPanelMsg >> App.shared


sendAll : List Msg -> App -> App
sendAll messages app =
    List.foldl send app messages


opened : App.Setup -> App
opened setup =
    App.openWith setup "/about"
        |> App.page (Gen.Msg.About (Pages.About.fromShared Shared.NoOp))
        |> send ToggleAccountsPanel


guest : App
guest =
    opened (App.setup Guest)


adaHere : App
adaHere =
    opened (App.setup Ada)


{-| With Ada's Bluesky and Mastodon accounts connected.
-}
connected : App
connected =
    let
        setup : App.Setup
        setup =
            App.setup Ada
    in
    opened { setup | stored = World.networks }


ada : RellmAccount
ada =
    World.accountOf World.ada World.mainHost


adaId : String
adaId =
    RellmAccounts.rellmAccountId ada


is : (AccountsPanel.Model -> value) -> value -> App -> Expectation
is get expected =
    App.state >> Result.map (.accounts >> get) >> Expect.equal (Ok expected)


hosts : AccountsPanel.Model -> List String
hosts =
    .servers >> List.map .frontendHost


siteTests : List Test
siteTests =
    let
        named : (ServerInfo -> ServerInfo) -> ServerConfiguration
        named change =
            let
                configuration : ServerConfiguration
                configuration =
                    World.configuration World.mainHost
            in
            { configuration | serverInfo = Just (change (Maybe.withDefault defaultServerInfo configuration.serverInfo)) }

        answers : (ServerConfiguration -> ServerConfiguration) -> App -> App
        answers change =
            send (GotMainServerResult (Ok ( World.connection World.mainHost, change (World.configuration World.mainHost) )))

        recommending : ServerConfiguration -> ServerConfiguration
        recommending configuration =
            { configuration
                | federationInfo =
                    Just
                        { defaultFederationInfo
                            | servers = [ { defaultFederatedServer | host = "elm.test", configuredByDefault = Just True } ]
                            , mastodonServers =
                                [ { defaultMastodonServer | domain = "on.test", pinnedByDefault = Just True }
                                , { defaultMastodonServer | domain = "off.test", configuredByDefault = Just True }
                                , { defaultMastodonServer | domain = "optional.test" }
                                ]
                            , blueskyServers =
                                [ { defaultBlueskyServer | host = "sky.test", configuredByDefault = Just True, pinnedByDefault = Just True }
                                , { defaultBlueskyServer | host = "sea.test", configuredByDefault = Nothing, pinnedByDefault = Just True }
                                , { defaultBlueskyServer | host = "", configuredByDefault = Just True, pinnedByDefault = Nothing }
                                ]
                        }
            }

        instances : AccountsPanel.Model -> List ( String, Bool )
        instances =
            .browsedMastodonInstances >> List.map (\instance -> ( instance.host, instance.enabled ))

        appViews : AccountsPanel.Model -> List ( String, Bool )
        appViews =
            .blueskyAppViews >> List.map (\appView -> ( appView.host, appView.enabled ))

        saved : (ServerInfo -> ServerInfo) -> Result Grpc.Error ( RellmAccount, ServerConfiguration )
        saved change =
            Ok ( World.accountOf World.admin World.mainHost, named change )

        names : (ServerInfo -> Maybe String) -> AccountsPanel.Model -> List (Maybe String)
        names get =
            .servers >> List.map (RellmServers.configurationOf >> .serverInfo >> Maybe.andThen get)
    in
    [ test "the networks it recommends are added, on only if it pins them, and one Bluesky source at a time" <|
        \_ ->
            guest
                |> answers recommending
                |> Expect.all
                    [ is instances [ ( "on.test", True ), ( "off.test", False ) ]
                    , is appViews [ ( "sky.test", True ), ( "sea.test", False ) ]
                    ]
    , test "what it recommends leaves alone what the reader has" <|
        \_ ->
            connected
                |> answers recommending
                |> answers recommending
                |> Expect.all
                    [ is instances [ ( "toot.test", True ), ( "on.test", True ), ( "off.test", False ) ]
                    , is appViews [ ( "sky.test", False ), ( "sea.test", False ) ]
                    ]
    , test "a backend's own address becomes the site's" <|
        \_ ->
            guest
                |> answers (\configuration -> { configuration | externalCdnConfig = Just { defaultExternalCDNConfig | frontendHost = World.otherHost } })
                |> is .mainFrontendHost World.otherHost
    , test "a server that doesn't answer leaves the panel as it was" <|
        \_ -> guest |> send (GotMainServerResult (Err Grpc.NetworkError)) |> Expect.all [ is hosts [ World.mainHost, World.otherHost ], is .mainFrontendHost World.mainHost ]
    , test "a server met elsewhere in the app joins the list, once" <|
        \_ ->
            guest
                |> sendAll (List.repeat 2 (ServerConnected (RellmServers.rellmServerFrom (World.connection "met.test") True (World.configuration "met.test"))))
                |> Expect.all [ panel.shows [ "met.test" ], is (hosts >> List.filter ((==) "met.test") >> List.length) 1 ]
    , test "a new name shows at once, and a refused one changes nothing" <|
        \_ ->
            opened (App.setup Admin)
                |> Expect.all
                    [ send (GotRenameServerResult (saved (\info -> { info | name = Just "Brand New" }))) >> is (names .name) [ Just "Brand New", Just "Oak City" ]
                    , send (GotChangeServerShortNameResult (saved (\info -> { info | shortName = Just "BN" }))) >> is (names .shortName >> List.head) (Just (Just "BN"))
                    , sendAll [ GotRenameServerResult (Err (World.refused "no")), GotChangeServerShortNameResult (Err (World.refused "no")) ] >> is (names .name) [ Just "Rellm Test", Just "Oak City" ]
                    ]
    ]


tabTests : List Test
tabTests =
    let
        state : List RellmAccount -> List ( String, Bool ) -> List String -> Encode.Value
        state accounts servers pushAccounts =
            Encode.object
                [ ( "accounts", Encode.list RellmAccounts.encodeRellmAccount accounts )
                , ( "servers", Encode.list (\( host, enabled ) -> Encode.object [ ( "frontendHost", Encode.string host ), ( "enabled", Encode.bool enabled ), ( "sortOrder", Encode.int 0 ) ]) servers )
                , ( "pushAccounts", Encode.list Encode.string pushAccounts )
                ]
    in
    [ test "signing out there signs out here" <|
        \_ -> adaHere |> send (AccountsAndServersBroadcastReceived (state [] [ ( World.mainHost, True ), ( World.otherHost, True ) ] [])) |> is .accounts []
    , test "its servers are this tab's too: added, switched off and taken away" <|
        \_ ->
            guest
                |> send (AccountsAndServersBroadcastReceived (state [] [ ( World.mainHost, False ), ( "new.test", True ) ] []))
                |> is (.servers >> List.map (\server -> ( server.frontendHost, server.enabled, server.connected /= Nothing ))) [ ( World.mainHost, False, True ), ( "new.test", True, False ) ]
    , test "who has notifications on goes with it" <|
        \_ -> adaHere |> send (AccountsAndServersBroadcastReceived (state [ ada ] [ ( World.mainHost, True ) ] [ adaId ])) |> is .pushEnabledAccounts [ adaId ]
    , test "Bluesky and Mastodon accounts are the same everywhere" <|
        \_ ->
            connected
                |> sendAll
                    [ BlueskyAccountsBroadcastReceived (Encode.object [ ( "accounts", Encode.list identity [] ), ( "appViews", Encode.list identity [] ) ])
                    , MastodonAccountsAndServersBroadcastReceived (Encode.object [ ( "accounts", Encode.list identity [] ), ( "browsedInstances", Encode.list identity [] ) ])
                    ]
                |> Expect.all [ is .blueskyAccounts [], is .mastodonAccounts [], is .browsedMastodonInstances [] ]
    , test "what can't be read is ignored" <|
        \_ ->
            connected
                |> sendAll (List.map (\received -> received (Encode.string "?")) [ AccountsAndServersBroadcastReceived, BlueskyAccountsBroadcastReceived, MastodonAccountsAndServersBroadcastReceived, PushSubscriptionChangeReceived, PushSubscriptionPortReceived ])
                |> panel.shows [ "Ada Example (ada)", "@ada.sky.test", "Toot Town" ]
    ]


sessionTests : List Test
sessionTests =
    let
        token : String -> Maybe { token : String, expiresAt : Maybe a }
        token text =
            Just { token = text, expiresAt = Nothing }

        tokens : AccountsPanel.Model -> List ( String, String )
        tokens =
            .accounts >> List.map (\account -> ( account.accessToken.token, account.refreshToken.token ))

        asBefore : ( String, String )
        asBefore =
            ( "access-ada1", "refresh-ada1" )
    in
    [ test "a server may renew either token, both or none" <|
        \_ ->
            adaHere
                |> Expect.all
                    (List.map
                        (\( response, expected ) -> send (AccessTokenResponseReceived ada response) >> is tokens [ expected, asBefore ])
                        [ ( { accessToken = token "a", refreshToken = token "r" }, ( "a", "r" ) )
                        , ( { accessToken = Nothing, refreshToken = token "r" }, ( "access-ada1", "r" ) )
                        , ( { accessToken = Nothing, refreshToken = Nothing }, asBefore )
                        ]
                    )
    , test "Bluesky's new tokens are kept, and an account switched off meanwhile stays off" <|
        \_ ->
            connected
                |> send (ToggleBlueskyAccountEnabled "ada.sky.test")
                |> App.with (App.state >> Result.andThen (.accounts >> .blueskyAccounts >> List.head >> Result.fromMaybe "No Bluesky account"))
                    (\account -> send (BlueskyAccountRefreshed { account | enabled = True, accessToken = "new", refreshToken = "newer" }))
                |> is (.blueskyAccounts >> List.map (\account -> ( account.enabled, account.accessToken, account.refreshToken ))) [ ( False, "new", "newer" ) ]
    , test "Mastodon's new token is kept" <|
        \_ ->
            connected
                |> App.with (App.state >> Result.andThen (.accounts >> .mastodonAccounts >> List.head >> Result.fromMaybe "No Mastodon account"))
                    (\account -> send (MastodonAccountRefreshed { account | accessToken = "new" }))
                |> is (.mastodonAccounts >> List.map .accessToken) [ "new" ]
    , test "a Mastodon sign-in that ended is offered again, unless it has been renewed meanwhile" <|
        \_ ->
            connected
                |> Expect.all
                    [ send (MarkMastodonAccountNeedsReauth "masto.test" "masto-access") >> panel.shows [ "Reconnect" ]
                    , send (MarkMastodonAccountNeedsReauth "masto.test" "an-older-one") >> panel.hides [ "Reconnect" ]
                    ]
    , test "several accounts asked about at once are each brought up to date" <|
        \_ ->
            let
                renamed : User -> User
                renamed user =
                    { user | realName = "Ada Renamed" }
            in
            adaHere
                |> send (GotServerPermissionsRefresh [ ( adaId, Ok ( ada, renamed World.ada ) ), ( "nobody", Err World.signedOut ) ])
                |> panel.shows [ "Ada Renamed (ada)" ]
    ]


pushTests : List Test
pushTests =
    let
        setup : App.Setup
        setup =
            App.setup Ada

        sendingPushes : App
        sendingPushes =
            opened { setup | configure = \configuration -> { configuration | webPushConfig = Just { defaultWebPushConfig | publicVapidKey = "vapid" } } }
                |> send (AccountAvatarClicked ada)

        endpoint : String
        endpoint =
            "https://push.test/1"

        registered : Result Grpc.Error ( RellmAccount, Proto.Rellm.PushSubscription )
        registered =
            Ok ( ada, { id = "1", endpoint = endpoint, createdAt = Nothing } )

        subscribed : Encode.Value
        subscribed =
            Encode.object [ ( "accountId", Encode.string adaId ), ( "ok", Encode.bool True ), ( "endpoint", Encode.string endpoint ), ( "p256dhKey", Encode.string "p" ), ( "authKey", Encode.string "a" ) ]

        asking : App
        asking =
            sendingPushes |> sendAll [ EnableNotificationsClicked ada, PushSubscriptionPortReceived subscribed ]

        sent : String
        sent =
            ada.refreshToken.token

        on : App
        on =
            asking |> send (GotRegisterPushSubscriptionResult sent registered)

        newerSession : Msg
        newerSession =
            AccessTokenResponseReceived ada { accessToken = Nothing, refreshToken = Just { token = "newer", expiresAt = Nothing } }

        enabled : Bool -> App -> Expectation
        enabled =
            is (.pushEnabledAccounts >> List.member adaId)
    in
    [ test "an answer that comes after they were switched off again changes nothing" <|
        \_ -> asking |> sendAll [ DisableNotificationsClicked ada, GotRegisterPushSubscriptionResult sent registered ] |> Expect.all [ enabled False, panel.shows [ "notifications are disabled" ] ]
    , test "an answer for a session replaced meanwhile still counts as the reader's choice" <|
        \_ -> asking |> sendAll [ newerSession, GotRegisterPushSubscriptionResult sent registered ] |> Expect.all [ enabled True, is (.accounts >> List.head >> Maybe.map (.refreshToken >> .token)) (Just "newer") ]
    , test "an answer for an account signed out meanwhile doesn't bring it back" <|
        \_ -> asking |> sendAll [ RemoveAccountClicked adaId, FinishRemoveAccount adaId, GotRegisterPushSubscriptionResult sent registered ] |> Expect.all [ enabled False, is (.accounts >> List.map .server) [ World.otherHost ] ]
    , test "registering again keeps them on" <|
        \_ -> on |> send (GotPushReregisterResult sent registered) |> Expect.all [ enabled True, panel.shows [ "notifications are enabled" ] ]
    , test "registering again after they were switched off doesn't switch them on" <|
        \_ -> on |> sendAll [ DisableNotificationsClicked ada, GotPushReregisterResult sent registered ] |> Expect.all [ enabled False, panel.shows [ "notifications are disabled" ] ]
    , test "failing to register again is tried later, in silence" <|
        \_ -> on |> send (GotPushReregisterResult sent (Err (World.refused "not today"))) |> Expect.all [ enabled True, panel.hides [ "not today" ] ]
    , test "being switched off is the reader's word, whatever the server answers" <|
        \_ ->
            on
                |> send (DisableNotificationsClicked ada)
                |> Expect.all
                    [ send (GotUnregisterPushSubscriptionResult sent (Ok ada)) >> enabled False
                    , send (GotUnregisterPushSubscriptionResult sent (Err Grpc.NetworkError)) >> enabled False
                    ]
    , test "the server not knowing this browser leaves them on for who asked for them, and off for who didn't" <|
        \_ ->
            Expect.all
                [ \_ -> on |> send (GotPushSubscriptionStatusResult endpoint sent True (Ok ( ada, { registered = False } ))) |> enabled True
                , \_ -> sendingPushes |> send (GotPushSubscriptionStatusResult endpoint sent False (Ok ( ada, { registered = False } ))) |> enabled False
                , \_ -> sendingPushes |> send (GotPushSubscriptionStatusResult endpoint sent True (Ok ( ada, { registered = True } ))) |> enabled False
                , \_ -> sendingPushes |> send (GotPushSubscriptionStatusResult endpoint sent False (Err Grpc.NetworkError)) |> enabled False
                ]
                ()
    ]


formTests : List Test
formTests =
    let
        viewport : Float -> Result Dom.Error Dom.Viewport
        viewport height =
            Ok { scene = { width = 100, height = height }, viewport = { x = 0, y = 0, width = 100, height = 200 } }

        readToTheEnd : Maybe Bool -> App -> Expectation
        readToTheEnd =
            is (.createAccountConfirmation >> Maybe.map .reachedBottom)
    in
    [ test "a server already in the list isn't added twice" <|
        \_ -> guest |> sendAll [ ShowAddAccountFormClicked, ServerChanged World.otherHost, AddServerClicked ] |> panel.shows [ "That server is already in your list." ]
    , test "no address adds nothing" <|
        \_ -> guest |> sendAll [ ShowAddAccountFormClicked, ServerChanged "  ", AddServerClicked ] |> is hosts [ World.mainHost, World.otherHost ]
    , test "signing in waits for its answer" <|
        \_ -> guest |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "ada", PasswordChanged "secret", LoginClicked ] |> is (.accountForm >> .status) Submitting
    , test "a field is cleared by its button" <|
        \_ -> guest |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "ada", ClearFieldClicked "account-form-username" (UsernameChanged "") ] |> is (.accountForm >> .username) ""
    , test "closing the form forgets the password" <|
        \_ -> guest |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "ada", PasswordChanged "secret", HideAddAccountFormClicked ] |> Expect.all [ is .addAccountServerFormType Nothing, is (.accountForm >> .password) "" ]
    , test "switching a server off switches its accounts off, and it alone back on" <|
        \_ ->
            adaHere
                |> send (ToggleServerEnabled World.mainHost)
                |> Expect.all
                    [ is (.accounts >> List.map (\account -> ( account.server, account.enabled ))) [ ( World.mainHost, False ), ( World.otherHost, True ) ]
                    , send (ToggleServerEnabled World.mainHost) >> is (.servers >> List.map .enabled) [ True, True ]
                    , send (ToggleServerEnabled World.mainHost) >> is (.accounts >> List.map .enabled) [ False, True ]
                    ]
    , test "a Bluesky server is read instead of the account, or not at all" <|
        \_ ->
            connected
                |> sendAll [ AddBlueskyAppViewClicked "sky.test", ToggleBlueskyAppViewEnabled "sky.test" ]
                |> Expect.all
                    [ is (.blueskyAppViews >> List.map .enabled) [ False ]
                    , send (ToggleBlueskyAppViewEnabled "sky.test") >> is (\model -> ( List.map .enabled model.blueskyAppViews, List.map .enabled model.blueskyAccounts )) ( [ True ], [ False ] )
                    ]
    , test "a Mastodon or Bluesky server opens the form to sign in there" <|
        \_ ->
            connected
                |> Expect.all
                    [ send (MastodonServerChipClicked "toot.test") >> panel.sees [ Selector.attribute (Attributes.value "toot.test") ]
                    , send BlueskyAppViewChipClicked >> is .addAccountServerFormType (Just BlueskyAccountFormType)
                    ]
    , test "a connected account's menu opens, and closes at a second tap" <|
        \_ ->
            connected
                |> send (FederatedAccountClicked "bluesky:ada.sky.test")
                |> Expect.all
                    [ is .focusedFederatedAccount (Just "bluesky:ada.sky.test")
                    , send (FederatedAccountClicked "bluesky:ada.sky.test") >> is .focusedFederatedAccount Nothing
                    ]
    , test "the history of a phone number or an address is folded until asked for" <|
        \_ ->
            adaHere
                |> sendAll [ AccountAvatarClicked ada, ContactMethodPhoneHistoryToggled, ContactMethodEmailHistoryToggled, ContactMethodEmailHistoryToggled ]
                |> is (.focusedAccountContactMethods >> Maybe.map (\contact -> ( contact.phoneHistoryExpanded, contact.emailHistoryExpanded ))) (Just ( True, False ))
    , test "terms short enough to be seen whole need no scrolling" <|
        \_ ->
            guest
                |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "bo", ChooseCreateAccountClicked, GotCreateAccountServerInfo (Ok ( World.connection World.mainHost, World.configuration World.mainHost )) ]
                |> Expect.all
                    [ send (GotCreateAccountModalViewport (viewport 200)) >> readToTheEnd (Just True)
                    , send (GotCreateAccountModalViewport (viewport 900)) >> readToTheEnd (Just False)
                    ]
    ]


refusalTest : ( Grpc.Error, String ) -> Test
refusalTest ( error, words ) =
    test words <|
        \_ -> guest |> sendAll [ ShowAddAccountFormClicked, ServerChanged "elm.test", AddServerClicked, GotNewServerResult (Err error) ] |> panel.shows [ words ]


{-| The codes servers answer with, and what the reader is told. (An unknown one is shown as it is.)
-}
refusals : List ( Grpc.Error, String )
refusals =
    [ ( Grpc.BadUrl "nowhere", "Invalid server address: nowhere" )
    , ( Grpc.Timeout, "The request to the server timed out." )
    , ( Grpc.NetworkError, "Couldn't reach the server. Check the address and your connection." )
    , ( Grpc.UnknownGrpcStatus "99", "Unknown server error: 99" )
    ]
        ++ List.map (Tuple.mapFirst World.refused)
            [ ( "", "The server rejected the request." )
            , ( "something_new", "something_new" )
            , ( "account_has_purchases", "This account has purchases or subscriptions" )
            , ( "facebook_identity_verification_required", "Facebook needs you to verify your identity" )
            , ( "facebook_token_expired", "Facebook connection has expired" )
            , ( "current_password_required", "Enter your current password" )
            , ( "incorrect_current_password", "That isn't your current password." )
            , ( "incorrect_code", "That code isn't right, or it has expired." )
            , ( "sign_in_contact_needs_fresh_session", "sign out and back in first" )
            , ( "sign_in_code_invalid", "That sign-in has expired or was already used." )
            , ( "too_many_attempts", "Too many wrong attempts." )
            , ( "verification_could_not_be_sent", "We couldn't send a confirmation code right now." )
            , ( "no_verified_contact_to_confirm", "No verified phone number or email" )
            , ( "refresh_token_not_found", "That session has already ended." )
            , ( "apns_team_id_invalid", "A team ID is 10 letters or digits." )
            , ( "apns_key_id_invalid", "A key ID is 10 letters or digits." )
            , ( "apns_team_id_required", "Enter a team ID" )
            , ( "apns_key_id_required", "Enter the key's ID" )
            , ( "apns_private_key_required", "Paste the private key (.p8) too" )
            , ( "apns_key_required", "a team ID alone can't sign pushes" )
            , ( "apns_private_key_invalid", "That isn't a usable Apple private key." )
            , ( "failed_to_save_apns", "couldn't save the Apple Push keys" )
            , ( "fcm_service_account_not_json", "That isn't a JSON file." )
            , ( "fcm_service_account_invalid", "That isn't a Firebase service account key" )
            , ( "fcm_private_key_invalid", "Generate a new key in the Firebase console." )
            , ( "fcm_service_account_too_large", "too large to be a service account key file" )
            , ( "failed_to_save_fcm", "couldn't save the Firebase Push key" )
            , ( "client_domain_too_long", "at most 253 characters" )
            , ( "site_name_too_long", "The site name can be at most 100 characters." )
            , ( "site_short_name_too_long", "The short name can be at most 30 characters." )
            , ( "site_description_too_long", "The description is too long" )
            , ( "site_privacy_policy_too_long", "The privacy policy is too long" )
            , ( "site_media_policy_too_long", "The media policy is too long" )
            , ( "invalid_site_name", "The site name can't contain line breaks" )
            , ( "invalid_site_short_name", "The short name can't contain line breaks" )
            , ( "too_many_subdomain_tabs", "A site can have at most 12 tabs." )
            , ( "subdomain_tab_target_not_allowed", "A site's tabs can only show" )
            , ( "subdomain_tab_post_not_found", "a post that doesn't exist" )
            , ( "subdomain_tab_post_not_owned", "A tab can only show one of your own posts." )
            , ( "subdomain_tab_post_not_public", "Make that post public first" )
            , ( "subdomain_tab_media_not_found", "an image that doesn't exist" )
            , ( "subdomain_tab_media_must_be_global_public", "A tab's icon image must be public" )
            , ( "subdomain_logo_media_not_found", "The site image doesn't exist." )
            , ( "subdomain_logo_media_must_be_global_public", "The site image must be public" )
            , ( "subdomain_logo_media_must_be_image", "The site image must be a picture." )
            , ( "subdomain_logo_media_must_not_be_svg", "The site image can't be an SVG." )
            , ( "frontend_host_taken", "Another site already uses that domain." )
            , ( "too_many_verification_checks", "The server is busy checking other domains." )
            , ( "frontend_host_reserved", "That domain belongs to this server itself." )
            , ( "invalid_frontend_host", "That doesn't look like a domain name" )
            , ( "attendee_limit_reached", "There aren't enough spots left" )
            ]
