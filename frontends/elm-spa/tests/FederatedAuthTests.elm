module FederatedAuthTests exposing (suite)

{-| The links of a cross-server sign-in (`Shared.FederatedAuth`): what "Sign in from <server>" offers, and what comes back.
-}

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Shared.FederatedAuth as FederatedAuth exposing (Offer(..), Payload(..))
import Test exposing (Test, describe, test)


challenge : String
challenge =
    "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"


destination : FederatedAuth.Destination
destination =
    { server = "bullcity.social", returnHost = "localhost:1234", startPath = "/events?a=b" }


secrets : Encode.Value
secrets =
    [ ( "publicKey", "KEY" ), ( "privateKey", "PRIVATE" ), ( "codeVerifier", "SECRET" ), ( "codeChallenge", challenge ) ]
        |> List.map (Tuple.mapSecond Encode.string)
        |> Encode.object


after : List FederatedAuth.Msg -> FederatedAuth.Model
after =
    List.foldl (\msg model -> FederatedAuth.update msg model |> Tuple.first)
        (FederatedAuth.init
            { available = True
            , pending = Encode.object [ ( "privateKey", Encode.string "OLD" ), ( "codeVerifier", Encode.string "USED" ), ( "server", Encode.string "evil.example" ) ]
            }
        )


{-| The verifier an answer would be redeemed with, and the only server it would be shown to.
-}
kept : FederatedAuth.Model -> Maybe ( Maybe String, Maybe String )
kept =
    .pending >> Maybe.map (\pending -> ( pending.server, pending.codeVerifier ))


{-| Which kind of answer a link asks for (`Offer`'s contents are opaque).
-}
offerKind : { key : String, codeChallenge : Maybe String } -> String
offerKind params =
    case FederatedAuth.offerFromLink params of
        Just (OfferCode asked) ->
            "code " ++ FederatedAuth.codeChallengeToString asked

        Just (OfferKey _) ->
            "key"

        Nothing ->
            "malformed"


suite : Test
suite =
    describe "Shared.FederatedAuth"
        [ describe "the link there"
            [ test "offers a code challenge and, for older servers, a key; never the secrets" <|
                \_ ->
                    Decode.decodeValue FederatedAuth.secretsDecoder secrets
                        |> Result.map (FederatedAuth.signInUrl destination)
                        |> Expect.equal (Ok ("https://bullcity.social/auth/to/KEY@localhost:1234?code_challenge=" ++ challenge ++ "&start_path=%2Fevents%3Fa%3Db"))
            , test "what a sign-in left for is still known when its answer loads the page" <|
                \_ -> after [] |> kept |> Expect.equal (Just ( Just "evil.example", Just "USED" ))
            , test "each sign-in gets a secret of its own, never one another server may have been shown" <|
                \_ ->
                    after [ FederatedAuth.SignInStarted destination, FederatedAuth.GotSecrets secrets ]
                        |> kept
                        |> Expect.equal (Just ( Just "bullcity.social", Just "SECRET" ))
            , test "a second click while leaving changes nothing" <|
                \_ ->
                    after [ FederatedAuth.SignInStarted destination, FederatedAuth.GotSecrets secrets, FederatedAuth.GotSecrets Encode.null ]
                        |> kept
                        |> Expect.equal (Just ( Just "bullcity.social", Just "SECRET" ))
            , test "a finished one is forgotten" <|
                \_ -> after [ FederatedAuth.Discarded ] |> kept |> Expect.equal Nothing
            ]
        , describe "offerFromLink"
            [ test "a challenge asks for a code" <|
                \_ -> offerKind { key = "KEY", codeChallenge = Just challenge } |> Expect.equal ("code " ++ challenge)
            , test "whatever the key" <|
                \_ -> offerKind { key = "", codeChallenge = Just challenge } |> Expect.equal ("code " ++ challenge)
            , test "a bad challenge doesn't fall back to the key" <|
                \_ -> offerKind { key = "KEY", codeChallenge = Just "abc" } |> Expect.equal "malformed"
            , test "without one, the key is used" <|
                \_ -> offerKind { key = "KEY", codeChallenge = Nothing } |> Expect.equal "key"
            , test "without either, the link is malformed" <|
                \_ -> [ "", "a.b" ] |> List.map (\key -> offerKind { key = key, codeChallenge = Nothing }) |> Expect.equal [ "malformed", "malformed" ]
            ]
        , describe "the payload back"
            [ test "is the code and the server, in the shape the native apps read too" <|
                \_ ->
                    FederatedAuth.codePayload { code = "a-b_c", server = "bullcity.social:8443" }
                        |> Expect.equal "a-b_c.YnVsbGNpdHkuc29jaWFsOjg0NDM"
            , test "reads back" <|
                \_ ->
                    [ "rellm.org", "bullcity.social", "a.example", "ab.example" ]
                        |> List.map (\server -> FederatedAuth.codePayload { code = "c", server = server } |> FederatedAuth.parsePayload)
                        |> Expect.equal ([ "rellm.org", "bullcity.social", "a.example", "ab.example" ] |> List.map (\server -> Just (CodePayload { code = "c", server = server })))
            , test "of three parts is an older server's encrypted tokens" <|
                \_ -> FederatedAuth.parsePayload "a.b.c" |> Expect.equal (Just (EncryptedPayload "a.b.c"))
            , test "of anything else is nothing" <|
                \_ -> [ "", "a", ".", "a.", ".YQ", "a.b.c.d" ] |> List.map FederatedAuth.parsePayload |> Expect.equal (List.repeat 6 Nothing)
            ]
        , describe "redeemAt"
            [ test "is the server asked, ignoring case and the default port" <|
                \_ ->
                    [ ( "BullCity.social ", "bullcity.social" ), ( "bullcity.social:443", "bullcity.social" ), ( "example.org:8443", "example.org:8443" ) ]
                        |> List.map (\( asked, answered ) -> FederatedAuth.redeemAt { asked = asked, answered = answered })
                        |> Expect.equal [ Just "bullcity.social", Just "bullcity.social", Just "example.org:8443" ]
            , test "is nowhere for an answer naming any other address, however it starts" <|
                \_ ->
                    [ ( "bullcity.social", "evil.example" )
                    , ( "bullcity.social", "bullcity.social:443@evil.example" )
                    , ( "bullcity.social", "bullcity.social:@evil.example" )
                    , ( "bullcity.social", "bullcity.social:8443" )
                    , ( "example.org:8443", "example.org" )
                    , ( "bullcity.social", "bullcity.social/x" )
                    , ( "", "" )
                    ]
                        |> List.filterMap (\( asked, answered ) -> FederatedAuth.redeemAt { asked = asked, answered = answered })
                        |> Expect.equal []
            ]
        ]
