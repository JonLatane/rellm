module Pages.Auth.To.Key_ exposing (Model, Msg(..), Transfer(..), page)

{-| `/auth/to/:key`, where `:key` is `PUBLIC_KEY_URLSTRING@requestingHost` --
the sending side of the cross-server SSO hand-off (see
`Shared.FederatedAuth`): shows whoever's currently signed in on this app's own
`browsingHost` (`Shared.AccountsPanel.Model.browsingHost`), or -- if nobody
is -- lets them type in (or pick, via `usernameField`'s quick-fill buttons)
the username to sign in as. Either way, asks for their password (a fresh
Login RPC, not reusing any already-stored tokens) -- or, where the server offers it, for a one-time
code texted or emailed to a verified contact (the same two-phase `Login` as the
Accounts panel's, `ContactAuth`; the only way in for an account with no
password). The Login carries the `?code_challenge=` this page was opened with,
so what it answers is a one-time code, not tokens: that, and this server's name,
go back in a redirect to `https://requestingHost/auth/from/...`, and
`requestingHost`'s own page redeems it for the session. The receiving side is
`Pages.Auth.From.EncryptedAccountAuthTokens_`.

A site or app from before those codes sends no challenge, only a public key. It
gets what it always did: a fresh token pair (an `RellmAccountAuthTokens`)
encrypted to that key.

Optionally (`alsoSignInHere`), that same username/password is also used for a
_second_, independent Login RPC (see `GotLoginResult`/`GotLocalSignInResult`)
whose fresh token pair is fed into this browser's own `Shared.AccountsPanel`
-- so `requestingHost`'s session and this browser's own on `browsingHost`
are never the same one. A code
signs in only once, so a code sign-in only transfers and offers no such box.

**A native app can be the requesting side too** (`?app=1`): the app made the challenge (and key), and opened this page in the person's own browser --
never a web view inside the app, so the address is visible and the password manager matches the real host. The answer then isn't a redirect
to `/auth/from` (that page belongs to the web app, whose secret is in the browser) but a confirmation that waits for a tap -- iOS and Android
open a universal / app link only from one -- on a link to `https://requestingHost/auth/app/...`, which the app claims. The page is the
same otherwise, except that the checkbox starts off: signing in *here* too is the web app's side effect, not what an app asked for.
(`Pages.Auth.App.EncryptedAccountAuthTokens_` is what that link shows where the app isn't installed.)

-}

import Browser.Dom as Dom
import Browser.Navigation as Nav
import Dict
import Effect exposing (Effect)
import Gen.Params.Auth.To.Key_ exposing (Params)
import Grpc
import Html exposing (Html, a, button, div, form, h2, input, label, p, span, text)
import Html.Attributes exposing (attribute, checked, class, disabled, href, name, placeholder, spellcheck, target, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Json.Encode as Encode
import Page
import Ports
import Proto.Rellm exposing (ExpirableToken, RefreshTokenResponse)
import Proto.Rellm.LoginRequest.Request as LoginRequest
import Proto.Rellm.Rellm as Rellm
import Request
import Shared
import Shared.AccountsPanel as AccountsPanel exposing (FormStatus(..))
import Shared.AccountsPanel.ContactAuth as ContactAuth exposing (LoginMethod(..))
import Shared.AccountsPanel.ContactAuthView as ContactAuthView
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount, RellmAccountAuthTokens, Token)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.Conversions exposing (int64ToInt, timestampToPosix)
import Shared.FederatedAuth as FederatedAuth
import Task exposing (Task)
import Time
import UI
import UI.Classes exposing (classes, hostnameToCSSClass)
import Url
import View exposing (View)


page : Shared.Model -> Request.With Params -> Page.With Model Msg
page shared req =
    Page.advanced
        { init = init shared req
        , update = update shared
        , view = view shared req
        , subscriptions = subscriptions
        }



-- MODEL


type alias Model =
    { requestingHost : String

    -- How `requestingHost` wants its answer: a one-time code, or (an older one) encrypted tokens. `Nothing` if the link is malformed.
    , offer : Maybe FederatedAuth.Offer

    -- Only used/shown when nobody's currently signed in to `browsingHost` --
    -- see `usernameField`. Otherwise the signed-in account's own username is
    -- used instead (see `effectiveUsername`).
    , username : String
    , password : String

    -- Whether to also feed this page's own fresh Login RPC into this
    -- browser's `Shared.AccountsPanel`, signing (or re-signing) in locally on
    -- `browsingHost` -- see `GotLoginResult`/`GotLocalSignInResult`.
    , alsoSignInHere : Bool

    -- What is bound for `requestingHost`, held here between `GotLoginResult` and `GotLocalSignInResult` while
    -- `alsoSignInHere`'s second Login RPC is still in flight. `Nothing` the
    -- rest of the time -- including once that second RPC settles, at which
    -- point it's consumed to actually kick off the redirect.
    , pendingTransfer : Maybe Transfer
    , status : FormStatus

    -- The text message / email sign-in's fields and pending code (see `ContactAuth`), and the number of the latest code request:
    -- a reply to an older one (the method was changed, or the code step left) is dropped.
    , contactAuth : ContactAuth.State
    , codeRequestId : Int

    -- Whose sign-in was transferred, when it was by code: the server's answer names the account, not anything typed here.
    , codeSignInUsername : Maybe String

    -- The path the user was on when they
    -- clicked "Sign in from <server>" (see `UI.signInFromButton`) -- passed
    -- through unchanged into the redirect back to `requestingHost` (see
    -- `handOff`) so `Pages.Auth.From.EncryptedAccountAuthTokens_` can send them
    -- back where they started instead of just the home page.
    , startPath : Maybe String

    -- `?app=1`: a native app started this sign-in (see the module doc).
    , viaApp : Bool

    -- Set (for `viaApp` only) once the answer is ready: the `/auth/app/...` link the confirmation's button opens.
    , appReturnUrl : Maybe String
    }


{-| What a login for `requestingHost` yielded: a payload ready to go back, or tokens that have yet to be encrypted.
-}
type Transfer
    = CodeTransfer String
    | TokensTransfer FederatedAuth.PublicKey RellmAccountAuthTokens


type Msg
    = UsernameChanged String
    | PasswordChanged String
    | UsernameButtonClicked String
    | AlsoSignInHereToggled
    | SignInClicked
    | GotLoginResult (Result Grpc.Error (Maybe Transfer))
    | GotLocalSignInResult (Result Grpc.Error (Maybe RellmAccount))
    | GotEncryptResult Encode.Value
      -- `ContactAuthView`'s widgets speak `AccountsPanel.Msg`; this page handles those itself, against its own `contactAuth`.
    | ContactFormMsg AccountsPanel.Msg
    | GotCodeLoginResult Int (Result Grpc.Error RefreshTokenResponse)
    | SharedMsg Shared.Msg


{-| The `key` param is `PUBLIC_KEY_URLSTRING@requestingHost` -- always both parts,
unlike `Components.PostCard.parsePostRouteId`'s `id[@host]`, since this route
has no "current server" to fall back to.
-}
init : Shared.Model -> Request.With Params -> ( Model, Effect Msg )
init shared req =
    let
        ( keyString, requestingHost ) =
            case String.split "@" req.params.key of
                [ key, host ] ->
                    ( key, host )

                _ ->
                    ( "", "" )

        browsingHost : String
        browsingHost =
            shared.accounts.browsingHost

        viaApp : Bool
        viaApp =
            Dict.get "app" req.query == Just "1"

        -- Pre-filled only when there's exactly one candidate to guess --
        -- see `usernameField`'s quick-fill buttons for the ambiguous case.
        defaultUsername : String
        defaultUsername =
            case RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts browsingHost of
                Just _ ->
                    ""

                Nothing ->
                    case List.filter (\a -> a.server == browsingHost) shared.accounts.accounts of
                        [ onlyAccount ] ->
                            onlyAccount.username

                        _ ->
                            ""
    in
    ( { requestingHost = requestingHost
      , offer = FederatedAuth.offerFromLink { key = keyString, codeChallenge = Dict.get "code_challenge" req.query }
      , username = defaultUsername
      , password = ""
      , alsoSignInHere = not viaApp
      , pendingTransfer = Nothing
      , status = Idle
      , contactAuth = ContactAuth.initial
      , codeRequestId = 0
      , codeSignInUsername = Nothing
      , startPath = Dict.get "start_path" req.query
      , viaApp = viaApp
      , appReturnUrl = Nothing
      }
    , Effect.none
    )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Ports.federatedAuthEncrypted GotEncryptResult

        -- The resend and expiry countdowns, only while a code is awaited.
        , if model.contactAuth.loginChallenge == Nothing then
            Sub.none

          else
            Time.every 1000 (ContactAuth.Tick >> AccountsPanel.ContactAuthMsg >> ContactFormMsg)
        ]



-- UPDATE


update : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
update shared msg model =
    case msg of
        UsernameChanged username ->
            ( { model | username = username }, Effect.none )

        PasswordChanged password ->
            ( { model | password = password }, Effect.none )

        UsernameButtonClicked username ->
            ( { model | username = username }, Effect.none )

        AlsoSignInHereToggled ->
            ( { model | alsoSignInHere = not model.alsoSignInHere }, Effect.none )

        SignInClicked ->
            if selectedMethod shared model /= PasswordMethod && model.status == Submitting then
                -- A second redemption would drop the reply to the first, which has used up the code.
                ( model, Effect.none )

            else if selectedMethod shared model /= PasswordMethod then
                case model.contactAuth.loginChallenge of
                    Nothing ->
                        if ContactAuth.loginContactInvalid model.contactAuth then
                            ( model, Effect.none )

                        else
                            sendCodeLogin shared False model

                    Just _ ->
                        if ContactAuth.codeIsComplete model.contactAuth.code then
                            sendCodeLogin shared True model

                        else
                            ( model, Effect.none )

            else
            let
                browsingHost : String
                browsingHost =
                    shared.accounts.browsingHost
            in
            case ( RellmServers.rellmServerForHost shared.accounts.servers browsingHost |> Maybe.andThen ifConnected, model.offer ) of
                ( Just server, Just offer ) ->
                    if blockedUnsecureLocalhost shared model then
                        ( { model | status = Errored unsecureLocalhostBlockedMessage }, Effect.none )

                    else
                        ( { model | status = Submitting }
                        , loginTask server (codeChallengeOf offer) (effectiveUsername shared model) model.password
                            |> Task.map (transferFromLogin (payloadServer shared model offer) offer)
                            |> Task.attempt GotLoginResult
                            |> Effect.fromCmd
                        )

                _ ->
                    ( { model | status = Errored ("You need to be signed in on " ++ browsingHost ++ " to do that.") }
                    , Effect.none
                    )

        GotLoginResult (Ok (Just transfer)) ->
            if model.alsoSignInHere then
                let
                    browsingHost : String
                    browsingHost =
                        shared.accounts.browsingHost
                in
                case RellmServers.rellmServerForHost shared.accounts.servers browsingHost |> Maybe.andThen ifConnected of
                    Just server ->
                        ( { model | pendingTransfer = Just transfer }
                        , loginTask server Nothing (effectiveUsername shared model) model.password
                            |> Task.map (accountFromLogin browsingHost)
                            |> Task.attempt GotLocalSignInResult
                            |> Effect.fromCmd
                        )

                    Nothing ->
                        sendTransfer transfer model

            else
                sendTransfer transfer model

        GotLoginResult (Ok Nothing) ->
            ( { model | status = Errored "Server response was missing user/token data." }, Effect.none )

        GotLoginResult (Err err) ->
            ( { model | status = Errored (AccountsPanel.grpcErrorToString err) }, Effect.none )

        GotLocalSignInResult (Ok (Just localAccount)) ->
            case model.pendingTransfer of
                Just transfer ->
                    -- Writes `localAccount`'s tokens into `Shared.AccountsPanel` (and
                    -- has it kick off `persist`, via `FederatedAccountReceived`) before
                    -- the batched transfer below ever navigates away --
                    -- `Main.elm`'s `Effect.partitionShared` applies a page's forwarded
                    -- `Shared.Msg`s synchronously, in this very update cycle.
                    sendTransfer transfer { model | pendingTransfer = Nothing }
                        |> Tuple.mapSecond
                            (\send ->
                                Effect.batch
                                    [ Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.FederatedAccountReceived localAccount))
                                    , send
                                    ]
                            )

                Nothing ->
                    ( model, Effect.none )

        GotLocalSignInResult (Ok Nothing) ->
            ( { model | status = Errored "Server response was missing user/token data.", pendingTransfer = Nothing }
            , Effect.none
            )

        GotLocalSignInResult (Err err) ->
            ( { model | status = Errored (AccountsPanel.grpcErrorToString err), pendingTransfer = Nothing }
            , Effect.none
            )

        GotEncryptResult value ->
            case FederatedAuth.encryptResult value of
                Ok ciphertext ->
                    handOff ciphertext model

                Err err ->
                    ( { model | status = Errored err }, Effect.none )

        ContactFormMsg (AccountsPanel.ContactAuthMsg contactMsg) ->
            if ContactAuth.resetsForm contactMsg && model.status == Submitting then
                -- No backing out mid-request: a code being redeemed, or a hand-off under way, still signs in.
                ( model, Effect.none )

            else
                let
                    updated : Model
                    updated =
                        { model | contactAuth = ContactAuth.update contactMsg model.contactAuth }
                in
                if ContactAuth.resetsForm contactMsg then
                    -- Another method, or back from the code step: replies to earlier requests no longer apply.
                    ( { updated | codeRequestId = model.codeRequestId + 1, status = Idle }, Effect.none )

                else
                    ( updated, Effect.none )

        ContactFormMsg AccountsPanel.SendLoginCodeClicked ->
            -- The first request, and "Resend code".
            if model.status == Submitting then
                ( model, Effect.none )

            else
                sendCodeLogin shared False model

        ContactFormMsg AccountsPanel.SubmitLoginCodeClicked ->
            update shared SignInClicked model

        ContactFormMsg _ ->
            ( model, Effect.none )

        GotCodeLoginResult requestId result ->
            if not (ContactAuth.replyIsCurrent { currentId = model.codeRequestId, replyId = requestId, submitting = model.status == Submitting }) then
                ( model, Effect.none )

            else
                case result of
                    Err err ->
                        ( { model | status = Errored (AccountsPanel.authErrorToString err) }, Effect.none )

                    Ok resp ->
                        case ( model.offer |> Maybe.andThen (\offer -> transferFromLogin (payloadServer shared model offer) offer resp), resp.user, resp.verificationChallenge ) of
                            ( Just transfer, Just user, _ ) ->
                                sendTransfer transfer { model | codeSignInUsername = Just user.username }

                            ( _, _, Just challenge ) ->
                                let
                                    state : ContactAuth.State
                                    state =
                                        model.contactAuth
                                in
                                ( { model
                                    | status = Idle
                                    , contactAuth = { state | code = "", loginChallenge = Just (ContactAuth.challengeFromProto challenge) }
                                  }
                                , Effect.fromCmd
                                    (Cmd.batch
                                        [ Task.perform (ContactAuth.Tick >> AccountsPanel.ContactAuthMsg >> ContactFormMsg) Time.now
                                        , Task.attempt (\_ -> ContactFormMsg AccountsPanel.NoOp) (Dom.focus AccountsPanel.verificationCodeInputId)
                                        ]
                                    )
                                )

                            _ ->
                                ( { model | status = Errored "Server response was missing user/token data." }, Effect.none )

        SharedMsg subMsg ->
            ( model, Effect.fromShared subMsg )


