module Components.Pages.SessionsPage exposing
    ( Model
    , Msg
    , deviceLabel
    , fromShared
    , init
    , keepCurrent
    , orderedSessions
    , update
    , view
    )

{-| `/sessions` -- manage where you're signed in. For each signed-in (enabled) account, the sessions it has on its
server (`GetCurrentUserRefreshTokens`: one per device that has signed in, see `Components.Users.getRefreshTokens`),
the one this browser is using marked "This device" and listed first. Every session's device can be renamed
(`UpdateRefreshToken`, inline); every *other* one can be signed out (`DeleteRefreshToken`), singly or all at once.
This browser's own session has no "Sign Out" here -- signing out of an account is the Accounts panel's job, which
also forgets the tokens locally (see `Shared.AccountsPanel`'s `FinishRemoveAccount`).

Sessions are named when they sign in -- the browser and operating system for the Elm SPA, which doesn't send a name
itself (the server describes it from the request's `User-Agent`, see `logic/device_names.rs`), and the app's own name
for the Tamagui and Flutter apps -- so a list of them reads "Firefox 127 on Android 14", "Rellm Tamagui App ...",
and so on; one the server couldn't make anything of shows as "Unnamed device" until renamed.

Each account's sessions are a collapsible section, open to start with, animated like every other one in the app (see
`accountView`). The Accounts panel's "Manage Sessions..." link (`UI.manageSessionsLink`) leads here.

State is kept per account *and session* (`accountKey`), so an answer that lands after the account list has changed (signing
in or out elsewhere) goes to the right card, and one for an account that has gone, or been signed in again, finds no card
and is dropped; `fetchMissing` discards such cards and fetches the new session's.

-}

import Dict exposing (Dict)
import Effect exposing (Effect)
import Grpc
import Html exposing (Html, button, div, form, h1, input, p, span, text)
import Html.Attributes exposing (class, disabled, maxlength, placeholder, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Components.Users as Users
import Proto.Google.Protobuf
import Proto.Rellm exposing (RefreshTokenMetadata)
import Protobuf.Types.Int64 exposing (Int64)
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.Conversions exposing (int64ToInt, timestampToPosix)
import Shared.Time as SharedTime
import UI
import UI.Classes exposing (classes, openClosedClass)
import Task


{-| What the server limits a device name to (`MAX_DEVICE_NAME_CHARS` in `logic/device_names.rs`).
-}
maxDeviceNameLength : Int
maxDeviceNameLength =
    100



-- MODEL


type alias Model =
    { accounts : Dict String AccountSessions }


{-| One account's card.
-}
type alias AccountSessions =
    { load : Load

    -- The account's section is open (it starts open: the page is for looking at these).
    , expanded : Bool

    -- Open rename forms, by session id (`sessionKey`).
    , renames : Dict String Rename

    -- A sign-out (and the reload after it) is in flight: the buttons that would start another wait.
    , signingOut : Bool

    -- The last thing that went wrong for this account that isn't a rename form's own error (a sign-out, or a reload).
    , error : Maybe String
    }


type Load
    = Loading
    | LoadFailed String
    | Loaded (List RefreshTokenMetadata)


type alias Rename =
    { input : String
    , saving : Bool
    , error : Maybe String
    }


type Msg
    = GotSessions String (Result Grpc.Error ( Maybe AccountsPanel.Msg, List RefreshTokenMetadata ))
    | RetryClicked String
    | SectionToggled String
    | RenameClicked String RefreshTokenMetadata
    | RenameInputChanged String Int64 String
    | RenameCancelled String Int64
    | RenameSubmitted String Int64
    | GotRename String Int64 (Result Grpc.Error ( Maybe AccountsPanel.Msg, RefreshTokenMetadata ))
    | SignOutClicked String Int64
    | SignOutOthersClicked String
    | GotSignOut String (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Google.Protobuf.Empty ))
    | SharedMsgReceived Shared.Msg


{-| Identifies an account's card: the server it signed in on, its user there, and the refresh token -- the session -- it
is signed in with. The last matters: signing out and back in to the same account (without leaving the page) is a *new*
session, so a card showing the old session's list, with the old one marked "This device", must not be kept for it. A
refresh token is renewed in place (same token, see `access_token.rs`), so this only changes when the sign-in does.
-}
accountKey : RellmAccount -> String
accountKey account =
    account.server ++ "/" ++ account.userId ++ "/" ++ account.refreshToken.token


{-| Drops the cards whose key isn't in `currentKeys` -- an account that has been removed or disabled, or signed in again
under a new session (see `accountKey`). The latter's replacement is then fetched like any account the page hasn't seen.
-}
keepCurrent : List String -> Dict String v -> Dict String v
keepCurrent currentKeys cards =
    Dict.filter (\key _ -> List.member key currentKeys) cards


{-| A session's id as a `Dict` key (an `Int64` isn't `comparable`).
-}
sessionKey : Int64 -> String
sessionKey id =
    String.fromInt (int64ToInt id)


