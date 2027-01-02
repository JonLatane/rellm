module Components.Pages.ServerInformationPage.SettingsTab exposing (FeatureSettingsEdit, FeatureSettingsSet(..), Model, Msg(..), ServerPermissionsSet(..), applyFeatureSettingsFor, applyPermissionsFor, applySharedMsg, init, update, view)

{-| The Settings tab of `Components.Pages.ServerInformationPage` -- the three server-wide grantable
permission sets (Anonymous/Default/Basic User Permissions, `permissionsSection`, one per
`ServerPermissionsSet`) and the five per-feature settings sections (People/Groups/Posts/Events/
Media, `featureSettingsSection`, one per `FeatureSettingsSet`). Both mirror
`Components.Pages.UserProfilePage`'s own Permissions editor, just reading/writing a
`ServerConfiguration` (via `AccountsPanel.updateServerConfig`, the shared "fetch fresh copy, then
write" RPC helper) instead of a `User`'s `permissions`.
-}

import Components.MediaMaintenance as MediaMaintenance
import Components.Pages.ServerInformationPage.Common as Common
import Components.Posts as Posts
import Components.Users as Users
import Effect exposing (Effect)
import Grpc
import Html exposing (Html, button, div, h3, input, option, p, select, span, text)
import Html.Attributes exposing (disabled, selected, value)
import Html.Events exposing (onClick, onInput)
import Proto.Rellm exposing (EmbeddingModel, SearchSettings, ServerConfiguration, defaultEventSettings, defaultFeatureSettings, defaultMediaSettings, defaultPostSettings, defaultSearchSettings)
import Proto.Rellm.CalendarDisplayMode exposing (CalendarDisplayMode(..))
import Proto.Rellm.DefaultPostsSort exposing (DefaultPostsSort(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Permission exposing (Permission(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Protobuf.Types.Int64 exposing (Int64)
import Set exposing (Set)
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.ByteFormat as ByteFormat
import Shared.Conversions as Conversions
import Shared.Time as SharedTime
import Task
import Time
import UI.Classes exposing (classes, openClosedClass)



-- MODEL


type alias Model =
    { anonymousPermissionsEdit : Maybe PermissionsEdit
    , defaultPermissionsEdit : Maybe PermissionsEdit
    , basicPermissionsEdit : Maybe PermissionsEdit
    , peopleSettingsEdit : Maybe FeatureSettingsEdit
    , groupSettingsEdit : Maybe FeatureSettingsEdit
    , postSettingsEdit : Maybe FeatureSettingsEdit
    , eventSettingsEdit : Maybe FeatureSettingsEdit
    , mediaSettingsEdit : Maybe FeatureSettingsEdit
    , collapsedFeatureSettings : Set String
    , mediaMaintenanceStatus : MediaMaintenanceStatus

    -- The Search section's "Semantic Search" switch saves the moment it's flipped (a single
    -- boolean, no Save/Cancel), so only its in-flight/error state lives here.
    , searchSettingsStatus : AccountsPanel.FormStatus
    }


{-| What the Media Settings section's "Delete Link Preview Images"/"Delete Unowned Media" buttons last did
-- `MediaMaintenanceRunning` while one's RPC is in flight (both buttons disabled), then
`MediaMaintenanceDone`/`MediaMaintenanceFailed` with a message shown beneath them.
-}
type MediaMaintenanceStatus
    = MediaMaintenanceIdle
    | MediaMaintenanceRunning
    | MediaMaintenanceDone String
    | MediaMaintenanceFailed String


type Msg
    = PermissionsEditClicked ServerPermissionsSet
    | PermissionRemoveClicked ServerPermissionsSet Permission
    | PermissionAddSelectionChanged ServerPermissionsSet String
    | PermissionAddClicked ServerPermissionsSet
    | PermissionsCancelClicked ServerPermissionsSet
    | PermissionsSaveClicked ServerPermissionsSet
    | GotPermissionsSaveResult ServerPermissionsSet (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ))
    | FeatureSettingsSectionToggled FeatureSettingsSet
    | FeatureSettingsEditClicked FeatureSettingsSet
    | FeatureSettingsModerationChanged FeatureSettingsSet String
    | FeatureSettingsVisibilityChanged FeatureSettingsSet String
    | FeatureSettingsAliasSingularChanged FeatureSettingsSet String
    | FeatureSettingsAliasPluralChanged FeatureSettingsSet String
    | FeatureSettingsEnableRepliesToggled FeatureSettingsSet
    | FeatureSettingsDefaultSortChanged FeatureSettingsSet String
    | FeatureSettingsCalendarLookbackDaysChanged FeatureSettingsSet String
    | FeatureSettingsCalendarDisplayModeChanged FeatureSettingsSet String
    | FeatureSettingsShowStartedOrLongEventsToggled FeatureSettingsSet
    | FeatureSettingsAnonymousStarsToggled FeatureSettingsSet
    | FeatureSettingsLicensedMediaGloballyToggled FeatureSettingsSet
    | FeatureSettingsBlockCorsToggled FeatureSettingsSet
    | FeatureSettingsHlsStreamingToggled FeatureSettingsSet
    | FeatureSettingsGenerateLinkPreviewImagesToggled FeatureSettingsSet
    | FeatureSettingsPreferMetadataForLinkPreviewImagesToggled FeatureSettingsSet
    | SemanticSearchToggled
    | GotSemanticSearchSaveResult (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ))
    | DeleteLinkPreviewImagesClicked
    | DeleteUnownedMediaClicked
    | GotDeleteUnownedMediaResult (Result Grpc.Error ( Maybe AccountsPanel.Msg, () ))
    | FeatureSettingsMediaAllocationTextChanged FeatureSettingsSet String
    | FeatureSettingsMediaAllocationUnitChanged FeatureSettingsSet String
    | FeatureSettingsServerMediaAllocationTextChanged FeatureSettingsSet String
    | FeatureSettingsServerMediaAllocationUnitChanged FeatureSettingsSet String
    | FeatureSettingsCancelClicked FeatureSettingsSet
    | FeatureSettingsSaveClicked FeatureSettingsSet
    | GotFeatureSettingsSaveResult FeatureSettingsSet (Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration ))


{-| Which of `ServerConfiguration`'s three grantable-permission-list fields a
`permissionsSection`/`PermissionsEdit` is for -- lets `view` reuse the exact same editing machinery
for all three (Anonymous/Default/Basic) rather than tripling it, the way
`Components.Pages.UserProfilePage` doesn't need to since it only ever edits one user's own
`permissions`.
-}
type ServerPermissionsSet
    = AnonymousPermissions
    | DefaultPermissions
    | BasicPermissions


{-| Live only while one of the three server-wide permission sets (see `ServerPermissionsSet`) is
being edited by an admin -- `pending` is the in-progress set, `addSelection` is whatever the "Add
Permission" `<select>` currently has chosen (always one of `Components.Users.configurableServerPermissions`
not already in `pending`, see `resolveAddSelection`).
-}
type alias PermissionsEdit =
    { pending : List Permission
    , addSelection : Maybe Permission
    , status : AccountsPanel.FormStatus
    }


{-| Which of `ServerConfiguration`'s five per-feature settings a `featureSettingsSection`/
`FeatureSettingsEdit` is for -- lets `view` reuse the same editing machinery for
People/Groups/Posts/Events/Media, the same way `ServerPermissionsSet` does for the three
permission lists. `PostFeatureSettings`/`EventFeatureSettings` back `ServerConfiguration`'s
`PostSettings`/`EventSettings` fields (which also carry `enableReplies`, left untouched by this
editor -- see `applyFeatureSettingsFor`); the other three all back a plain `FeatureSettings`/
`MediaSettings`.
-}
type FeatureSettingsSet
    = PeopleFeatureSettings
    | GroupFeatureSettings
    | PostFeatureSettings
    | EventFeatureSettings
    | MediaFeatureSettings


{-| Live only while one of the five per-feature settings (see `FeatureSettingsSet`) is being
edited by an admin -- mirrors `PermissionsEdit`, just over `FeatureSettings`/`PostSettings`/
`EventSettings`/`MediaSettings`'s shared fields. Not every field applies to every
`FeatureSettingsSet` (`MediaSettings` has no alias, People/Groups have no `enableReplies`, only
Events have a calendar lookback/display mode, and only Media has `mediaAllocationText`/`Unit` --
see `featureSettingsFieldsFor`, which gates which rows `featureSettingsDisplayView`/
`featureSettingsEditView` show), so this carries all of them regardless of `set` and
`applyFeatureSettingsFor` only writes back the ones the real proto type underneath actually has.
`aliasSingular`/`aliasPlural`/`calendarLookbackDays`/`mediaAllocationText` are the raw pending
`<input>` text (empty means "unset" -- see `optionalString`/`optionalNonNegativeInt`; a blank or
unparseable `mediaAllocationText` instead just leaves `defaultUserMediaAllocationBytes` at its prior
value, since that field is a plain `uint64`, not `optional`), not the `Maybe String`/`Maybe Int`
the proto itself uses. `mediaAllocationText`/`mediaAllocationUnit` pair the same way
`Components.Pages.UserProfilePage.StorageQuotaEdit`'s `pending`/`unit` do, via the shared
`Shared.ByteFormat` module.
-}
type alias FeatureSettingsEdit =
    { visible : Bool
    , moderation : Moderation
    , visibility : Visibility
    , aliasSingular : String
    , aliasPlural : String
    , enableReplies : Bool
    , calendarLookbackDays : String
    , calendarDisplayMode : CalendarDisplayMode
    , showStartedOrLongEventsByDefault : Bool

    -- `PostFeatureSettings`-only (`DEFAULTPOSTSSORTRECENT` elsewhere) -- `PostSettings.default_sort`.
    , defaultSort : DefaultPostsSort

    -- `PostSettings.unauthenticated_star_counts_enabled`.
    , anonymousStars : Bool

    -- `MediaFeatureSettings`-only booleans (`False` elsewhere) -- see `MediaSettings` in
    -- `server_configuration.proto`.
    , licensedMediaVisibleGlobally : Bool
    , blockCorsAnonymousMediaAccess : Bool
    , hlsStreamingEnabled : Bool
    , generateLinkPreviewImages : Bool
    , preferMetadataForLinkPreviewImages : Bool
    , mediaAllocationText : String
    , mediaAllocationUnit : ByteFormat.ByteUnit

    -- `MediaFeatureSettings`-only, same as the `mediaAllocation*` pair above -- see
    -- `featureSettingsFieldsFor`'s `serverMediaUsage` flag. `canEditServerMediaAllocation` is
    -- snapshotted from the editing admin's own permissions at `FeatureSettingsEditClicked` time
    -- (see `EDIT_SERVER_MEDIA_ALLOCATION`'s own proto doc) and gates whether
    -- `serverMediaAllocationText`/`Unit` render as an editable input or plain read-only text in
    -- `featureSettingsEditView`; `applyFeatureSettingsFor` only writes `serverMediaAllocationBytes`
    -- back when it's `True`. The four `server*UsageBytes`/`*CalculatedAt` fields are read-only in
    -- every case -- snapshotted purely so `featureSettingsEditView` has something to show without
    -- needing `FeatureSettingsSummary` threaded through it too.
    , serverMediaAllocationText : String
    , serverMediaAllocationUnit : ByteFormat.ByteUnit
    , canEditServerMediaAllocation : Bool
    , serverMediaAllocationBytes : Maybe Int
    , serverMediaUsageBytes : Maybe Int
    , serverMediaUsageCalculatedAt : Maybe Time.Posix
    , serverObjectStorageUsageBytes : Maybe Int
    , serverObjectStorageUsageCalculatedAt : Maybe Time.Posix
    , status : AccountsPanel.FormStatus
    }


init : Model
init =
    { anonymousPermissionsEdit = Nothing
    , defaultPermissionsEdit = Nothing
    , basicPermissionsEdit = Nothing
    , peopleSettingsEdit = Nothing
    , groupSettingsEdit = Nothing
    , postSettingsEdit = Nothing
    , eventSettingsEdit = Nothing
    , mediaSettingsEdit = Nothing
    , collapsedFeatureSettings = Set.empty
    , mediaMaintenanceStatus = MediaMaintenanceIdle
    , searchSettingsStatus = AccountsPanel.Idle
    }



-- UPDATE


update : Shared.Model -> String -> Maybe RellmServer -> Msg -> Model -> ( Model, Effect Msg )
update shared targetHost maybeServer msg model =
    case msg of
        PermissionsEditClicked set ->
            case maybeServer of
                Just server ->
                    let
                        currentPermissions : List Permission
                        currentPermissions =
                            permissionsFor set (RellmServers.configurationOf server)
                    in
                    ( setPermissionsEditFor set (Just (newPermissionsEdit currentPermissions)) model, Effect.none )

                Nothing ->
                    ( model, Effect.none )

        PermissionRemoveClicked set permission ->
            ( setPermissionsEditFor set
                (permissionsEditFor set model
                    |> Maybe.map
                        (\edit ->
                            let
                                pending : List Permission
                                pending =
                                    List.filter ((/=) permission) edit.pending
                            in
                            { edit | pending = pending, addSelection = resolveAddSelection edit.addSelection pending }
                        )
                )
                model
            , Effect.none
            )

        PermissionAddSelectionChanged set text ->
            ( setPermissionsEditFor set
                (permissionsEditFor set model |> Maybe.map (\edit -> { edit | addSelection = Users.permissionFromText text }))
                model
            , Effect.none
            )

        PermissionAddClicked set ->
            ( setPermissionsEditFor set
                (permissionsEditFor set model
                    |> Maybe.map
                        (\edit ->
                            case edit.addSelection of
                                Just permission ->
                                    let
                                        pending : List Permission
                                        pending =
                                            edit.pending ++ [ permission ]
                                    in
                                    { edit | pending = pending, addSelection = resolveAddSelection Nothing pending }

                                Nothing ->
                                    edit
                        )
                )
                model
            , Effect.none
            )

        PermissionsCancelClicked set ->
            ( setPermissionsEditFor set Nothing model, Effect.none )

        PermissionsSaveClicked set ->
            case ( permissionsEditFor set model, Common.adminAccountFor shared targetHost ) of
                ( Just edit, Just account ) ->
                    ( setPermissionsEditFor set (Just { edit | status = AccountsPanel.Submitting }) model
                    , AccountsPanel.updateServerConfig shared.accounts ( Just account.userId, targetHost ) (applyPermissionsFor set edit.pending)
                        |> Task.attempt (GotPermissionsSaveResult set)
                        |> Effect.fromCmd
                    )

                _ ->
                    ( model, Effect.none )

        GotPermissionsSaveResult set (Ok ( maybeAccountsPanelMsg, newConfig )) ->
            ( setPermissionsEditFor set Nothing model
            , Effect.batch
                [ Common.accountsPanelEffect maybeAccountsPanelMsg
                , Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.GotServerConfigSaveResult targetHost newConfig))
                ]
            )

        GotPermissionsSaveResult set (Err err) ->
            ( setPermissionsEditFor set
                (permissionsEditFor set model |> Maybe.map (\edit -> { edit | status = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) }))
                model
            , Effect.none
            )

        FeatureSettingsSectionToggled set ->
            ( { model | collapsedFeatureSettings = toggleSetMember (featureSettingsKey set) model.collapsedFeatureSettings }, Effect.none )

        FeatureSettingsEditClicked set ->
            case maybeServer of
                Just server ->
                    let
                        current : FeatureSettingsSummary
                        current =
                            currentFeatureSettingsFor set (RellmServers.configurationOf server)

                        mediaAllocationBytes : Int
                        mediaAllocationBytes =
                            Maybe.withDefault 0 current.mediaAllocationBytes

                        mediaAllocationUnit : ByteFormat.ByteUnit
                        mediaAllocationUnit =
                            ByteFormat.bytesToUnit mediaAllocationBytes

                        serverMediaAllocationBytes : Int
                        serverMediaAllocationBytes =
                            Maybe.withDefault 0 current.serverMediaAllocationBytes

                        serverMediaAllocationUnit : ByteFormat.ByteUnit
                        serverMediaAllocationUnit =
                            ByteFormat.bytesToUnit serverMediaAllocationBytes

                        canEditServerMediaAllocation : Bool
                        canEditServerMediaAllocation =
                            Common.adminAccountFor shared targetHost
                                |> Maybe.map (\account -> List.member EDITSERVERMEDIAALLOCATION account.permissions)
                                |> Maybe.withDefault False
                    in
                    ( setFeatureSettingsEditFor set
                        (Just
                            { visible = current.visible
                            , moderation = current.moderation
                            , visibility = current.visibility
                            , aliasSingular = Maybe.withDefault "" current.aliasSingular
                            , aliasPlural = Maybe.withDefault "" current.aliasPlural
                            , enableReplies = Maybe.withDefault False current.enableReplies
                            , calendarLookbackDays = current.calendarLookbackDays |> Maybe.map String.fromInt |> Maybe.withDefault ""
                            , calendarDisplayMode = Maybe.withDefault CALENDARDISPLAYWEEK current.calendarDisplayMode
                            , showStartedOrLongEventsByDefault = Maybe.withDefault False current.showStartedOrLongEventsByDefault
                            , defaultSort = Maybe.withDefault DEFAULTPOSTSSORTRECENT current.defaultSort
                            , anonymousStars = Maybe.withDefault True current.anonymousStars
                            , licensedMediaVisibleGlobally = Maybe.withDefault False current.licensedMediaVisibleGlobally
                            , blockCorsAnonymousMediaAccess = Maybe.withDefault False current.blockCorsAnonymousMediaAccess
                            , hlsStreamingEnabled = Maybe.withDefault False current.hlsStreamingEnabled
                            , generateLinkPreviewImages = Maybe.withDefault True current.generateLinkPreviewImages
                            , preferMetadataForLinkPreviewImages = Maybe.withDefault False current.preferMetadataForLinkPreviewImages
                            , mediaAllocationText = String.fromFloat (toFloat mediaAllocationBytes / toFloat (ByteFormat.byteUnitBytes mediaAllocationUnit))
                            , mediaAllocationUnit = mediaAllocationUnit
                            , serverMediaAllocationText = String.fromFloat (toFloat serverMediaAllocationBytes / toFloat (ByteFormat.byteUnitBytes serverMediaAllocationUnit))
                            , serverMediaAllocationUnit = serverMediaAllocationUnit
                            , canEditServerMediaAllocation = canEditServerMediaAllocation
                            , serverMediaAllocationBytes = current.serverMediaAllocationBytes
                            , serverMediaUsageBytes = current.serverMediaUsageBytes
                            , serverMediaUsageCalculatedAt = current.serverMediaUsageCalculatedAt
                            , serverObjectStorageUsageBytes = current.serverObjectStorageUsageBytes
                            , serverObjectStorageUsageCalculatedAt = current.serverObjectStorageUsageCalculatedAt
                            , status = AccountsPanel.Idle
                            }
                        )
                        model
                    , Effect.none
                    )

                Nothing ->
                    ( model, Effect.none )

        FeatureSettingsModerationChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model
                    |> Maybe.map (\edit -> { edit | moderation = Users.moderationFromText text |> Maybe.withDefault edit.moderation })
                )
                model
            , Effect.none
            )

        FeatureSettingsVisibilityChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model
                    |> Maybe.map (\edit -> { edit | visibility = Posts.visibilityFromText text |> Maybe.withDefault edit.visibility })
                )
                model
            , Effect.none
            )

        FeatureSettingsAliasSingularChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | aliasSingular = text }))
                model
            , Effect.none
            )

        FeatureSettingsAliasPluralChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | aliasPlural = text }))
                model
            , Effect.none
            )

        FeatureSettingsEnableRepliesToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | enableReplies = not edit.enableReplies }))
                model
            , Effect.none
            )

        FeatureSettingsDefaultSortChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model
                    |> Maybe.map (\edit -> { edit | defaultSort = defaultPostsSortFromText text |> Maybe.withDefault edit.defaultSort })
                )
                model
            , Effect.none
            )

        FeatureSettingsCalendarLookbackDaysChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | calendarLookbackDays = text }))
                model
            , Effect.none
            )

        FeatureSettingsCalendarDisplayModeChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model
                    |> Maybe.map (\edit -> { edit | calendarDisplayMode = calendarDisplayModeFromText text |> Maybe.withDefault edit.calendarDisplayMode })
                )
                model
            , Effect.none
            )

        FeatureSettingsLicensedMediaGloballyToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | licensedMediaVisibleGlobally = not edit.licensedMediaVisibleGlobally }))
                model
            , Effect.none
            )

        FeatureSettingsBlockCorsToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | blockCorsAnonymousMediaAccess = not edit.blockCorsAnonymousMediaAccess }))
                model
            , Effect.none
            )

        FeatureSettingsHlsStreamingToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | hlsStreamingEnabled = not edit.hlsStreamingEnabled }))
                model
            , Effect.none
            )

        FeatureSettingsGenerateLinkPreviewImagesToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | generateLinkPreviewImages = not edit.generateLinkPreviewImages }))
                model
            , Effect.none
            )

        FeatureSettingsPreferMetadataForLinkPreviewImagesToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | preferMetadataForLinkPreviewImages = not edit.preferMetadataForLinkPreviewImages }))
                model
            , Effect.none
            )

        SemanticSearchToggled ->
            saveSearchSettings shared
                targetHost
                maybeServer
                (\settings -> { settings | semanticSearchEnabled = not settings.semanticSearchEnabled })
                model

        GotSemanticSearchSaveResult (Ok ( maybeAccountsPanelMsg, newConfig )) ->
            ( { model | searchSettingsStatus = AccountsPanel.Idle }
            , Effect.batch
                [ Common.accountsPanelEffect maybeAccountsPanelMsg
                , Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.GotServerConfigSaveResult targetHost newConfig))
                ]
            )

        GotSemanticSearchSaveResult (Err err) ->
            ( { model | searchSettingsStatus = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) }
            , Effect.none
            )

        DeleteLinkPreviewImagesClicked ->
            ( model
            , Effect.fromShared (Shared.RequestDelete (Shared.ConfirmDeleteLinkPreviewImages targetHost))
            )

        DeleteUnownedMediaClicked ->
            ( { model | mediaMaintenanceStatus = MediaMaintenanceRunning }
            , MediaMaintenance.deleteUnownedMedia shared.accounts
                ( RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts targetHost |> Maybe.map .userId, targetHost )
                |> Task.attempt GotDeleteUnownedMediaResult
                |> Effect.fromCmd
            )

        GotDeleteUnownedMediaResult (Ok ( maybeAccountsPanelMsg, _ )) ->
            ( { model | mediaMaintenanceStatus = MediaMaintenanceDone "Unowned media deleted." }
            , Common.accountsPanelEffect maybeAccountsPanelMsg
            )

        GotDeleteUnownedMediaResult (Err err) ->
            ( { model | mediaMaintenanceStatus = MediaMaintenanceFailed (AccountsPanel.grpcErrorToString err) }
            , Effect.none
            )

        FeatureSettingsAnonymousStarsToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | anonymousStars = not edit.anonymousStars }))
                model
            , Effect.none
            )

        FeatureSettingsShowStartedOrLongEventsToggled set ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | showStartedOrLongEventsByDefault = not edit.showStartedOrLongEventsByDefault }))
                model
            , Effect.none
            )

        FeatureSettingsMediaAllocationTextChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | mediaAllocationText = text }))
                model
            , Effect.none
            )

        FeatureSettingsMediaAllocationUnitChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model
                    |> Maybe.map (\edit -> { edit | mediaAllocationUnit = ByteFormat.byteUnitFromText text |> Maybe.withDefault edit.mediaAllocationUnit })
                )
                model
            , Effect.none
            )

        FeatureSettingsServerMediaAllocationTextChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | serverMediaAllocationText = text }))
                model
            , Effect.none
            )

        FeatureSettingsServerMediaAllocationUnitChanged set text ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model
                    |> Maybe.map (\edit -> { edit | serverMediaAllocationUnit = ByteFormat.byteUnitFromText text |> Maybe.withDefault edit.serverMediaAllocationUnit })
                )
                model
            , Effect.none
            )

        FeatureSettingsCancelClicked set ->
            ( setFeatureSettingsEditFor set Nothing model, Effect.none )

        FeatureSettingsSaveClicked set ->
            case ( featureSettingsEditFor set model, Common.adminAccountFor shared targetHost ) of
                ( Just edit, Just account ) ->
                    ( setFeatureSettingsEditFor set (Just { edit | status = AccountsPanel.Submitting }) model
                    , AccountsPanel.updateServerConfig shared.accounts ( Just account.userId, targetHost ) (applyFeatureSettingsFor set edit)
                        |> Task.attempt (GotFeatureSettingsSaveResult set)
                        |> Effect.fromCmd
                    )

                _ ->
                    ( model, Effect.none )

        GotFeatureSettingsSaveResult set (Ok ( maybeAccountsPanelMsg, newConfig )) ->
            ( setFeatureSettingsEditFor set Nothing model
            , Effect.batch
                [ Common.accountsPanelEffect maybeAccountsPanelMsg
                , Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.GotServerConfigSaveResult targetHost newConfig))
                ]
            )

        GotFeatureSettingsSaveResult set (Err err) ->
            ( setFeatureSettingsEditFor set
                (featureSettingsEditFor set model |> Maybe.map (\edit -> { edit | status = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) }))
                model
            , Effect.none
            )