{-| The text message / email `Login`, on this page's own server: without the code to have one sent, with it to sign in.
-}
sendCodeLogin : Shared.Model -> Bool -> Model -> ( Model, Effect Msg )
sendCodeLogin shared withCode model =
    if blockedUnsecureLocalhost shared model then
        ( { model | status = Errored unsecureLocalhostBlockedMessage }, Effect.none )

    else
        case
            ( RellmServers.rellmServerForHost shared.accounts.servers shared.accounts.browsingHost
                |> Maybe.andThen ifConnected
                |> Maybe.andThen RellmServers.connectionOf
            , model.offer
            , AccountsPanel.contactLoginRequest model.contactAuth
                (if withCode then
                    Just model.contactAuth.code

                 else
                    Nothing
                )
            )
        of
            ( Just connection, Just offer, Just body ) ->
                ( { model | status = Submitting, codeRequestId = model.codeRequestId + 1 }
                , Grpc.new Rellm.login { request = Just body, codeChallenge = codeChallengeOf offer }
                    |> Grpc.setHost (RellmServers.connectionUrl connection)
                    -- The code step can't be left mid-request, so a request nothing answers has to end.
                    |> Grpc.setTimeout 30000
                    |> Grpc.toTask
                    |> Task.attempt (GotCodeLoginResult (model.codeRequestId + 1))
                    |> Effect.fromCmd
                )

            _ ->
                ( { model | status = Errored ("Couldn't reach " ++ shared.accounts.browsingHost ++ ".") }, Effect.none )


