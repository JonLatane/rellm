module AccountsPanelTests exposing (suite)

{-| The Accounts panel: signing in and up, the accounts and servers in it, and the dialogs it opens.
-}

import Browser.Dom as Dom
import Expect exposing (Expectation)
import Gen.Msg
import Grpc
import Html.Attributes as Attributes
import Http
import Json.Encode as Encode
import Pages.About
import Proto.Rellm exposing (ContactMethod, RefreshTokenResponse, ServerConfiguration, ServerInfo, User, defaultAccessTokenResponse, defaultContactMethod, defaultFederationInfo, defaultMastodonServer, defaultPendingPolicies, defaultRefreshTokenResponse, defaultServerInfo, defaultVerificationChallenge, defaultWebPushConfig)
import Proto.Rellm.AuthenticationFeature exposing (AuthenticationFeature(..))
import Proto.Rellm.ContactConsentState exposing (ContactConsentState(..))
import Proto.Rellm.ContactProtocol exposing (ContactProtocol(..))
import Proto.Rellm.DefaultPostsSort exposing (DefaultPostsSort(..))
import Shared
import Shared.AccountsPanel as AccountsPanel exposing (AccountOrServerFormType(..), Msg(..), Tab(..))
import Shared.AccountsPanel.ContactAuth as ContactAuth
import Shared.AccountsPanel.DebugTab as DebugTab
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.UserPreferences as UserPreferences
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector exposing (Selector)
import Time


suite : Test
suite =
    describe "The Accounts panel"
        [ describe "signing in" signInTests
        , describe "creating an account" signUpTests
        , describe "signing in with a code" codeTests
        , describe "changed policies" policyTests
        , describe "the accounts" accountTests
        , describe "phone and email" contactTests
        , describe "the servers" serverTests
        , describe "Mastodon and Bluesky" networkTests
        , describe "push notifications" pushTests
        , describe "its other tabs" settingsTests
        ]


panel : App.Area
panel =
    App.within [ Selector.class "accounts-panel" ]


{-| The button that opens it, and what stands beside it.
-}
button : App.Area
button =
    App.within [ Selector.class "accounts-menu-row" ]


send : AccountsPanel.Msg -> App -> App
send =
    Shared.AccountsPanelMsg >> App.shared


sendAll : List AccountsPanel.Msg -> App -> App
sendAll messages app =
    List.foldl send app messages


{-| The page names itself in the breadcrumbs with its first message, which closes the panels: so that goes first.
-}
panelOpened : App -> App
panelOpened =
    App.page (Gen.Msg.About (Pages.About.fromShared Shared.NoOp)) >> send ToggleAccountsPanel


opened : Viewer -> App
opened viewer =
    App.open viewer "/about" |> panelOpened


{-| With Ada's Bluesky and Mastodon accounts connected.
-}
connected : App
connected =
    let
        ada : App.Setup
        ada =
            App.setup Ada
    in
    App.openWith { ada | stored = World.networks } "/about" |> panelOpened


configured : Viewer -> (ServerConfiguration -> ServerConfiguration) -> App
configured viewer configure =
    let
        setup : App.Setup
        setup =
            App.setup viewer
    in
    App.openWith { setup | configure = configure } "/about" |> panelOpened


signedInAs : User -> RefreshTokenResponse
signedInAs user =
    { defaultRefreshTokenResponse
        | user = Just user
        , refreshToken = Just { token = "new-refresh", expiresAt = Nothing }
        , accessToken = Just { token = "new-access", expiresAt = Just (World.timestamp (World.hours 1)) }
    }


answer : RefreshTokenResponse -> App -> App
answer response =
    answerAll (Ok ( World.connection World.mainHost, World.configuration World.mainHost, response ))


{-| The form numbers its requests and takes only the answer to the newest.
-}
answerAll : Result Grpc.Error ( RellmConnection, ServerConfiguration, RefreshTokenResponse ) -> App -> App
answerAll result app =
    List.foldl (\request -> send (GotAuthResult request result)) app (List.range 0 20)


type alias RellmConnection =
    { frontendHost : String, backendHost : String, port_ : Int, tls : Bool }


field : String -> List Selector
field placeholder =
    [ Selector.attribute (Attributes.placeholder placeholder) ]


dialog : App.Area
dialog =
    App.within [ Selector.class "create-account-modal" ]


adaId : String
adaId =
    RellmAccounts.rellmAccountId (World.accountOf World.ada World.mainHost)


