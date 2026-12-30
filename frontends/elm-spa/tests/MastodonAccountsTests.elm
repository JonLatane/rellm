module MastodonAccountsTests exposing (suite)

{-| What the Mastodon sign-in popup hands back (`public/index.html`'s `onMessage`), as
`Shared.AccountsPanel.MastodonAccounts.mastodonPopupResultDecoder` reads it.
-}

import Expect
import Json.Encode as Encode
import Shared.AccountsPanel.MastodonAccounts as MastodonAccounts exposing (MastodonPopupResult(..))
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "mastodonPopupResultDecoder"
        [ test "a code issued to the admin's app is left for the server to exchange" <|
            \_ ->
                decode
                    [ ( "ok", Encode.bool True )
                    , ( "value", Encode.string "code" )
                    , ( "codeVerifier", Encode.string "verifier" )
                    , ( "redirectUri", Encode.string "https://rellm.test/oauth-callback.html" )
                    , ( "clientId", Encode.string "id" )
                    ]
                    |> Expect.equal
                        (Ok (CodeToExchange { clientId = "id", code = "code", codeVerifier = "verifier", redirectUri = "https://rellm.test/oauth-callback.html" }))
        , test "an app the browser registered is already signed in, with or without a refresh token" <|
            \_ ->
                decode
                    [ ( "ok", Encode.bool True )
                    , ( "value", Encode.string "token" )
                    , ( "refreshToken", Encode.null )
                    , ( "clientId", Encode.string "id" )
                    ]
                    |> Expect.equal (Ok (SignedIn { accessToken = "token", refreshToken = Nothing, clientId = "id" }))
        , test "a failure carries its message" <|
            \_ ->
                decode [ ( "ok", Encode.bool False ), ( "value", Encode.string "cancelled" ) ]
                    |> Expect.equal (Err "cancelled")
        , test "a result with no client ID is a failure" <|
            \_ ->
                decode [ ( "ok", Encode.bool True ), ( "value", Encode.string "token" ) ]
                    |> Expect.err
        , test "a result says which attempt it answers" <|
            \_ ->
                Encode.object [ ( "ok", Encode.bool False ), ( "attempt", Encode.int 3 ) ]
                    |> MastodonAccounts.popupAttempt
                    |> Expect.equal (Just 3)
        ]


decode : List ( String, Encode.Value ) -> Result String MastodonPopupResult
decode =
    Encode.object >> MastodonAccounts.mastodonPopupResultDecoder
