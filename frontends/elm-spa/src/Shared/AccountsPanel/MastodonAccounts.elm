module Shared.AccountsPanel.MastodonAccounts exposing
    ( MastodonAccount
    , MastodonLoginResult
    , MastodonPopupResult(..)
    , MastodonProfile
    , encodeMastodonAccount
    , exchangeErrorMessage
    , isReauthError
    , mastodonAccountDecoder
    , mastodonPopupResultDecoder
    , popupAttempt
    , performWithMastodonAccount
    , verifyMastodonCredentialsTask
    )

{-| Everything about a connected Mastodon account that doesn't need `Shared.AccountsPanel.Model`
itself to make sense: the persisted-list element type (`MastodonAccount`), its encode/decode, and the
plain HTTP tasks/decoders `Shared.AccountsPanel.update` drives to build/refresh it
(`MastodonConnectClicked`'s OAuth popup result, `verify_credentials`, the OAuth2 refresh grant). See
`Shared.AccountsPanel.MastodonServers` for the sibling module covering _browsed_ (not connected)
Mastodon instances -- the two used to be one module (`MastodonAccountAndServers`) since they're
persisted together (see `Ports.persistMastodonAccountsAndServers`), but that bundling is
`Shared.AccountsPanel`'s own coordinating concern (mirrors `PersistedState` bundling `RellmAccount`s
and `RellmServer`s), not something either type needs to know about itself.

What's deliberately _not_ here, and stays in `Shared.AccountsPanel` itself: the `Model` field this
lives in (`mastodonAccounts`), and every `Msg`/`update` case that reacts to user actions and persists
the result.

-}

import Grpc
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Shared.AccountsPanel.SortOrder exposing (sortOrderDecoder)
import Shared.Federation.Common exposing (jsonResolver, nonEmpty)
import Task exposing (Task)
import Url


{-| A Mastodon account connected via `UI.mastodonConnectButton`'s "Connect" button (see
`Shared.AccountsPanel.MastodonConnectClicked`/`GotMastodonLoginResult`) -- `accessToken` came out of
an OAuth popup Elm never directly handled (see `Ports.facebookLoginPopup`'s `"mastodon"` provider:
app registration (the admin-registered `MastodonServer.appId`, looked up via
`Shared.AccountsPanel.mastodonServerFor`, or -- if that instance has none -- a throwaway one
dynamically self-registered on the spot) and PKCE happen in `public/index.html`'s JS; the code/token
exchange does too for a self-registered app, while an admin-registered one's is the Rellm server's,
which alone has its `app_secret` -- see `MastodonPopupResult`), and `username` is fetched once, right after, via
`GET /api/v1/accounts/verify_credentials` (see `verifyMastodonCredentialsTask`) -- just enough to
display the connection, not a full `RellmAccount`, since a Mastodon account isn't a Rellm one.

`clientId` is whichever `client_id` the popup's own OAuth exchange actually used (the admin-registered
`MastodonServer.appId`, or a self-registered throwaway app's own id -- see `public/index.html`'s
`mastodonClientId`) -- Mastodon's OAuth2 refresh grant needs the _same_ `client_id` that originally
issued the token back again (unlike Bluesky's AT Proto refresh, which only needs the refresh token
itself), so it has to be captured and persisted alongside the tokens rather than re-derived later (an
admin could change/remove a `MastodonServer.appId` after the fact, or the instance's throwaway app
could no longer be the one `mastodonServerFor` would resolve). `refreshToken` is `Nothing` when the
instance's OAuth response carried none at all -- some Mastodon (Doorkeeper) instances issue
non-expiring tokens to third-party apps by default and simply omit `refresh_token`, in which case
there's nothing to refresh and this account just keeps working off `accessToken` indefinitely (or
until revoked, at which point it's a `needsReauth` case with no automatic recovery, same as a refresh
attempt that itself fails -- see `isReauthError`).

-}
type alias MastodonAccount =
    { instanceHost : String
    , accessToken : String
    , refreshToken : Maybe String
    , clientId : String
    , username : String
    , sortOrder : Int
    , needsReauth : Bool

    -- From `verify_credentials` at connect time (and refreshed by the health check). `Nothing` for an
    -- account connected before this was captured, or if the instance sent none.
    , avatarUrl : Maybe String
    }


