module Components.Pages.ServerInformationPage.MarketTab exposing (Model, Msg(..), activated, applyAppleConfig, applyMarketSettings, applyStripeConfig, init, update, view)

{-| The Market tab of `Components.Pages.ServerInformationPage` -- Stripe (`StripeConfig`, the
payment processor credentials Rellm's Market checkout/webhook flow uses) and Market
(`MarketSettings.enabled`, the public "is Rellm's Market turned on for this server" toggle that
`Pages.Market`'s multi-server browsing reads off of every federated server). Split out of a single
"Integrations" tab (see `Components.Pages.ServerInformationPage.SignInAndContactTab` for the
other half, Twilio/Bird/Preferred Providers) once that combined tab grew unwieldy -- Stripe/Market
have nothing to do with Twilio/Bird beyond both once having lived in the same file.

Unlike `MarketSettings` (deliberately public -- see its own proto doc, and
`marshaling::configuration_marshaling::to_proto`'s explicit choice not to strip it for non-admins,
since federated Market browsing needs every server to expose at least this much), `StripeConfig` is
admin-only-serialized, stripped from the unauthenticated `GetServerConfiguration` probe
`RellmServers.configurationOf` reflects. So, exactly like `ClusterTab` (`cluster_resources` is
admin-only the same way) and `SignInAndContactTab` (`twilioConfig`/`birdConfig` likewise), this
tab fires its own authenticated `GetServerConfiguration`
(`fetchAuthenticatedServerConfiguration`/`AdminMarketStatus`) once an admin account is present, and
displays _both_ `stripeConfig` and `marketSettings` off of _that_ fetch, rather than only Stripe --
simplest to keep one fetch covering everything this tab itself needs, even though `marketSettings`
alone would already be visible via the public probe. `Components.Pages.ServerInformationPage.SignInAndContactTab`
does the exact same thing independently for its own three fields, with its own separate fetch --
the two tabs don't share this fetched `ServerConfiguration`, same as any other pair of admin tabs
in this app. `Components.Pages.ServerInformationPage` dispatches `activated` (via `MarketTab.update`)
from every point its own connectivity state could plausibly have changed (`TabSelected`,
`GotOwnServerResult`'s success branch, `init`'s already-known-connected branch, and every
`SharedMsg`), via `activateMarketTab` -- see `ClusterTab`'s own doc for the full "why so many call
sites" explanation, which applies here verbatim.

`stripeSecretKey`/`stripeWebhookSigningSecret` are write-only secrets -- `GetServerConfiguration`
always blanks them (mirroring `WebPushConfig.privateVapidKey`), so `StripeEditClicked` naturally
seeds each blank with no special-casing, and each input's placeholder makes clear that leaving it
blank on Save keeps whatever's already stored. `stripePublishableKey` isn't secret (it's meant to
be embedded in client-side JS by design, same as any Stripe integration), so it's shown in plain
text even in the read-only display view.

Market's "Enabled" toggle is the ONLY field on `MarketSettings` today -- unlike Stripe's Edit view,
there's nothing else to seed, so `MarketEditClicked` only ever needs the current `enabled` value.
Turning Market off here doesn't touch `StripeConfig` at all (they're independent switches -- see
`MarketSettings`'s own proto doc) -- an admin could enable Stripe but leave Market off (mid-setup),
or leave Stripe fully unconfigured while Market is nominally "on" (misconfigured, but that's caught
at actual purchase time, not here).

-}

import Components.AppStoreConnect as AppStoreConnect
import Components.Market as Market
import Components.Pages.ServerInformationPage.Common as Common
import Effect exposing (Effect)
import Grpc
import Html exposing (Html, button, div, h3, input, p, span, text, textarea)
import Html.Attributes exposing (class, disabled, placeholder, rows, type_, value)
import Html.Events exposing (onClick, onInput)
import Proto.Rellm exposing (AppStoreApp, AppStoreConnectConfig, AppleConfig, MarketSettings, ServerConfiguration, SetUpAppStoreRequest, SetUpAppStoreResponse, StripeConfig, defaultAppStoreConnectConfig, defaultAppleConfig, defaultMarketSettings, defaultStripeConfig)
import Proto.Rellm.Rellm as Rellm
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers
import Task



-- MODEL


type alias Model =
    { stripeConfigEdit : Maybe StripeConfigEdit
    , marketSettingsEdit : Maybe MarketSettingsEdit
    , appleConfigEdit : Maybe AppleConfigEdit
    , appStoreSetup : AppStoreSetup
    , adminMarket : AdminMarketStatus
    }


{-| Connecting the server to its app through the App Store Connect API key (`SetUpAppStore`): the apps are listed first, then
one of them is chosen.
-}
type AppStoreSetup
    = AppStoreSetupIdle
    | AppStoreSetupRunning (Maybe SetUpAppStoreResponse)
    | AppStoreSetupListed SetUpAppStoreResponse
    | AppStoreSetupDone SetUpAppStoreResponse
    | AppStoreSetupFailed (Maybe SetUpAppStoreResponse) String


{-| The result of this tab's own authenticated `GetServerConfiguration` fetch -- see this module's
own doc for why it can't just read `RellmServers.configurationOf server` for `stripeConfig`.
Mirrors `ClusterTab.AdminClusterResourcesStatus` exactly, just holding the whole fetched
`ServerConfiguration` (since this tab needs both `stripeConfig` and `marketSettings` off of it).
-}
type AdminMarketStatus
    = AdminMarketNotFetched
    | FetchingAdminMarket
    | AdminMarketLoaded ServerConfiguration
    | AdminMarketFetchFailed String


type Msg
    = StripeEditClicked
    | StripeEnabledToggled
    | StripePublishableKeyChanged String
    | StripeSecretKeyChanged String
    | StripeWebhookSigningSecretChanged String
    | StripeCancelClicked
    | StripeSaveClicked
    | GotStripeSaveResult (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ))
    | MarketEditClicked
    | MarketEnabledToggled
    | MarketCancelClicked
    | MarketSaveClicked
    | GotMarketSaveResult (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ))
    | AppleEditClicked
    | AppleEnabledToggled
    | AppleBundleIdChanged String
    | AppleAllowSandboxToggled
    | ConnectIssuerIdChanged String
    | ConnectKeyIdChanged String
    | ConnectPrivateKeyChanged String
    | AppleCancelClicked
    | AppleSaveClicked
    | GotAppleSaveResult (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ))
    | AppStoreSetupClicked SetUpAppStoreRequest
    | GotAppStoreSetup (Result Grpc.Error ( Maybe AccountsPanel.Msg, SetUpAppStoreResponse ))
    | MarketTabActivated
    | GotAuthenticatedServerConfiguration (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ))