{-| `model`'s in-progress `PermissionsEdit` for one `ServerPermissionsSet`, alongside its setter
`setPermissionsEditFor` just below -- lets `update`/`view` treat all three sections generically
instead of a `case` per Msg per section.
-}
permissionsEditFor : ServerPermissionsSet -> Model -> Maybe PermissionsEdit
permissionsEditFor set model =
    case set of
        AnonymousPermissions ->
            model.anonymousPermissionsEdit

        DefaultPermissions ->
            model.defaultPermissionsEdit

        BasicPermissions ->
            model.basicPermissionsEdit


setPermissionsEditFor : ServerPermissionsSet -> Maybe PermissionsEdit -> Model -> Model
setPermissionsEditFor set edit model =
    case set of
        AnonymousPermissions ->
            { model | anonymousPermissionsEdit = edit }

        DefaultPermissions ->
            { model | defaultPermissionsEdit = edit }

        BasicPermissions ->
            { model | basicPermissionsEdit = edit }


{-| One `ServerPermissionsSet`'s current list out of a `ServerConfiguration`, alongside its writer
`applyPermissionsFor` just below.
-}
permissionsFor : ServerPermissionsSet -> ServerConfiguration -> List Permission
permissionsFor set config =
    case set of
        AnonymousPermissions ->
            config.anonymousUserPermissions

        DefaultPermissions ->
            config.defaultUserPermissions

        BasicPermissions ->
            config.basicUserPermissions


