module Components.Pages.ServerInformationPage.SignInAndContact.ApnsEdits exposing
    ( ApnsField(..)
    , ApnsForm
    , ApnsSlot(..)
    , SlotForm
    , apply
    , afterPartialSave
    , confirmedBy
    , formFrom
    , setField
    , slotOf
    , usingEnvironment
    )

{-| The pure half of the Apple Push (APNs) editor on the Sign In & Contact tab: `ApnsForm` (what an
admin is typing), `formFrom` (seeds it from the stored `ApnsConfig`) and `apply` (overlays it onto a
freshly re-fetched `ServerConfiguration`, the transform `AccountsPanel.updateServerConfig` wants).

Three slots, as the backend stores them: `Shared` (one key for both Apple environments -- or just the
team ID the other two share), `Production` and `Sandbox` (a key of their own for that environment).

The private key is write-only (`ApnsKey.privateKey` is blanked by `GetServerConfiguration`; only
`privateKeySet` says one is stored), so `formFrom` seeds it blank and sending one blank means "keep what's
stored". `apply` always sends all three slots: a slot with every field blank is a request to remove it
(the backend deletes the row; for a slot that was never saved that does nothing), a slot with IDs and a
blank key keeps its stored key.

-}

import Proto.Rellm exposing (ApnsConfig, ApnsKey, ServerConfiguration)


type ApnsSlot
    = SharedSlot
    | ProductionSlot
    | SandboxSlot


type ApnsField
    = TeamIdField
    | KeyIdField
    | PrivateKeyField


type alias SlotForm =
    { teamId : String
    , keyId : String
    , privateKey : String

    -- A private key is already stored for this slot (the form's `privateKey` is blank regardless).
    , privateKeySet : Bool
    }


type alias ApnsForm =
    { shared : SlotForm
    , production : SlotForm
    , sandbox : SlotForm

    -- The three slots as the form opened (shared, production, sandbox): what `apply` compares against.
    , original : ( SlotForm, SlotForm, SlotForm )
    }


emptySlot : SlotForm
emptySlot =
    { teamId = "", keyId = "", privateKey = "", privateKeySet = False }


slotFrom : Maybe ApnsKey -> SlotForm
slotFrom maybeKey =
    case maybeKey of
        Just key ->
            { teamId = key.teamId, keyId = key.keyId, privateKey = "", privateKeySet = key.privateKeySet }

        Nothing ->
            emptySlot


formFrom : Maybe ApnsConfig -> ApnsForm
formFrom maybeConfig =
    let
        shared : SlotForm
        shared =
            slotFrom (maybeConfig |> Maybe.andThen .shared)

        production : SlotForm
        production =
            slotFrom (maybeConfig |> Maybe.andThen .production)

        sandbox : SlotForm
        sandbox =
            slotFrom (maybeConfig |> Maybe.andThen .sandbox)
    in
    { shared = shared
    , production = production
    , sandbox = sandbox
    , original = ( shared, production, sandbox )
    }


slotOf : ApnsSlot -> ApnsForm -> SlotForm
slotOf slot form =
    case slot of
        SharedSlot ->
            form.shared

        ProductionSlot ->
            form.production

        SandboxSlot ->
            form.sandbox


setField : ApnsSlot -> ApnsField -> String -> ApnsForm -> ApnsForm
setField slot field text form =
    let
        update : SlotForm -> SlotForm
        update slotForm =
            case field of
                TeamIdField ->
                    { slotForm | teamId = text }

                KeyIdField ->
                    { slotForm | keyId = text }

                PrivateKeyField ->
                    { slotForm | privateKey = text }
    in
    case slot of
        SharedSlot ->
            { form | shared = update form.shared }

        ProductionSlot ->
            { form | production = update form.production }

        SandboxSlot ->
            { form | sandbox = update form.sandbox }


keyOf : SlotForm -> ApnsKey
keyOf slotForm =
    { teamId = String.trim slotForm.teamId
    , keyId = String.trim slotForm.keyId
    , privateKey = String.trim slotForm.privateKey
    , privateKeySet = False
    }


apply : ApnsForm -> ServerConfiguration -> ServerConfiguration
apply form config =
    let
        ( originalShared, originalProduction, originalSandbox ) =
            form.original

        changed : SlotForm -> SlotForm -> Maybe ApnsKey
        changed now before =
            if now == before then
                Nothing

            else
                Just (keyOf now)

        shared : Maybe ApnsKey
        shared =
            changed form.shared originalShared

        production : Maybe ApnsKey
        production =
            changed form.production originalProduction

        sandbox : Maybe ApnsKey
        sandbox =
            changed form.sandbox originalSandbox
    in
    if shared == Nothing && production == Nothing && sandbox == Nothing then
        { config | apnsConfig = Nothing }

    else
        { config
            | apnsConfig =
                Just { shared = shared, production = production, sandbox = sandbox, usingEnvironment = False }
        }


{-| Whether the configuration a save answered with shows what the form asked for: every slot it changed is there with the typed
team and key IDs (and a stored key), or gone if it was cleared. A saved key's IDs only change together with its private key, so an
edit of just the IDs is answered with the old ones -- the editor then says why instead of closing as if it had been saved.
-}
confirmedBy : ApnsForm -> Maybe ApnsConfig -> Bool
confirmedBy form maybeConfig =
    let
        ( originalShared, originalProduction, originalSandbox ) =
            form.original

        answered : (ApnsConfig -> Maybe ApnsKey) -> Maybe ApnsKey
        answered slot =
            maybeConfig |> Maybe.andThen slot
    in
    slotConfirmed form.shared originalShared (answered .shared)
        && slotConfirmed form.production originalProduction (answered .production)
        && slotConfirmed form.sandbox originalSandbox (answered .sandbox)


slotConfirmed : SlotForm -> SlotForm -> Maybe ApnsKey -> Bool
slotConfirmed now before answer =
    if now == before then
        True

    else
        case answer of
            Nothing ->
                keyOf now == keyOf emptySlot

            Just key ->
                key.teamId == String.trim now.teamId && key.keyId == String.trim now.keyId


{-| The form after a save that was only partly confirmed: a slot the server did take is now what the server says (its typed private
key gone, so a retry never sends it again -- another admin may have rotated it since), a slot it did not stays as typed, and the
baseline is the answer, so a retry sends only the slots still waiting.
-}
afterPartialSave : ApnsForm -> Maybe ApnsConfig -> ApnsForm
afterPartialSave form maybeConfig =
    let
        ( originalShared, originalProduction, originalSandbox ) =
            form.original

        answeredForm : ApnsForm
        answeredForm =
            formFrom maybeConfig

        pick : SlotForm -> SlotForm -> SlotForm -> Maybe ApnsKey -> SlotForm
        pick now before answeredSlot answeredKey =
            if slotConfirmed now before answeredKey then
                answeredSlot

            else
                now

        answer : (ApnsConfig -> Maybe ApnsKey) -> Maybe ApnsKey
        answer slot =
            maybeConfig |> Maybe.andThen slot
    in
    { shared = pick form.shared originalShared answeredForm.shared (answer .shared)
    , production = pick form.production originalProduction answeredForm.production (answer .production)
    , sandbox = pick form.sandbox originalSandbox answeredForm.sandbox (answer .sandbox)
    , original = answeredForm.original
    }


usingEnvironment : Maybe ApnsConfig -> Bool
usingEnvironment maybeConfig =
    maybeConfig |> Maybe.map .usingEnvironment |> Maybe.withDefault False