{-| The ways this page's own server offers to sign in (password alone until its configuration is known).
-}
offeredMethods : Shared.Model -> List LoginMethod
offeredMethods shared =
    RellmServers.rellmServerForHost shared.accounts.servers shared.accounts.browsingHost
        |> Maybe.map (RellmServers.configurationOf >> ContactAuth.loginMethods)
        |> Maybe.withDefault [ PasswordMethod ]


selectedMethod : Shared.Model -> Model -> LoginMethod
selectedMethod shared model =
    if List.member model.contactAuth.method (offeredMethods shared) then
        model.contactAuth.method

    else
        PasswordMethod


{-| `https://host` (plaintext `http://` only for a `localhost` requesting host, see `blockedUnsecureLocalhost`).
-}
originOf : String -> String
originOf host =
    (if RellmServers.isLocalhost host then
        "http://"

     else
        "https://"
    )
        ++ host


{-| Whether `model.requestingHost` is `localhost` (which gets a plaintext `http://` redirect -- see
`originOf`) while `browsingHost`'s server hasn't opted in via
`FederationInfo.unsecure_localhost_federated_auth_enabled`. Frontend-only guard.
-}
blockedUnsecureLocalhost : Shared.Model -> Model -> Bool
blockedUnsecureLocalhost shared model =
    RellmServers.isLocalhost model.requestingHost
        && not
            (RellmServers.rellmServerForHost shared.accounts.servers shared.accounts.browsingHost
                |> Maybe.map (RellmServers.configurationOf >> RellmServers.unsecureLocalhostAuthEnabled)
                |> Maybe.withDefault False
            )


