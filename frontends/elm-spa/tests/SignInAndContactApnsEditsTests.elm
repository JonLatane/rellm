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
        , test "a save is confirmed when the answer shows the typed IDs, or when an untouched form is answered with anything" <|
            \_ ->
                let
                    edited : ApnsEdits.ApnsForm
                    edited =
                        ApnsEdits.formFrom (Just stored)
                            |> ApnsEdits.setField SharedSlot KeyIdField "NEWKEY1234"
                            |> ApnsEdits.setField SharedSlot PrivateKeyField "pem"

                    answer : ApnsConfig
                    answer =
                        { stored | shared = Just { teamId = "TEAM123456", keyId = "NEWKEY1234", privateKey = "", privateKeySet = True } }
                in
                Expect.equal ( True, True )
                    ( ApnsEdits.confirmedBy edited (Just answer)
                    , ApnsEdits.confirmedBy (ApnsEdits.formFrom (Just stored)) Nothing
                    )
        , test "an edit of a saved key's IDs without its private key is answered with the old IDs, so it is not confirmed" <|
            \_ ->
                ApnsEdits.formFrom (Just stored)
                    |> ApnsEdits.setField SharedSlot KeyIdField "NEWKEY1234"
                    |> (\form -> ApnsEdits.confirmedBy form (Just stored))
                    |> Expect.equal False
        , test "clearing a slot is confirmed once the answer has no such slot" <|
            \_ ->
                let
                    cleared : ApnsEdits.ApnsForm
                    cleared =
                        ApnsEdits.formFrom (Just stored)
                            |> ApnsEdits.setField SandboxSlot KeyIdField ""
                in
                Expect.equal ( False, True )
                    ( ApnsEdits.confirmedBy cleared (Just stored)
                    , ApnsEdits.confirmedBy cleared (Just { stored | sandbox = Nothing })
                    )
        , test "after a partly confirmed save a retry sends only the slot still waiting, never the accepted slot's key again" <|
            \_ ->
                let
                    edited : ApnsEdits.ApnsForm
                    edited =
                        ApnsEdits.formFrom (Just stored)
                            |> ApnsEdits.setField SharedSlot KeyIdField "NEWKEY1234"
                            |> ApnsEdits.setField SharedSlot PrivateKeyField "pem"
                            |> ApnsEdits.setField SandboxSlot KeyIdField "OTHERKEY12"

                    -- The shared slot was taken (with its key); the sandbox slot's IDs alone were ignored.
                    answer : ApnsConfig
                    answer =
                        { stored | shared = Just { teamId = "TEAM123456", keyId = "NEWKEY1234", privateKey = "", privateKeySet = True } }

                    retry : ApnsConfig
                    retry =
                        sent (ApnsEdits.afterPartialSave edited (Just answer))
                in
                Expect.equal ( Nothing, True )
                    ( retry.shared
                    , Maybe.map .keyId retry.sandbox == Just "OTHERKEY12"
                    )
        ]