{-| Live only while the Stripe config is being edited by an admin. `secretKey`/
`webhookSigningSecret` always start blank (see module doc) -- leaving either blank on Save means
"keep whatever's already stored" (the backend splices the existing value back in when the incoming
field is empty, mirroring `WebPushConfig.privateVapidKey`'s own merge rule).
-}
type alias StripeConfigEdit =
    { enabled : Bool
    , publishableKey : String
    , secretKey : String
    , webhookSigningSecret : String
    , status : AccountsPanel.FormStatus
    }


{-| Live only while `marketSettings.enabled` is being edited by an admin.
-}
type alias MarketSettingsEdit =
    { enabled : Bool
    , status : AccountsPanel.FormStatus
    }


{-| Live only while the App Store settings (`MarketSettings.appleConfig`) are being edited by an admin. Nothing in it is
secret (see `AppleConfig`'s own proto doc), so it is seeded from what is stored like any other setting.
-}
type alias AppleConfigEdit =
    { enabled : Bool
    , bundleId : String
    , allowSandbox : Bool

    -- The App Store Connect API key (`AppStoreConnectConfig`, used to set App Store prices). The private key is write-only:
    -- it starts blank, and blank on save keeps the stored one.
    , connectIssuerId : String
    , connectKeyId : String
    , connectPrivateKey : String

    -- What the form was opened with: a save changes only what the admin changed, so one saved from a stale form can't write
    -- back another admin's newer choice of a field it never touched (sandbox purchases back on, say).
    , opened : { enabled : Bool, bundleId : String, allowSandbox : Bool, connectIssuerId : String, connectKeyId : String }
    , status : AccountsPanel.FormStatus
    }


init : Model
init =
    { stripeConfigEdit = Nothing
    , marketSettingsEdit = Nothing
    , appleConfigEdit = Nothing
    , appStoreSetup = AppStoreSetupIdle
    , adminMarket = AdminMarketNotFetched
    }


{-| `Components.Pages.ServerInformationPage` dispatches this (via `MarketTab.update`) whenever this
tab becomes the active one -- on `TabSelected TabMarket`, and at every point this page's own
connectivity state could plausibly have changed (see module doc) -- to kick off the authenticated
fetch this module's own doc describes. `MarketTabActivated`'s own constructor isn't exposed (like
every other `Msg` here), so this is the one blessed way a parent triggers it. Mirrors
`ClusterTab.activated` exactly.
-}
activated : Msg
activated =
    MarketTabActivated


adminStripeConfig : Model -> Maybe StripeConfig
adminStripeConfig model =
    case model.adminMarket of
        AdminMarketLoaded config ->
            config.stripeConfig

        _ ->
            Nothing


adminMarketSettings : Model -> Maybe MarketSettings
adminMarketSettings model =
    case model.adminMarket of
        AdminMarketLoaded config ->
            config.marketSettings

        _ ->
            Nothing



-- UPDATE


update : Shared.Model -> String -> Msg -> Model -> ( Model, Effect Msg )
update shared targetHost msg model =
    case msg of
        StripeEditClicked ->
            let
                stripeConfig : Maybe StripeConfig
                stripeConfig =
                    adminStripeConfig model
            in
            ( { model
                | stripeConfigEdit =
                    Just
                        { enabled = stripeConfig |> Maybe.map .stripeEnabled |> Maybe.withDefault False
                        , publishableKey = stripeConfig |> Maybe.map .stripePublishableKey |> Maybe.withDefault ""
                        , secretKey = ""
                        , webhookSigningSecret = ""
                        , status = AccountsPanel.Idle
                        }
              }
            , Effect.none
            )

        StripeEnabledToggled ->
            ( { model | stripeConfigEdit = model.stripeConfigEdit |> Maybe.map (\edit -> { edit | enabled = not edit.enabled }) }, Effect.none )

        StripePublishableKeyChanged text ->
            ( { model | stripeConfigEdit = model.stripeConfigEdit |> Maybe.map (\edit -> { edit | publishableKey = text }) }, Effect.none )

        StripeSecretKeyChanged text ->
            ( { model | stripeConfigEdit = model.stripeConfigEdit |> Maybe.map (\edit -> { edit | secretKey = text }) }, Effect.none )

        StripeWebhookSigningSecretChanged text ->
            ( { model | stripeConfigEdit = model.stripeConfigEdit |> Maybe.map (\edit -> { edit | webhookSigningSecret = text }) }, Effect.none )

        StripeCancelClicked ->
            ( { model | stripeConfigEdit = Nothing }, Effect.none )

        StripeSaveClicked ->
            case ( model.stripeConfigEdit, Common.adminAccountFor shared targetHost ) of
                ( Just edit, Just account ) ->
                    ( { model | stripeConfigEdit = Just { edit | status = AccountsPanel.Submitting } }
                    , AccountsPanel.updateServerConfig shared.accounts ( Just account.userId, targetHost ) (applyStripeConfig edit)
                        |> Task.attempt GotStripeSaveResult
                        |> Effect.fromCmd
                    )

                _ ->
                    ( model, Effect.none )

        GotStripeSaveResult (Ok ( maybeAccountsPanelMsg, newConfig )) ->
            ( { model | stripeConfigEdit = Nothing, adminMarket = AdminMarketLoaded newConfig }
            , Effect.batch
                [ Common.accountsPanelEffect maybeAccountsPanelMsg
                , Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.GotServerConfigSaveResult targetHost newConfig))
                ]
            )

        GotStripeSaveResult (Err err) ->
            ( { model | stripeConfigEdit = model.stripeConfigEdit |> Maybe.map (\edit -> { edit | status = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) }) }
            , Effect.none
            )

        MarketEditClicked ->
            let
                marketSettings : Maybe MarketSettings
                marketSettings =
                    adminMarketSettings model
            in
            ( { model
                | marketSettingsEdit =
                    Just
                        { enabled = marketSettings |> Maybe.map .enabled |> Maybe.withDefault False
                        , status = AccountsPanel.Idle
                        }
              }
            , Effect.none
            )

        MarketEnabledToggled ->
            ( { model | marketSettingsEdit = model.marketSettingsEdit |> Maybe.map (\edit -> { edit | enabled = not edit.enabled }) }, Effect.none )

        MarketCancelClicked ->
            ( { model | marketSettingsEdit = Nothing }, Effect.none )

        MarketSaveClicked ->
            case ( model.marketSettingsEdit, Common.adminAccountFor shared targetHost ) of
                ( Just edit, Just account ) ->
                    ( { model | marketSettingsEdit = Just { edit | status = AccountsPanel.Submitting } }
                    , AccountsPanel.updateServerConfig shared.accounts ( Just account.userId, targetHost ) (applyMarketSettings edit)
                        |> Task.attempt GotMarketSaveResult
                        |> Effect.fromCmd
                    )

                _ ->
                    ( model, Effect.none )

        GotMarketSaveResult (Ok ( maybeAccountsPanelMsg, newConfig )) ->
            ( { model | marketSettingsEdit = Nothing, adminMarket = AdminMarketLoaded newConfig }
            , Effect.batch
                [ Common.accountsPanelEffect maybeAccountsPanelMsg
                , Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.GotServerConfigSaveResult targetHost newConfig))
                ]
            )

        GotMarketSaveResult (Err err) ->
            ( { model | marketSettingsEdit = model.marketSettingsEdit |> Maybe.map (\edit -> { edit | status = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) }) }
            , Effect.none
            )

        AppleEditClicked ->
            let
                appleConfig : Maybe AppleConfig
                appleConfig =
                    adminMarketSettings model |> Maybe.andThen .appleConfig

                connectConfig : Maybe AppStoreConnectConfig
                connectConfig =
                    adminConnectConfig model

                opened : { enabled : Bool, bundleId : String, allowSandbox : Bool, connectIssuerId : String, connectKeyId : String }
                opened =
                    { enabled = appleConfig |> Maybe.map .appleEnabled |> Maybe.withDefault False
                    , bundleId = appleConfig |> Maybe.map .appleBundleId |> Maybe.withDefault ""
                    , allowSandbox = appleConfig |> Maybe.map .appleAllowSandbox |> Maybe.withDefault False
                    , connectIssuerId = connectConfig |> Maybe.map .connectIssuerId |> Maybe.withDefault ""
                    , connectKeyId = connectConfig |> Maybe.map .connectKeyId |> Maybe.withDefault ""
                    }
            in
            ( { model
                | appleConfigEdit =
                    Just
                        { enabled = opened.enabled
                        , bundleId = opened.bundleId
                        , allowSandbox = opened.allowSandbox
                        , connectIssuerId = opened.connectIssuerId
                        , connectKeyId = opened.connectKeyId
                        , connectPrivateKey = ""
                        , opened = opened
                        , status = AccountsPanel.Idle
                        }
              }
            , Effect.none
            )

        AppleEnabledToggled ->
            ( { model | appleConfigEdit = model.appleConfigEdit |> Maybe.map (\edit -> { edit | enabled = not edit.enabled }) }, Effect.none )

        AppleBundleIdChanged text ->
            ( { model | appleConfigEdit = model.appleConfigEdit |> Maybe.map (\edit -> { edit | bundleId = text }) }, Effect.none )

        AppleAllowSandboxToggled ->
            ( { model | appleConfigEdit = model.appleConfigEdit |> Maybe.map (\edit -> { edit | allowSandbox = not edit.allowSandbox }) }, Effect.none )

        ConnectIssuerIdChanged text ->
            ( { model | appleConfigEdit = model.appleConfigEdit |> Maybe.map (\edit -> { edit | connectIssuerId = text }) }, Effect.none )

        ConnectKeyIdChanged text ->
            ( { model | appleConfigEdit = model.appleConfigEdit |> Maybe.map (\edit -> { edit | connectKeyId = text }) }, Effect.none )

        ConnectPrivateKeyChanged text ->
            ( { model | appleConfigEdit = model.appleConfigEdit |> Maybe.map (\edit -> { edit | connectPrivateKey = text }) }, Effect.none )

        AppleCancelClicked ->
            ( { model | appleConfigEdit = Nothing }, Effect.none )

        AppleSaveClicked ->
            case ( model.appleConfigEdit, Common.adminAccountFor shared targetHost ) of
                ( Just edit, Just account ) ->
                    ( { model | appleConfigEdit = Just { edit | status = AccountsPanel.Submitting } }
                    , AccountsPanel.updateServerConfig shared.accounts ( Just account.userId, targetHost ) (applyAppleConfig edit)
                        |> Task.attempt GotAppleSaveResult
                        |> Effect.fromCmd
                    )

                _ ->
                    ( model, Effect.none )

        GotAppleSaveResult (Ok ( maybeAccountsPanelMsg, newConfig )) ->
            ( { model | appleConfigEdit = Nothing, adminMarket = AdminMarketLoaded newConfig }
            , Effect.batch
                [ Common.accountsPanelEffect maybeAccountsPanelMsg
                , Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.GotServerConfigSaveResult targetHost newConfig))
                ]
            )

        GotAppleSaveResult (Err err) ->
            ( { model | appleConfigEdit = model.appleConfigEdit |> Maybe.map (\edit -> { edit | status = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) }) }
            , Effect.none
            )

        AppStoreSetupClicked request ->
            case Common.adminAccountFor shared targetHost of
                Just account ->
                    ( { model | appStoreSetup = AppStoreSetupRunning (listedApps model.appStoreSetup) }
                    , Market.setUpAppStore shared.accounts ( Just account.userId, targetHost ) request
                        |> Task.attempt GotAppStoreSetup
                        |> Effect.fromCmd
                    )

                Nothing ->
                    ( model, Effect.none )

        GotAppStoreSetup (Ok ( maybeAccountsPanelMsg, response )) ->
            if String.isEmpty response.configuredBundleId then
                ( { model | appStoreSetup = AppStoreSetupListed response }, Common.accountsPanelEffect maybeAccountsPanelMsg )

            else
                -- The server saved the App Store settings itself: read them back, as after a save made here.
                ( { model | appStoreSetup = AppStoreSetupDone response }
                , Effect.batch
                    [ Common.accountsPanelEffect maybeAccountsPanelMsg
                    , case Common.adminAccountFor shared targetHost of
                        Just account ->
                            fetchAuthenticatedServerConfiguration GotAppleSaveResult shared targetHost account

                        Nothing ->
                            Effect.none
                    ]
                )

        GotAppStoreSetup (Err err) ->
            ( { model | appStoreSetup = AppStoreSetupFailed (listedApps model.appStoreSetup) (AccountsPanel.grpcErrorToString err) }, Effect.none )

        MarketTabActivated ->
            case ( model.adminMarket, Common.adminAccountFor shared targetHost ) of
                ( AdminMarketNotFetched, Just account ) ->
                    ( { model | adminMarket = FetchingAdminMarket }
                    , fetchAuthenticatedServerConfiguration GotAuthenticatedServerConfiguration shared targetHost account
                    )

                ( AdminMarketFetchFailed _, Just account ) ->
                    ( { model | adminMarket = FetchingAdminMarket }
                    , fetchAuthenticatedServerConfiguration GotAuthenticatedServerConfiguration shared targetHost account
                    )

                _ ->
                    ( model, Effect.none )

        GotAuthenticatedServerConfiguration (Ok ( maybeAccountsPanelMsg, config )) ->
            ( { model | adminMarket = AdminMarketLoaded config }
            , Common.accountsPanelEffect maybeAccountsPanelMsg
            )

        GotAuthenticatedServerConfiguration (Err err) ->
            ( { model | adminMarket = AdminMarketFetchFailed (AccountsPanel.grpcErrorToString err) }, Effect.none )


