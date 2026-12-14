module SignInAndContactApnsEditsTests exposing (suite)

import Components.Pages.ServerInformationPage.SignInAndContact.ApnsEdits as ApnsEdits exposing (ApnsField(..), ApnsSlot(..))
import Expect
import Proto.Rellm exposing (ApnsConfig, defaultServerConfiguration)
import Test exposing (Test, describe, test)


stored : ApnsConfig
stored =
    { shared = Just { teamId = "TEAM123456", keyId = "SHAREDKEY1", privateKey = "", privateKeySet = True }
    , production = Nothing
    , sandbox = Just { teamId = "", keyId = "SANDBOXKEY", privateKey = "", privateKeySet = True }
    , usingEnvironment = False
    }


sent : ApnsEdits.ApnsForm -> ApnsConfig
sent form =
    case (ApnsEdits.apply form defaultServerConfiguration).apnsConfig of
        Just config ->
            config

        Nothing ->
            { shared = Nothing, production = Nothing, sandbox = Nothing, usingEnvironment = True }


suite : Test
suite =
    describe "Sign In & Contact APNs edits"
        [ test "the form starts from the stored IDs with every private key blank, remembering which are saved" <|
            \_ ->
                let
                    form : ApnsEdits.ApnsForm
                    form =
                        ApnsEdits.formFrom (Just stored)
                in
                Expect.equal
                    [ { teamId = "TEAM123456", keyId = "SHAREDKEY1", privateKey = "", privateKeySet = True }
                    , { teamId = "", keyId = "", privateKey = "", privateKeySet = False }
                    , { teamId = "", keyId = "SANDBOXKEY", privateKey = "", privateKeySet = True }
                    ]
                    (List.map (\slot -> ApnsEdits.slotOf slot form) [ SharedSlot, ProductionSlot, SandboxSlot ])
        , test "saving untouched sends no APNs data at all, so nothing is written back from a stale snapshot" <|
            \_ ->
                (ApnsEdits.apply (ApnsEdits.formFrom (Just stored)) { defaultServerConfiguration | apnsConfig = Just stored }).apnsConfig
                    |> Expect.equal Nothing
        , test "a typed private key is sent trimmed, for its slot only" <|
            \_ ->
                let
                    config : ApnsConfig
                    config =
                        ApnsEdits.formFrom (Just stored)
                            |> ApnsEdits.setField ProductionSlot KeyIdField " PRODKEY001 "
                            |> ApnsEdits.setField ProductionSlot PrivateKeyField "  -----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----  \n"
                            |> sent
                in
                Expect.equal
                    { keyId = Just "PRODKEY001"
                    , privateKey = Just "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----"
                    , shared = Nothing
                    , sandbox = Nothing
                    }
                    { keyId = config.production |> Maybe.map .keyId
                    , privateKey = config.production |> Maybe.map .privateKey
                    , shared = config.shared
                    , sandbox = config.sandbox
                    }
        , test "a slot with every field blank is a request to remove it, sent only if it was changed to that" <|
            \_ ->
                let
                    config : ApnsConfig
                    config =
                        ApnsEdits.formFrom (Just stored)
                            |> ApnsEdits.setField SandboxSlot KeyIdField ""
                            |> ApnsEdits.setField SandboxSlot TeamIdField ""
                            |> sent
                in
                Expect.equal ( Just ( "", "", "" ), Nothing, Nothing )
                    ( config.sandbox |> Maybe.map (\key -> ( key.teamId, key.keyId, key.privateKey ))
                    , config.shared
                    , config.production
                    )
        , test "the output-only flags are never sent" <|
            \_ ->
                let
                    config : ApnsConfig
                    config =
                        ApnsEdits.formFrom (Just { stored | usingEnvironment = True })
                            |> ApnsEdits.setField SandboxSlot PrivateKeyField "pem"
                            |> sent
                in
                Expect.equal ( False, Just False ) ( config.usingEnvironment, config.sandbox |> Maybe.map .privateKeySet )
        , test "using the environment is read straight off the config" <|
            \_ ->
                Expect.equal ( True, False )
                    ( ApnsEdits.usingEnvironment (Just { stored | usingEnvironment = True })
                    , ApnsEdits.usingEnvironment Nothing
                    )
        ]