applyPermissionsFor : ServerPermissionsSet -> List Permission -> ServerConfiguration -> ServerConfiguration
applyPermissionsFor set permissions config =
    case set of
        AnonymousPermissions ->
            { config | anonymousUserPermissions = permissions }

        DefaultPermissions ->
            { config | defaultUserPermissions = permissions }

        BasicPermissions ->
            { config | basicUserPermissions = permissions }


{-| Toggles a single `Set` member -- `FeatureSettingsSectionToggled`'s own plumbing, generic since
nothing else here needs a `Set` yet.
-}
toggleSetMember : comparable -> Set comparable -> Set comparable
toggleSetMember key set =
    if Set.member key set then
        Set.remove key set

    else
        Set.insert key set


{-| The URL-param-style key `collapsedFeatureSettings` stores per `FeatureSettingsSet` -- distinct
from `featureSettingsLabel`'s user-facing text so relabeling one never silently breaks the other.
-}
featureSettingsKey : FeatureSettingsSet -> String
featureSettingsKey set =
    case set of
        PeopleFeatureSettings ->
            "people"

        GroupFeatureSettings ->
            "group"

        PostFeatureSettings ->
            "post"

        EventFeatureSettings ->
            "event"

        MediaFeatureSettings ->
            "media"


featureSettingsLabel : FeatureSettingsSet -> String
featureSettingsLabel set =
    case set of
        PeopleFeatureSettings ->
            "People"

        GroupFeatureSettings ->
            "Groups"

        PostFeatureSettings ->
            "Posts"

        EventFeatureSettings ->
            "Events"

        MediaFeatureSettings ->
            "Media"


{-| `model`'s in-progress `FeatureSettingsEdit` for one `FeatureSettingsSet`, alongside its setter
`setFeatureSettingsEditFor` just below -- mirrors `permissionsEditFor`/`setPermissionsEditFor`.
-}
featureSettingsEditFor : FeatureSettingsSet -> Model -> Maybe FeatureSettingsEdit
featureSettingsEditFor set model =
    case set of
        PeopleFeatureSettings ->
            model.peopleSettingsEdit

        GroupFeatureSettings ->
            model.groupSettingsEdit

        PostFeatureSettings ->
            model.postSettingsEdit

        EventFeatureSettings ->
            model.eventSettingsEdit

        MediaFeatureSettings ->
            model.mediaSettingsEdit


setFeatureSettingsEditFor : FeatureSettingsSet -> Maybe FeatureSettingsEdit -> Model -> Model
setFeatureSettingsEditFor set edit model =
    case set of
        PeopleFeatureSettings ->
            { model | peopleSettingsEdit = edit }

        GroupFeatureSettings ->
            { model | groupSettingsEdit = edit }

        PostFeatureSettings ->
            { model | postSettingsEdit = edit }

        EventFeatureSettings ->
            { model | eventSettingsEdit = edit }

        MediaFeatureSettings ->
            { model | mediaSettingsEdit = edit }