unsecureLocalhostBlockedMessage : String
unsecureLocalhostBlockedMessage =
    "This server hasn't enabled sign-in to unsecure localhost, so it can't send your sign-in to http://localhost."


loginTask : RellmServer -> Maybe String -> String -> String -> Task Grpc.Error RefreshTokenResponse
loginTask server codeChallenge username password =
    case RellmServers.connectionOf server of
        -- Both call sites only ever pass a `server` that just passed `ifConnected`
        -- -- unreachable in practice.
        Nothing ->
            Task.fail Grpc.NetworkError

        Just connection ->
            Grpc.new Rellm.login
                { request =
                    Just
                        (LoginRequest.UsernamePassword
                            { username = username
                            , password = password
                            , expiresAt = Nothing
                            , deviceName = Nothing
                            , userId = Nothing
                            }
                        )
                , codeChallenge = codeChallenge
                }
                |> Grpc.setHost (RellmServers.connectionUrl connection)
                |> Grpc.toTask


codeChallengeOf : FederatedAuth.Offer -> Maybe String
codeChallengeOf offer =
    case offer of
        FederatedAuth.OfferCode challenge ->
            Just (FederatedAuth.codeChallengeToString challenge)

        FederatedAuth.OfferKey _ ->
            Nothing


{-| What to send `requestingHost`, from the `Login` made for it. `Nothing` if the response lacks it -- which, for a code, includes a server
too old to know of them (mid-rollout, say) answering with tokens: they were not asked for, and aren't sent.
-}
transferFromLogin : String -> FederatedAuth.Offer -> RefreshTokenResponse -> Maybe Transfer
transferFromLogin server offer resp =
    case offer of
        FederatedAuth.OfferCode _ ->
            resp.signInCode |> Maybe.map (\{ code } -> CodeTransfer (FederatedAuth.codePayload { code = code, server = server }))

        FederatedAuth.OfferKey publicKey ->
            accountAuthTokensFromLogin server resp |> Maybe.map (TokensTransfer publicKey)


