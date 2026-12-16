module SignInAndContactFcmEditsTests exposing (suite)

import Components.Pages.ServerInformationPage.SignInAndContact.FcmEdits as FcmEdits
import Expect
import Proto.Rellm exposing (FcmConfig, defaultServerConfiguration)
import Test exposing (Test, describe, test)


stored : FcmConfig
stored =
    { serviceAccountJson = ""
    , clearServiceAccount = False
    , serviceAccountSet = True
    , projectId = "rellm-push"
    , clientEmail = "push@rellm-push.iam.gserviceaccount.com"
    , usingEnvironment = False
    }


suite : Test
suite =
    describe "Sign In & Contact FCM edits"
        [ test "the form starts blank, remembering whose service account is saved" <|
            \_ ->
                Expect.equal
                    { serviceAccountJson = "", serviceAccountSet = True, projectId = "rellm-push", clientEmail = "push@rellm-push.iam.gserviceaccount.com" }
                    (FcmEdits.formFrom (Just stored))
        , test "saving untouched sends no FCM data at all, so nothing is written back from a stale snapshot" <|
            \_ ->
                (FcmEdits.apply (FcmEdits.formFrom (Just stored)) { defaultServerConfiguration | fcmConfig = Just stored }).fcmConfig
                    |> Expect.equal Nothing
        , test "a typed service account file is sent trimmed, without clearing" <|
            \_ ->
                (FcmEdits.apply (FcmEdits.formFrom (Just stored) |> FcmEdits.setServiceAccountJson "  {\"type\":\"service_account\"}\n") defaultServerConfiguration).fcmConfig
                    |> Maybe.map (\config -> ( config.serviceAccountJson, config.clearServiceAccount ))
                    |> Expect.equal (Just ( "{\"type\":\"service_account\"}", False ))
        , test "only removing sends clearServiceAccount, with no file" <|
            \_ ->
                (FcmEdits.applyRemove defaultServerConfiguration).fcmConfig
                    |> Maybe.map (\config -> ( config.serviceAccountJson, config.clearServiceAccount ))
                    |> Expect.equal (Just ( "", True ))
        , test "the environment note and the saved flag come from the stored config" <|
            \_ ->
                Expect.equal [ True, False, False, False ]
                    [ FcmEdits.isSaved (Just stored)
                    , FcmEdits.isSaved Nothing
                    , FcmEdits.usingEnvironment (Just stored)
                    , FcmEdits.usingEnvironment Nothing
                    ]
        ]