signInTests : List Test
signInTests =
    let
        typed : App
        typed =
            opened Guest |> send ShowAddAccountFormClicked |> panel.type_ "ada" (field "Username")
    in
    [ test "starts with nobody" <|
        \_ -> opened Guest |> Expect.all [ button.shows [ "Login" ], panel.shows [ "No accounts yet." ], panel.hides [ "Manage Sessions..." ] ]
    , test "needs a username, then a password" <|
        \_ ->
            typed
                |> panel.clickText "Login"
                |> panel.type_ "secret" (field "Password")
                |> panel.sees [ Selector.attribute (Attributes.value "secret") ]
    , test "the password can be shown, until it is cleared" <|
        \_ ->
            typed
                |> panel.clickText "Login"
                |> panel.type_ "secret" (field "Password")
                |> send PasswordVisibilityToggled
                |> Expect.all
                    [ panel.sees (Selector.attribute (Attributes.type_ "text") :: field "Password")
                    , panel.type_ "" (field "Password") >> panel.sees (Selector.attribute (Attributes.type_ "password") :: field "Password")
                    ]
    , test "adds the account and folds the form" <|
        \_ ->
            typed
                |> panel.clickText "Login"
                |> sendAll [ PasswordChanged "secret", LoginClicked ]
                |> answer (signedInAs World.ada)
                |> Expect.all
                    [ panel.shows [ "Ada Example (ada)", "Manage Sessions..." ]
                    , panel.hides [ "No accounts yet." ]
                    , panel.lacks [ Selector.attribute (Attributes.value "secret") ]
                    ]
    , describe "says why it couldn't"
        (List.map
            (\( name, error, shown ) ->
                test name <|
                    \_ -> typed |> panel.clickText "Login" |> sendAll [ PasswordChanged "secret", LoginClicked ] |> answerAll (Err error) |> panel.shows [ shown ]
            )
            [ ( "a wrong password", World.refused "invalid_username_or_password", "invalid_username_or_password" )
            , ( "too many tries", World.refused "too_many_attempts", "Too many wrong codes. Send a new code and try again." )
            , ( "no connection", Grpc.NetworkError, "Couldn't reach the server." )
            , ( "no answer in time", Grpc.Timeout, "The request to the server timed out." )
            ]
        )
    , test "an answer without a session is refused" <|
        \_ -> typed |> panel.clickText "Login" |> send LoginClicked |> answer defaultRefreshTokenResponse |> panel.shows [ "Server response was missing user/token data." ]
    , test "going back forgets the password" <|
        \_ ->
            typed
                |> panel.clickText "Login"
                |> sendAll [ PasswordChanged "secret", NewAccountBackClicked ]
                |> Expect.all [ panel.lacks [ Selector.attribute (Attributes.value "secret") ], panel.sees [ Selector.attribute (Attributes.value "ada") ] ]
    , test "another server's password isn't typed here" <|
        \_ ->
            typed
                |> send (ServerChipClicked World.otherHost)
                |> panel.shows [ "Sign in from oak.test…" ]
    , test "one that came from another site is welcomed by name" <|
        \_ ->
            opened Guest
                |> send (FederatedAccountReceived (World.accountOf World.ada World.otherHost))
                |> Expect.all
                    [ App.sees [ Selector.class "federated-sign-in-notice", Selector.containing [ Selector.text "Signed in as" ], Selector.containing [ Selector.text World.otherHost ] ]
                    , send DismissFederatedSignInNotice >> App.lacks [ Selector.class "federated-sign-in-notice", Selector.containing [ Selector.text "Signed in as" ] ]
                    ]
    ]


withInfo : (ServerInfo -> ServerInfo) -> ServerConfiguration -> ServerConfiguration
withInfo change configuration =
    { configuration | serverInfo = Just (change (Maybe.withDefault defaultServerInfo configuration.serverInfo)) }


signUpTests : List Test
signUpTests =
    let
        described : ServerConfiguration
        described =
            World.configuration World.mainHost |> withInfo (\info -> { info | description = Just "A town square", privacyPolicy = Just "We sell nothing", mediaPolicy = Just "Be kind" })

        asked : App
        asked =
            opened Guest
                |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "newbie", ChooseCreateAccountClicked ]
                |> send (GotCreateAccountServerInfo (Ok ( World.connection World.mainHost, described )))
    in
    [ test "a name that can't be used is refused at once" <|
        \_ -> opened Guest |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "events", ChooseCreateAccountClicked ] |> panel.sees [ Selector.class "auth-error" ]
    , test "first shows what the server is and its policies" <|
        \_ ->
            asked
                |> Expect.all
                    [ dialog.sees [ Selector.attribute (Attributes.property "content" (Encode.string "A town square")) ]
                    , dialog.shows [ "Privacy Policy", "Media Policy" ]
                    , dialog.sees [ Selector.tag "button", Selector.disabled True, Selector.containing [ Selector.text "Accept and Continue" ] ]
                    ]
    , test "goes on once they have been read to the end" <|
        \_ ->
            asked
                |> send (CreateAccountModalScrolled True)
                |> dialog.clickText "Accept and Continue"
                |> sendAll [ GotCreateAccountAcceptedTime (Time.millisToPosix World.now), PasswordChanged "a long password", CreateAccountClicked ]
                |> answer (signedInAs (World.user "u9" "newbie"))
                |> panel.shows [ "Newbie Example (newbie)" ]
    , test "can be called off" <|
        \_ -> asked |> dialog.clickText "Cancel" |> dialog.hides [ "Privacy Policy" ]
    , test "a server that can't be asked makes no account" <|
        \_ ->
            opened Guest
                |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "newbie", ChooseCreateAccountClicked, GotCreateAccountServerInfo (Err Grpc.NetworkError) ]
                |> Expect.all [ panel.sees [ Selector.class "auth-error" ], dialog.hides [ "Accept and Continue" ] ]
    ]


