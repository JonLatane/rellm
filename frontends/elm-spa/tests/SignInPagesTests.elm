module SignInPagesTests exposing (suite)

{-| The pages a sign-in from another site or app goes through: `/auth/to` on the server with the account, `/auth/from` on the site
that asked, and `/auth/app`, seen only where the app that asked isn't installed.
-}

import Expect
import Gen.Msg
import Grpc
import Html.Attributes as Attributes
import Json.Encode as Encode
import Pages.Auth.From.EncryptedAccountAuthTokens_ as From
import Pages.Auth.To.Key_ as To
import Proto.Rellm exposing (RefreshTokenResponse, ServerConfiguration, defaultFederationInfo, defaultRefreshTokenResponse, defaultVerificationChallenge)
import Proto.Rellm.AuthenticationFeature exposing (AuthenticationFeature(..))
import Proto.Rellm.ContactProtocol exposing (ContactProtocol(..))
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.ContactAuth as ContactAuth
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector, class, tag)
import Time


suite : Test
suite =
    describe "Signing in from elsewhere"
        [ describe "the page that asks for the password" asked
        , describe "what it says of the answer" answered
        , describe "with a code by text or email" codes
        , describe "on localhost" localhost
        , describe "for a native app" nativeApp
        , describe "back where it started" back
        ]


challengeOf : Char -> String
challengeOf letter =
    String.repeat 43 (String.fromChar letter)


{-| The link oak.test sends its readers to.
-}
link : String
link =
    "/auth/to/KEY@oak.test?code_challenge=" ++ challengeOf 'a'


appLink : String
appLink =
    link ++ "&app=1"


to : To.Msg -> App -> App
to msg =
    App.page (Gen.Msg.Auth__To__Key_ msg)


submit : App -> App
submit =
    App.simulate Event.submit (Query.find [ tag "main" ] >> Query.find [ tag "form" ])


passwordField : List Selector
passwordField =
    [ Selector.attribute (Attributes.type_ "password") ]


usernameField : List Selector
usernameField =
    [ Selector.attribute (Attributes.placeholder "Username on rellm.test") ]


signInButton : Bool -> List Selector
signInButton isDisabled =
    [ class "auth-to-signin-button", Selector.disabled isDisabled, Selector.containing [ Selector.text "Sign in on oak.test" ] ]


asked : List Test
asked =
    [ test "says who is asking" <|
        \_ -> App.open Guest link |> App.shows [ "oak.test is asking to sign in", "Also sign in here" ]
    , test "takes a username and password" <|
        \_ ->
            App.open Guest link
                |> Expect.all
                    [ App.sees (signInButton True)
                    , App.typeNth 0 "ada" usernameField >> App.typeNth 0 "secret" passwordField >> App.sees (signInButton False)
                    ]
    , test "needs only the password of whoever is signed in" <|
        \_ ->
            App.open Ada link
                |> Expect.all
                    [ App.shows [ "ada | Ada Example from rellm.test", "Sign back in here" ]
                    , App.lacks usernameField
                    , App.typeNth 0 "secret" passwordField >> App.sees (signInButton False)
                    ]
    , test "offers the accounts it knows that are switched off" <|
        \_ ->
            switchedOff
                |> App.typeNth 0 "someone" usernameField
                |> App.clickText "ada"
                |> App.sees [ tag "input", Selector.attribute (Attributes.value "ada") ]
    , test "can't be changed while it is being sent" <|
        \_ ->
            signingIn link
                |> Expect.all
                    [ App.sees (signInButton True)
                    , App.onMain (Query.find passwordField >> Query.has [ Selector.disabled True ])
                    ]
    , test "says a broken link is broken" <|
        \_ ->
            Expect.all
                (List.map (\path _ -> App.open Guest path |> App.shows [ "This sign-in link is malformed." ])
                    [ "/auth/to/KEY", "/auth/to/@oak.test", "/auth/to/KEY@oak.test?code_challenge=short", "/auth/to/KEY@" ]
                )
                ()
    ]


switchedOff : App
switchedOff =
    let
        setup : App.Setup
        setup =
            App.setup Guest

        off : RellmAccount -> RellmAccount
        off account =
            { account | enabled = False }
    in
    App.openWith
        { setup
            | stored =
                [ ( "state"
                  , Encode.object
                        [ ( "accounts", Encode.list RellmAccounts.encodeRellmAccount (List.map (\user -> off (World.accountOf user World.mainHost)) [ World.ada, World.admin ]) )
                        , ( "servers", Encode.list identity [ Encode.object [ ( "frontendHost", Encode.string World.mainHost ), ( "enabled", Encode.bool True ), ( "sortOrder", Encode.int 0 ) ] ] )
                        ]
                  )
                ]
        }
        link