{-| Only `UNMODERATED`/`PENDING` are valid `default_moderation` values (see
`protos/server_configuration.proto`'s own `FeatureSettings` doc) -- unlike
`Components.Users.allModerations`, which also offers `APPROVED`/`REJECTED` (valid on a Post/User's
own moderation, but not as a server-wide default).
-}
allowedDefaultModerations : List Moderation
allowedDefaultModerations =
    [ UNMODERATED, PENDING ]


{-| Only `SERVER_PUBLIC`/`GLOBAL_PUBLIC` are valid `default_visibility` values (same doc as
`allowedDefaultModerations`) -- unlike `Components.Posts.allVisibilities`, which also offers
`PRIVATE`/`LIMITED`.
-}
allowedDefaultVisibilities : List Visibility
allowedDefaultVisibilities =
    [ SERVERPUBLIC, GLOBALPUBLIC ]


allCalendarDisplayModes : List CalendarDisplayMode
allCalendarDisplayModes =
    [ CALENDARDISPLAYWEEK, CALENDARDISPLAYMONTH, CALENDARDISPLAYDAY ]


{-| Short UI labels for `CalendarDisplayMode` -- the enum's own protobuf names
(`CALENDAR_DISPLAY_WEEK`/etc.) are that verbose purely because protobuf enum values are
conventionally namespaced by their enum's name; the UI just needs "Week"/"Month"/"Day" (per this
page's own admin instructions).
-}
calendarDisplayModeText : CalendarDisplayMode -> String
calendarDisplayModeText mode =
    case mode of
        CALENDARDISPLAYWEEK ->
            "Week"

        CALENDARDISPLAYMONTH ->
            "Month"

        CALENDARDISPLAYDAY ->
            "Day"

        CalendarDisplayModeUnrecognized_ _ ->
            "Week"


allDefaultPostsSorts : List DefaultPostsSort
allDefaultPostsSorts =
    [ DEFAULTPOSTSSORTRECENT, DEFAULTPOSTSSORTPOPULAR, DEFAULTPOSTSSORTFOLLOWING ]


{-| `PostSettings.default_sort`'s labels -- the same ones `Components.Pages.PostsPage.sortSelectView`
offers visitors.
-}
defaultPostsSortText : DefaultPostsSort -> String
defaultPostsSortText sort =
    case sort of
        DEFAULTPOSTSSORTRECENT ->
            "Recent Posts"

        DEFAULTPOSTSSORTPOPULAR ->
            "Recently Popular Posts"

        DEFAULTPOSTSSORTFOLLOWING ->
            "Following Posts"

        DefaultPostsSortUnrecognized_ _ ->
            "Recent Posts"


defaultPostsSortFromText : String -> Maybe DefaultPostsSort
defaultPostsSortFromText text =
    allDefaultPostsSorts |> List.filter (\sort -> defaultPostsSortText sort == text) |> List.head


calendarDisplayModeFromText : String -> Maybe CalendarDisplayMode
calendarDisplayModeFromText text =
    allCalendarDisplayModes |> List.filter (\mode -> calendarDisplayModeText mode == text) |> List.head


{-| Which of the "extra" fields (beyond `visible`/`defaultModeration`/`defaultVisibility`, which
every `FeatureSettingsSet` has) actually exist on the real proto type underneath `set` -- gates
which rows `featureSettingsDisplayView`/`featureSettingsEditView` show, and which fields
`applyFeatureSettingsFor` writes back. `MediaSettings` has none of alias/replies/calendar (but does
have `mediaAllocation`, unique to it); `FeatureSettings` (People/Groups) has only alias;
`PostSettings` adds replies; `EventSettings` alone has all four calendar/replies/alias fields.
-}
featureSettingsFieldsFor : FeatureSettingsSet -> { alias : Bool, replies : Bool, calendarLookback : Bool, calendarDisplayMode : Bool, showStartedOrLongEventsByDefault : Bool, defaultSort : Bool, anonymousStars : Bool, mediaAllocation : Bool, serverMediaUsage : Bool }
featureSettingsFieldsFor set =
    case set of
        PeopleFeatureSettings ->
            { alias = True, replies = False, calendarLookback = False, calendarDisplayMode = False, showStartedOrLongEventsByDefault = False, defaultSort = False, anonymousStars = False, mediaAllocation = False, serverMediaUsage = False }

        GroupFeatureSettings ->
            { alias = True, replies = False, calendarLookback = False, calendarDisplayMode = False, showStartedOrLongEventsByDefault = False, defaultSort = False, anonymousStars = False, mediaAllocation = False, serverMediaUsage = False }

        PostFeatureSettings ->
            { alias = True, replies = True, calendarLookback = False, calendarDisplayMode = False, showStartedOrLongEventsByDefault = False, defaultSort = True, anonymousStars = True, mediaAllocation = False, serverMediaUsage = False }

        EventFeatureSettings ->
            { alias = True, replies = True, calendarLookback = True, calendarDisplayMode = True, showStartedOrLongEventsByDefault = True, defaultSort = False, anonymousStars = False, mediaAllocation = False, serverMediaUsage = False }

        MediaFeatureSettings ->
            { alias = False, replies = False, calendarLookback = False, calendarDisplayMode = False, showStartedOrLongEventsByDefault = False, defaultSort = False, anonymousStars = False, mediaAllocation = True, serverMediaUsage = True }


{-| `currentFeatureSettingsFor`'s return shape -- every field every `FeatureSettingsSet` might show,
`Maybe`-wrapped for the five that not all of them have (see `featureSettingsFieldsFor`).
-}
type alias FeatureSettingsSummary =
    { visible : Bool
    , moderation : Moderation
    , visibility : Visibility
    , aliasSingular : Maybe String
    , aliasPlural : Maybe String
    , enableReplies : Maybe Bool
    , calendarLookbackDays : Maybe Int
    , calendarDisplayMode : Maybe CalendarDisplayMode
    , showStartedOrLongEventsByDefault : Maybe Bool
    , defaultSort : Maybe DefaultPostsSort
    , anonymousStars : Maybe Bool
    , licensedMediaVisibleGlobally : Maybe Bool
    , blockCorsAnonymousMediaAccess : Maybe Bool
    , hlsStreamingEnabled : Maybe Bool

    -- The positive form of `MediaSettings.disable_link_preview_images`.
    , generateLinkPreviewImages : Maybe Bool
    , preferMetadataForLinkPreviewImages : Maybe Bool
    , mediaAllocationBytes : Maybe Int

    -- `MediaFeatureSettings`-only -- see `FeatureSettingsEdit`'s matching fields for why these are
    -- `Maybe` rather than plain values the way `mediaAllocationBytes` above technically could be
    -- too (kept `Maybe` for symmetry with these four, which are genuinely unknown -- `0`/unset --
    -- until the first `calculate_server_media_usage`/`calculate_server_object_storage_usage`
    -- background job run on a freshly configured server).
    , serverMediaAllocationBytes : Maybe Int
    , serverMediaUsageBytes : Maybe Int
    , serverMediaUsageCalculatedAt : Maybe Time.Posix
    , serverObjectStorageUsageBytes : Maybe Int
    , serverObjectStorageUsageCalculatedAt : Maybe Time.Posix
    }


{-| One `FeatureSettingsSet`'s current settings, defaulted (via `defaultFeatureSettings`/
`defaultPostSettings`/`defaultEventSettings`/`defaultMediaSettings`) the same way
`applyLogoChoice`/`applyColorFor` default their own optional message fields -- `ServerConfiguration`'s
`peopleSettings`/etc. are all `Maybe`-wrapped even though the proto itself doesn't mark them
`optional` (every message-typed field is implicitly optional in proto3). Each branch builds its own
`FeatureSettingsSummary` literal rather than sharing one polymorphic accessor across
`FeatureSettings`/`PostSettings`/`EventSettings`/`MediaSettings` -- those four types don't all have
the same fields (see `featureSettingsFieldsFor`), so there's no single row-polymorphic record they
all fit.
-}
currentFeatureSettingsFor : FeatureSettingsSet -> ServerConfiguration -> FeatureSettingsSummary
currentFeatureSettingsFor set config =
    case set of
        PeopleFeatureSettings ->
            let
                s : Proto.Rellm.FeatureSettings
                s =
                    Maybe.withDefault defaultFeatureSettings config.peopleSettings
            in
            { visible = s.visible, moderation = s.defaultModeration, visibility = s.defaultVisibility, aliasSingular = s.aliasSingular, aliasPlural = s.aliasPlural, enableReplies = Nothing, calendarLookbackDays = Nothing, calendarDisplayMode = Nothing, showStartedOrLongEventsByDefault = Nothing, defaultSort = Nothing, anonymousStars = Nothing, licensedMediaVisibleGlobally = Nothing, blockCorsAnonymousMediaAccess = Nothing, hlsStreamingEnabled = Nothing, generateLinkPreviewImages = Nothing, preferMetadataForLinkPreviewImages = Nothing, mediaAllocationBytes = Nothing, serverMediaAllocationBytes = Nothing, serverMediaUsageBytes = Nothing, serverMediaUsageCalculatedAt = Nothing, serverObjectStorageUsageBytes = Nothing, serverObjectStorageUsageCalculatedAt = Nothing }

        GroupFeatureSettings ->
            let
                s : Proto.Rellm.FeatureSettings
                s =
                    Maybe.withDefault defaultFeatureSettings config.groupSettings
            in
            { visible = s.visible, moderation = s.defaultModeration, visibility = s.defaultVisibility, aliasSingular = s.aliasSingular, aliasPlural = s.aliasPlural, enableReplies = Nothing, calendarLookbackDays = Nothing, calendarDisplayMode = Nothing, showStartedOrLongEventsByDefault = Nothing, defaultSort = Nothing, anonymousStars = Nothing, licensedMediaVisibleGlobally = Nothing, blockCorsAnonymousMediaAccess = Nothing, hlsStreamingEnabled = Nothing, generateLinkPreviewImages = Nothing, preferMetadataForLinkPreviewImages = Nothing, mediaAllocationBytes = Nothing, serverMediaAllocationBytes = Nothing, serverMediaUsageBytes = Nothing, serverMediaUsageCalculatedAt = Nothing, serverObjectStorageUsageBytes = Nothing, serverObjectStorageUsageCalculatedAt = Nothing }

        PostFeatureSettings ->
            let
                s : Proto.Rellm.PostSettings
                s =
                    Maybe.withDefault defaultPostSettings config.postSettings
            in
            { visible = s.visible, moderation = s.defaultModeration, visibility = s.defaultVisibility, aliasSingular = s.aliasSingular, aliasPlural = s.aliasPlural, enableReplies = s.enableReplies, calendarLookbackDays = Nothing, calendarDisplayMode = Nothing, showStartedOrLongEventsByDefault = Nothing, defaultSort = Just s.defaultSort, anonymousStars = Just (Maybe.withDefault True s.unauthenticatedStarCountsEnabled), licensedMediaVisibleGlobally = Nothing, blockCorsAnonymousMediaAccess = Nothing, hlsStreamingEnabled = Nothing, generateLinkPreviewImages = Nothing, preferMetadataForLinkPreviewImages = Nothing, mediaAllocationBytes = Nothing, serverMediaAllocationBytes = Nothing, serverMediaUsageBytes = Nothing, serverMediaUsageCalculatedAt = Nothing, serverObjectStorageUsageBytes = Nothing, serverObjectStorageUsageCalculatedAt = Nothing }

        EventFeatureSettings ->
            let
                s : Proto.Rellm.EventSettings
                s =
                    Maybe.withDefault defaultEventSettings config.eventSettings
            in
            { visible = s.visible, moderation = s.defaultModeration, visibility = s.defaultVisibility, aliasSingular = s.aliasSingular, aliasPlural = s.aliasPlural, enableReplies = s.enableReplies, calendarLookbackDays = s.calendarLookbackDays, calendarDisplayMode = Just s.defaultCalendarDisplayMode, showStartedOrLongEventsByDefault = Just s.showStartedOrLongEventsByDefault, defaultSort = Nothing, anonymousStars = Nothing, licensedMediaVisibleGlobally = Nothing, blockCorsAnonymousMediaAccess = Nothing, hlsStreamingEnabled = Nothing, generateLinkPreviewImages = Nothing, preferMetadataForLinkPreviewImages = Nothing, mediaAllocationBytes = Nothing, serverMediaAllocationBytes = Nothing, serverMediaUsageBytes = Nothing, serverMediaUsageCalculatedAt = Nothing, serverObjectStorageUsageBytes = Nothing, serverObjectStorageUsageCalculatedAt = Nothing }

        MediaFeatureSettings ->
            let
                s : Proto.Rellm.MediaSettings
                s =
                    Maybe.withDefault defaultMediaSettings config.mediaSettings
            in
            { visible = s.visible
            , moderation = s.defaultModeration
            , visibility = s.defaultVisibility
            , aliasSingular = Nothing
            , aliasPlural = Nothing
            , enableReplies = Nothing
            , calendarLookbackDays = Nothing
            , calendarDisplayMode = Nothing
            , showStartedOrLongEventsByDefault = Nothing
            , defaultSort = Nothing
            , anonymousStars = Nothing
            , licensedMediaVisibleGlobally = Just s.licensedMediaVisibleGlobally
            , blockCorsAnonymousMediaAccess = Just s.blockCorsAnonymousMediaAccess
            , hlsStreamingEnabled = Just s.hlsStreamingEnabled
            , generateLinkPreviewImages = Just (not s.disableLinkPreviewImages)
            , preferMetadataForLinkPreviewImages = Just s.preferMetadataForLinkPreviewImages
            , mediaAllocationBytes = Just (Conversions.int64ToInt s.defaultUserMediaAllocationBytes)
            , serverMediaAllocationBytes = Just (Conversions.int64ToInt s.serverMediaAllocationBytes)
            , serverMediaUsageBytes = Just (Conversions.int64ToInt s.serverMediaUsageBytes)
            , serverMediaUsageCalculatedAt = s.serverMediaUsageCalculatedAt |> Maybe.map Conversions.timestampToPosix
            , serverObjectStorageUsageBytes = Just (Conversions.int64ToInt s.serverObjectStorageUsageBytes)
            , serverObjectStorageUsageCalculatedAt = s.serverObjectStorageUsageCalculatedAt |> Maybe.map Conversions.timestampToPosix
            }