codeTests : List Test
codeTests =
    let
        offering : ServerConfiguration -> ServerConfiguration
        offering configuration =
            { configuration
                | authenticationFeatures = [ LOGINWITHPASSWORD, CREATEACCOUNTWITHPASSWORD, LOGINWITHSMS, LOGINWITHEMAIL, CREATEACCOUNTWITHSMS, CREATEACCOUNTWITHEMAIL ]
                , supportedContactProtocols = [ CONTACTPROTOCOLTEL, CONTACTPROTOCOLMAILTO ]
            }

        challenge : RefreshTokenResponse
        challenge =
            { defaultRefreshTokenResponse
                | verificationChallenge =
                    Just
                        { defaultVerificationChallenge
                            | sentTo = [ "tel:+19195551234", "mailto:ada@example.test" ]
                            , expiresAt = Just (World.timestamp (World.hours 1))
                            , resendAvailableAt = Just (World.timestamp 60000)
                        }
            }

        contact : ContactAuth.Msg -> App -> App
        contact =
            ContactAuthMsg >> send

        byEmail : App
        byEmail =
            configured Guest offering
                |> send ShowAddAccountFormClicked
                |> contact (ContactAuth.MethodSelected ContactAuth.EmailMethod)
                |> contact (ContactAuth.ContactChanged "ada@example.test")
                |> contact (ContactAuth.LoginConsentToggled True)
                |> send SendLoginCodeClicked
                |> answer challenge
                |> contact (ContactAuth.Tick (Time.millisToPosix World.now))
    in
    [ test "a text message or an email, where the server offers them" <|
        \_ -> configured Guest offering |> send ShowAddAccountFormClicked |> panel.shows [ "Text message", "Email", "Password" ]
    , test "the code is asked for once it is sent" <|
        \_ ->
            byEmail
                |> Expect.all
                    [ panel.shows [ "We sent a code to" ]
                    , contact (ContactAuth.CodeChanged "123456") >> send SubmitLoginCodeClicked >> answer (signedInAs World.ada) >> panel.shows [ "Ada Example (ada)" ]
                    , contact (ContactAuth.CodeChanged "123456") >> send SubmitLoginCodeClicked >> answerAll (Err (World.refused "incorrect_code")) >> panel.shows [ "That code isn't right. Check it and try again." ]
                    , contact ContactAuth.LoginChallengeDismissed >> panel.hides [ "We sent a code to" ]
                    ]
    , test "a new account's phone and email are confirmed the same way" <|
        \_ ->
            configured Guest offering
                |> sendAll [ ShowAddAccountFormClicked, UsernameChanged "newbie", ChooseCreateAccountClicked ]
                |> send (GotCreateAccountServerInfo (Ok ( World.connection World.mainHost, offering (World.configuration World.mainHost) )))
                |> sendAll [ CreateAccountModalScrolled True, ConfirmCreateAccountClicked ]
                |> contact (ContactAuth.CreatePhoneChanged "+19195551234")
                |> contact (ContactAuth.CreateEmailChanged "new@example.test")
                |> contact (ContactAuth.CreateConsentToggled True)
                |> send CreateAccountClicked
                |> answer challenge
                |> Expect.all
                    [ panel.sees (field "Code from the email")
                    , contact (ContactAuth.CreateEmailCodeChanged "123456") >> contact (ContactAuth.CreatePhoneCodeChanged "654321") >> send CreateAccountClicked >> answer (signedInAs (World.user "u9" "newbie")) >> panel.shows [ "Newbie Example (newbie)" ]
                    , contact ContactAuth.CreateChallengeDismissed >> panel.lacks (field "Code from the email")
                    ]
    , test "someone with no account yet goes back to choosing a name" <|
        \_ -> byEmail |> send CreateAccountInsteadClicked |> panel.hides [ "We sent a code to" ]
    ]


policyTests : List Test
policyTests =
    let
        policies : ServerConfiguration
        policies =
            World.configuration World.mainHost |> withInfo (\info -> { info | privacyPolicy = Just "We sell nothing" })

        pending : User
        pending =
            let
                ada : User
                ada =
                    World.ada
            in
            { ada | pendingPolicies = Just { defaultPendingPolicies | privacyPolicyUpdatedAt = Just (World.timestamp 0) } }

        asked : App
        asked =
            opened Ada |> send (GotPermissionsRefresh adaId (Ok ( World.accountOf World.ada World.mainHost, pending )))

        loaded : App
        loaded =
            asked |> send (GotPolicyPromptConfiguration adaId (Ok policies))

        prompt : App.Area
        prompt =
            App.within [ Selector.class "policy-update-modal" ]
    in
    [ test "are shown until they are accepted" <|
        \_ ->
            loaded
                |> Expect.all
                    [ prompt.shows [ "The policies changed. Please accept them to keep using @ada.", "Privacy Policy" ]
                    , prompt.hides [ "Media Policy" ]
                    , send (PolicyModalScrolled True) >> prompt.clickText "Accept and Continue" >> send (GotPoliciesAccepted adaId (Ok ( World.accountOf World.ada World.mainHost, World.ada ))) >> prompt.hides [ "The policies changed." ]
                    , send (PolicyModalScrolled True) >> send AcceptPoliciesClicked >> send (GotPoliciesAccepted adaId (Err (World.refused "not today"))) >> prompt.shows [ "not today" ]
                    , send AcceptPoliciesClicked >> send (GotPoliciesAccepted adaId (Err (World.refused "policy_changed"))) >> prompt.shows [ "Loading..." ]
                    ]
    , test "can be tried again when they don't load" <|
        \_ ->
            asked
                |> send (GotPolicyPromptConfiguration adaId (Err Grpc.NetworkError))
                |> Expect.all
                    [ prompt.shows [ "Couldn't load the policies. Check your connection and try again." ]
                    , prompt.clickText "Try Again" >> prompt.hides [ "Couldn't load the policies." ]
                    ]
    , test "a policy that was taken away since asks nothing" <|
        \_ -> asked |> send (GotPolicyPromptConfiguration adaId (Ok (withInfo (\info -> { info | privacyPolicy = Nothing }) policies))) |> prompt.hides [ "The policies changed." ]
    , test "without accepting, the account is switched off but stays" <|
        \_ ->
            loaded
                |> prompt.clickText "Turn Off Account"
                |> Expect.all
                    [ prompt.hides [ "The policies changed." ]
                    , panel.shows [ "Ada Example (ada)" ]
                    , isOn adaId >> Expect.equal (Ok False)
                    ]
    ]


{-| Whether this account is switched on.
-}
isOn : String -> App -> Result String Bool
isOn id =
    App.state >> Result.map (.accounts >> .accounts >> List.any (\account -> RellmAccounts.rellmAccountId account == id && account.enabled))


{-| The second of the listed things is moved past the third (the first is pinned).
-}
reordered : (AccountsPanel.Model -> List String) -> (String -> AccountsPanel.Msg) -> (String -> String -> Result Dom.Error ( Dom.Element, Dom.Element ) -> AccountsPanel.Msg) -> Expectation
reordered keys click measured =
    case connected |> App.state |> Result.map (.accounts >> keys) of
        Ok (pinned :: second :: third :: rest) ->
            connected
                |> sendAll [ click second, measured second third (Ok ( World.element 0, World.element 60 )) ]
                |> App.state
                |> Result.map (.accounts >> keys)
                |> Expect.equal (Ok (pinned :: third :: second :: rest))

        _ ->
            Expect.fail "There is too little to reorder"