{-| Hands the transfer over: at once, or for tokens once `GotEncryptResult` has them encrypted.
-}
sendTransfer : Transfer -> Model -> ( Model, Effect Msg )
sendTransfer transfer model =
    case transfer of
        CodeTransfer payload ->
            handOff payload model

        TokensTransfer publicKey tokens ->
            ( model
            , FederatedAuth.encrypt publicKey (Encode.encode 0 (RellmAccounts.encodeRellmAccountAuthTokens tokens))
                |> Effect.fromCmd
            )


{-| Goes back to `requestingHost` with `payload`.
-}
handOff : String -> Model -> ( Model, Effect Msg )
handOff payload model =
    if model.viaApp then
        -- Not a redirect: iOS and Android open an app from a link only when it is tapped (see the module doc).
        ( { model | appReturnUrl = Just (originOf model.requestingHost ++ "/auth/app/" ++ payload), status = Idle }
        , Effect.none
        )

    else
        ( model
        , Nav.load
            (originOf model.requestingHost
                ++ "/auth/from/"
                ++ payload
                ++ (case model.startPath of
                        Just startPath ->
                            "?start_path=" ++ Url.percentEncode startPath

                        Nothing ->
                            ""
                   )
            )
            |> Effect.fromCmd
        )



-- VIEW


view : Shared.Model -> Request.With Params -> Model -> View Msg
view shared req model =
    { title = UI.pageTitle shared [ "Sign in" ]
    , body =
        UI.layout shared
            req.route
            SharedMsg
            [ signInView shared model ]
    }


signInView : Shared.Model -> Model -> Html Msg
signInView shared model =
    case ( model.offer, String.isEmpty model.requestingHost ) of
        ( Nothing, _ ) ->
            div [ class "auth-to-page" ] [ p [] [ text "This sign-in link is malformed." ] ]

        ( _, True ) ->
            div [ class "auth-to-page" ] [ p [] [ text "This sign-in link is malformed." ] ]

        ( Just _, False ) ->
            case model.appReturnUrl of
                Just returnUrl ->
                    appReturnView shared model returnUrl

                Nothing ->
                    signInFormView shared model