signingIn : String -> App
signingIn path =
    App.open Guest path
        |> App.typeNth 0 "ada" usernameField
        |> App.typeNth 0 "secret" passwordField
        |> submit


answered : List Test
answered =
    [ test "why it was refused" <|
        \_ ->
            signingIn link
                |> to (To.GotLoginResult (Err (World.refused "invalid_credentials")))
                |> Expect.all [ App.sees [ class "auth-error" ], App.sees (signInButton False) ]
    , test "that the server's answer had no sign-in in it" <|
        \_ -> signingIn link |> to (To.GotLoginResult (Ok Nothing)) |> App.shows [ "Server response was missing user/token data." ]
    , test "why it couldn't be signed in here too" <|
        \_ ->
            signingIn link
                |> to (To.GotLoginResult (Ok (Just (To.CodeTransfer "payload"))))
                |> to (To.GotLocalSignInResult (Err Grpc.NetworkError))
                |> App.sees [ class "auth-error" ]
    , test "that signing in here too got no tokens" <|
        \_ ->
            signingIn link
                |> to (To.GotLoginResult (Ok (Just (To.CodeTransfer "payload"))))
                |> to (To.GotLocalSignInResult (Ok Nothing))
                |> App.shows [ "Server response was missing user/token data." ]
    , test "and adds the account here when that was asked for" <|
        \_ ->
            signingIn link
                |> to (To.GotLoginResult (Ok (Just (To.CodeTransfer "payload"))))
                |> to (To.GotLocalSignInResult (Ok (Just (World.accountOf World.ada World.mainHost))))
                |> App.state
                |> Result.map (.accounts >> .accounts >> List.map (\account -> ( account.username, account.server )))
                |> Expect.equal (Ok [ ( "ada", World.mainHost ) ])
    , test "that the sign-in couldn't be encrypted for an older site" <|
        \_ ->
            signingIn "/auth/to/KEY@oak.test"
                |> to (To.GotEncryptResult (Encode.object [ ( "ok", Encode.bool False ), ( "value", Encode.string "That key is no key." ) ]))
                |> App.shows [ "That key is no key." ]
    ]


byCode : String -> App
byCode path =
    let
        setup : App.Setup
        setup =
            App.setup Guest

        offering : ServerConfiguration -> ServerConfiguration
        offering configuration =
            { configuration
                | authenticationFeatures = [ LOGINWITHPASSWORD, LOGINWITHSMS, LOGINWITHEMAIL ]
                , supportedContactProtocols = [ CONTACTPROTOCOLTEL, CONTACTPROTOCOLMAILTO ]
            }
    in
    App.openWith { setup | configure = offering } path


codes : List Test
codes =
    let
        contact : ContactAuth.Msg -> App -> App
        contact =
            AccountsPanel.ContactAuthMsg >> To.ContactFormMsg >> to

        emailField : List Selector
        emailField =
            [ Selector.attribute (Attributes.placeholder "Email address") ]

        agree : App -> App
        agree =
            App.clickIn [ class "login-contact-consent" ] [ tag "input" ]

        asking : String -> App
        asking path =
            byCode path
                |> App.clickText "Email"
                |> App.typeNth 0 "ada@example.test" emailField
                |> agree
                |> submit

        challenge : RefreshTokenResponse
        challenge =
            { defaultRefreshTokenResponse
                | verificationChallenge =
                    Just
                        { defaultVerificationChallenge
                            | sentTo = [ "mailto:ada@example.test" ]
                            , expiresAt = Just (World.timestamp (World.hours 1))
                            , resendAvailableAt = Just (World.timestamp 60000)
                        }
            }

        sent : String -> App
        -- (the first request was choosing the email method)
        sent path =
            asking path |> to (To.GotCodeLoginResult 2 (Ok challenge))

        codeField : List Selector
        codeField =
            [ class "contact-code-input" ]
    in
    [ test "offers the ways the server has" <|
        \_ ->
            Expect.all
                [ \_ -> byCode link |> App.shows [ "Sign in with", "Password", "Text message", "Email" ]
                , \_ -> App.open Guest link |> App.hides [ "Sign in with", "Text message" ]
                ]
                ()
    , test "needs an address and consent before it sends one" <|
        \_ ->
            let
                sendButton : Bool -> List Selector
                sendButton isDisabled =
                    [ class "auth-to-signin-button", Selector.disabled isDisabled, Selector.containing [ Selector.text "Send code" ] ]
            in
            byCode link
                |> App.clickText "Email"
                |> App.typeNth 0 "ada@example.test" emailField
                |> Expect.all
                    [ App.sees (sendButton True)
                    , agree >> App.sees (sendButton False)
                    , submit >> App.sees (sendButton True)
                    ]
    , test "then asks for the code it sent" <|
        \_ ->
            sent link
                |> Expect.all
                    [ App.shows [ "We sent a code to", "Resend code", "Use a different email" ]
                    , App.sees (signInButton True)
                    , App.typeNth 0 "123456" codeField >> App.sees (signInButton False)
                    ]
    , test "counts down to when another can be sent" <|
        \_ ->
            sent link
                |> contact (ContactAuth.Tick (Time.millisToPosix World.now))
                |> Expect.all
                    [ App.shows [ "Resend code in" ]
                    , contact (ContactAuth.Tick (Time.millisToPosix (World.now + 61000))) >> App.hides [ "Resend code in" ]
                    ]
    , test "says why the code wasn't right, and takes another" <|
        \_ ->
            sent link
                |> App.typeNth 0 "000000" codeField
                |> submit
                |> to (To.GotCodeLoginResult 3 (Err (World.refused "verification_code_invalid")))
                |> Expect.all [ App.sees [ class "auth-error" ], App.sees (signInButton False) ]
    , test "can go back and use another address, and ignores what the first was answered" <|
        \_ ->
            sent link
                |> App.clickText "Use a different email"
                |> Expect.all
                    [ App.shows [ "Send code" ]
                    , to (To.GotCodeLoginResult 2 (Ok challenge)) >> App.hides [ "We sent a code to" ]
                    ]
    , test "but not while a code is being checked" <|
        \_ ->
            sent link
                |> App.typeNth 0 "123456" codeField
                |> submit
                |> contact ContactAuth.LoginChallengeDismissed
                |> App.shows [ "We sent a code to" ]
    , test "says so when the answer had neither a sign-in nor a code" <|
        \_ -> asking link |> to (To.GotCodeLoginResult 2 (Ok defaultRefreshTokenResponse)) |> App.shows [ "Server response was missing user/token data." ]
    , test "gives an app its answer" <|
        \_ ->
            sent appLink
                |> App.typeNth 0 "123456" codeField
                |> submit
                |> to (To.GotCodeLoginResult 3 (Ok { defaultRefreshTokenResponse | signInCode = Just { code = "once", expiresAt = Nothing }, user = Just World.ada }))
                |> App.shows [ "You're signed in", "as ada on rellm.test." ]
    ]