accountTests : List Test
accountTests =
    [ test "are listed with what each has" <|
        \_ -> opened Ada |> panel.shows [ "Ada Example (ada)", "Rellm Test", "Oak City", "Sync Sources", "No subscriptions." ]
    , test "one is switched off and on" <|
        \_ ->
            opened Ada
                |> Expect.all
                    [ send (ToggleAccountEnabled adaId) >> isOn adaId >> Expect.equal (Ok False)
                    , sendAll [ ToggleAccountEnabled adaId, ToggleAccountEnabled adaId ] >> isOn adaId >> Expect.equal (Ok True)
                    ]
    , test "its menu opens from its picture, and only one at a time" <|
        \_ ->
            opened Ada
                |> send (AccountAvatarClicked (World.accountOf World.ada World.mainHost))
                |> Expect.all
                    [ App.state >> Result.map (.accounts >> .focusedAccount >> Maybe.map .server) >> Expect.equal (Ok (Just World.mainHost))
                    , send (AccountAvatarClicked (World.accountOf World.ada World.otherHost)) >> App.state >> Result.map (.accounts >> .focusedAccount >> Maybe.map .server) >> Expect.equal (Ok (Just World.otherHost))
                    , send CloseFocusedAccount >> App.state >> Result.map (.accounts >> .focusedAccount) >> Expect.equal (Ok Nothing)
                    ]
    , test "an ended session asks for the password, of that account" <|
        \_ ->
            opened Ada
                |> send (GotSessionKeptFresh adaId (World.accountOf World.ada World.mainHost) (Err World.signedOut))
                |> Expect.all
                    [ panel.shows [ "Password Required" ]
                    , panel.clickText "Password Required" >> panel.sees [ Selector.attribute (Attributes.value "ada") ]
                    ]
    , test "an ended session elsewhere asks to sign in there" <|
        \_ ->
            opened Ada
                |> send (GotPermissionsRefresh (RellmAccounts.rellmAccountId (World.accountOf World.ada World.otherHost)) (Err World.signedOut))
                |> panel.shows [ "Reauthentication Required" ]
    , test "a server that can't be reached doesn't end a session" <|
        \_ -> opened Ada |> send (GotSessionKeptFresh adaId (World.accountOf World.ada World.mainHost) (Err Grpc.NetworkError)) |> panel.hides [ "Password Required" ]
    , test "a fresh token is kept" <|
        \_ ->
            opened Ada
                |> send (AccessTokenResponseReceived (World.accountOf World.ada World.mainHost) { defaultAccessTokenResponse | accessToken = Just { token = "fresh", expiresAt = Nothing } })
                |> App.state
                |> Result.map (.accounts >> .accounts >> List.map (.accessToken >> .token))
                |> Expect.equal (Ok [ "fresh", "access-ada1" ])
    , test "can be put in another order, below the one of this site" <|
        \_ ->
            reordered (AccountsPanel.combinedAccountItems >> List.map AccountsPanel.combinedAccountItemKey) MoveAccountItemDownClicked GotPreMoveAccountItemPositions
    , test "signing out asks first, then takes the account away" <|
        \_ ->
            opened Ada
                |> panel.click [ Selector.attribute (Attributes.title "Sign Out") ]
                |> Expect.all
                    [ App.sees [ Selector.class "modal", Selector.containing [ Selector.text "Sign Out" ] ]
                    , sendAll [ RemoveAccountClicked adaId, FinishRemoveAccount adaId ] >> App.state >> Result.map (.accounts >> .accounts >> List.map .server) >> Expect.equal (Ok [ World.otherHost ])
                    ]
    ]