{-| What `verifyMastodonCredentialsTask` reads off `verify_credentials` -- see `MastodonAccount`.
-}
type alias MastodonProfile =
    { username : String
    , avatarUrl : Maybe String
    }


encodeMastodonAccount : MastodonAccount -> Encode.Value
encodeMastodonAccount account =
    Encode.object
        [ ( "instanceHost", Encode.string account.instanceHost )
        , ( "accessToken", Encode.string account.accessToken )
        , ( "refreshToken", account.refreshToken |> Maybe.map Encode.string |> Maybe.withDefault Encode.null )
        , ( "clientId", Encode.string account.clientId )
        , ( "username", Encode.string account.username )
        , ( "sortOrder", Encode.int account.sortOrder )
        , ( "needsReauth", Encode.bool account.needsReauth )
        , ( "avatarUrl", account.avatarUrl |> Maybe.map Encode.string |> Maybe.withDefault Encode.null )
        ]


mastodonAccountDecoder : Decoder MastodonAccount
mastodonAccountDecoder =
    Decode.map8 MastodonAccount
        (Decode.field "instanceHost" Decode.string)
        (Decode.field "accessToken" Decode.string)
        (Decode.maybe (Decode.field "refreshToken" Decode.string))
        (Decode.oneOf [ Decode.field "clientId" Decode.string, Decode.succeed "" ])
        (Decode.field "username" Decode.string)
        sortOrderDecoder
        (Decode.oneOf [ Decode.field "needsReauth" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.field "avatarUrl" (Decode.nullable Decode.string), Decode.succeed Nothing ])


{-| `GotMastodonLoginResult`'s decoded payload. Mastodon never exchanges a code for a token without the app's
secret (every app it registers is a "confidential" client), so who can finish depends on whose app it was:

  - `SignedIn`: an app the browser registered itself, whose secret it was given -- already exchanged.
  - `CodeToExchange`: the app this server's admin registered. Only the server has its secret, so the code goes to the
    `ExchangeMastodonCode` RPC (`Shared.AccountsPanel.GotMastodonCodeExchanged`).

-}
type MastodonPopupResult
    = SignedIn MastodonLoginResult
    | CodeToExchange { clientId : String, code : String, codeVerifier : String, redirectUri : String }


{-| A finished token exchange -- `accessToken` alone is enough to call
`verifyMastodonCredentialsTask` (the next step either way), while `refreshToken`/`clientId` just ride
along for `GotMastodonVerifyCredentialsResult` to stash directly onto the new `MastodonAccount` once
that resolves.
-}
type alias MastodonLoginResult =
    { accessToken : String
    , refreshToken : Maybe String
    , clientId : String
    }


{-| Decodes a `facebookLoginResult` payload for the `"mastodon"` provider specifically -- see `public/index.html`'s
`onMessage` handler: on success `{ ok : True, value, clientId }` plus either `refreshToken` (a string or null, for an
app the browser registered: `value` is the access token) or `codeVerifier` and `redirectUri` (for the admin's app:
`value` is the authorization code). `Err message` otherwise, `"cancelled"` included, same as every other provider's use
of this port. A missing/null `refreshToken` is not an error (see `MastodonAccount.refreshToken`).
-}
mastodonPopupResultDecoder : Decode.Value -> Result String MastodonPopupResult
mastodonPopupResultDecoder rawValue =
    let
        codeToExchange : Decoder MastodonPopupResult
        codeToExchange =
            Decode.map4
                (\clientId code codeVerifier redirectUri ->
                    CodeToExchange { clientId = clientId, code = code, codeVerifier = codeVerifier, redirectUri = redirectUri }
                )
                (Decode.field "clientId" Decode.string)
                (Decode.field "value" Decode.string)
                (Decode.field "codeVerifier" Decode.string)
                (Decode.field "redirectUri" Decode.string)

        signedIn : Decoder MastodonPopupResult
        signedIn =
            Decode.map3 MastodonLoginResult
                (Decode.field "value" Decode.string)
                (Decode.maybe (Decode.field "refreshToken" Decode.string))
                (Decode.field "clientId" Decode.string)
                |> Decode.map SignedIn
    in
    Decode.field "ok" Decode.bool
        |> Decode.andThen
            (\ok ->
                if ok then
                    Decode.map Ok (Decode.oneOf [ codeToExchange, signedIn ])

                else
                    Decode.map Err (Decode.field "value" Decode.string)
            )
        |> (\decoder -> Decode.decodeValue decoder rawValue)
        |> Result.mapError (\_ -> "The sign-in window sent back something unexpected.")
        |> Result.andThen identity


