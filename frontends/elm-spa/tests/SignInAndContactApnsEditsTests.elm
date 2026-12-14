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
        , test "saving untouched sends the IDs and a blank key (which the server reads as keep it)" <|
            \_ ->
                sent (ApnsEdits.formFrom (Just stored))
                    |> .shared
                    |> Maybe.map (\key -> ( key.keyId, key.privateKey ))
                    |> Expect.equal (Just ( "SHAREDKEY1", "" ))
        , test "a typed private key is sent trimmed, to its slot only" <|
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
                    ( Just "PRODKEY001", Just "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----", Just "" )
                    ( config.production |> Maybe.map .keyId
                    , config.production |> Maybe.map .privateKey
                    , config.shared |> Maybe.map .privateKey
                    )
        , test "all three slots are always sent, so a slot with every field blank is a request to remove it" <|
            \_ ->
                let
                    config : ApnsConfig
                    config =
                        ApnsEdits.formFrom (Just stored)
                            |> ApnsEdits.setField SandboxSlot KeyIdField ""
                            |> ApnsEdits.setField SandboxSlot TeamIdField ""
                            |> sent
                in
                -- (A saved key whose IDs are cleared has no private key typed either, so the slot is entirely blank.)
                Expect.equal (Just ( "", "", "" ))
                    (config.sandbox |> Maybe.map (\key -> ( key.teamId, key.keyId, key.privateKey )))
        , test "the output-only flags are never sent" <|
            \_ ->
                let
                    config : ApnsConfig
                    config =
                        sent (ApnsEdits.formFrom (Just { stored | usingEnvironment = True }))
                in
                Expect.equal ( False, Just False ) ( config.usingEnvironment, config.shared |> Maybe.map .privateKeySet )
        , test "using the environment is read straight off the config" <|
            \_ ->
                Expect.equal ( True, False )
                    ( ApnsEdits.usingEnvironment (Just { stored | usingEnvironment = True })
                    , ApnsEdits.usingEnvironment Nothing
                    )
        ]