contactTests : List Test
contactTests =
    let
        method : String -> ContactMethod
        method value =
            { defaultContactMethod | value = Just value, supportedByServer = True }

        withPhone : ContactMethod -> User
        withPhone phone =
            let
                ada : User
                ada =
                    World.ada
            in
            { ada | phone = Just phone, hasPassword = True }

        withEmail : User
        withEmail =
            let
                ada : User
                ada =
                    World.ada
            in
            { ada | email = Just (method "mailto:ada@example.test") }

        verified : ContactMethod -> ContactMethod
        verified contact =
            { contact | verifiedAt = Just (World.timestamp (World.days -1)) }

        both : User
        both =
            withPhone (verified (method "tel:+19195550100")) |> (\user -> { user | email = withEmail.email |> Maybe.map verified })

        refusal : Result Grpc.Error a
        refusal =
            Err (World.refused "not today")

        phoneAnswers : (ContactMethod -> ContactMethod) -> ( Shared.Msg, Shared.Msg )
        phoneAnswers change =
            ( Shared.GotContactMethodPhoneConsentTaskResult (Ok ( Nothing, { both | phone = Maybe.map change both.phone } )), Shared.GotContactMethodPhoneConsentTaskResult refusal )

        emailAnswers : (ContactMethod -> ContactMethod) -> ( Shared.Msg, Shared.Msg )
        emailAnswers change =
            ( Shared.GotContactMethodEmailConsentTaskResult (Ok ( Nothing, { both | email = Maybe.map change both.email } )), Shared.GotContactMethodEmailConsentTaskResult refusal )

        menu : Selector
        menu =
            Selector.class "account-avatar-menu-contact-methods"

        ticked : Int -> App -> Expect.Expectation
        ticked count =
            if count == 0 then
                panel.lacks [ menu, Selector.containing [ Selector.tag "input", Selector.checked True ] ]

            else
                panel.sees [ menu, Selector.containing [ Selector.tag "input", Selector.checked True ] ]

        focused : App
        focused =
            opened Ada |> sendAll [ AccountAvatarClicked (World.accountOf World.ada World.mainHost), ContactMethodsMenuToggled ]

        withUser : User -> App -> App
        withUser user =
            App.shared (Shared.GotContactMethodPhoneSaveTaskResult (Ok ( Nothing, user )))
    in
    [ test "a phone number is typed, and saved" <|
        \_ ->
            focused
                |> panel.clickText "Edit Phone"
                |> send (ContactMethodPhoneInputChanged "+19195550100")
                |> Expect.all
                    [ panel.sees [ Selector.attribute (Attributes.value "+19195550100") ]
                    , send ContactMethodPhoneCancelClicked >> panel.lacks [ Selector.attribute (Attributes.value "+19195550100") ]
                    , App.shared Shared.ContactMethodPhoneSaveClicked >> App.shared (Shared.GotContactMethodPhoneSaveTaskResult (Err (World.refused "not today"))) >> panel.shows [ "not today" ]
                    , withUser (withPhone (method "tel:+19195550100")) >> panel.shows [ "+19195550100" ]
                    ]
    , test "an email address is typed, and saved" <|
        \_ ->
            focused
                |> panel.clickText "Edit Email"
                |> sendAll [ ContactMethodEmailInputChanged "ada@example.test", ContactMethodEmailVisibilityChanged "Limited" ]
                |> Expect.all
                    [ panel.sees [ Selector.attribute (Attributes.value "ada@example.test") ]
                    , send ContactMethodEmailCancelClicked >> panel.lacks [ Selector.attribute (Attributes.value "ada@example.test") ]
                    , App.shared Shared.ContactMethodEmailSaveClicked >> App.shared (Shared.GotContactMethodEmailSaveTaskResult (Err (World.refused "not today"))) >> panel.shows [ "not today" ]
                    , App.shared (Shared.GotContactMethodEmailSaveTaskResult (Ok ( Nothing, withEmail ))) >> panel.shows [ "ada@example.test" ]
                    ]
    , test "verifying a phone number needs consent to texts first" <|
        \_ -> focused |> withUser (withPhone (method "tel:+19195550100")) |> panel.shows [ "Not Verified", "Grant SMS consent above to verify your phone number" ]
    , test "a code is sent and typed in" <|
        \_ ->
            let
                agreed : ContactMethod
                agreed =
                    let
                        phone : ContactMethod
                        phone =
                            method "tel:+19195550100"
                    in
                    { phone | consentState = CONTACTCONSENTGRANTED }
            in
            focused
                |> withUser (withPhone agreed)
                |> panel.clickText "Start Verification"
                |> Expect.all
                    [ panel.shows [ "Sending code…" ]
                    , App.shared (Shared.GotContactMethodStartPhoneVerificationTaskResult (Err (World.refused "not today"))) >> panel.shows [ "not today" ]
                    , App.shared (Shared.GotContactMethodStartPhoneVerificationTaskResult (Ok ( Nothing, agreed )))
                        >> send (ContactMethodPhoneVerificationCodeChanged "123456")
                        >> Expect.all
                            [ panel.sees [ Selector.attribute (Attributes.value "123456") ]
                            , App.shared (Shared.GotContactMethodVerifyPhoneCodeTaskResult (Err (World.refused "incorrect_code"))) >> panel.shows [ "That code isn't right" ]
                            , panel.clickText "Verify" >> App.shared (Shared.GotContactMethodVerifyPhoneCodeTaskResult (Ok ( Nothing, { agreed | verifiedAt = Just (World.timestamp 0) } ))) >> panel.shows [ "✓ Verified" ]
                            ]
                    ]
    , describe "agreeing to be contacted, and signing in that way, are kept once the server has them"
        (List.map
            (\( name, toggle, ( answered, refused ) ) ->
                test name <|
                    \_ ->
                        focused
                            |> withUser both
                            |> App.shared toggle
                            |> Expect.all
                                [ App.shared answered >> ticked 1
                                , App.shared refused >> Expect.all [ ticked 0, panel.shows [ "not today" ] ]
                                ]
            )
            [ ( "texts", Shared.ContactMethodPhoneConsentToggled, phoneAnswers (\phone -> { phone | consentState = CONTACTCONSENTGRANTED }) )
            , ( "emails", Shared.ContactMethodEmailConsentToggled, emailAnswers (\email -> { email | consentState = CONTACTCONSENTGRANTED }) )
            , ( "signing in by phone", Shared.ContactMethodPhoneSignInToggled, phoneAnswers (\phone -> { phone | useForSignIn = Just True }) )
            , ( "signing in by email", Shared.ContactMethodEmailSignInToggled, emailAnswers (\email -> { email | useForSignIn = Just True }) )
            ]
        )
    , test "each can be deleted, once asked" <|
        \_ ->
            focused
                |> withUser both
                |> Expect.all
                    [ panel.clickText "Delete Phone"
                        >> App.shared Shared.ConfirmDelete
                        >> App.shared (Shared.GotPhoneDeleteResult World.mainHost (Ok ( Nothing, { both | phone = Nothing } )))
                        >> Expect.all [ panel.hides [ "+19195550100" ], panel.shows [ "ada@example.test" ] ]
                    , panel.clickText "Delete Email"
                        >> App.shared Shared.ConfirmDelete
                        >> App.shared (Shared.GotEmailDeleteResult World.mainHost (Ok ( Nothing, { both | email = Nothing } )))
                        >> Expect.all [ panel.hides [ "ada@example.test" ], panel.shows [ "+19195550100" ] ]
                    ]
    ]