{-| Overlays a `FeatureSettingsEdit`'s `visible`/`moderation`/`visibility` onto whichever of
`FeatureSettings`/`PostSettings`/`EventSettings`/`MediaSettings` `settings` already is, leaving
every other field untouched -- the trio every one of the four types shares. `applyFeatureSettingsFor`
layers each type's own extra fields (alias/replies/lookback/display mode) on top of this per branch,
since those aren't uniform across all four the way this trio is.
-}
updatedFeatureSettings : FeatureSettingsEdit -> { r | visible : Bool, defaultModeration : Moderation, defaultVisibility : Visibility } -> { r | visible : Bool, defaultModeration : Moderation, defaultVisibility : Visibility }
updatedFeatureSettings edit settings =
    { settings | visible = edit.visible, defaultModeration = edit.moderation, defaultVisibility = edit.visibility }


{-| Empty (after trimming) `<input>` text round-trips to `Nothing` -- how every optional-string
field on this page's editors (`aliasSingular`/`aliasPlural` here, `FacebookAuthFieldEdit`'s
`appId`/`appSecret` elsewhere) represents "unset."
-}
optionalString : String -> Maybe String
optionalString text =
    let
        trimmed : String
        trimmed =
            String.trim text
    in
    if String.isEmpty trimmed then
        Nothing

    else
        Just trimmed


{-| `calendarLookbackDays`'s pending `<input type="number">` text -> the proto's `optional uint32`.
Blank or unparseable text, or a negative number, both mean "unset" (falls back to the server's own
built-in default) -- there's no inline validation error for a bad value here, matching this page's
existing light-touch validation style (e.g. a blank Facebook App Secret is silently a no-op, not an
error).
-}
optionalNonNegativeInt : String -> Maybe Int
optionalNonNegativeInt text =
    String.toInt (String.trim text)
        |> Maybe.andThen
            (\n ->
                if n >= 0 then
                    Just n

                else
                    Nothing
            )


{-| `FeatureSettingsSaveClicked`'s transform, passed to `AccountsPanel.updateServerConfig` the same
way `applyPermissionsFor`'s result is -- overlays `edit`'s trio onto a freshly re-fetched
`ServerConfiguration`'s matching field (defaulted the same way `currentFeatureSettingsFor` is), then
layers on whichever of alias/replies/lookback/display mode that field's real type actually has (see
`featureSettingsFieldsFor`) -- `MediaSettings` gets none of them, `FeatureSettings` (People/Groups)
gets alias only, `PostSettings` adds replies, and `EventSettings` gets all four.
-}
applyFeatureSettingsFor : FeatureSettingsSet -> FeatureSettingsEdit -> ServerConfiguration -> ServerConfiguration
applyFeatureSettingsFor set edit config =
    case set of
        PeopleFeatureSettings ->
            let
                updated : Proto.Rellm.FeatureSettings
                updated =
                    updatedFeatureSettings edit (Maybe.withDefault defaultFeatureSettings config.peopleSettings)
            in
            { config | peopleSettings = Just { updated | aliasSingular = optionalString edit.aliasSingular, aliasPlural = optionalString edit.aliasPlural } }

        GroupFeatureSettings ->
            let
                updated : Proto.Rellm.FeatureSettings
                updated =
                    updatedFeatureSettings edit (Maybe.withDefault defaultFeatureSettings config.groupSettings)
            in
            { config | groupSettings = Just { updated | aliasSingular = optionalString edit.aliasSingular, aliasPlural = optionalString edit.aliasPlural } }

        PostFeatureSettings ->
            let
                updated : Proto.Rellm.PostSettings
                updated =
                    updatedFeatureSettings edit (Maybe.withDefault defaultPostSettings config.postSettings)
            in
            { config
                | postSettings =
                    Just
                        { updated
                            | aliasSingular = optionalString edit.aliasSingular
                            , aliasPlural = optionalString edit.aliasPlural
                            , enableReplies = Just edit.enableReplies
                            , defaultSort = edit.defaultSort
                            , unauthenticatedStarCountsEnabled = Just edit.anonymousStars
                        }
            }

        EventFeatureSettings ->
            let
                updated : Proto.Rellm.EventSettings
                updated =
                    updatedFeatureSettings edit (Maybe.withDefault defaultEventSettings config.eventSettings)
            in
            { config
                | eventSettings =
                    Just
                        { updated
                            | aliasSingular = optionalString edit.aliasSingular
                            , aliasPlural = optionalString edit.aliasPlural
                            , enableReplies = Just edit.enableReplies
                            , calendarLookbackDays = optionalNonNegativeInt edit.calendarLookbackDays
                            , defaultCalendarDisplayMode = edit.calendarDisplayMode
                            , showStartedOrLongEventsByDefault = edit.showStartedOrLongEventsByDefault
                        }
            }

        MediaFeatureSettings ->
            let
                updated : Proto.Rellm.MediaSettings
                updated =
                    updatedFeatureSettings edit (Maybe.withDefault defaultMediaSettings config.mediaSettings)

                mediaAllocationBytes : Int64
                mediaAllocationBytes =
                    ByteFormat.parseBytes edit.mediaAllocationUnit edit.mediaAllocationText
                        |> Maybe.map Conversions.int64FromInt
                        |> Maybe.withDefault updated.defaultUserMediaAllocationBytes

                -- Only actually overlaid when `edit.canEditServerMediaAllocation` (snapshotted at
                -- `FeatureSettingsEditClicked` time from the editing admin's own permissions -- see
                -- `EDIT_SERVER_MEDIA_ALLOCATION`'s own proto doc); otherwise `updated` already
                -- carries the live, freshly-refetched value forward unchanged, same as every other
                -- field this branch doesn't explicitly overlay.
                serverMediaAllocationBytes : Int64
                serverMediaAllocationBytes =
                    if edit.canEditServerMediaAllocation then
                        ByteFormat.parseBytes edit.serverMediaAllocationUnit edit.serverMediaAllocationText
                            |> Maybe.map Conversions.int64FromInt
                            |> Maybe.withDefault updated.serverMediaAllocationBytes

                    else
                        updated.serverMediaAllocationBytes
            in
            { config
                | mediaSettings =
                    Just
                        { updated
                            | defaultUserMediaAllocationBytes = mediaAllocationBytes
                            , serverMediaAllocationBytes = serverMediaAllocationBytes
                            , licensedMediaVisibleGlobally = edit.licensedMediaVisibleGlobally
                            , blockCorsAnonymousMediaAccess = edit.blockCorsAnonymousMediaAccess
                            , hlsStreamingEnabled = edit.hlsStreamingEnabled
                            , disableLinkPreviewImages = not edit.generateLinkPreviewImages
                            , preferMetadataForLinkPreviewImages = edit.preferMetadataForLinkPreviewImages
                        }
            }


{-| Starts a `PermissionsEdit` off `currentPermissions` (that set's own, as currently configured) --
`addSelection` defaults to the first grantable permission not already in that list, same as
`resolveAddSelection` picks after every add/remove. Mirrors
`Components.Pages.UserProfilePage.newPermissionsEdit`.
-}
newPermissionsEdit : List Permission -> PermissionsEdit
newPermissionsEdit currentPermissions =
    { pending = currentPermissions
    , addSelection = resolveAddSelection Nothing currentPermissions
    , status = AccountsPanel.Idle
    }


{-| Keeps the "Add Permission" `<select>`'s selection valid as `pending` changes: keeps `current`
if it's still addable (not already in `pending`), otherwise falls back to the first still-addable
permission (`Nothing` if every permission's already been added). Mirrors `UserProfilePage`'s own.
-}
resolveAddSelection : Maybe Permission -> List Permission -> Maybe Permission
resolveAddSelection current pending =
    let
        available : List Permission
        available =
            addablePermissions pending
    in
    case current of
        Just permission ->
            if List.member permission available then
                Just permission

            else
                List.head available

        Nothing ->
            List.head available


addablePermissions : List Permission -> List Permission
addablePermissions pending =
    Users.configurableServerPermissions |> List.filter (\permission -> not (List.member permission pending))



-- VIEW


view : Shared.Model -> RellmServer -> Maybe RellmAccount -> Model -> Html Msg
view shared server maybeAdminAccount model =
    let
        config : ServerConfiguration
        config =
            RellmServers.configurationOf server
    in
    div [ Html.Attributes.class "server-details-tab-content server-details-settings" ]
        ([ permissionsSection AnonymousPermissions "Anonymous User Permissions" maybeAdminAccount model.anonymousPermissionsEdit config.anonymousUserPermissions
         , permissionsSection DefaultPermissions "Default User Permissions" maybeAdminAccount model.defaultPermissionsEdit config.defaultUserPermissions
         , permissionsSection BasicPermissions "Basic User Permissions" maybeAdminAccount model.basicPermissionsEdit config.basicUserPermissions
         , searchSection maybeAdminAccount model.searchSettingsStatus (currentSearchSettings config)
         ]
            ++ ([ PeopleFeatureSettings, MediaFeatureSettings, PostFeatureSettings, EventFeatureSettings, GroupFeatureSettings ]
                    |> List.map
                        (\set ->
                            featureSettingsSection shared.time
                                model.mediaMaintenanceStatus
                                set
                                maybeAdminAccount
                                (featureSettingsEditFor set model)
                                (Set.member (featureSettingsKey set) model.collapsedFeatureSettings)
                                (currentFeatureSettingsFor set config)
                        )
               )
        )


{-| The server's `SearchSettings`, or the defaults (semantic search on, no model chosen -- the server
then uses its own default) when it didn't report any, e.g. a server that predates the field.
-}
currentSearchSettings : ServerConfiguration -> SearchSettings
currentSearchSettings config =
    config.searchSettings |> Maybe.withDefault { defaultSearchSettings | semanticSearchEnabled = True }


{-| Saves a change to the server's `SearchSettings` right away (one switch and one picker, so no
Save/Cancel) as an admin: `change` is applied to the *server's current* settings inside
`updateServerConfig`, so nothing else in the configuration is touched.
-}
saveSearchSettings : Shared.Model -> String -> Maybe RellmServer -> (SearchSettings -> SearchSettings) -> Model -> ( Model, Effect Msg )
saveSearchSettings shared targetHost maybeServer change model =
    case ( maybeServer, Common.adminAccountFor shared targetHost ) of
        ( Just _, Just account ) ->
            ( { model | searchSettingsStatus = AccountsPanel.Submitting }
            , AccountsPanel.updateServerConfig shared.accounts
                ( Just account.userId, targetHost )
                (\config -> { config | searchSettings = Just (change (currentSearchSettings config)) })
                |> Task.attempt GotSemanticSearchSaveResult
                |> Effect.fromCmd
            )

        _ ->
            ( model, Effect.none )


{-| "N MB download, ~N MB RAM, English only/multilingual" -- the numbers an admin on small hardware
needs to know about the model the cluster's embedding service runs (the RAM is that service's, once per
cluster).
-}
embeddingModelFacts : EmbeddingModel -> String
embeddingModelFacts m =
    String.fromInt m.downloadMegabytes
        ++ " MB download, ~"
        ++ String.fromInt m.memoryMegabytes
        ++ " MB RAM, "
        ++ (if m.multilingual then
                "multilingual"

            else
                "English only"
           )