{-| `stripe_config`/`market_settings` off of the unauthenticated `GetServerConfiguration` every
other tab reads via `RellmServers.configurationOf` are, respectively, stripped and public (see
module doc) -- this fetches both fresh, authenticated as `account`, the same way
`AccountsPanel.updateServerConfig` does before writing. Mirrors
`ClusterTab.fetchAuthenticatedServerConfiguration`, but answers with `toMsg`.
-}
fetchAuthenticatedServerConfiguration : (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ) -> Msg) -> Shared.Model -> String -> RellmAccount -> Effect Msg
fetchAuthenticatedServerConfiguration toMsg shared targetHost account =
    AccountsPanel.performWithAccountServer shared.accounts
        ( Just account.userId, targetHost )
        (\server token ->
            Grpc.new Rellm.getServerConfiguration {}
                |> Grpc.setHost (RellmServers.rellmServerUrl server)
                |> RellmServers.withAccessToken (Just token)
                |> Grpc.toTask
        )
        |> Task.attempt toMsg
        |> Effect.fromCmd


{-| `StripeSaveClicked`'s transform, passed to `AccountsPanel.updateServerConfig` the same way
every other editor's transform is. Never nulls `stripeConfig` out -- `stripeEnabled` is itself the
field that means "off," so disabling just flips that bool while `publishableKey` (and whatever's
stored for `secretKey`/`webhookSigningSecret`, left untouched when the edit's own field is blank)
stay put, letting an admin flip Stripe off and back on without re-entering credentials.
-}
applyStripeConfig : StripeConfigEdit -> ServerConfiguration -> ServerConfiguration
applyStripeConfig edit config =
    let
        existing : StripeConfig
        existing =
            Maybe.withDefault defaultStripeConfig config.stripeConfig
    in
    { config
        | stripeConfig =
            Just
                { existing
                    | stripeEnabled = edit.enabled
                    , stripePublishableKey = edit.publishableKey
                    , stripeSecretKey = edit.secretKey
                    , stripeWebhookSigningSecret = edit.webhookSigningSecret
                }
    }


applyMarketSettings : MarketSettingsEdit -> ServerConfiguration -> ServerConfiguration
applyMarketSettings edit config =
    let
        existing : MarketSettings
        existing =
            Maybe.withDefault defaultMarketSettings config.marketSettings
    in
    { config | marketSettings = Just { existing | enabled = edit.enabled } }


{-| Applies the fields the admin changed to the `marketSettings.appleConfig` the server has *now* (fetched just before the save),
keeping everything else -- the rest of `marketSettings` (`Market Enabled`) and the Apple settings the form left alone -- as stored.
-}
applyAppleConfig : AppleConfigEdit -> ServerConfiguration -> ServerConfiguration
applyAppleConfig edit config =
    let
        existing : MarketSettings
        existing =
            Maybe.withDefault defaultMarketSettings config.marketSettings

        current : AppleConfig
        current =
            Maybe.withDefault defaultAppleConfig existing.appleConfig

        changed : a -> a -> a -> a
        changed opened shown stored =
            if shown /= opened then
                shown

            else
                stored

        -- The API key is sent only when the admin touched it (a new private key, or different IDs); otherwise the server keeps
        -- what it has, and one saved from a stale form can't write back old IDs.
        connectTouched : Bool
        connectTouched =
            String.trim edit.connectPrivateKey
                /= ""
                || String.trim edit.connectIssuerId
                /= String.trim edit.opened.connectIssuerId
                || String.trim edit.connectKeyId
                /= String.trim edit.opened.connectKeyId
    in
    { config
        | appStoreConnectConfig =
            if connectTouched then
                Just
                    { defaultAppStoreConnectConfig
                        | connectIssuerId = String.trim edit.connectIssuerId
                        , connectKeyId = String.trim edit.connectKeyId
                        , connectPrivateKey = String.trim edit.connectPrivateKey
                    }

            else
                config.appStoreConnectConfig
        , marketSettings =
            Just
                { existing
                    | appleConfig =
                        Just
                            { current
                                | appleEnabled = changed edit.opened.enabled edit.enabled current.appleEnabled
                                , appleBundleId = changed (String.trim edit.opened.bundleId) (String.trim edit.bundleId) current.appleBundleId
                                , appleAllowSandbox = changed edit.opened.allowSandbox edit.allowSandbox current.appleAllowSandbox
                            }
                }
    }



-- VIEW


view : Maybe RellmAccount -> Model -> Html Msg
view maybeAdminAccount model =
    div [ class "server-details-tab-content server-details-integrations" ]
        (case model.adminMarket of
            FetchingAdminMarket ->
                [ span [ class "server-details-feature-settings-value" ] [ text "Loading…" ] ]

            AdminMarketNotFetched ->
                [ span [ class "server-details-feature-settings-value" ] [ text "Loading…" ] ]

            AdminMarketFetchFailed err ->
                [ span [ class "server-details-feature-settings-value" ] [ text ("Failed to load Market settings: " ++ err) ] ]

            AdminMarketLoaded _ ->
                [ div []
                    (case model.marketSettingsEdit of
                        Just edit ->
                            marketEditView edit

                        Nothing ->
                            marketDisplayView maybeAdminAccount (adminMarketSettings model)
                    )
                , div []
                    (case model.stripeConfigEdit of
                        Just edit ->
                            stripeEditView edit

                        Nothing ->
                            stripeDisplayView maybeAdminAccount (adminStripeConfig model)
                    )
                , div []
                    (case model.appleConfigEdit of
                        Just edit ->
                            appleEditView
                                (adminConnectConfig model |> Maybe.map .connectPrivateKeySet |> Maybe.withDefault False)
                                edit

                        Nothing ->
                            appleDisplayView maybeAdminAccount
                                (adminMarketSettings model |> Maybe.andThen .appleConfig)
                                (adminConnectConfig model)
                                model.appStoreSetup
                    )
                ]
        )


{-| The App Store Connect API key as the server reports it to an admin (the private key is never included). -}
adminConnectConfig : Model -> Maybe AppStoreConnectConfig
adminConnectConfig model =
    case model.adminMarket of
        AdminMarketLoaded config ->
            config.appStoreConnectConfig

        _ ->
            Nothing


marketDisplayView : Maybe RellmAccount -> Maybe MarketSettings -> List (Html Msg)
marketDisplayView maybeAdminAccount marketSettings =
    [ h3 [ class "section-title" ] [ text "Market" ]
    , Common.settingsRow "Market Enabled" (Common.switchDisplay (marketSettings |> Maybe.map .enabled |> Maybe.withDefault False))
    , case maybeAdminAccount of
        Just _ ->
            button [ class "server-details-rename-button", onClick MarketEditClicked ] [ text "Edit Market Settings" ]

        Nothing ->
            text ""
    ]


marketEditView : MarketSettingsEdit -> List (Html Msg)
marketEditView edit =
    [ h3 [ class "section-title" ] [ text "Market" ]
    , Common.settingsRow "Market Enabled" (Common.flagSwitch edit.enabled MarketEnabledToggled)
    , div [ class "server-details-feature-settings-actions" ]
        [ Common.editSaveButton MarketSaveClicked edit.status
        , Common.editCancelButton MarketCancelClicked edit.status
        ]
    , Common.editErrorView edit.status
    ]


stripeDisplayView : Maybe RellmAccount -> Maybe StripeConfig -> List (Html Msg)
stripeDisplayView maybeAdminAccount stripeConfig =
    [ h3 [ class "section-title" ] [ text "Stripe" ]
    , Common.settingsRow "Stripe Enabled" (Common.switchDisplay (stripeConfig |> Maybe.map .stripeEnabled |> Maybe.withDefault False))
    , Common.settingsRow "Publishable Key" (span [ class "server-details-feature-settings-value" ] [ text (stripeConfig |> Maybe.map .stripePublishableKey |> Maybe.andThen emptyToNothing |> Maybe.withDefault "—") ])
    , case maybeAdminAccount of
        Just _ ->
            button [ class "server-details-rename-button", onClick StripeEditClicked ] [ text "Edit Stripe Settings" ]

        Nothing ->
            text ""
    ]


stripeEditView : StripeConfigEdit -> List (Html Msg)
stripeEditView edit =
    [ h3 [ class "section-title" ] [ text "Stripe" ]
    , Common.settingsRow "Stripe Enabled" (Common.flagSwitch edit.enabled StripeEnabledToggled)
    , Common.settingsRow "Publishable Key"
        (input
            [ class "server-details-rename-input"
            , placeholder "pk_live_xxxxxxxxxxxxxxxxxxxxxxxx"
            , value edit.publishableKey
            , onInput StripePublishableKeyChanged
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        )
    , Common.settingsRow "Secret Key"
        (input
            [ type_ "password"
            , class "server-details-rename-input"
            , placeholder "Enter to change"
            , value edit.secretKey
            , onInput StripeSecretKeyChanged
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        )
    , Common.settingsRow "Webhook Signing Secret"
        (input
            [ type_ "password"
            , class "server-details-rename-input"
            , placeholder "Enter to change"
            , value edit.webhookSigningSecret
            , onInput StripeWebhookSigningSecretChanged
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        )
    , div [ class "server-details-feature-settings-actions" ]
        [ Common.editSaveButton StripeSaveClicked edit.status
        , Common.editCancelButton StripeCancelClicked edit.status
        ]
    , Common.editErrorView edit.status
    ]


appleDisplayView : Maybe RellmAccount -> Maybe AppleConfig -> Maybe AppStoreConnectConfig -> AppStoreSetup -> List (Html Msg)
appleDisplayView maybeAdminAccount appleConfig connectConfig appStoreSetup =
    [ h3 [ class "section-title" ] [ text "App Store" ]
    , Common.settingsRow "App Store Enabled" (Common.switchDisplay (appleConfig |> Maybe.map .appleEnabled |> Maybe.withDefault False))
    , Common.settingsRow "App Bundle ID" (span [ class "server-details-feature-settings-value" ] [ text (appleConfig |> Maybe.map .appleBundleId |> Maybe.andThen emptyToNothing |> Maybe.withDefault "—") ])
    , Common.settingsRow "Accept Sandbox Purchases" (Common.switchDisplay (appleConfig |> Maybe.map .appleAllowSandbox |> Maybe.withDefault False))
    , Common.settingsRow "App Store Connect API Key"
        (span [ class "server-details-feature-settings-value" ]
            [ text
                (case connectConfig of
                    Just connect ->
                        if connect.usingEnvironment then
                            "In use from the server's environment (rellm deploy app_store_connect_key)"

                        else
                            connect.connectKeyId
                                ++ (if connect.connectPrivateKeySet then
                                        " (private key saved)"

                                    else
                                        " (no private key)"
                                   )

                    Nothing ->
                        "—"
                )
            ]
        )
    , appleSetupNote
    , AppStoreConnect.linksView
        [ AppStoreConnect.apiKeysLink
        , AppStoreConnect.agreementsLink
        , ( "This app in App Store Connect (App Information has its server notification URLs)", AppStoreConnect.appPage (appleConfig |> Maybe.map .appleAppId |> Maybe.withDefault "") "info" )
        , AppStoreConnect.notificationsHelpLink
        , AppStoreConnect.reviewHelpLink
        ]
    , case maybeAdminAccount of
        Just _ ->
            div []
                [ if connectConfig |> Maybe.map (\c -> c.usingEnvironment || c.connectPrivateKeySet) |> Maybe.withDefault False then
                    appStoreSetupView appStoreSetup

                  else
                    text ""
                , button [ class "server-details-rename-button", onClick AppleEditClicked ] [ text "Edit App Store Settings" ]
                ]

        Nothing ->
            text ""
    ]


{-| The apps the last listing named, kept on screen while one is being set up. -}
listedApps : AppStoreSetup -> Maybe SetUpAppStoreResponse
listedApps setup =
    case setup of
        AppStoreSetupIdle ->
            Nothing

        AppStoreSetupRunning listed ->
            listed

        AppStoreSetupListed listed ->
            Just listed

        AppStoreSetupDone listed ->
            Just listed

        AppStoreSetupFailed listed _ ->
            listed


{-| "Connect to App Store Connect": lists the apps the API key can see, and sets the server up with the one chosen -- its bundle
ID here, and this server's notification address there.
-}
appStoreSetupView : AppStoreSetup -> Html Msg
appStoreSetupView setup =
    let
        running : Bool
        running =
            case setup of
                AppStoreSetupRunning _ ->
                    True

                _ ->
                    False
    in
    div []
        ((case setup of
            AppStoreSetupDone done ->
                Common.settingsNote
                    ("Connected to "
                        ++ done.configuredBundleId
                        ++ ". The App Store is on here, and the app's notifications come to "
                        ++ done.notificationUrl
                        ++ ". Next: \"Create In App Store\" on the products of the Market page."
                    )

            _ ->
                button
                    [ class "server-details-rename-button"
                    , onClick (AppStoreSetupClicked { bundleId = "", replaceNotificationUrl = False })
                    , disabled running
                    ]
                    [ text
                        (if running then
                            "Asking App Store Connect…"

                         else
                            "Connect to App Store Connect"
                        )
                    ]
         )
            :: (case setup of
                    AppStoreSetupDone _ ->
                        []

                    _ ->
                        appChoicesView running (listedApps setup)
               )
            ++ [ case setup of
                    AppStoreSetupFailed _ err ->
                        p [ class "market-apple-price-error" ] [ text (AppStoreConnect.errorText err) ]

                    _ ->
                        text ""
               ]
        )


appChoicesView : Bool -> Maybe SetUpAppStoreResponse -> List (Html Msg)
appChoicesView running maybeListed =
    case maybeListed of
        Just listed ->
            if List.isEmpty listed.apps then
                [ Common.settingsNote "The API key's team has no apps in App Store Connect." ]

            else
                List.map (appChoiceView running listed.notificationUrl) listed.apps

        Nothing ->
            []


appChoiceView : Bool -> String -> AppStoreApp -> Html Msg
appChoiceView running notificationUrl app =
    let
        replaces : Bool
        replaces =
            AppStoreConnect.needsReplacing notificationUrl app
    in
    div []
        [ Common.settingsRow (app.name ++ " (" ++ app.bundleId ++ ")")
            (button
                [ class "server-details-rename-button"
                , onClick (AppStoreSetupClicked { bundleId = app.bundleId, replaceNotificationUrl = replaces })
                , disabled running
                ]
                [ text
                    (if replaces then
                        "Use This App, Moving Its Notifications Here"

                     else
                        "Use This App"
                    )
                ]
            )
        , Common.settingsNote (AppStoreConnect.appStoreAppStatus notificationUrl app ++ ".")
        ]


appleEditView : Bool -> AppleConfigEdit -> List (Html Msg)
appleEditView privateKeySaved edit =
    [ h3 [ class "section-title" ] [ text "App Store" ]
    , Common.settingsRow "App Store Enabled" (Common.flagSwitch edit.enabled AppleEnabledToggled)
    , Common.settingsRow "App Bundle ID"
        (input
            [ class "server-details-rename-input"
            , placeholder "org.rellm.app"
            , value edit.bundleId
            , onInput AppleBundleIdChanged
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        )
    , Common.settingsRow "Accept Sandbox Purchases" (Common.flagSwitch edit.allowSandbox AppleAllowSandboxToggled)
    , Common.settingsNote "Sandbox purchases (TestFlight, App Review) are free for anyone to make: leave this off on a live server except while testing."
    , Common.settingsRow "Connect Issuer ID"
        (input
            [ class "server-details-rename-input"
            , placeholder "69a6de70-…"
            , value edit.connectIssuerId
            , onInput ConnectIssuerIdChanged
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        )
    , Common.settingsRow "Connect Key ID"
        (input
            [ class "server-details-rename-input"
            , placeholder "2X9R4HXF34"
            , value edit.connectKeyId
            , onInput ConnectKeyIdChanged
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        )
    , Common.settingsRow "Connect Private Key"
        (textarea
            [ class "server-details-rename-input"
            , placeholder
                (if privateKeySaved then
                    "A private key is saved. Paste a new .p8 file's contents to replace it."

                 else
                    "-----BEGIN PRIVATE KEY----- … (the .p8 file's contents)"
                )
            , value edit.connectPrivateKey
            , onInput ConnectPrivateKeyChanged
            , disabled (edit.status == AccountsPanel.Submitting)
            , rows 4
            ]
            []
        )
    , Common.settingsNote "Optional. An App Store Connect API key (Users and Access, Integrations, App Store Connect API; role App Manager or Admin) lets this server connect itself to its app, create its products in the App Store and set their prices. The private key is never shown again once saved; leave it blank to keep the one saved. Clear all three fields to remove the key. Whoever runs the server can set the key up with \"rellm deploy app_store_connect_key\" instead; a key saved here is used in its place. Note that for a one-time product the \"Set App Store Price\" button replaces the product's whole manual price schedule in App Store Connect with the one US price: regional price overrides and scheduled price changes made there are removed (subscriptions keep their other territories and existing subscribers' prices)."
    , div [ class "server-details-feature-settings-actions" ]
        [ Common.editSaveButton AppleSaveClicked edit.status
        , Common.editCancelButton AppleCancelClicked edit.status
        ]
    , Common.editErrorView edit.status
    ]


{-| What an admin has to do in App Store Connect for the native app's purchases to reach this server.
-}
appleSetupNote : Html Msg
appleSetupNote =
    Common.settingsNote
        "The native iOS/macOS app sells Market products through the App Store. With an App Store Connect API key set up, \"Connect to App Store Connect\" here turns the App Store on for the app you pick and points its server notifications (how the server learns of cancellations and refunds) at this server; then \"Create In App Store\" on each product of the Market page makes its in-app purchase, at the web price plus 18%, which covers Apple's 15% commission. What stays by hand in App Store Connect: a screenshot of each product for App Review, and submitting them with a version of the app (App Review buys in the sandbox: keep Accept Sandbox Purchases on until they are approved). Without a key, do all of it there: one-time products as non-consumable, monthly/annual ones as auto-renewable subscriptions each in a subscription group of its own (a person can hold only one per group), notifications as version 2 for production and sandbox at /webhooks/apple on this server's backend host, and each product's identifier entered on the product here."


emptyToNothing : String -> Maybe String
emptyToNothing str =
    if String.isEmpty str then
        Nothing

    else
        Just str