{-| Which sign-in a `facebookLoginResult` payload answers: the `attempt` its `Ports.facebookLoginPopup` was sent with.
-}
popupAttempt : Decode.Value -> Maybe Int
popupAttempt =
    Decode.decodeValue (Decode.field "attempt" Decode.int) >> Result.toMaybe


{-| What to tell the reader when `ExchangeMastodonCode` fails for `instanceHost`: the server's error codes (see that
RPC's doc in `protos/rellm.proto`) in words, naming what an admin can fix.
-}
exchangeErrorMessage : String -> Grpc.Error -> String
exchangeErrorMessage instanceHost error =
    case error of
        Grpc.BadStatus { errMessage } ->
            case errMessage of
                "mastodon_app_secret_missing" ->
                    "This server has no App Secret for " ++ instanceHost ++ ". An admin can set it on the server's Federation tab."

                "mastodon_app_rejected" ->
                    instanceHost ++ " refused this server's App ID or App Secret. An admin can correct them on the server's Federation tab."

                "mastodon_server_not_configured" ->
                    "This server isn't set up for sign-in from " ++ instanceHost ++ "."

                "mastodon_code_rejected" ->
                    instanceHost ++ " didn't accept the sign-in. Please try again."

                "too_many_mastodon_sign_ins" ->
                    "Too many people are signing in right now. Please try again in a moment."

                _ ->
                    "Couldn't finish connecting to " ++ instanceHost ++ "."

        _ ->
            "Couldn't reach this server to finish connecting to " ++ instanceHost ++ "."


{-| `GET /api/v1/accounts/verify_credentials` against `instanceHost`, authenticated with the
freshly-minted `accessToken` -- the one Mastodon call `GotMastodonLoginResult` needs before it can
actually add a `MastodonAccount`, since the OAuth result alone is just a bare token with no
identity attached yet. Decodes just `username` and `avatar`, all a `MastodonAccount` needs to display
the connection.
-}
verifyMastodonCredentialsTask : String -> String -> Task Http.Error MastodonProfile
verifyMastodonCredentialsTask instanceHost accessToken =
    Http.task
        { method = "GET"
        , headers = [ Http.header "Authorization" ("Bearer " ++ accessToken) ]
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/verify_credentials"
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.map2 MastodonProfile
                    (Decode.field "username" Decode.string)
                    (Decode.oneOf [ Decode.field "avatar" (Decode.nullable Decode.string) |> Decode.map (Maybe.andThen nonEmpty), Decode.succeed Nothing ])
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| Mastodon's (Doorkeeper's) OAuth2 refresh grant -- `POST {instanceHost}/oauth/token` with
`grant_type=refresh_token`, sending `client_id` and the `refresh_token` itself, with no `client_secret`:
Mastodon's own tokens never expire and come with no refresh token, so this only runs for an instance of
other software that issues them, and works there if it treats the app as a public client. Doorkeeper rotates the
refresh token on a successful refresh (the response carries a new one), so the returned
`MastodonAccount` may have a different `refreshToken` than `account` did -- same
"always persist what this returns" contract as `Shared.AccountsPanel.BlueskyAccounts.refreshSessionTask`.
Fails outright (a synthetic `Http.BadStatus 400`) if `account.refreshToken` is `Nothing` -- there's
nothing to exchange, so this is treated the same as the server itself rejecting a refresh attempt.
-}
refreshSessionTask : MastodonAccount -> Task Http.Error MastodonAccount
refreshSessionTask account =
    case account.refreshToken of
        Nothing ->
            Task.fail (Http.BadStatus 400)

        Just refreshToken ->
            Http.task
                { method = "POST"
                , headers = []
                , url = "https://" ++ account.instanceHost ++ "/oauth/token"
                , body =
                    Http.stringBody "application/x-www-form-urlencoded"
                        (String.join "&"
                            [ "client_id=" ++ Url.percentEncode account.clientId
                            , "grant_type=refresh_token"
                            , "refresh_token=" ++ Url.percentEncode refreshToken
                            ]
                        )
                , resolver = jsonResolver refreshedTokensDecoder (\metadata _ -> Http.BadStatus metadata.statusCode)
                , timeout = Just 10000
                }
                |> Task.map
                    (\( newAccessToken, newRefreshToken ) ->
                        { account
                            | accessToken = newAccessToken
                            , refreshToken = orElse account.refreshToken newRefreshToken
                            , needsReauth = False
                        }
                    )


