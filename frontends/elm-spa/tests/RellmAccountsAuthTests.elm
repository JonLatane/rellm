module RellmAccountsAuthTests exposing (suite)

{-| Tests for telling "the server no longer accepts this access token" (fix it with the refresh
token, then retry -- see `RellmAccounts.performWithRellmAccountNotifying`) from every other failure,
and for what `applyPermissionsRefreshResult` does with each: only a failure that survives that retry,
or a rejected refresh token, makes an account ask for its password again.
-}

import Bytes.Encode
import Dict
import Expect
import Grpc
import Proto.Rellm exposing (defaultUser)
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Test exposing (Test, describe, test)
import Time


badStatus : Grpc.GrpcStatus -> String -> Grpc.Error
badStatus status message =
    Grpc.BadStatus
        { metadata =
            { url = "https://example.com"
            , statusCode = 200
            , statusText = "OK"
            , headers = Dict.empty
            }
        , response = Bytes.Encode.encode (Bytes.Encode.sequence [])
        , errMessage = message
        , status = status
        }


account : RellmAccount
account =
    { server = "example.com"
    , userId = "u1"
    , username = "u"
    , refreshToken = { token = "r", expiresAt = Nothing }
    , accessToken = { token = "a", expiresAt = Nothing }
    , enabled = True
    , avatarMediaId = Nothing
    , permissions = []
    , realName = ""
    , needsPassword = False
    , sortOrder = 0
    , syncDestinations = []
    , syncSources = []
    , aiModels = []
    , marketSubscriptions = []
    , mediaStorageBytesUsed = 0
    , mediaStorageLimitBytes = Nothing
    , phone = Nothing
    , email = Nothing
    , hasPassword = True
    }


suite : Test
suite =
    describe "Rellm account authentication"
        [ describe "isInvalidAccessTokenError"
            [ test "an invalid access token is the cue to refresh and retry" <|
                \_ ->
                    RellmAccounts.isInvalidAccessTokenError (badStatus Grpc.Unauthenticated "invalid_auth_token")
                        |> Expect.equal True
            , test "a rejected refresh token is not: a new access token won't help" <|
                \_ ->
                    RellmAccounts.isInvalidAccessTokenError (badStatus Grpc.Unauthenticated "not_authorized")
                        |> Expect.equal False
            , test "other statuses and network failures are not" <|
                \_ ->
                    [ badStatus Grpc.PermissionDenied "invalid_auth_token"
                    , badStatus Grpc.Internal "internal_error"
                    , Grpc.NetworkError
                    , Grpc.Timeout
                    ]
                        |> List.filter RellmAccounts.isInvalidAccessTokenError
                        |> Expect.equal []
            ]
        , describe "expiresWithin"
            [ test "a token with more than the margin left is fine" <|
                \_ ->
                    RellmAccounts.expiresWithin 60000 (Time.millisToPosix 1000000) { token = "a", expiresAt = Just (Time.millisToPosix 1060001) }
                        |> Expect.equal False
            , test "one with exactly the margin left, or less, is due, and so is an expired one" <|
                \_ ->
                    [ 1060000, 1030000, 999999 ]
                        |> List.map (\expiresAt -> RellmAccounts.expiresWithin 60000 (Time.millisToPosix 1000000) { token = "a", expiresAt = Just (Time.millisToPosix expiresAt) })
                        |> Expect.equal [ True, True, True ]
            , test "a token that never expires never is" <|
                \_ ->
                    RellmAccounts.expiresWithin 999999999 (Time.millisToPosix 1000000) { token = "a", expiresAt = Nothing }
                        |> Expect.equal False
            ]
        , describe "applyPermissionsRefreshResult"
            [ test "an Unauthenticated failure asks for the password and disables the account" <|
                \_ ->
                    RellmAccounts.applyPermissionsRefreshResult
                        (RellmAccounts.rellmAccountId account)
                        (Err (badStatus Grpc.Unauthenticated "not_authorized"))
                        [ account ]
                        |> List.map (\a -> ( a.needsPassword, a.enabled ))
                        |> Expect.equal [ ( True, False ) ]
            , test "a network failure leaves the account alone" <|
                \_ ->
                    RellmAccounts.applyPermissionsRefreshResult
                        (RellmAccounts.rellmAccountId account)
                        (Err Grpc.NetworkError)
                        [ account ]
                        |> Expect.equal [ account ]
            , test "success keeps the refreshed tokens and clears needsPassword" <|
                \_ ->
                    let
                        refreshed : RellmAccount
                        refreshed =
                            { account
                                | needsPassword = True
                                , accessToken = { token = "a2", expiresAt = Nothing }
                            }
                    in
                    RellmAccounts.applyPermissionsRefreshResult
                        (RellmAccounts.rellmAccountId account)
                        (Ok ( refreshed, { defaultUser | username = "u" } ))
                        [ account ]
                        |> List.map (\a -> ( a.accessToken.token, a.needsPassword ))
                        |> Expect.equal [ ( "a2", False ) ]
            ]
        ]