{-| The sign-in form itself (see `signInView`, which shows `appReturnView` instead once a native app's answer is ready).
-}
signInFormView : Shared.Model -> Model -> Html Msg
signInFormView shared model =
    let
        method : LoginMethod
        method =
            selectedMethod shared model

        methods : List LoginMethod
        methods =
            offeredMethods shared
    in
    -- A real `<form>` (rather than `div`), with a real `submit` button
            -- (rather than `onClick` + `type_ "button"`) and matching
            -- `autocomplete`s on the fields below -- so Safari/Chrome/password
            -- managers recognize this as a login form worth offering to
            -- fill/save, and Enter in either field submits it. `onSubmit`
            -- alone (not a button `onClick`) is what fires `SignInClicked`,
            -- so a native submit (Enter key or clicking the button) can never
            -- double-fire it.
            form [ class "auth-to-page", onSubmit SignInClicked ]
                [ h2 []
                    [ text
                        (if model.viaApp then
                            "The " ++ model.requestingHost ++ " app is asking to sign in"

                         else
                            model.requestingHost ++ " is asking to sign in"
                        )
                    ]
                , if List.length methods > 1 && model.contactAuth.loginChallenge == Nothing then
                    ContactAuthView.loginMethodChooser ContactFormMsg methods method (model.status == Submitting)

                  else
                    text ""
                , div [ class "auth-to-fields" ]
                    (if method == PasswordMethod then
                        passwordViews shared model

                     else
                        codeViews shared model method
                    )
                , if RellmServers.isLocalhost model.requestingHost then
                    if blockedUnsecureLocalhost shared model then
                        div [ class "auth-error" ] [ text unsecureLocalhostBlockedMessage ]

                    else
                        div [ class "auth-error" ] [ text "Warning: you're signing in to an unsecure (http) localhost. Only do this for local development." ]

                  else
                    text ""
                , case model.status of
                    Errored err ->
                        div [ class "auth-error" ] [ text err ]

                    _ ->
                        text ""
                ]


signInButton : Shared.Model -> Model -> Bool -> String -> Html Msg
signInButton shared model unready label_ =
    button
        [ disabled (unready || blockedUnsecureLocalhost shared model)
        , classes [ hostnameToCSSClass model.requestingHost, "background-color-primary", "auth-to-signin-button" ]
        ]
        [ text label_ ]


passwordViews : Shared.Model -> Model -> List (Html Msg)
passwordViews shared model =
    let
        browsingHost : String
        browsingHost =
            shared.accounts.browsingHost

        accountsOnHost : List RellmAccount
        accountsOnHost =
            List.filter (\a -> a.server == browsingHost) shared.accounts.accounts

        username : String
        username =
            effectiveUsername shared model

        submitting : Bool
        submitting =
            model.status == Submitting
    in
    [ case RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts browsingHost of
        Just account ->
            currentAccountBadge shared account

        Nothing ->
            usernameField shared model accountsOnHost submitting
    , input
        [ type_ "password"
        , name "current-password"

        -- "current-password", not "new-password": this page never
        -- creates an account, only signs into one that already
        -- exists -- see `UI.elm`'s identical choice for its own
        -- password field.
        , attribute "autocomplete" "current-password"
        , placeholder "Password"
        , value model.password
        , onInput PasswordChanged
        , disabled submitting
        ]
        []
    , alsoSignInCheckbox model.alsoSignInHere (accountsOnHost |> List.filter (\a -> a.username == username) |> List.head) submitting
    , signInButton shared model (submitting || String.isEmpty model.password || String.isEmpty username) ("Sign in on " ++ model.requestingHost)
    ]


{-| A text message or email sign-in: the phone/email and consent, then the code sent there.
-}
codeViews : Shared.Model -> Model -> LoginMethod -> List (Html Msg)
codeViews shared model method =
    let
        submitting : Bool
        submitting =
            model.status == Submitting
    in
    case model.contactAuth.loginChallenge of
        Nothing ->
            [ ContactAuthView.contactField ContactFormMsg
                method
                model.contactAuth.contact
                submitting
                (if ContactAuth.loginContactInvalid model.contactAuth then
                    AccountsPanel.NoOp

                 else
                    AccountsPanel.SendLoginCodeClicked
                )
            , ContactAuthView.loginConsentCheckbox ContactFormMsg method model.contactAuth.loginConsent submitting
            , signInButton shared model (submitting || ContactAuth.loginContactInvalid model.contactAuth) "Send code"
            ]

        Just challenge ->
            [ ContactAuthView.codeStep ContactFormMsg
                { challenge = challenge
                , now = model.contactAuth.now
                , fields =
                    [ { id = AccountsPanel.verificationCodeInputId
                      , placeholder = "6-digit code"
                      , value = model.contactAuth.code
                      , onChange = ContactAuth.CodeChanged
                      }
                    ]
                , submitMsg = AccountsPanel.SubmitLoginCodeClicked
                , resendMsg = AccountsPanel.SendLoginCodeClicked
                , disabled = submitting
                }
            , signInButton shared model (submitting || not (ContactAuth.codeIsComplete model.contactAuth.code)) ("Sign in on " ++ model.requestingHost)
            , button
                [ type_ "button"
                , class "contact-code-resend auth-to-code-back"
                , disabled submitting
                , onClick (ContactFormMsg (AccountsPanel.ContactAuthMsg ContactAuth.LoginChallengeDismissed))
                ]
                [ text
                    (if method == SmsMethod then
                        "Use a different number"

                     else
                        "Use a different email"
                    )
                ]
            ]


{-| What a native app's sign-in ends with (see the module doc): a confirmation, and a link the person taps to hand the answer to the app.
It is a plain link with `target`, which Elm's own link handling leaves alone, so the browser itself opens it -- as a universal / app link
where the app is installed, and as `Pages.Auth.App.EncryptedAccountAuthTokens_` where it isn't.
-}
appReturnView : Shared.Model -> Model -> String -> Html Msg
appReturnView shared model returnUrl =
    let
        sameHostAsApp : Bool
        sameHostAsApp =
            String.toLower (RellmServers.returnHost shared.accounts.browsingHost shared.accounts.browsingPort) == String.toLower model.requestingHost
    in
    div [ class "auth-to-page" ]
        ([ h2 [] [ text "You're signed in" ]
         , p [] [ text ("as " ++ Maybe.withDefault (effectiveUsername shared model) model.codeSignInUsername ++ " on " ++ shared.accounts.browsingHost ++ ".") ]
         ]
            ++ (if sameHostAsApp then
                    -- Safari (and Chrome) keep a tap on a link to the page's *own* host in the browser, so a universal / app link
                    -- here would just load the fallback page. The app doesn't offer this sign-in for its own server (its own form
                    -- gets the saved login from the password manager); this is for a link made by hand.
                    [ p [ class "auth-from-greeting" ]
                        [ text ("This is the " ++ model.requestingHost ++ " app's own server, so a link from this page can't open the app. Go back to the app and sign in there: your password manager offers this login in the app's own sign-in form.") ]
                    ]

                else
                    [ a
                        [ href returnUrl
                        , target "_self"
                        , classes [ hostnameToCSSClass model.requestingHost, "background-color-primary", "auth-to-signin-button", "auth-to-open-app-button" ]
                        ]
                        [ text ("Open the " ++ model.requestingHost ++ " app") ]
                    , p [ class "auth-from-greeting" ]
                        [ text "Tap the button to finish signing in there. You can close this tab afterwards. If the app doesn't open, make sure it is installed and up to date." ]
                    ]
               )
        )