{-| `maybe`, if it's `Just`; `fallback` otherwise -- Doorkeeper's refresh response doesn't always
include a new `refresh_token` (some instances keep reusing the same one rather than rotating it), so
a missing one here means "unchanged," not "cleared."
-}
orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback maybe =
    case maybe of
        Just _ ->
            maybe

        Nothing ->
            fallback


refreshedTokensDecoder : Decode.Decoder ( String, Maybe String )
refreshedTokensDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "access_token" Decode.string)
        (Decode.maybe (Decode.field "refresh_token" Decode.string))


{-| Ensures `account`'s access token still works around performing `req`: tries `req` with the
current `accessToken` first, and only on `Http.BadStatus 401` (Mastodon's "token expired/revoked";
a 403 is a missing scope and a 404/429/5xx are real answers, none worth burning a rotating refresh
token on) attempts a refresh (see `refreshSessionTask`) and retries `req` once with the new access
token, returning the _updated_ `account` -- callers should persist it whenever this succeeds.

If the token is rejected and the refresh can't fix it -- no `refreshToken` at all (see that field's
own doc), or the instance rejects the refresh with a 400/401 (`invalid_grant`) -- this fails with
`reauthRequiredError`, the only error `isReauthError` recognizes. Any other refresh failure (network,
5xx) surfaces the original `req` failure instead: the session may well be fine.

There's no proactive (pre-expiry) refresh here, unlike Rellm/Bluesky: Mastodon access tokens aren't
JWTs, and most instances issue non-expiring ones, so the reactive 401 path is the common one anyway.
-}
performWithMastodonAccount : MastodonAccount -> (String -> Task Http.Error a) -> Task Http.Error ( MastodonAccount, a )
performWithMastodonAccount account req =
    req account.accessToken
        |> Task.map (\result -> ( account, result ))
        |> Task.onError
            (\originalError ->
                case originalError of
                    Http.BadStatus 401 ->
                        case account.refreshToken of
                            Nothing ->
                                Task.fail reauthRequiredError

                            Just _ ->
                                refreshSessionTask account
                                    |> Task.mapError
                                        (\refreshError ->
                                            case refreshError of
                                                Http.BadStatus status ->
                                                    if status == 400 || status == 401 then
                                                        reauthRequiredError

                                                    else
                                                        originalError

                                                _ ->
                                                    originalError
                                        )
                                    |> Task.andThen
                                        (\refreshedAccount ->
                                            req refreshedAccount.accessToken
                                                |> Task.map (\result -> ( refreshedAccount, result ))
                                        )

                    _ ->
                        Task.fail originalError
            )


reauthRequiredError : Http.Error
reauthRequiredError =
    Http.BadBody "mastodon-reauth-required"


{-| Whether an `Http.Error` (from `performWithMastodonAccount`) means this account needs a full
reconnect: its token was rejected and couldn't be refreshed. An ordinary 403/404/429/5xx doesn't
count. Callers send the access token they used alongside it (see
`Shared.AccountsPanel.MarkMastodonAccountNeedsReauth`) so a stale failure can't clobber a session
another request already rotated.
-}
isReauthError : Http.Error -> Bool
isReauthError err =
    err == reauthRequiredError