serverTests : List Test
serverTests =
    let
        recommending : ServerConfiguration -> ServerConfiguration
        recommending configuration =
            { configuration
                | federationInfo =
                    Just
                        { defaultFederationInfo
                            | servers = [ { host = "elm.test", configuredByDefault = Nothing, pinnedByDefault = Nothing } ]
                            , mastodonServers = [ { defaultMastodonServer | domain = "herd.test", appId = "app" } ]
                            , blueskyServers = [ { host = "sky.test", configuredByDefault = Nothing, pinnedByDefault = Nothing, logoUrl = Nothing } ]
                        }
            }

        hosts : App -> Result String (List String)
        hosts =
            App.state >> Result.map (.accounts >> .servers >> List.sortBy .sortOrder >> List.map .frontendHost)

        elm : Result Grpc.Error ( RellmConnection, ServerConfiguration )
        elm =
            Ok ( World.connection "elm.test", World.configuration "elm.test" )
    in
    [ test "one is added by its address" <|
        \_ ->
            opened Guest
                |> sendAll [ ShowAddAccountFormClicked, ServerChanged "elm.test", AddServerClicked ]
                |> Expect.all
                    [ send (GotNewServerResult elm) >> panel.shows [ "elm.test" ]
                    , send (GotNewServerResult (Err Grpc.NetworkError)) >> panel.sees [ Selector.class "auth-error" ]
                    ]
    , test "one is switched off, and posts from it with it" <|
        \_ ->
            opened Guest
                |> send (ToggleServerEnabled World.otherHost)
                |> App.state
                |> Result.map (.accounts >> AccountsPanel.enabledServers >> List.map .frontendHost)
                |> Expect.equal (Ok [ World.mainHost ])
    , test "one that can't be reached is kept, and can be tried again" <|
        \_ ->
            App.open Ada "/about"
                |> sendAll [ ToggleAccountsPanel, GotReconnectResult "gone.test" True True (Err Grpc.NetworkError) ]
                |> Expect.all
                    [ panel.shows [ "gone.test", "Disconnected", "Reconnect" ]
                    , sendAll [ ReconnectServerClicked "gone.test", GotReconnectResult "gone.test" True True (Ok ( World.connection "gone.test", World.configuration "gone.test" )) ] >> panel.hides [ "Disconnected" ]
                    ]
    , test "can be put in another order, after the one of this site" <|
        \_ ->
            reordered (AccountsPanel.combinedServerFeedItems >> List.map AccountsPanel.combinedServerFeedItemKey) MoveServerFeedItemRightClicked GotPreMoveServerFeedItemPositions
    , test "one with no account on it can be taken away, but never the one this page is from" <|
        \_ ->
            opened Guest
                |> Expect.all
                    [ sendAll [ RemoveServerClicked World.otherHost, FinishRemoveServer World.otherHost ] >> hosts >> Expect.equal (Ok [ World.mainHost ])
                    , panel.sees [ Selector.attribute (Attributes.title "Can't remove the server you're currently browsing from"), Selector.disabled True ]
                    ]
    , test "what the server recommends can be added" <|
        \_ ->
            configured Guest recommending
                |> send ToggleRecommendedServersExpanded
                |> send (GotRecommendedServerConfig "elm.test" elm)
                |> Expect.all
                    [ panel.sees [ Selector.attribute (Attributes.title "Add elm.test") ]
                    , sendAll [ RecommendedServerClicked "elm.test", GotRecommendedServerAddResult "elm.test" elm ] >> hosts >> Result.map (List.member "elm.test") >> Expect.equal (Ok True)
                    , send (RecommendedMastodonServerClicked "herd.test") >> panel.lacks [ Selector.attribute (Attributes.title "Add herd.test") ]
                    , send (AddBlueskyAppViewClicked "sky.test") >> panel.shows [ "sky.test" ]
                    ]
    , test "the site can be made to look like another, with a way back" <|
        \_ ->
            opened Guest
                |> send (MainServerSelected World.otherHost)
                |> Expect.all
                    [ button.sees [ Selector.class "host-mismatch-warning" ]
                    , send ResetMainFrontendHost >> button.lacks [ Selector.class "host-mismatch-warning" ]
                    ]
    ]