localhost : List Test
localhost =
    let
        blocked : String
        blocked =
            "This server hasn't enabled sign-in to unsecure localhost, so it can't send your sign-in to http://localhost."

        path : String
        path =
            "/auth/to/KEY@localhost:1234?code_challenge=" ++ challengeOf 'b'

        setup : App.Setup
        setup =
            App.setup Guest

        allowing : ServerConfiguration -> ServerConfiguration
        allowing configuration =
            { configuration | federationInfo = Just { defaultFederationInfo | unsecureLocalhostFederatedAuthEnabled = Just True } }
    in
    [ test "is refused unless the server allows it" <|
        \_ ->
            App.open Guest path
                |> App.typeNth 0 "ada" usernameField
                |> App.typeNth 0 "secret" passwordField
                |> Expect.all
                    [ App.shows [ blocked ]
                    , App.sees [ class "auth-to-signin-button", Selector.disabled True ]
                    , submit >> App.onMain (Query.findAll [ class "auth-error" ] >> Query.count (Expect.equal 2))
                    ]
    , test "is warned of where it does" <|
        \_ ->
            App.openWith { setup | configure = allowing } path
                |> Expect.all [ App.shows [ "Warning: you're signing in to an unsecure (http) localhost." ], App.hides [ blocked ] ]
    ]


nativeApp : List Test
nativeApp =
    [ test "says that an app is asking" <|
        \_ -> App.open Guest appLink |> App.shows [ "The oak.test app is asking to sign in" ]
    , test "signs in only there unless asked otherwise" <|
        \_ ->
            Expect.all
                [ \_ -> App.open Guest appLink |> checkbox False
                , \_ -> App.open Guest link |> checkbox True
                , \_ -> App.open Guest appLink |> App.clickIn [ class "auth-to-also-sign-in" ] [ tag "input" ] |> checkbox True
                ]
                ()
    , test "ends with a link to the app" <|
        \_ ->
            signingIn appLink
                |> to (To.GotLoginResult (Ok (Just (To.CodeTransfer "once.server"))))
                |> Expect.all
                    [ App.shows [ "You're signed in", "as ada on rellm.test.", "Open the oak.test app" ]
                    , App.sees [ tag "a", Selector.attribute (Attributes.href "https://oak.test/auth/app/once.server"), Selector.attribute (Attributes.target "_self") ]
                    ]
    , test "has no link to offer on the app's own server" <|
        \_ ->
            signingIn (String.replace "oak.test" "rellm.test" appLink)
                |> to (To.GotLoginResult (Ok (Just (To.CodeTransfer "once.server"))))
                |> Expect.all [ App.shows [ "You're signed in", "can't open the app" ], App.lacks [ class "auth-to-open-app-button" ] ]
    , test "says what to do where the app isn't installed" <|
        \_ -> App.open Guest "/auth/app/once.server" |> App.shows [ "This sign-in is for an app", "continue here" ]
    ]