{-| The "Search" section: the "Semantic Search" switch and the (read-only) "Embedding Model" -- always the
one the cluster's embedding service runs. An admin's switch saves right away (see `saveSearchSettings`);
everyone else sees it read-only.
-}
searchSection : Maybe RellmAccount -> AccountsPanel.FormStatus -> SearchSettings -> Html Msg
searchSection maybeAdminAccount status settings =
    let
        selectedModel : Maybe EmbeddingModel
        selectedModel =
            settings.availableModels |> List.filter (\m -> m.id == settings.embeddingModel) |> List.head
    in
    div [ Html.Attributes.class "server-details-permissions" ]
        [ h3 [ classes [ "section-title" ] ] [ text "Search" ]
        , Common.settingsRow "Semantic Search"
            (case ( maybeAdminAccount, status ) of
                ( Just _, AccountsPanel.Submitting ) ->
                    Common.switchDisplay settings.semanticSearchEnabled

                ( Just _, _ ) ->
                    Common.flagSwitch settings.semanticSearchEnabled SemanticSearchToggled

                ( Nothing, _ ) ->
                    Common.switchDisplay settings.semanticSearchEnabled
            )
        , Common.settingsNote "Also finds posts, events, media and profiles by meaning (not just matching words) and reranks results with text embeddings, made in the background by the cluster's embedding service. Turn off to use plain full-text search only."
        , Common.settingsRow "Embedding Model"
            (span [ Html.Attributes.class "server-details-feature-settings-value" ]
                [ text
                    (case selectedModel of
                        Just m ->
                            m.name

                        Nothing ->
                            if String.isEmpty settings.embeddingModel then
                                "\u{2014}"

                            else
                                settings.embeddingModel
                    )
                ]
            )
        , case selectedModel of
            Just m ->
                Common.settingsNote (m.description ++ " (" ++ embeddingModelFacts m ++ ".)")

            Nothing ->
                text ""
        , if settings.embeddingServiceAvailable then
            Common.settingsNote "The model is run by this cluster's embedding service, one model for every server in the cluster, so it can't be chosen here. Changing it means redeploying the service; every server then re-embeds in the background."

          else
            Common.settingsNote "No embedding service is configured for this server (RELLM_EMBEDDING_SERVICE_URL), so search is plain full-text until the rellm_embeddings service is deployed."
        , Common.editErrorView status
        ]


{-| One of the three server-wide permission sections (Anonymous/Default/Basic, distinguished by
`set`) -- plain badges (plus an Edit button, for an admin) when this section has no in-progress
`PermissionsEdit`, or the removable-badges + Add Permission + Save/Cancel editor while being
edited. Mirrors `Components.Pages.UserProfilePage.permissionsSection` exactly, just over a
`ServerConfiguration`'s permission list instead of a `User`'s.
-}
permissionsSection : ServerPermissionsSet -> String -> Maybe RellmAccount -> Maybe PermissionsEdit -> List Permission -> Html Msg
permissionsSection set label_ maybeAdminAccount maybeEdit permissions =
    case maybeEdit of
        Just edit ->
            div [ Html.Attributes.class "server-details-permissions server-details-permissions-edit" ]
                [ h3 [ classes [ "section-title" ] ] [ text label_ ]
                , div [ Html.Attributes.class "permission-badges" ] (edit.pending |> List.map (permissionEditBadge set))
                , div [ Html.Attributes.class "server-details-permissions-add" ]
                    [ select [ onInput (PermissionAddSelectionChanged set) ]
                        (addablePermissions edit.pending
                            |> List.map
                                (\permission ->
                                    option
                                        [ value (Users.permissionText permission)
                                        , selected (edit.addSelection == Just permission)
                                        ]
                                        [ text (Users.permissionText permission) ]
                                )
                        )
                    , button
                        [ Html.Attributes.class "server-details-rename-button"
                        , onClick (PermissionAddClicked set)
                        , disabled (edit.addSelection == Nothing || edit.status == AccountsPanel.Submitting)
                        ]
                        [ text "Add Permission" ]
                    ]
                , div [ Html.Attributes.class "server-details-permissions-actions" ]
                    [ Common.editSaveButton (PermissionsSaveClicked set) edit.status
                    , Common.editCancelButton (PermissionsCancelClicked set) edit.status
                    ]
                , Common.editErrorView edit.status
                ]

        Nothing ->
            div [ Html.Attributes.class "server-details-permissions" ]
                [ h3 [ classes [ "section-title" ] ] [ text label_ ]
                , if List.isEmpty permissions then
                    p [] [ text "None." ]

                  else
                    div [ Html.Attributes.class "permission-badges" ]
                        (permissions |> List.map (\permission -> span [ Html.Attributes.class "permission-badge" ] [ text (Users.permissionText permission) ]))
                , case maybeAdminAccount of
                    Just _ ->
                        button [ Html.Attributes.class "server-details-rename-button", onClick (PermissionsEditClicked set) ] [ text <| "Edit " ++ label_ ]

                    Nothing ->
                        text ""
                ]


permissionEditBadge : ServerPermissionsSet -> Permission -> Html Msg
permissionEditBadge set permission =
    span [ Html.Attributes.class "permission-badge editable" ]
        [ text (Users.permissionText permission)
        , button
            [ Html.Attributes.class "permission-remove"
            , onClick (PermissionRemoveClicked set permission)
            , Html.Attributes.title ("Remove " ++ Users.permissionText permission)
            ]
            [ text "×" ]
        ]


