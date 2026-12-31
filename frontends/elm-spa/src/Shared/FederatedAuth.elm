module Shared.FederatedAuth exposing
    ( CodeChallenge
    , Destination
    , Model
    , Msg(..)
    , Offer(..)
    , Payload(..)
    , Pending
    , PrivateKey
    , PublicKey
    , Secrets
    , codeChallengeToString
    , codePayload
    , decrypt
    , decryptResult
    , encrypt
    , encryptResult
    , init
    , offerFromLink
    , parsePayload
    , redeemAt
    , secretsDecoder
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

What is kept here is made afresh for each sign-in, when it is started: a server that was shown a verifier (even one that then refused, or
whose sign-in was abandoned) must never know the next one, which may be for another server. `Pages.Auth.From.EncryptedAccountAuthTokens_`
sends `Discarded` once an account has been added, so a used secret doesn't linger in localStorage.

-}

import Base64
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Ports
import Url


type alias Model =
    { -- Whether this page has the browser's WebCrypto (HTTPS or localhost only): without it no sign-in can be started.
      available : Bool

    -- The sign-in being started, until its secrets are made (near-instant).
    , starting : Maybe Destination
    , pending : Maybe Pending
    }


{-| Where a sign-in goes: `server`'s sign-in page, to come back to `startPath` on `returnHost`.
-}
type alias Destination =
    { server : String, returnHost : String, startPath : String }


{-| The sign-in this browser last left for, as persisted. `Nothing`s are of a record stored by an older version of this app.
-}
type alias Pending =
    { privateKey : PrivateKey
    , codeVerifier : Maybe String

    -- The server this browser was sent to. The verifier is only ever shown to that one: otherwise a server could answer with a code
    -- from another, and be handed both halves of a sign-in there.
    , server : Maybe String
    }


{-| What was just made for one sign-in (`Ports.federatedAuthKeyPairGenerated`).
-}
type alias Secrets =
    { publicKey : PublicKey
    , privateKey : PrivateKey
    , codeVerifier : String
    , codeChallenge : CodeChallenge
    }


type Msg
    = GotSecrets Decode.Value
      -- Makes fresh secrets, then leaves for the server's sign-in page.
    | SignInStarted Destination
    | Discarded


type PublicKey
    = PublicKey String


type PrivateKey
    = PrivateKey String


type CodeChallenge
    = CodeChallenge String


{-| `pending` is whatever a previous page load persisted (`null` if nothing): a sign-in may be on its way back.
-}
init : { available : Bool, pending : Decode.Value } -> Model
init { available, pending } =
    { available = available
    , starting = Nothing
    , pending = Decode.decodeValue pendingDecoder pending |> Result.toMaybe
    }


subscriptions : Sub Msg
subscriptions =
    Ports.federatedAuthKeyPairGenerated GotSecrets


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        SignInStarted destination ->
            ( { model | starting = Just destination }, Ports.federatedAuthGenerateKeyPair Encode.null )

        GotSecrets value ->
            case ( model.starting, Decode.decodeValue secretsDecoder value ) of
                ( Just destination, Ok secrets ) ->
                    let
                        pending : Pending
                        pending =
                            { privateKey = secrets.privateKey, codeVerifier = Just secrets.codeVerifier, server = Just destination.server }
                    in
                    ( { model | starting = Nothing, pending = Just pending }
                    , Ports.federatedAuthStartSignIn
                        (Encode.object
                            [ ( "pending", encodePending pending )
                            , ( "url", Encode.string (signInUrl destination secrets) )
                            ]
                        )
                    )

                _ ->
                    ( { model | starting = Nothing }, Cmd.none )

        Discarded ->
            ( { model | pending = Nothing }, Ports.clearFederatedAuthKeyPair Encode.null )


secretsDecoder : Decoder Secrets
secretsDecoder =
    Decode.map4 Secrets
        (Decode.field "publicKey" (Decode.map PublicKey Decode.string))
        (Decode.field "privateKey" (Decode.map PrivateKey Decode.string))
        (Decode.field "codeVerifier" Decode.string)
        (Decode.field "codeChallenge" (Decode.map CodeChallenge Decode.string))


pendingDecoder : Decoder Pending
pendingDecoder =
    Decode.map3 Pending
        (Decode.field "privateKey" (Decode.map PrivateKey Decode.string))
        (Decode.maybe (Decode.field "codeVerifier" Decode.string))
        (Decode.maybe (Decode.field "server" Decode.string))


encodePending : Pending -> Encode.Value
encodePending pending =
    let
        (PrivateKey privateKey) =
            pending.privateKey
    in
    [ ( "privateKey", Just privateKey ), ( "codeVerifier", pending.codeVerifier ), ( "server", pending.server ) ]
        |> List.filterMap (\( name, value ) -> Maybe.map (\v -> ( name, Encode.string v )) value)
        |> Encode.object



-- THE LINK THERE


signInUrl : Destination -> Secrets -> String
signInUrl { server, returnHost, startPath } { publicKey, codeChallenge } =
    let
        (PublicKey key) =
            publicKey
    in
    "https://"
        ++ server
        ++ "/auth/to/"
        ++ key
        ++ "@"
        ++ returnHost
        ++ "?code_challenge="
        ++ codeChallengeToString codeChallenge
        ++ "&start_path="
        ++ Url.percentEncode startPath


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


{-| Where to redeem a code: the server this browser was sent to (`asked`), if the link back says it is from that one (`answered`). The whole
address has to match, port included, and what is returned is made from `asked` alone: the link's own text, which anyone can write, must
never decide where the verifier goes (`asked:443@evil.example` is `evil.example` to a browser).
-}
redeemAt : { asked : String, answered : String } -> Maybe String
redeemAt { asked, answered } =
    let
        -- As a page names itself: lower case, without the default port.
        authority : String -> String
        authority server =
            let
                name : String
                name =
                    server |> String.trim |> String.toLower
            in
            if String.endsWith ":443" name then
                String.dropRight 4 name

            else
                name
    in
    if authority asked == authority answered && authority asked /= "" then
        Just (authority asked)

    else
        Nothing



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
