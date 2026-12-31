module Shared.FederatedAuth exposing
    ( CodeChallenge
    , Model
    , Msg(..)
    , Offer(..)
    , Payload(..)
    , PrivateKey
    , PublicKey
    , codeChallengeToString
    , codePayload
    , decrypt
    , decryptResult
    , encrypt
    , encryptResult
    , init
    , offerFromLink
    , parsePayload
    , sameServer
    , signInUrl
    , subscriptions
    , update
    )

{-| SSO-style cross-server account hand-off: lets one origin's SPA (e.g. `jonline.io`) sign in to an account on another (e.g.
`bullcity.social`) without that account's password ever being typed into `jonline.io`. See `Pages.Auth.To.Key_` (the sending side, on
the account's own server) and `Pages.Auth.From.EncryptedAccountAuthTokens_` (the receiving side).

It works like OAuth's authorization code with PKCE. This origin keeps a one-time random secret (the _verifier_) and puts only its SHA-256
hash (the _challenge_) in the link to the other server's sign-in page. That page comes back with a one-time code rather than tokens,
and this origin trades code and verifier for a session directly with the server (`RedeemSignInCode`). Neither link holds
anything worth stealing.

Servers from before those codes hand over the tokens themselves, encrypted to a one-time ECDH (P-256) key of this origin's, so the link
always offers such a key too (`Offer`), and the receiving side takes either `Payload`. That encryption (ephemeral ECDH + HKDF-SHA256 +
AES-256-GCM) happens in JS behind `Ports`, as does hashing the verifier: Elm has no crypto of its own.

What is kept here is single-use: `Pages.Auth.From.EncryptedAccountAuthTokens_` sends `Discarded` once an account has been added, so a
used secret doesn't linger in localStorage, and a fresh one is always ready for the next attempt.

-}

import Base64
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Ports
import Url


type alias Model =
    { publicKey : Maybe PublicKey
    , privateKey : Maybe PrivateKey

    -- The PKCE pair (see the module doc). `Nothing` only for a moment, after loading a keypair stored before there were codes.
    , codeVerifier : Maybe String
    , codeChallenge : Maybe CodeChallenge

    -- The server this browser was last sent to for signing in (`SignInStarted`). The verifier is only ever shown to that one:
    -- otherwise a server could answer with a code from another, and be handed both halves of a sign-in there.
    , server : Maybe String
    }


type Msg
    = GotKeyPair Decode.Value
      -- Leaves for `server`'s sign-in page, at `url`.
    | SignInStarted { server : String, url : String }
    | Discarded


type PublicKey
    = PublicKey String


type PrivateKey
    = PrivateKey String


type CodeChallenge
    = CodeChallenge String


empty : Model
empty =
    { publicKey = Nothing, privateKey = Nothing, codeVerifier = Nothing, codeChallenge = Nothing, server = Nothing }


{-| Loads what was persisted by a previous session (`flags` is whatever was under the `federatedAuthKeyPair` flag key, `null` if none), or
generates it afresh if there wasn't anything. A keypair from before there were codes is kept -- a sign-in may be under way -- and
gets a verifier.
-}
init : Decode.Value -> ( Model, Cmd Msg )
init flags =
    case Decode.decodeValue (Decode.nullable pendingDecoder) flags of
        Ok (Just model) ->
            ( model
            , if model.codeVerifier == Nothing then
                Ports.federatedAuthGenerateKeyPair (encodePending model)

              else
                Cmd.none
            )

        _ ->
            ( empty, Ports.federatedAuthGenerateKeyPair Encode.null )


subscriptions : Sub Msg
subscriptions =
    Ports.federatedAuthKeyPairGenerated GotKeyPair


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotKeyPair value ->
            case Decode.decodeValue pendingDecoder value of
                Ok newModel ->
                    ( newModel, Ports.persistFederatedAuthKeyPair value )

                Err _ ->
                    ( model, Cmd.none )

        SignInStarted { server, url } ->
            let
                started : Model
                started =
                    { model | server = Just server }
            in
            ( started
            , Ports.federatedAuthStartSignIn (Encode.object [ ( "pending", encodePending started ), ( "url", Encode.string url ) ])
            )

        Discarded ->
            ( empty
            , Cmd.batch [ Ports.clearFederatedAuthKeyPair Encode.null, Ports.federatedAuthGenerateKeyPair Encode.null ]
            )


pendingDecoder : Decoder Model
pendingDecoder =
    Decode.map5 Model
        (Decode.field "publicKey" (Decode.map (PublicKey >> Just) Decode.string))
        (Decode.field "privateKey" (Decode.map (PrivateKey >> Just) Decode.string))
        (Decode.maybe (Decode.field "codeVerifier" Decode.string))
        (Decode.maybe (Decode.field "codeChallenge" (Decode.map CodeChallenge Decode.string)))
        (Decode.maybe (Decode.field "server" Decode.string))


encodePending : Model -> Encode.Value
encodePending model =
    [ ( "publicKey", model.publicKey |> Maybe.map (\(PublicKey key) -> key) )
    , ( "privateKey", model.privateKey |> Maybe.map (\(PrivateKey key) -> key) )
    , ( "codeVerifier", model.codeVerifier )
    , ( "codeChallenge", model.codeChallenge |> Maybe.map codeChallengeToString )
    , ( "server", model.server )
    ]
        |> List.filterMap (\( name, value ) -> Maybe.map (\v -> ( name, Encode.string v )) value)
        |> Encode.object



