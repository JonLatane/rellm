module Pages.Auth.From.EncryptedAccountAuthTokens_ exposing (Model, Msg(..), page)

{-| `/auth/from/:payload` -- the receiving side of the cross-server SSO hand-off (see `Shared.FederatedAuth`), whose sending side is
`Pages.Auth.To.Key_`. The payload holds a one-time code and the server it is from: if that is the server this browser was sent
to, the code is traded there for a session (`RedeemSignInCode`), with the secret only this origin has. The account is added straight to
`Shared.AccountsPanel` and the user sent on -- no confirmation step: a code someone else asked for was issued for another secret, so
it signs in to nothing here. `Shared.AccountsPanel`'s own `federatedSignInNotice` (see `UI.elm`'s
`federatedSignInNoticeView`) is what tells the user it happened.

From a server that predates those codes the payload is an `RellmAccountAuthTokens` (a server hostname plus a fresh `refreshToken`/
`accessToken` pair) encrypted to this origin's own one-time key, which `GetCurrentUser` hydrates; decrypting it is then the
check.

-}

import Browser.Navigation as Nav
import Dict
import Effect exposing (Effect)
import Gen.Params.Auth.From.EncryptedAccountAuthTokens_ exposing (Params)
import Grpc
import Html exposing (Html, div, p, text)
import Html.Attributes exposing (class)
import Json.Decode as Decode
import Json.Encode as Encode
import Page
import Ports
import Proto.Rellm exposing (User)
import Request
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount, RellmAccountAuthTokens)
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.Conversions as Conversions
import Shared.FederatedAuth as FederatedAuth
import Task
import UI
import View exposing (View)


page : Shared.Model -> Request.With Params -> Page.With Model Msg
page shared req =
    Page.advanced
        { init = init shared req
        , update = update shared req
        , view = view shared req
        , subscriptions = subscriptions
        }


type alias Model =
    { status : Status

    -- `?start_path=` (see `UI.signInFromButton`/`Pages.Auth.To.Key_`) -- the
    -- app-relative path the user was on, on this origin, before the SSO
    -- hand-off started. Defaults to `/` if somehow missing (a hand-typed or
    -- truncated `/auth/from` link), so the flow always lands somewhere real
    -- rather than needing a fallback UI of its own.
    , startPath : String
    }


type Msg
    = GotDecryptResult Encode.Value
    | GotSignInResult (Result Grpc.Error (Maybe ( User, RellmAccountAuthTokens )))
    | SharedMsg Shared.Msg


type Status
    = Decrypting
    | Failed String
    | SigningIn
    | SignInFailed String
    | Accepted


init : Shared.Model -> Request.With Params -> ( Model, Effect Msg )
init shared req =
    let
        startPath : String
        startPath =
            Dict.get "start_path" req.query |> Maybe.withDefault "/"
    in
    case ( FederatedAuth.parsePayload req.params.encryptedAccountAuthTokens, shared.panels.federatedAuth.pending ) of
        ( Just (FederatedAuth.CodePayload { code, server }), pending ) ->
            case ( Maybe.andThen .server pending, Maybe.andThen .codeVerifier pending ) of
                ( Just asked, Just codeVerifier ) ->
                    case FederatedAuth.redeemAt { asked = asked, answered = server } of
                        Just host ->
                            ( { status = SigningIn, startPath = startPath }
                            , RellmAccounts.redeemFederatedSignIn (RellmServers.isSecure req) shared.accounts.servers { server = host, code = code, codeVerifier = codeVerifier }
                                |> Task.attempt GotSignInResult
                                |> Effect.fromCmd
                            )

                        Nothing ->
                            ( { status = Failed ("This sign-in is from " ++ server ++ ", but the one started here was for " ++ asked ++ "."), startPath = startPath }, Effect.none )

                _ ->
                    ( { status = Failed noPendingSignIn, startPath = startPath }, Effect.none )

        ( Just (FederatedAuth.EncryptedPayload encrypted), Just { privateKey } ) ->
            ( { status = Decrypting, startPath = startPath }
            , FederatedAuth.decrypt privateKey encrypted |> Effect.fromCmd
            )

        ( Just (FederatedAuth.EncryptedPayload _), Nothing ) ->
            ( { status = Failed noPendingSignIn, startPath = startPath }, Effect.none )

        ( Nothing, _ ) ->
            ( { status = Failed "This sign-in link is malformed.", startPath = startPath }, Effect.none )


noPendingSignIn : String
noPendingSignIn =
    "No pending sign-in was started from this browser."


subscriptions : Model -> Sub Msg
subscriptions _ =
    Ports.federatedAuthDecrypted GotDecryptResult


update : Shared.Model -> Request.With Params -> Msg -> Model -> ( Model, Effect Msg )
update shared req msg model =
    case msg of
        GotDecryptResult value ->
            case FederatedAuth.decryptResult value of
                Ok tokensJson ->
                    case Decode.decodeString RellmAccounts.rellmAccountAuthTokensDecoder tokensJson of
                        Ok tokens ->
                            ( { model | status = SigningIn }
                            , RellmAccounts.resolveFederatedRellmAccountTokens (RellmServers.isSecure req) shared.accounts.servers tokens
                                |> Task.attempt GotSignInResult
                                |> Effect.fromCmd
                            )

                        Err _ ->
                            ( { model | status = Failed "The received sign-in data was malformed." }, Effect.none )

                Err err ->
                    ( { model | status = Failed err }, Effect.none )

        GotSignInResult (Ok Nothing) ->
            ( { model | status = SignInFailed "that server hasn't enabled federated sign-in to unsecure localhost." }, Effect.none )

        GotSignInResult (Ok (Just ( user, tokens ))) ->
            let
                account : RellmAccount
                account =
                    { server = tokens.server
                    , userId = user.id
                    , username = user.username
                    , refreshToken = tokens.refreshToken
                    , accessToken = tokens.accessToken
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
                    , mediaStorageBytesUsed = Conversions.int64ToInt user.mediaStorageBytesUsed
                    , mediaStorageLimitBytes = Maybe.map Conversions.int64ToInt user.mediaStorageLimitBytes
                    , phone = user.phone
                    , email = user.email
                    , hasPassword = user.hasPassword
                    }
            in
            ( { model | status = Accepted }
            , Effect.batch
                [ Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.FederatedAccountReceived account))
                , Effect.fromShared (Shared.FederatedAuthMsg FederatedAuth.Discarded)
                , Nav.replaceUrl req.key model.startPath |> Effect.fromCmd
                ]
            )

        GotSignInResult (Err err) ->
            ( { model | status = SignInFailed (AccountsPanel.grpcErrorToString err) }, Effect.none )

        SharedMsg subMsg ->
            ( model, Effect.fromShared subMsg )


view : Shared.Model -> Request.With Params -> Model -> View Msg
view shared req model =
    { title = UI.pageTitle shared [ "Sign in" ]
    , body =
        UI.layout shared
            req.route
            SharedMsg
            [ statusView req model ]
    }


statusView : Request.With Params -> Model -> Html Msg
statusView req model =
    div [ class "auth-from-page" ]
        [ p []
            [ text
                (case model.status of
                    Decrypting ->
                        "Decrypting sign-in request…"

                    SigningIn ->
                        "Signing in…"

                    Failed err ->
                        err

                    SignInFailed err ->
                        "Couldn't finish signing in: " ++ err

                    Accepted ->
                        "Signed in! Redirecting…"
                )
            ]
        , if RellmServers.isSecure req then
            text ""

          else
            p [ class "auth-error" ] [ text "Warning: this is an unsecure (http) localhost sign-in. Only use it for local development." ]
        ]