emptyAccountSessions : AccountSessions
emptyAccountSessions =
    { load = Loading, expanded = True, renames = Dict.empty, signingOut = False, error = Nothing }


init : Shared.Model -> ( Model, Effect Msg )
init shared =
    fetchMissing shared { accounts = Dict.empty }


{-| Starts loading every enabled account's sessions that isn't known to the page yet -- all of them at `init`, and
whichever signed in (or whose server finished connecting) since on every message from `Shared` -- while dropping the cards
of accounts that have gone or been signed in again (`keepCurrent`). A no-op for the rest.
An account whose server isn't connected yet waits: at startup the app only has placeholders for its servers, and a
request made against one fails at once and for good (see `RellmServers.knownConnectedRellmServer`).
-}
fetchMissing : Shared.Model -> Model -> ( Model, Effect Msg )
fetchMissing shared model =
    let
        accounts : List RellmAccount
        accounts =
            sessionAccounts shared

        kept : Dict String AccountSessions
        kept =
            keepCurrent (List.map accountKey accounts) model.accounts

        missing : List RellmAccount
        missing =
            accounts
                |> List.filter
                    (\account ->
                        not account.needsPassword
                            && not (Dict.member (accountKey account) kept)
                            && (RellmServers.knownConnectedRellmServer shared.accounts.servers account.server /= Nothing)
                    )
    in
    ( { model
        | accounts =
            List.foldl (\account -> Dict.insert (accountKey account) emptyAccountSessions) kept missing
      }
    , Effect.batch (List.map (loadEffect shared) missing)
    )


loadEffect : Shared.Model -> RellmAccount -> Effect Msg
loadEffect shared account =
    Users.getRefreshTokens shared.accounts (accountServer account)
        |> Task.map (Tuple.mapSecond .refreshTokens)
        |> Task.attempt (GotSessions (accountKey account))
        |> Effect.fromCmd


accountServer : RellmAccount -> AccountsPanel.MaybeAccountServer
accountServer account =
    ( Just account.userId, account.server )


{-| Every account the app has, in the Accounts panel's order (the main server's first) -- *disabled* ones too: disabling an
account only stops the app using it, its sessions are still signed in on the server, and one that has gone unnoticed there is
just what this page is for. (Only an account whose session has ended, `needsPassword`, has nothing to list.)
-}
sessionAccounts : Shared.Model -> List RellmAccount
sessionAccounts shared =
    shared.accounts.accounts
        |> List.sortBy
            (\account ->
                ( if account.server == shared.accounts.mainFrontendHost then
                    0

                  else
                    1
                , account.sortOrder
                )
            )


{-| The account behind a card -- only while it is still signed in (enabled or not, see `sessionAccounts`).
-}
findAccount : Shared.Model -> String -> Maybe RellmAccount
findAccount shared key =
    sessionAccounts shared
        |> List.filter (\account -> not account.needsPassword && accountKey account == key)
        |> List.head


accountsPanelEffect : Maybe AccountsPanel.Msg -> Effect Msg
accountsPanelEffect maybeAccountsPanelMsg =
    maybeAccountsPanelMsg
        |> Maybe.map (Shared.AccountsPanelMsg >> Effect.fromShared)
        |> Maybe.withDefault Effect.none



-- UPDATE


update : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
update shared msg model =
    case msg of
        GotSessions key result ->
            ( updateAccount key
                (\card ->
                    case result of
                        Ok ( _, sessions ) ->
                            { card
                                | load = Loaded sessions
                                , signingOut = False
                                , error = Nothing

                                -- A rename form for a session that has since gone has nothing left to rename.
                                , renames = Dict.filter (\id _ -> List.any (\session -> sessionKey session.id == id) sessions) card.renames
                            }

                        Err err ->
                            case card.load of
                                -- Keep what was already known on screen, and say what went wrong.
                                Loaded _ ->
                                    { card | signingOut = False, error = Just (AccountsPanel.grpcErrorToString err) }

                                _ ->
                                    { card | load = LoadFailed (AccountsPanel.grpcErrorToString err), signingOut = False }
                )
                model
            , accountsPanelEffect (AccountsPanel.tokenRefreshOf result)
            )

        RetryClicked key ->
            case findAccount shared key of
                Just account ->
                    ( updateAccount key (\card -> { card | load = Loading, error = Nothing }) model
                    , loadEffect shared account
                    )

                Nothing ->
                    ( model, Effect.none )

        SectionToggled key ->
            ( updateAccount key (\card -> { card | expanded = not card.expanded }) model, Effect.none )

        RenameClicked key session ->
            ( updateAccount key
                (\card ->
                    { card
                        | renames =
                            Dict.insert (sessionKey session.id)
                                { input = Maybe.withDefault "" session.deviceName, saving = False, error = Nothing }
                                card.renames
                    }
                )
                model
            , Effect.none
            )

        RenameInputChanged key id input ->
            ( updateRename key id (\rename -> { rename | input = input, error = Nothing }) model, Effect.none )

        RenameCancelled key id ->
            ( updateAccount key (\card -> { card | renames = Dict.remove (sessionKey id) card.renames }) model, Effect.none )

        RenameSubmitted key id ->
            case ( findAccount shared key, Dict.get key model.accounts |> Maybe.andThen (\card -> Dict.get (sessionKey id) card.renames) ) of
                ( Just account, Just rename ) ->
                    if rename.saving then
                        ( model, Effect.none )

                    else if String.length (String.trim rename.input) > maxDeviceNameLength then
                        ( updateRename key id (\r -> { r | error = Just ("Device names can be at most " ++ String.fromInt maxDeviceNameLength ++ " characters.") }) model
                        , Effect.none
                        )

                    else
                        ( updateRename key id (\r -> { r | saving = True, error = Nothing }) model
                        , Users.updateRefreshToken shared.accounts
                            (accountServer account)
                            { id = Just id, deviceName = String.trim rename.input }
                            |> Task.attempt (GotRename key id)
                            |> Effect.fromCmd
                        )

                _ ->
                    ( model, Effect.none )

        GotRename key id result ->
            ( case result of
                Ok ( _, renamed ) ->
                    updateAccount key
                        (\card ->
                            { card
                                | renames = Dict.remove (sessionKey id) card.renames
                                , load =
                                    case card.load of
                                        Loaded sessions ->
                                            Loaded (List.map (\session -> replaceIfSame renamed session) sessions)

                                        other ->
                                            other
                            }
                        )
                        model

                Err err ->
                    updateRename key id (\rename -> { rename | saving = False, error = Just (AccountsPanel.grpcErrorToString err) }) model
            , accountsPanelEffect (AccountsPanel.tokenRefreshOf result)
            )

        SignOutClicked key id ->
            signOut shared key { id = Just id, others = False } model

        SignOutOthersClicked key ->
            signOut shared key { id = Nothing, others = True } model

        GotSignOut key result ->
            case ( result, findAccount shared key ) of
                -- Reload to see what is left (the list is the server's to say, not a guess of ours).
                ( Ok _, Just account ) ->
                    ( model, Effect.batch [ accountsPanelEffect (AccountsPanel.tokenRefreshOf result), loadEffect shared account ] )

                ( Ok _, Nothing ) ->
                    ( model, accountsPanelEffect (AccountsPanel.tokenRefreshOf result) )

                ( Err err, _ ) ->
                    ( updateAccount key (\card -> { card | signingOut = False, error = Just (AccountsPanel.grpcErrorToString err) }) model
                    , Effect.none
                    )

        SharedMsgReceived subMsg ->
            let
                ( fetchedModel, fetchEffect ) =
                    fetchMissing shared model
            in
            ( fetchedModel, Effect.batch [ Effect.fromShared subMsg, fetchEffect ] )


signOut : Shared.Model -> String -> { id : Maybe Int64, others : Bool } -> Model -> ( Model, Effect Msg )
signOut shared key request model =
    case findAccount shared key of
        Just account ->
            ( updateAccount key (\card -> { card | signingOut = True, error = Nothing }) model
            , Users.deleteRefreshToken shared.accounts (accountServer account) request
                |> Task.attempt (GotSignOut key)
                |> Effect.fromCmd
            )

        Nothing ->
            ( model, Effect.none )


updateAccount : String -> (AccountSessions -> AccountSessions) -> Model -> Model
updateAccount key change model =
    { model | accounts = Dict.update key (Maybe.map change) model.accounts }


updateRename : String -> Int64 -> (Rename -> Rename) -> Model -> Model
updateRename key id change =
    updateAccount key (\card -> { card | renames = Dict.update (sessionKey id) (Maybe.map change) card.renames })


replaceIfSame : RefreshTokenMetadata -> RefreshTokenMetadata -> RefreshTokenMetadata
replaceIfSame renamed session =
    if sessionKey renamed.id == sessionKey session.id then
        -- `isThisDevice` is the server's view from the request that renamed it; the list's own marking is kept.
        { session | deviceName = renamed.deviceName }

    else
        session



-- ORDERING AND NAMES


{-| This browser's own session first, then the rest in the order the server gave (newest sign-in first).
-}
orderedSessions : List RefreshTokenMetadata -> List RefreshTokenMetadata
orderedSessions sessions =
    let
        ( here, elsewhere ) =
            List.partition .isThisDevice sessions
    in
    here ++ elsewhere


{-| What a session is called in the list: its device name, or "Unnamed device" when it has none.
-}
deviceLabel : RefreshTokenMetadata -> String
deviceLabel session =
    case session.deviceName of
        Just name ->
            if String.isEmpty (String.trim name) then
                "Unnamed device"

            else
                name

        Nothing ->
            "Unnamed device"



-- VIEW


view : Shared.Model -> Model -> Html Msg
view shared model =
    let
        accounts : List RellmAccount
        accounts =
            sessionAccounts shared
    in
    div [ class "sessions-page" ]
        (h1 [] [ text "Sessions" ]
            :: p [ class "sessions-intro" ]
                [ text "Everywhere you're signed in. If you don't recognize a device, sign it out -- it stops working at once -- and change your password. Give a device a name you'll recognize by renaming it." ]
            :: (if List.isEmpty accounts then
                    [ p [ class "sessions-empty" ] [ text "Sign in to an account to see where it's signed in." ] ]

                else
                    List.map (accountView shared model) accounts
               )
        )


{-| One account's section: a header -- its avatar, username and real name, laid out as atop its profile page (`profile-header`
and friends in profiles.css, as `Components.Users.ProfileHeading.nameHeader` does), plus the server it is on and whether it
is in use -- with the open/closed arrow, which toggles its list of sessions. Open to start with. The body is always in the DOM
and opens/closes with the same `grid-template-rows` 0fr/1fr transition every other collapsible section uses
(`expandable-section-*` in profiles.css, see `Components.Pages.UserProfilePage`'s `expandableProfileSection`), rather than
appearing and disappearing outright.
-}
accountView : Shared.Model -> Model -> RellmAccount -> Html Msg
accountView shared model account =
    let
        key : String
        key =
            accountKey account

        maybeCard : Maybe AccountSessions
        maybeCard =
            Dict.get key model.accounts

        expanded : Bool
        expanded =
            maybeCard |> Maybe.map .expanded |> Maybe.withDefault True
    in
    div [ class "sessions-account" ]
        [ div [ classes [ "expandable-section-title", "sessions-account-title" ], onClick (SectionToggled key) ]
            [ span [ classes [ "expandable-section-arrow", openClosedClass expanded ] ] [ text "▼" ]
            , accountHeader shared account
            ]
        , div [ classes [ "expandable-section-content", openClosedClass expanded, "border-color-primary-anchor-50" ] ]
            [ div [ class "expandable-section-content-inner" ]
                (if account.needsPassword then
                    [ p [ class "sessions-error" ] [ text "This account's session has ended. Sign in to it again, from the Accounts panel, to manage its sessions." ] ]

                 else
                    accountBody shared key maybeCard
                )
            ]
        ]


accountHeader : Shared.Model -> RellmAccount -> Html Msg
accountHeader shared account =
    div [ class "profile-header" ]
        [ UI.imageOrInitial [ "profile-avatar" ] account.username (RellmAccounts.rellmAccountAvatarUrl shared.accounts.servers account)
        , div [ class "profile-header-names" ]
            [ h1 [ class "profile-username" ] [ text account.username ]
            , if String.isEmpty (String.trim account.realName) then
                text ""

              else
                div [ class "profile-real-name-display" ] [ span [ class "profile-real-name" ] [ text account.realName ] ]
            , div [ class "sessions-account-server" ]
                [ text
                    (account.server
                        ++ (if account.needsPassword then
                                " · signed out"

                            else if account.enabled then
                                ""

                            else
                                " · disabled (not in use, but still signed in)"
                           )
                    )
                ]
            ]
        ]


accountBody : Shared.Model -> String -> Maybe AccountSessions -> List (Html Msg)
accountBody shared key maybeCard =
    case maybeCard |> Maybe.map (\card -> ( card, card.load )) of
        Nothing ->
            [ p [ class "sessions-loading" ] [ text "Loading…" ] ]

        Just ( _, Loading ) ->
            [ p [ class "sessions-loading" ] [ text "Loading…" ] ]

        Just ( _, LoadFailed err ) ->
            [ p [ class "sessions-error" ] [ text ("Couldn't load sessions: " ++ err) ]
            , button [ type_ "button", class "profile-edit-button", onClick (RetryClicked key) ] [ text "Try Again" ]
            ]

        Just ( card, Loaded sessions ) ->
            List.map (sessionRow shared.time.browserTimeZone key card) (orderedSessions sessions)
                ++ [ case card.error of
                        Just err ->
                            p [ class "sessions-error" ] [ text err ]

                        Nothing ->
                            text ""
                   , if List.length sessions > 1 then
                        button
                            [ type_ "button"
                            , class "profile-edit-button sessions-sign-out-others"
                            , disabled card.signingOut
                            , onClick (SignOutOthersClicked key)
                            ]
                            [ text "Sign Out All Other Devices" ]

                     else
                        text ""
                   ]


sessionRow : SharedTime.BrowserTimeZone -> String -> AccountSessions -> RefreshTokenMetadata -> Html Msg
sessionRow timeZone key card session =
    div [ class "sessions-row" ]
        [ div [ class "sessions-row-main" ]
            [ div [ class "sessions-row-text" ]
                [ span [ class "sessions-device-name" ] [ text (deviceLabel session) ]
                , if session.isThisDevice then
                    span [ class "sessions-this-device" ] [ text "This device" ]

                  else
                    text ""
                , if session.thirdParty then
                    span [ class "sessions-third-party" ] [ text "Third-party" ]

                  else
                    text ""
                , div [ class "sessions-signed-in" ]
                    [ text
                        (case session.createdAt of
                            Just createdAt ->
                                "Signed in " ++ SharedTime.formatDateTime timeZone (timestampToPosix createdAt)

                            Nothing ->
                                "Signed in"
                        )
                    ]
                ]
            , if Dict.member (sessionKey session.id) card.renames then
                text ""

              else
                div [ class "sessions-row-actions" ]
                    [ button
                        [ type_ "button"
                        , class "profile-edit-button"
                        , onClick (RenameClicked key session)
                        ]
                        [ text "Rename" ]
                    , if session.isThisDevice then
                        text ""

                      else
                        button
                            [ type_ "button"
                            , class "profile-edit-cancel"
                            , disabled card.signingOut
                            , onClick (SignOutClicked key session.id)
                            ]
                            [ text "Sign Out" ]
                    ]
            ]
        , case Dict.get (sessionKey session.id) card.renames of
            Just rename ->
                renameForm key session.id rename

            Nothing ->
                text ""
        ]


renameForm : String -> Int64 -> Rename -> Html Msg
renameForm key id rename =
    form [ class "sessions-rename", onSubmit (RenameSubmitted key id) ]
        [ input
            [ type_ "text"
            , class "sessions-rename-input"
            , value rename.input
            , maxlength maxDeviceNameLength
            , placeholder "Name this device"
            , disabled rename.saving
            , onInput (RenameInputChanged key id)
            ]
            []
        , button [ type_ "submit", class "profile-edit-save", disabled rename.saving ]
            [ text
                (if rename.saving then
                    "Saving…"

                 else
                    "Save"
                )
            ]
        , button [ type_ "button", class "profile-edit-cancel", disabled rename.saving, onClick (RenameCancelled key id) ] [ text "Cancel" ]
        , case rename.error of
            Just err ->
                div [ class "sessions-error" ] [ text err ]

            Nothing ->
                text ""
        ]


{-| Lets `Main` forward a `Shared.Msg` that didn't originate from this page -- see `Pages.Sessions`.
-}
fromShared : Shared.Msg -> Msg
fromShared =
    SharedMsgReceived