-- THE LINK THERE


{-| The link to `server`'s sign-in page, or `Nothing` while what it offers is still being made (near-instant after app load).
-}
signInUrl : { server : String, returnHost : String, startPath : String } -> Model -> Maybe String
signInUrl { server, returnHost, startPath } model =
    Maybe.map2
        (\(PublicKey publicKey) (CodeChallenge challenge) ->
            "https://"
                ++ server
                ++ "/auth/to/"
                ++ publicKey
                ++ "@"
                ++ returnHost
                ++ "?code_challenge="
                ++ challenge
                ++ "&start_path="
                ++ Url.percentEncode startPath
        )
        model.publicKey
        model.codeChallenge


{-| How a link to `/auth/to` asks for its answer.
-}
type Offer
    = OfferCode CodeChallenge
    | OfferKey PublicKey


{-| What the link's `key` and `code_challenge` ask for: a code whenever there is a challenge, whatever the key. `Nothing` if the link is
malformed -- a bad challenge included, rather than falling back to the key.
-}
offerFromLink : { key : String, codeChallenge : Maybe String } -> Maybe Offer
offerFromLink { key, codeChallenge } =
    case codeChallenge of
        Just challenge ->
            -- A SHA-256 hash: 32 bytes.
            if String.length challenge == 43 && String.all isBase64UrlChar challenge then
                Just (OfferCode (CodeChallenge challenge))

            else
                Nothing

        Nothing ->
            if String.isEmpty key || not (String.all isBase64UrlChar key) then
                Nothing

            else
                Just (OfferKey (PublicKey key))


codeChallengeToString : CodeChallenge -> String
codeChallengeToString (CodeChallenge challenge) =
    challenge


isBase64UrlChar : Char -> Bool
isBase64UrlChar c =
    Char.isAlphaNum c || c == '-' || c == '_'



-- THE LINK BACK


{-| What the link back (`/auth/from/...`, `/auth/app/...`) holds.
-}
type Payload
    = CodePayload { code : String, server : String }
    | EncryptedPayload String


{-| `code.base64url(server)`: only base64url characters and a dot, like an encrypted payload, but of two parts rather than three.
-}
codePayload : { code : String, server : String } -> String
codePayload { code, server } =
    code
        ++ "."
        ++ (Base64.fromString server
                |> Maybe.withDefault ""
                |> String.replace "+" "-"
                |> String.replace "/" "_"
                |> String.replace "=" ""
           )


parsePayload : String -> Maybe Payload
parsePayload payload =
    case String.split "." payload of
        [ code, encodedServer ] ->
            encodedServer
                |> String.replace "-" "+"
                |> String.replace "_" "/"
                |> Base64.toString
                |> Maybe.andThen
                    (\server ->
                        if String.isEmpty code || String.isEmpty server then
                            Nothing

                        else
                            Just (CodePayload { code = code, server = server })
                    )

        [ _, _, _ ] ->
            Just (EncryptedPayload payload)

        _ ->
            Nothing


{-| Whether two names are the same server's, ignoring case and any port: a page names itself without one (see
`Pages.Auth.To.Key_`'s `payloadServer`).
-}
sameServer : String -> String -> Bool
sameServer a b =
    let
        name : String -> String
        name host =
            host |> String.trim |> String.toLower |> String.split ":" |> List.head |> Maybe.withDefault ""
    in
    name a == name b && name a /= ""



-- ENCRYPT / DECRYPT (for servers, sites and apps from before one-time codes)
-- These are one-shot, page-local request/response cycles (unlike keypair
-- generation, which is app-wide) -- callers fire `encrypt`/`decrypt`, then
-- subscribe to `Ports.federatedAuthEncrypted`/`federatedAuthDecrypted`
-- directly in their own `subscriptions`, decoding results with
-- `encryptResult`/`decryptResult`.


encrypt : PublicKey -> String -> Cmd msg
encrypt (PublicKey publicKey) plaintext =
    Ports.federatedAuthEncrypt
        (Encode.object
            [ ( "publicKey", Encode.string publicKey )
            , ( "plaintext", Encode.string plaintext )
            ]
        )


decrypt : PrivateKey -> String -> Cmd msg
decrypt (PrivateKey privateKey) encoded =
    Ports.federatedAuthDecrypt
        (Encode.object
            [ ( "privateKey", Encode.string privateKey )
            , ( "encoded", Encode.string encoded )
            ]
        )


{-| Decodes a `federatedAuthEncrypted` payload (`{ ok : Bool, value : String }`)
into a `Result` -- the ciphertext string on success, an error message
otherwise.
-}
encryptResult : Decode.Value -> Result String String
encryptResult =
    resultDecoder


{-| Decodes a `federatedAuthDecrypted` payload -- same shape as
`encryptResult`, the plaintext string on success.
-}
decryptResult : Decode.Value -> Result String String
decryptResult =
    resultDecoder


resultDecoder : Decode.Value -> Result String String
resultDecoder value =
    case
        Decode.decodeValue
            (Decode.map2 Tuple.pair (Decode.field "ok" Decode.bool) (Decode.field "value" Decode.string))
            value
    of
        Ok ( True, v ) ->
            Ok v

        Ok ( False, err ) ->
            Err err

        Err err ->
            Err (Decode.errorToString err)