checkbox : Bool -> App -> Expect.Expectation
checkbox isChecked =
    App.onMain (Query.find [ class "auth-to-also-sign-in" ] >> Query.find [ tag "input" ] >> Query.has [ Selector.checked isChecked ])


back : List Test
back =
    let
        from : From.Msg -> App -> App
        from msg =
            App.page (Gen.Msg.Auth__From__EncryptedAccountAuthTokens_ msg)

        pendingFor : String -> App.Setup
        pendingFor server =
            let
                setup : App.Setup
                setup =
                    App.setup Guest
            in
            { setup
                | stored =
                    [ ( "federatedAuthKeyPair"
                      , Encode.object [ ( "privateKey", Encode.string "private" ), ( "codeVerifier", Encode.string "verifier" ), ( "server", Encode.string server ) ]
                      )
                    ]
            }

        -- "maple.test"
        fromMaple : String
        fromMaple =
            "/auth/from/once.bWFwbGUudGVzdA?start_path=%2Fpeople"

        older : String
        older =
            "/auth/from/one.two.three"

        decrypted : List ( String, Encode.Value ) -> From.Msg
        decrypted =
            Encode.object >> From.GotDecryptResult

        token : String -> Encode.Value
        token value =
            Encode.object [ ( "token", Encode.string value ), ( "expiresAt", Encode.null ) ]
    in
    [ test "trades the code it came back with for a session" <|
        \_ -> App.openWith (pendingFor "maple.test") fromMaple |> App.shows [ "Signing in…" ]
    , test "and is then signed in there" <|
        \_ ->
            let
                account : { server : String, refreshToken : { token : String, expiresAt : Maybe Time.Posix }, accessToken : { token : String, expiresAt : Maybe Time.Posix } }
                account =
                    { server = "maple.test", refreshToken = { token = "refresh", expiresAt = Nothing }, accessToken = { token = "access", expiresAt = Nothing } }
            in
            App.openWith (pendingFor "maple.test") fromMaple
                |> from (From.GotSignInResult (Ok (Just ( World.mona, account ))))
                |> Expect.all
                    [ App.shows [ "Signed in! Redirecting…" ]
                    , App.state
                        >> Result.map (.accounts >> .accounts >> List.map (\added -> ( added.username, added.server, added.refreshToken.token )))
                        >> Expect.equal (Ok [ ( "mona", "maple.test", "refresh" ) ])
                    ]
    , test "refuses an answer from a server that wasn't asked" <|
        \_ ->
            App.openWith (pendingFor "oak.test") fromMaple
                |> App.shows [ "This sign-in is from maple.test, but the one started here was for oak.test." ]
    , test "refuses one that wasn't started here" <|
        \_ ->
            Expect.all
                (List.map (\path _ -> App.open Guest path |> App.shows [ "No pending sign-in was started from this browser." ]) [ fromMaple, older ])
                ()
    , test "says a broken link is broken" <|
        \_ -> App.open Guest "/auth/from/once" |> App.shows [ "This sign-in link is malformed." ]
    , test "says why the code couldn't be traded" <|
        \_ ->
            App.openWith (pendingFor "maple.test") fromMaple
                |> from (From.GotSignInResult (Err (World.refused "sign_in_code_invalid")))
                |> App.shows [ "Couldn't finish signing in: " ]
    , test "says when the server doesn't allow localhost" <|
        \_ ->
            App.openWith (pendingFor "maple.test") fromMaple
                |> from (From.GotSignInResult (Ok Nothing))
                |> App.shows [ "Couldn't finish signing in: that server hasn't enabled federated sign-in to unsecure localhost." ]
    , test "reads an older server's encrypted answer" <|
        \_ ->
            App.openWith (pendingFor "maple.test") older
                |> Expect.all
                    [ App.shows [ "Decrypting sign-in request…" ]
                    , from
                        (decrypted
                            [ ( "ok", Encode.bool True )
                            , ( "value"
                              , Encode.string
                                    (Encode.encode 0 (Encode.object [ ( "server", Encode.string "maple.test" ), ( "refreshToken", token "refresh" ), ( "accessToken", token "access" ) ]))
                              )
                            ]
                        )
                        >> App.shows [ "Signing in…" ]
                    , from (decrypted [ ( "ok", Encode.bool True ), ( "value", Encode.string "{}" ) ]) >> App.shows [ "The received sign-in data was malformed." ]
                    , from (decrypted [ ( "ok", Encode.bool False ), ( "value", Encode.string "That was for another key." ) ]) >> App.shows [ "That was for another key." ]
                    ]
    ]
