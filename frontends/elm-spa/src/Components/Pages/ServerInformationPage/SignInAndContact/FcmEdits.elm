module Components.Pages.ServerInformationPage.SignInAndContact.FcmEdits exposing
    ( FcmForm
    , apply
    , applyRemove
    , formFrom
    , isSaved
    , setServiceAccountJson
    , usingEnvironment
    )

{-| The pure half of the Firebase Push (FCM) editor on the Sign In & Contact tab: `FcmForm` (what an admin is typing),
`formFrom` (seeds it from the stored `FcmConfig`) and `apply` / `applyRemove` (overlay it onto a freshly re-fetched
`ServerConfiguration`, the transforms `AccountsPanel.updateServerConfig` wants). The Android counterpart of `ApnsEdits`, with
one credential instead of three slots.

The service account file is write-only (`FcmConfig.serviceAccountJson` is blanked by `GetServerConfiguration`; only
`serviceAccountSet`, the project and the account's email say one is stored), so `formFrom` seeds it blank. `apply` sends a
typed file (trimmed) and otherwise sends *nothing at all* -- never an echo of what the server returned -- so a save of
some other setting can't write back a stale copy. A saved key is only ever removed by `applyRemove`
(`clearServiceAccount`).

-}

import Proto.Rellm exposing (FcmConfig, ServerConfiguration)


type alias FcmForm =
    { serviceAccountJson : String

    -- A service account is already stored (the form's `serviceAccountJson` is blank regardless), and whose it is.
    , serviceAccountSet : Bool
    , projectId : String
    , clientEmail : String
    }


formFrom : Maybe FcmConfig -> FcmForm
formFrom maybeConfig =
    case maybeConfig of
        Just config ->
            { serviceAccountJson = ""
            , serviceAccountSet = config.serviceAccountSet
            , projectId = config.projectId
            , clientEmail = config.clientEmail
            }

        Nothing ->
            { serviceAccountJson = "", serviceAccountSet = False, projectId = "", clientEmail = "" }


setServiceAccountJson : String -> FcmForm -> FcmForm
setServiceAccountJson text form =
    { form | serviceAccountJson = text }


{-| Something typed to send: saving an empty form changes nothing, so the editor offers no Save for it.
-}
canSave : FcmForm -> Bool
canSave form =
    String.trim form.serviceAccountJson /= ""


apply : FcmForm -> ServerConfiguration -> ServerConfiguration
apply form config =
    if canSave form then
        { config
            | fcmConfig =
                Just
                    { serviceAccountJson = String.trim form.serviceAccountJson
                    , clearServiceAccount = False
                    , serviceAccountSet = False
                    , projectId = ""
                    , clientEmail = ""
                    , usingEnvironment = False
                    }
        }

    else
        { config | fcmConfig = Nothing }


{-| Removes the saved service account (the server falls back to its `FCM_SERVICE_ACCOUNT_JSON`, if it has one).
-}
applyRemove : ServerConfiguration -> ServerConfiguration
applyRemove config =
    { config
        | fcmConfig =
            Just
                { serviceAccountJson = ""
                , clearServiceAccount = True
                , serviceAccountSet = False
                , projectId = ""
                , clientEmail = ""
                , usingEnvironment = False
                }
    }


isSaved : Maybe FcmConfig -> Bool
isSaved maybeConfig =
    maybeConfig |> Maybe.map .serviceAccountSet |> Maybe.withDefault False


usingEnvironment : Maybe FcmConfig -> Bool
usingEnvironment maybeConfig =
    maybeConfig |> Maybe.map .usingEnvironment |> Maybe.withDefault False