networkTests : List Test
networkTests =
    let
        form : App
        form =
            opened Ada |> send ShowAddAccountFormClicked

        popup : List ( String, Encode.Value ) -> Encode.Value
        popup fields =
            Encode.object (( "attempt", Encode.int 1 ) :: fields)

        connecting : App
        connecting =
            form |> sendAll [ AddAccountServerFormTypeSelected MastodonServerFormType, MastodonConnectClicked "masto.test" ]
    in
    [ test "a Bluesky account is connected with an App Password" <|
        \_ ->
            form
                |> send (AddAccountServerFormTypeSelected BlueskyAccountFormType)
                |> panel.type_ "bo.sky.test" (field "handle.bsky.social")
                |> panel.type_ "app-password" (field "App Password")
                |> send BlueskyConnectClicked
                |> Expect.all
                    [ sendAll
                        [ GotBlueskyConnectResult (Ok { handle = "bo.sky.test", accessToken = "a", refreshToken = "r", enabled = True, avatarUrl = Nothing, displayName = Nothing, sortOrder = 0, needsReauth = False, pdsHost = "pds.sky.test" })
                        , GotBlueskyProfileResult "bo.sky.test" (Ok { avatarUrl = Nothing, displayName = Just "Bo Peep" })
                        ]
                        >> panel.shows [ "⇄ Bo Peep", "@bo.sky.test" ]
                    , send (GotBlueskyConnectResult (Err (Http.BadStatus 401))) >> panel.shows [ "Bluesky returned an error (401)." ]
                    , send (GotBlueskyConnectResult (Err Http.NetworkError)) >> panel.shows [ "Couldn't reach Bluesky." ]
                    ]
    , test "only one Bluesky source is on at a time" <|
        \_ ->
            connected
                |> Expect.all
                    [ send (AddBlueskyAppViewClicked "api.bsky.app") >> App.state >> Result.map (.accounts >> .blueskyAccounts >> List.map .enabled) >> Expect.equal (Ok [ False ])
                    , sendAll [ AddBlueskyAppViewClicked "api.bsky.app", ToggleBlueskyAccountEnabled "ada.sky.test" ] >> App.state >> Result.map (.accounts >> .blueskyAppViews >> List.map .enabled) >> Expect.equal (Ok [ False ])
                    , sendAll [ AddBlueskyAppViewClicked "api.bsky.app", RemoveBlueskyAppViewClicked "api.bsky.app", FinishRemoveBlueskyAppView "api.bsky.app" ] >> App.state >> Result.map (.accounts >> .blueskyAppViews) >> Expect.equal (Ok [])
                    ]
    , test "a Bluesky sign-in that ended is offered again" <|
        \_ ->
            connected
                |> send (MarkBlueskyAccountNeedsReauth "ada.sky.test" "sky-refresh")
                |> Expect.all
                    [ panel.shows [ "Reconnect" ]
                    , panel.clickText "Reconnect" >> panel.sees [ Selector.attribute (Attributes.value "ada.sky.test") ]
                    ]
    , test "a Bluesky account is disconnected" <|
        \_ -> connected |> sendAll [ RemoveBlueskyAccountClicked "ada.sky.test", FinishRemoveBlueskyAccount "ada.sky.test" ] |> panel.hides [ "@ada.sky.test" ]
    , test "a Mastodon account is connected in a window of its own" <|
        \_ ->
            connecting
                |> Expect.all
                    [ sendAll
                        [ GotMastodonLoginResult (popup [ ( "ok", Encode.bool True ), ( "value", Encode.string "token" ), ( "clientId", Encode.string "app" ) ])
                        , GotMastodonVerifyCredentialsResult 1 { accessToken = "token", refreshToken = Nothing, clientId = "app" } (Ok { username = "bo", avatarUrl = Nothing })
                        ]
                        >> panel.shows [ "⇄ @bo", "masto.test" ]
                    , send (GotMastodonLoginResult (popup [ ( "ok", Encode.bool False ), ( "value", Encode.string "The window was closed" ) ])) >> panel.shows [ "The window was closed" ]
                    , send (GotMastodonCodeExchanged 1 "app" (Err (World.refused "mastodon_app_secret_missing"))) >> panel.shows [ "This server has no App Secret for masto.test." ]
                    , send (GotMastodonCodeExchanged 1 "app" (Err Grpc.NetworkError)) >> panel.shows [ "Couldn't reach this server to finish connecting to masto.test." ]
                    , send (GotMastodonVerifyCredentialsResult 1 { accessToken = "token", refreshToken = Nothing, clientId = "app" } (Err Http.NetworkError)) >> panel.shows [ "Signed in to masto.test, but couldn't read your account there." ]
                    ]
    , test "only the last window opened for Mastodon counts" <|
        \_ ->
            connecting
                |> send (MastodonConnectClicked "herd.test")
                |> send (GotMastodonLoginResult (popup [ ( "ok", Encode.bool False ), ( "value", Encode.string "The window was closed" ) ]))
                |> panel.hides [ "The window was closed" ]
    , test "a Mastodon window that was closed is no failure, an answer that makes no sense is" <|
        \_ ->
            connecting
                |> Expect.all
                    [ send (GotMastodonLoginResult (popup [ ( "ok", Encode.bool False ), ( "value", Encode.string "cancelled" ) ])) >> panel.hides [ "cancelled" ]
                    , send (GotMastodonLoginResult (popup [])) >> panel.shows [ "The sign-in window sent back something unexpected." ]
                    ]
    , describe "what this server can't do for a Mastodon sign-in is said in words"
        (List.map
            (\( code, words ) -> test code <| \_ -> connecting |> send (GotMastodonCodeExchanged 1 "app" (Err (World.refused code))) |> panel.shows [ words ])
            [ ( "mastodon_app_rejected", "masto.test refused this server's App ID or App Secret." )
            , ( "mastodon_server_not_configured", "This server isn't set up for sign-in from masto.test." )
            , ( "mastodon_code_rejected", "masto.test didn't accept the sign-in. Please try again." )
            , ( "too_many_mastodon_sign_ins", "Too many people are signing in right now." )
            , ( "anything else", "Couldn't finish connecting to masto.test." )
            ]
        )
    , test "an instance can be read without an account" <|
        \_ ->
            form
                |> send (AddAccountServerFormTypeSelected MastodonServerFormType)
                |> panel.type_ "herd.test" (field "mastodon.world")
                |> send BrowseMastodonInstanceClicked
                |> send (GotMastodonInstanceInfoResult "herd.test" (Ok { logoUrl = Nothing, displayName = Just "The Herd" }))
                |> Expect.all
                    [ panel.shows [ "The Herd", "herd.test", "⇄ Mastodon" ]
                    , sendAll [ RemoveBrowsedMastodonInstanceClicked "herd.test", FinishRemoveBrowsedMastodonInstance "herd.test" ] >> panel.hides [ "The Herd" ]
                    , send (ToggleBrowsedMastodonInstanceEnabled "herd.test") >> App.state >> Result.map (.accounts >> .browsedMastodonInstances >> List.map .enabled) >> Expect.equal (Ok [ False ])
                    ]
    ]