{-| One of the five per-feature settings sections (People/Groups/Posts/Events/Media, distinguished
by `set`) -- a collapsible panel (`expanded`, toggled by `FeatureSettingsSectionToggled`, defaulted
to expanded -- see `Model.collapsedFeatureSettings`), reusing the same `.section-title`/
`.expandable-section-title`/`.expandable-section-arrow` header look
`Components.Pages.UserProfilePage.expandableProfileSection` establishes for its own
Permissions/Sync sections. The body is `featureSettingsDisplayView` (plain text/a disabled
checkbox, plus an Edit button for an admin) when this section has no in-progress
`FeatureSettingsEdit`, or `featureSettingsEditView` (an enabled checkbox + Moderation/Visibility
`<select>`s + Save/Cancel) while being edited -- mirrors `permissionsSection`'s own edit/non-edit
split, just collapsible.

Follows `UserProfilePage.expandableProfileSection`'s own conventions: the body
(`expandable-section-content`/`-content-inner`) is always mounted rather than appearing/disappearing
outright, so `profiles.css`'s `grid-template-rows` 0fr/1fr trick can animate it open/closed, and the
arrow is a single static "▼" rotated via `.expandable-section-arrow.is-open` instead of a glyph swap
between "▸"/"▾".

-}
featureSettingsSection : SharedTime.Model -> MediaMaintenanceStatus -> FeatureSettingsSet -> Maybe RellmAccount -> Maybe FeatureSettingsEdit -> Bool -> FeatureSettingsSummary -> Html Msg
featureSettingsSection time maintenanceStatus set maybeAdminAccount maybeEdit collapsed current =
    let
        expanded : Bool
        expanded =
            not collapsed
    in
    div [ Html.Attributes.class "server-details-feature-settings" ]
        [ h3
            [ classes [ "section-title", "expandable-section-title" ]
            , onClick (FeatureSettingsSectionToggled set)
            ]
            [ span [ classes [ "expandable-section-arrow", openClosedClass expanded ] ] [ text "▼" ]
            , text (featureSettingsLabel set)
            ]
        , div
            [ classes [ "expandable-section-content", openClosedClass expanded, "border-color-primary-anchor-50" ] ]
            [ div [ Html.Attributes.class "expandable-section-content-inner" ]
                [ case maybeEdit of
                    Just edit ->
                        featureSettingsEditView time set edit

                    Nothing ->
                        featureSettingsDisplayView time set maybeAdminAccount current
                , if set == MediaFeatureSettings && maybeAdminAccount /= Nothing then
                    mediaMaintenanceView maintenanceStatus

                  else
                    text ""
                ]
            ]
        ]


{-| The admin-only "Delete Link Preview Images"/"Delete Unowned Media" buttons (and the last result)
shown at the bottom of the Media Settings section. Deleting link preview images goes through the
shared delete-confirmation dialog (`Shared.ConfirmDeleteLinkPreviewImages`) and reports back via
`applySharedMsg`; deleting unowned media runs directly. Both are disabled while either is in flight.
-}
mediaMaintenanceView : MediaMaintenanceStatus -> Html Msg
mediaMaintenanceView status =
    let
        running : Bool
        running =
            status == MediaMaintenanceRunning
    in
    div []
        [ div [ Html.Attributes.class "server-details-feature-settings-actions" ]
            [ button
                [ Html.Attributes.class "server-details-rename-button"
                , onClick DeleteLinkPreviewImagesClicked
                , disabled running
                ]
                [ text "Delete Link Preview Images" ]
            , button
                [ Html.Attributes.class "server-details-rename-button"
                , onClick DeleteUnownedMediaClicked
                , disabled running
                ]
                [ text "Delete Unowned Media" ]
            ]
        , case status of
            MediaMaintenanceIdle ->
                text ""

            MediaMaintenanceRunning ->
                p [] [ text "Working…" ]

            MediaMaintenanceDone message ->
                p [] [ text message ]

            MediaMaintenanceFailed message ->
                p [ Html.Attributes.class "server-details-error" ] [ text message ]
        ]


{-| Picks up `Shared.GotLinkPreviewImagesDeleteResult` (fired by `Shared.update` once the user
confirms `Shared.ConfirmDeleteLinkPreviewImages`) -- see `Components.Pages.ServerInformationPage`'s
`SharedMsg` handling, which forwards every `Shared.Msg` here.
-}
applySharedMsg : Shared.Msg -> Model -> Model
applySharedMsg subMsg model =
    case subMsg of
        Shared.GotLinkPreviewImagesDeleteResult (Ok _) ->
            { model | mediaMaintenanceStatus = MediaMaintenanceDone "Link preview images unlinked. Run Delete Unowned Media to remove them from storage." }

        Shared.GotLinkPreviewImagesDeleteResult (Err err) ->
            { model | mediaMaintenanceStatus = MediaMaintenanceFailed (AccountsPanel.grpcErrorToString err) }

        _ ->
            model


{-| The non-editing body of a `featureSettingsSection` -- `visible`/`enableReplies` are always
disabled toggle switches (`Common.switchDisplay`, the same `.switch`/`.slider` control `CdnTab` uses
for its own read-only flags), everything else is plain monospace text, mirroring `Pages.Post.PostId_`'s
`moderationView`/`visibilityView` non-editing case. Which of alias/replies/lookback/display mode
actually show is gated by `featureSettingsFieldsFor set` -- e.g. Media shows none of them, only
Events shows a display mode. The Edit button is only shown to an admin (`maybeAdminAccount`), same
as `permissionsSection`.
-}
featureSettingsDisplayView : SharedTime.Model -> FeatureSettingsSet -> Maybe RellmAccount -> FeatureSettingsSummary -> Html Msg
featureSettingsDisplayView time set maybeAdminAccount current =
    let
        fields : { alias : Bool, replies : Bool, calendarLookback : Bool, calendarDisplayMode : Bool, showStartedOrLongEventsByDefault : Bool, defaultSort : Bool, anonymousStars : Bool, mediaAllocation : Bool, serverMediaUsage : Bool }
        fields =
            featureSettingsFieldsFor set

        textValue : String -> Html Msg
        textValue text_ =
            span [ Html.Attributes.class "server-details-feature-settings-value" ] [ text text_ ]
    in
    div [ Html.Attributes.class "server-details-feature-settings-display" ]
        (List.concat
            [ [ -- Common.settingsRow "Visible" (Common.switchDisplay current.visible),
                Common.settingsRow "Moderation" (textValue (Users.moderationText current.moderation))
              , Common.settingsRow "Visibility" (textValue (Posts.visibilityText current.visibility))
              ]
            , if fields.alias then
                [ Common.settingsRow "Alias (Singular)" (textValue (Maybe.withDefault "—" current.aliasSingular))
                , Common.settingsRow "Alias (Plural)" (textValue (Maybe.withDefault "—" current.aliasPlural))
                ]

              else
                []
            , if fields.replies then
                [ Common.settingsRow "Enable Replies" (Common.switchDisplay (Maybe.withDefault False current.enableReplies)) ]

              else
                []
            , if fields.defaultSort then
                [ Common.settingsRow "Default Feed" (textValue (current.defaultSort |> Maybe.map defaultPostsSortText |> Maybe.withDefault "—")) ]

              else
                []
            , if fields.anonymousStars then
                [ Common.settingsRow "Count Stars Without an Account (Posts and Events)" (Common.switchDisplay (Maybe.withDefault True current.anonymousStars)) ]

              else
                []
            , if fields.calendarLookback then
                [ Common.settingsRow "Calendar Lookback (Days)" (textValue (current.calendarLookbackDays |> Maybe.map String.fromInt |> Maybe.withDefault "—")) ]

              else
                []
            , if fields.calendarDisplayMode then
                [ Common.settingsRow "Default Calendar Display Mode" (textValue (current.calendarDisplayMode |> Maybe.map calendarDisplayModeText |> Maybe.withDefault "—")) ]

              else
                []
            , if fields.showStartedOrLongEventsByDefault then
                [ Common.settingsRow "Show Started/Long Events by Default" (Common.switchDisplay (Maybe.withDefault False current.showStartedOrLongEventsByDefault)) ]

              else
                []
            , if fields.mediaAllocation then
                [ Common.settingsRow "Licensed Media Visible Globally" (Common.switchDisplay (Maybe.withDefault False current.licensedMediaVisibleGlobally))
                , Common.settingsRow "Block CORS Anonymous Media Access" (Common.switchDisplay (Maybe.withDefault False current.blockCorsAnonymousMediaAccess))
                , Common.settingsRow "HLS Video Streaming" (Common.switchDisplay (Maybe.withDefault False current.hlsStreamingEnabled))
                , Common.settingsRow "Generate Link Preview Images" (Common.switchDisplay (Maybe.withDefault True current.generateLinkPreviewImages))
                , Common.settingsRow "Prefer Metadata for Link Preview Images" (Common.switchDisplay (Maybe.withDefault False current.preferMetadataForLinkPreviewImages))
                ]

              else
                []
            , if fields.mediaAllocation then
                [ Common.settingsRow "Default User Media Allocation" (textValue (current.mediaAllocationBytes |> Maybe.map ByteFormat.formatBytes |> Maybe.withDefault "—")) ]

              else
                []
            , if fields.serverMediaUsage then
                [ Common.settingsRow "Server Media Allocation" (textValue (current.serverMediaAllocationBytes |> Maybe.map ByteFormat.formatBytes |> Maybe.withDefault "—"))
                , Common.settingsRow "Server Media Usage" (textValue (current.serverMediaUsageBytes |> Maybe.map ByteFormat.formatBytes |> Maybe.withDefault "—"))
                , Common.settingsRow "Server Media Usage Calculated At" (textValue (current.serverMediaUsageCalculatedAt |> Maybe.map (SharedTime.formatMoment time) |> Maybe.withDefault "—"))
                , Common.settingsRow "Server Object Storage Usage" (textValue (current.serverObjectStorageUsageBytes |> Maybe.map ByteFormat.formatBytes |> Maybe.withDefault "—"))
                , Common.settingsRow "Server Object Storage Usage Calculated At" (textValue (current.serverObjectStorageUsageCalculatedAt |> Maybe.map (SharedTime.formatMoment time) |> Maybe.withDefault "—"))
                ]

              else
                []
            , [ case maybeAdminAccount of
                    Just _ ->
                        button [ Html.Attributes.class "server-details-rename-button", onClick (FeatureSettingsEditClicked set) ] [ text <| "Edit " ++ featureSettingsLabel set ++ " Settings" ]

                    Nothing ->
                        text ""
              ]
            ]
        )


