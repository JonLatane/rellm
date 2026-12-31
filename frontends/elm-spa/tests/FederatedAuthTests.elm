module FederatedAuthTests exposing (suite)

{-| The links of a cross-server sign-in (`Shared.FederatedAuth`): what "Sign in from <server>" offers, and what comes back.
-}

import Expect
import Json.Encode as Encode
import Shared.FederatedAuth as FederatedAuth exposing (Offer(..), Payload(..))
import Test exposing (Test, describe, test)


challenge : String
challenge =
    "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"


stored : List ( String, String ) -> FederatedAuth.Model
stored fields =
    FederatedAuth.init (Encode.object (( "publicKey", "KEY" ) :: ( "privateKey", "PRIVATE" ) :: fields |> List.map (Tuple.mapSecond Encode.string)))
        |> Tuple.first


link : FederatedAuth.Model -> Maybe String
link =
    FederatedAuth.signInUrl { server = "bullcity.social", returnHost = "localhost:1234", startPath = "/events?a=b" }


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
                    stored [ ( "codeVerifier", "SECRET" ), ( "codeChallenge", challenge ) ]
                        |> link
                        |> Expect.equal (Just ("https://bullcity.social/auth/to/KEY@localhost:1234?code_challenge=" ++ challenge ++ "&start_path=%2Fevents%3Fa%3Db"))
            , test "waits for the challenge of a key stored before there were codes, which is kept" <|
                \_ ->
                    let
                        old : FederatedAuth.Model
                        old =
                            stored []
                    in
                    ( link old, old.privateKey /= Nothing ) |> Expect.equal ( Nothing, True )
            , test "is waited for when nothing is stored" <|
                \_ -> FederatedAuth.init Encode.null |> Tuple.first |> link |> Expect.equal Nothing
            , test "remembers the server it leaves for" <|
                \_ ->
                    stored [ ( "codeVerifier", "SECRET" ), ( "codeChallenge", challenge ) ]
                        |> FederatedAuth.update (FederatedAuth.SignInStarted { server = "bullcity.social", url = "" })
                        |> Tuple.first
                        |> .server
                        |> Expect.equal (Just "bullcity.social")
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
        , test "sameServer ignores case and ports, and nothing else" <|
            \_ ->
                [ ( "BullCity.social ", "bullcity.social" ), ( "localhost:1234", "localhost" ), ( "bullcity.social", "evil.example" ), ( "", "" ) ]
                    |> List.map (\( a, b ) -> FederatedAuth.sameServer a b)
                    |> Expect.equal [ True, True, False, False ]
        ]