currentAccountBadge : Shared.Model -> RellmAccount -> Html Msg
currentAccountBadge shared account =
    let
        avatarUrl : Maybe String
        avatarUrl =
            RellmAccounts.rellmAccountAvatarUrl shared.accounts.servers account

        nameAndHost : String
        nameAndHost =
            account.username
                ++ (if String.isEmpty (String.trim account.realName) then
                        ""

                    else
                        " | " ++ account.realName
                   )
                ++ " from "
                ++ account.server
    in
    div [ class "auth-to-account" ]
        [ span [ class "auth-from-greeting" ] [ text "Sign in as" ]
        , UI.imageOrInitial [ "auth-from-avatar" ] account.username avatarUrl
        , span [ class "auth-from-name" ] [ text nameAndHost ]
        , span [ class "auth-from-greeting" ] [ text "?" ]
        ]


{-| Shown in place of `currentAccountBadge` when nobody's currently signed in
to `browsingHost` -- a plain username input, plus one quick-fill button per
account already known for that host (signed out, or needing a password), so
picking a previously-used username doesn't require retyping it. The
single-candidate auto-fill happens once, in `init`.
-}
usernameField : Shared.Model -> Model -> List RellmAccount -> Bool -> Html Msg
usernameField shared model accountsOnHost submitting =
    div [ class "auth-to-username-section" ]
        (input
            [ type_ "text"
            , name "username"
            , attribute "autocomplete" "username"
            , attribute "autocapitalize" "none"
            , attribute "autocorrect" "off"
            , spellcheck False
            , placeholder ("Username on " ++ shared.accounts.browsingHost)
            , value model.username
            , onInput UsernameChanged
            , disabled submitting
            ]
            []
            :: (if List.isEmpty accountsOnHost then
                    []

                else
                    [ div [ class "auth-to-username-buttons" ]
                        (List.map (usernameButton shared submitting) accountsOnHost)
                    ]
               )
        )


usernameButton : Shared.Model -> Bool -> RellmAccount -> Html Msg
usernameButton shared submitting account =
    button
        [ type_ "button"
        , class "auth-to-username-button"
        , onClick (UsernameButtonClicked account.username)
        , disabled submitting
        ]
        [ UI.imageOrInitial [ "auth-to-username-button-avatar" ] account.username (RellmAccounts.rellmAccountAvatarUrl shared.accounts.servers account)
        , span [] [ text account.username ]
        ]