pushTests : List Test
pushTests =
    let
        keyed : App
        keyed =
            configured Ada (\configuration -> { configuration | webPushConfig = Just { defaultWebPushConfig | publicVapidKey = "vapid" } })
                |> send (AccountAvatarClicked (World.accountOf World.ada World.mainHost))

        ada : RellmAccount
        ada =
            World.accountOf World.ada World.mainHost

        subscribed : Encode.Value
        subscribed =
            Encode.object [ ( "accountId", Encode.string adaId ), ( "ok", Encode.bool True ), ( "endpoint", Encode.string "https://push.test/1" ), ( "p256dhKey", Encode.string "p" ), ( "authKey", Encode.string "a" ) ]

        on : App
        on =
            keyed
                |> sendAll
                    [ EnableNotificationsClicked ada
                    , PushSubscriptionPortReceived subscribed
                    , GotRegisterPushSubscriptionResult ada.refreshToken.token (Ok ( ada, { id = "1", endpoint = "https://push.test/1", createdAt = Nothing } ))
                    ]
    in
    [ test "are off until asked for" <|
        \_ -> keyed |> panel.shows [ "Push Notifications", "notifications are disabled" ]
    , test "need a server that can send them" <|
        \_ -> opened Ada |> panel.hides [ "Push Notifications" ]
    , test "are switched on, then off" <|
        \_ ->
            on
                |> Expect.all
                    [ panel.shows [ "notifications are enabled", "🔔" ]
                    , send (DisableNotificationsClicked ada) >> panel.shows [ "notifications are disabled" ]
                    ]
    , test "say why they couldn't be" <|
        \_ ->
            keyed
                |> Expect.all
                    [ sendAll [ EnableNotificationsClicked ada, PushSubscriptionPortReceived (Encode.object [ ( "accountId", Encode.string adaId ), ( "ok", Encode.bool False ), ( "error", Encode.string "Permission denied" ) ]) ] >> panel.shows [ "Permission denied" ]
                    , sendAll [ EnableNotificationsClicked ada, PushSubscriptionPortReceived subscribed, GotRegisterPushSubscriptionResult ada.refreshToken.token (Err (World.refused "not today")) ] >> panel.shows [ "not today" ]
                    ]
    , test "follow what another tab does" <|
        \_ ->
            keyed
                |> send (PushSubscriptionChangeReceived (Encode.object [ ( "accountId", Encode.string adaId ), ( "endpoint", Encode.string "https://push.test/1" ) ]))
                |> Expect.all
                    [ panel.shows [ "notifications are enabled" ]
                    , send (PushSubscriptionChangeReceived (Encode.object [ ( "accountId", Encode.string adaId ), ( "endpoint", Encode.null ) ])) >> panel.shows [ "notifications are disabled" ]
                    ]
    , test "are found on at the next visit" <|
        \_ ->
            keyed
                |> send (PushSubscriptionCheckReceived (Encode.object [ ( "endpoint", Encode.string "https://push.test/1" ), ( "publicKey", Encode.string "vapid" ), ( "p256dhKey", Encode.string "p" ), ( "authKey", Encode.string "a" ) ]))
                |> send (GotPushSubscriptionStatusResult "https://push.test/1" ada.refreshToken.token False (Ok ( ada, { registered = True } )))
                |> panel.shows [ "notifications are enabled" ]
    ]


settingsTests : List Test
settingsTests =
    [ test "preferences hold the default feed and what links embed" <|
        \_ -> opened Ada |> send (TabSelected TabUserPreferences) |> panel.shows [ "Default Posts Feed", "Recent Posts" ]
    , test "the default feed is the reader's choice" <|
        \_ ->
            opened Ada
                |> send (TabSelected TabUserPreferences)
                |> App.shared (Shared.UserPreferencesMsg (UserPreferences.SetPostsSort (Just DEFAULTPOSTSSORTPOPULAR)))
                |> panel.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "Popular" ] ]
    , test "each network's links can be left as plain links" <|
        \_ ->
            let
                row : String -> Bool -> List Selector
                row name on =
                    [ Selector.tag "label", Selector.containing [ Selector.text name ], Selector.containing [ Selector.tag "input", Selector.checked on ] ]
            in
            [ ( "Embed Facebook Links", UserPreferences.SetDisableFacebookEmbeds )
            , ( "Embed Instagram Links", UserPreferences.SetDisableInstagramEmbeds )
            , ( "Embed LinkedIn Links", UserPreferences.SetDisableLinkedInEmbeds )
            , ( "Embed Pinterest Links", UserPreferences.SetDisablePinterestEmbeds )
            , ( "Embed TikTok Links", UserPreferences.SetDisableTikTokEmbeds )
            , ( "Embed X (Twitter) Links", UserPreferences.SetDisableXEmbeds )
            , ( "Embed YouTube Links", UserPreferences.SetDisableYouTubeEmbeds )
            ]
                |> List.map
                    (\( name, disable ) ->
                        \_ ->
                            opened Ada
                                |> send (TabSelected TabUserPreferences)
                                |> Expect.all
                                    [ panel.sees (row name True)
                                    , App.shared (Shared.UserPreferencesMsg (disable True)) >> panel.sees (row name False)
                                    , App.shared (Shared.UserPreferencesMsg (disable True)) >> App.shared (Shared.UserPreferencesMsg (disable False)) >> panel.sees (row name True)
                                    ]
                    )
                |> (\checks -> Expect.all checks ())
    , test "the debug tab is an admin's" <|
        \_ ->
            Expect.all
                [ \_ -> opened Ada |> panel.lacks [ Selector.attribute (Attributes.title "Debug") ]
                , \_ -> opened Admin |> send (TabSelected TabDebug) |> panel.shows [ "Switch main server by tapping servers", "Sign into other hosts with username/password" ]
                ]
                ()
    , describe "a debug switch is for this visit"
        (List.map
            (\( name, msg, isOnNow ) ->
                test name <|
                    \_ ->
                        opened Admin
                            |> Expect.all
                                [ send (DebugTabMsg msg) >> App.state >> Result.map (.accounts >> .debugTab >> isOnNow) >> Expect.equal (Ok True)
                                , App.state >> Result.map (.accounts >> .debugTab >> isOnNow) >> Expect.equal (Ok False)
                                ]
            )
            [ ( "switching main server", DebugTab.ToggleAllowMainServerSwitch, .allowMainServerSwitch )
            , ( "passwords for other hosts", DebugTab.ToggleAllowUsernamePasswordForOtherHosts, .allowUsernamePasswordForOtherHosts )
            , ( "every event layout", DebugTab.ToggleShowAllEventLayouts, .showAllEventLayouts )
            , ( "posts of custom tabs", DebugTab.ToggleShowCustomNavPosts, .showCustomNavPosts )
            , ( "sensitive posts", DebugTab.ToggleShowSensitiveMediaPosts, .showSensitiveMediaPosts )
            ]
        )
    ]