{-| The editing body of a `featureSettingsSection` -- an enabled toggle switch (`Common.flagSwitch`,
same control the Federated Servers tab's own flags use) for `visible`/`enableReplies`, right-aligned
`<select>`s for `moderation`/`visibility`/`calendarDisplayMode`, and `<input>`s for the two alias
fields/`calendarLookbackDays`, mirroring `Pages.Post.PostId_`'s `moderationView`/`visibilityView`
editing case. `moderation`/`visibility` are narrowed to `allowedDefaultModerations`/
`allowedDefaultVisibilities` (the only values `ServerConfiguration`'s own doc allows for a
`default_moderation`/`default_visibility`); which of the rest actually show is gated by
`featureSettingsFieldsFor set`, same as `featureSettingsDisplayView`.
-}
featureSettingsEditView : SharedTime.Model -> FeatureSettingsSet -> FeatureSettingsEdit -> Html Msg
featureSettingsEditView time set edit =
    let
        fields : { alias : Bool, replies : Bool, calendarLookback : Bool, calendarDisplayMode : Bool, showStartedOrLongEventsByDefault : Bool, defaultSort : Bool, anonymousStars : Bool, mediaAllocation : Bool, serverMediaUsage : Bool }
        fields =
            featureSettingsFieldsFor set

        textInput : (String -> Msg) -> String -> Html Msg
        textInput onChange currentValue =
            input
                [ Html.Attributes.class "server-details-rename-input"
                , value currentValue
                , onInput onChange
                , disabled (edit.status == AccountsPanel.Submitting)
                ]
                []

        textValue : String -> Html Msg
        textValue text_ =
            span [ Html.Attributes.class "server-details-feature-settings-value" ] [ text text_ ]
    in
    div [ Html.Attributes.class "server-details-feature-settings-edit" ]
        (List.concat
            [ [ --Common.settingsRow "Visible" (Common.flagSwitch edit.visible (FeatureSettingsVisibleToggled set)),
                Common.settingsRow "Moderation"
                    (select [ onInput (FeatureSettingsModerationChanged set) ]
                        (allowedDefaultModerations
                            |> List.map
                                (\moderation ->
                                    option
                                        [ value (Users.moderationText moderation), selected (edit.moderation == moderation) ]
                                        [ text (Users.moderationText moderation) ]
                                )
                        )
                    )
              , Common.settingsRow "Visibility"
                    (select [ onInput (FeatureSettingsVisibilityChanged set) ]
                        (allowedDefaultVisibilities
                            |> List.map
                                (\visibility ->
                                    option
                                        [ value (Posts.visibilityText visibility), selected (edit.visibility == visibility) ]
                                        [ text (Posts.visibilityText visibility) ]
                                )
                        )
                    )
              ]
            , if fields.alias then
                [ Common.settingsRow "Alias (Singular)" (textInput (FeatureSettingsAliasSingularChanged set) edit.aliasSingular)
                , Common.settingsRow "Alias (Plural)" (textInput (FeatureSettingsAliasPluralChanged set) edit.aliasPlural)
                ]

              else
                []
            , if fields.replies then
                [ Common.settingsRow "Enable Replies" (Common.flagSwitch edit.enableReplies (FeatureSettingsEnableRepliesToggled set)) ]

              else
                []
            , if fields.defaultSort then
                [ Common.settingsRow "Default Feed"
                    (select [ onInput (FeatureSettingsDefaultSortChanged set), disabled (edit.status == AccountsPanel.Submitting) ]
                        (allDefaultPostsSorts
                            |> List.map
                                (\sort ->
                                    option
                                        [ value (defaultPostsSortText sort), selected (edit.defaultSort == sort) ]
                                        [ text (defaultPostsSortText sort) ]
                                )
                        )
                    )
                ]

              else
                []
            , if fields.anonymousStars then
                [ Common.settingsRow "Count Stars Without an Account (Posts and Events)" (Common.flagSwitch edit.anonymousStars (FeatureSettingsAnonymousStarsToggled set)) ]

              else
                []
            , if fields.calendarLookback then
                [ Common.settingsRow "Calendar Lookback (Days)"
                    (input
                        [ Html.Attributes.class "server-details-rename-input"
                        , Html.Attributes.type_ "number"
                        , Html.Attributes.min "0"
                        , value edit.calendarLookbackDays
                        , onInput (FeatureSettingsCalendarLookbackDaysChanged set)
                        , disabled (edit.status == AccountsPanel.Submitting)
                        ]
                        []
                    )
                ]

              else
                []
            , if fields.calendarDisplayMode then
                [ Common.settingsRow "Default Calendar Display Mode"
                    (select [ onInput (FeatureSettingsCalendarDisplayModeChanged set) ]
                        (allCalendarDisplayModes
                            |> List.map
                                (\mode ->
                                    option
                                        [ value (calendarDisplayModeText mode), selected (edit.calendarDisplayMode == mode) ]
                                        [ text (calendarDisplayModeText mode) ]
                                )
                        )
                    )
                ]

              else
                []
            , if fields.showStartedOrLongEventsByDefault then
                [ Common.settingsRow "Show Started/Long Events by Default" (Common.flagSwitch edit.showStartedOrLongEventsByDefault (FeatureSettingsShowStartedOrLongEventsToggled set)) ]

              else
                []
            , if fields.mediaAllocation then
                [ Common.settingsRow "Licensed Media Visible Globally" (Common.flagSwitch edit.licensedMediaVisibleGlobally (FeatureSettingsLicensedMediaGloballyToggled set))
                , Common.settingsRow "Block CORS Anonymous Media Access" (Common.flagSwitch edit.blockCorsAnonymousMediaAccess (FeatureSettingsBlockCorsToggled set))
                , Common.settingsRow "HLS Video Streaming" (Common.flagSwitch edit.hlsStreamingEnabled (FeatureSettingsHlsStreamingToggled set))
                , Common.settingsRow "Generate Link Preview Images" (Common.flagSwitch edit.generateLinkPreviewImages (FeatureSettingsGenerateLinkPreviewImagesToggled set))
                , Common.settingsRow "Prefer Metadata for Link Preview Images" (Common.flagSwitch edit.preferMetadataForLinkPreviewImages (FeatureSettingsPreferMetadataForLinkPreviewImagesToggled set))
                ]

              else
                []
            , if fields.mediaAllocation then
                [ Common.settingsRow "Default User Media Allocation" (mediaAllocationInput set edit) ]

              else
                []
            , if fields.serverMediaUsage then
                [ Common.settingsRow "Server Media Allocation"
                    (if edit.canEditServerMediaAllocation then
                        serverMediaAllocationInput set edit

                     else
                        textValue (edit.serverMediaAllocationBytes |> Maybe.map ByteFormat.formatBytes |> Maybe.withDefault "—")
                    )
                , Common.settingsRow "Server Media Usage" (textValue (edit.serverMediaUsageBytes |> Maybe.map ByteFormat.formatBytes |> Maybe.withDefault "—"))
                , Common.settingsRow "Server Media Usage Calculated At" (textValue (edit.serverMediaUsageCalculatedAt |> Maybe.map (SharedTime.formatMoment time) |> Maybe.withDefault "—"))
                , Common.settingsRow "Server Object Storage Usage" (textValue (edit.serverObjectStorageUsageBytes |> Maybe.map ByteFormat.formatBytes |> Maybe.withDefault "—"))
                , Common.settingsRow "Server Object Storage Usage Calculated At" (textValue (edit.serverObjectStorageUsageCalculatedAt |> Maybe.map (SharedTime.formatMoment time) |> Maybe.withDefault "—"))
                ]

              else
                []
            , [ div [ Html.Attributes.class "server-details-feature-settings-actions" ]
                    [ Common.editSaveButton (FeatureSettingsSaveClicked set) edit.status
                    , Common.editCancelButton (FeatureSettingsCancelClicked set) edit.status
                    ]
              , Common.editErrorView edit.status
              ]
            ]
        )


{-| A number `<input>` + KB/MB/GB unit `<select>` for `FeatureSettingsEdit.mediaAllocationText`/
`mediaAllocationUnit` (`MediaFeatureSettings` only, see `featureSettingsFieldsFor`) -- the same
`Shared.ByteFormat` pairing `Components.Pages.UserProfilePage`'s own storage quota editor
(`storageQuotaEditView`) uses for a `User.mediaStorageLimitBytes`, reused here for
`MediaSettings.defaultUserMediaAllocationBytes` instead. Unlike that editor there's no "Unlimited"
checkbox -- `default_user_media_allocation_bytes` is a plain `uint64`, not `optional`.
-}
mediaAllocationInput : FeatureSettingsSet -> FeatureSettingsEdit -> Html Msg
mediaAllocationInput set edit =
    span [ Html.Attributes.class "server-details-media-allocation-input" ]
        [ input
            [ Html.Attributes.class "server-details-rename-input"
            , Html.Attributes.type_ "number"
            , Html.Attributes.min "0"
            , value edit.mediaAllocationText
            , onInput (FeatureSettingsMediaAllocationTextChanged set)
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        , select [ onInput (FeatureSettingsMediaAllocationUnitChanged set) ]
            ([ ByteFormat.KB, ByteFormat.MB, ByteFormat.GB ]
                |> List.map
                    (\unit ->
                        option
                            [ value (ByteFormat.byteUnitText unit), selected (edit.mediaAllocationUnit == unit) ]
                            [ text (ByteFormat.byteUnitText unit) ]
                    )
            )
        ]


{-| Same pairing as `mediaAllocationInput` above, just for `FeatureSettingsEdit.serverMediaAllocationText`/
`Unit` (`MediaSettings.server_media_allocation_bytes`) instead of `mediaAllocationText`/`Unit`
(`default_user_media_allocation_bytes`). Only ever rendered when `edit.canEditServerMediaAllocation`
is `True` -- see `featureSettingsEditView`'s own call site, which falls back to plain read-only text
otherwise (the `EDIT_SERVER_MEDIA_ALLOCATION` permission gate -- see that permission's own proto
doc -- happens at that call site, not in here).
-}
serverMediaAllocationInput : FeatureSettingsSet -> FeatureSettingsEdit -> Html Msg
serverMediaAllocationInput set edit =
    span [ Html.Attributes.class "server-details-media-allocation-input" ]
        [ input
            [ Html.Attributes.class "server-details-rename-input"
            , Html.Attributes.type_ "number"
            , Html.Attributes.min "0"
            , value edit.serverMediaAllocationText
            , onInput (FeatureSettingsServerMediaAllocationTextChanged set)
            , disabled (edit.status == AccountsPanel.Submitting)
            ]
            []
        , select [ onInput (FeatureSettingsServerMediaAllocationUnitChanged set) ]
            ([ ByteFormat.KB, ByteFormat.MB, ByteFormat.GB ]
                |> List.map
                    (\unit ->
                        option
                            [ value (ByteFormat.byteUnitText unit), selected (edit.serverMediaAllocationUnit == unit) ]
                            [ text (ByteFormat.byteUnitText unit) ]
                    )
            )
        ]