{-| Below the password field -- lets a fresh Login also be written into
`Shared.AccountsPanel` for `browsingHost` (see `GotLoginResult`), rather than
only ever being used for the `requestingHost` transfer. Its label reflects
whether `accountForUsername` (the current username's existing RellmAccount here,
if any) already exists, since checking it either creates a brand new
sign-in or just refreshes/re-enables that existing one.
-}
alsoSignInCheckbox : Bool -> Maybe RellmAccount -> Bool -> Html Msg
alsoSignInCheckbox isChecked accountForUsername submitting =
    label [ class "auth-to-also-sign-in" ]
        [ input
            [ type_ "checkbox"
            , checked isChecked
            , onClick AlsoSignInHereToggled
            , disabled submitting
            ]
            []
        , text
            (case accountForUsername of
                Nothing ->
                    "Also sign in here"

                Just _ ->
                    "Sign back in here"
            )
        ]


{-| The username this page's Login RPC(s) actually authenticate as: the
signed-in account's own, if `browsingHost` has one, otherwise whatever's
typed into `usernameField`. Shared between `signInView` (for the submit
button's disabled state) and `update` (for the RPC(s) themselves) so the two
never disagree.
-}
effectiveUsername : Shared.Model -> Model -> String
effectiveUsername shared model =
    case RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts shared.accounts.browsingHost of
        Just account ->
            account.username

        Nothing ->
            model.username


{-| `Just server` only while actually connected (see `RellmServer.connected`)
-- `loginTask` needs a live connection, so a known-but-disconnected server
(`serverForHost` matches those too) counts the same as not being signed in.
-}
ifConnected : RellmServer -> Maybe RellmServer
ifConnected server =
    if server.connected == Nothing then
        Nothing

    else
        Just server


{-| The `server` a transfer payload names: with a code, this page's own `host[:port]`, since whoever asked gives its secret only to the very address it
asked. So with tokens for a native app; a site from before the codes has always been sent the bare host.
-}
payloadServer : Shared.Model -> Model -> FederatedAuth.Offer -> String
payloadServer shared model offer =
    if model.viaApp || codeChallengeOf offer /= Nothing then
        RellmServers.returnHost shared.accounts.browsingHost shared.accounts.browsingPort

    else
        shared.accounts.browsingHost


{-| The transfer payload's own construction from a fresh `Login` response -- just `server` plus the
fresh token pair (see `RellmAccountAuthTokens`'s own doc), unlike `accountFromLogin`'s full `RellmAccount`
below (used only for this same page's own, separate "sign back in here" local login). `Nothing` if
the response is missing token data (an `update` branch above turns that into the same `Errored`
state `GotAuthResult` would).
-}
accountAuthTokensFromLogin : String -> RefreshTokenResponse -> Maybe RellmAccountAuthTokens
accountAuthTokensFromLogin server resp =
    case ( resp.refreshToken, resp.accessToken ) of
        ( Just refreshToken, Just accessToken ) ->
            Just
                { server = server
                , refreshToken = tokenFromExpirable refreshToken
                , accessToken = tokenFromExpirable accessToken
                }

        _ ->
            Nothing


{-| Mirrors `Shared.AccountsPanel.sendUpdate`'s `GotAuthResult` account
construction -- used for this page's own "sign back in here" local login
(`GotLocalSignInResult`), which needs a full `RellmAccount`, unlike the transfer
payload itself (see `accountAuthTokensFromLogin`). `Nothing` if the response
is missing user/token data (an `update` branch above turns that into the same
`Errored` state `GotAuthResult` would).
-}
accountFromLogin : String -> RefreshTokenResponse -> Maybe RellmAccount
accountFromLogin server resp =
    case ( resp.user, resp.refreshToken, resp.accessToken ) of
        ( Just user, Just refreshToken, Just accessToken ) ->
            Just
                { server = server
                , userId = user.id
                , username = user.username
                , refreshToken = tokenFromExpirable refreshToken
                , accessToken = tokenFromExpirable accessToken
                , enabled = True
                , avatarMediaId = Maybe.map .id user.avatar
                , permissions = user.permissions
                , realName = user.realName
                , needsPassword = False

                -- Reassigned by `AccountsPanel.FederatedAccountReceived` itself (see that
                -- handler's own comment) -- meaningless here either way.
                , sortOrder = 0
                , syncDestinations = user.syncDestinations
                , syncSources = user.syncSources
                , aiModels = user.aiModels
                , marketSubscriptions = user.marketSubscriptions
                , mediaStorageBytesUsed = int64ToInt user.mediaStorageBytesUsed
                , mediaStorageLimitBytes = Maybe.map int64ToInt user.mediaStorageLimitBytes
                , phone = user.phone
                , email = user.email
                , hasPassword = user.hasPassword
                }

        _ ->
            Nothing


tokenFromExpirable : ExpirableToken -> Token
tokenFromExpirable expirable =
    { token = expirable.token
    , expiresAt = Maybe.map timestampToPosix expirable.expiresAt
    }
