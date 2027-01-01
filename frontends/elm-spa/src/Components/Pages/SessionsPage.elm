module Components.Pages.SessionsPage exposing
    ( SessionListRow(..)
    , Card
    , Load(..)
    , Model
    , Msg(..)
    , Tab(..)
    , adminHostToShow
    , applyListReply
    , bumpGeneration
    , deviceLabel
    , freshCard
    , fromShared
    , init
    , isInactive
    , keepCurrent
    , latestActivity
    , orderedSessions
    , sessionListRowKey
    , sessionListRows
    , sessionsQuery
    , subscriptions
    , tabFromQuery
    , update
    , view
    , visibleTab
    )

{-| `/sessions` -- manage where you're signed in, and (for an admin) see where everyone is.

**Personal.** For each of your accounts (disabled ones too, see `sessionAccounts`), the sessions it has on its server
(`GetCurrentUserRefreshTokens`: one per device that has signed in, see `Components.Users.getRefreshTokens`), the one this
browser is using marked "This device" and listed first. Every session's device can be renamed (`UpdateRefreshToken`,
inline); every *other* one can be signed out (`DeleteRefreshTokens`), singly, all at once (a button right below this browser's), or
just those not active for a month (`isInactive`: a button above the first of them, when there are any), each after the app's shared
confirmation dialog (`Components.SignOut` has the words, the same in every client). This browser's own session has
no "Sign Out" here -- signing out of an account is the Accounts panel's job, which also forgets the tokens locally (see
`Shared.AccountsPanel`'s `FinishRemoveAccount`). Accounts open to start with.

**Admin** (only for someone signed in as an admin). The same view of *every* account on the server that has sessions
(`GetAccountSessions`, see `Components.Users.getAccountSessions`), most recently active first, collapsed to start with, and
read-only: it says who is signed in where and when they were last active, and changes nothing.

The open tab and the server the Admin tab shows are in the URL, so a view can be bookmarked or shared: `/sessions` is the
Personal tab, `/sessions?tab=admin` the Admin tab on the host the page is served from (or the first server the reader is an
admin on, when that isn't one), and `/sessions?tab=admin&server=otherhost.com` another server's. Someone who is an admin on
more than one server gets a selector for it. The URL is *mirrored* by the page (`Browser.Navigation.replaceUrl`, so it
adds no history entries) and read once, at `init`: a change to only the query string doesn't re-run `init`, see `Main`.

Both tabs show when each account and each session was last active (`RefreshTokenMetadata.last_active_at`: when an access token
was last minted for it, so accurate to about a quarter of an hour), and both **keep themselves current**: the page polls
(every 10 seconds to start with; 5 seconds, 10 seconds, 30 seconds or a minute can be picked, and polling paused and
resumed, at the top right while a spinner like the nav buttons' shows a refresh in flight) and the lists animate to what
the server says, with FLIP (`UI.FlipTracker`): accounts and sessions that appear fade in, those that are gone fade out and
collapse, and those that changed place -- the Admin list is ordered by activity, so accounts jump about as people use the
server -- slide there, at both levels at once.

Sessions are named when they sign in -- the browser and operating system for the Elm SPA, which doesn't send a name itself
(the server describes it from the request's `User-Agent`, see `logic/device_names.rs`), and the app's own name for the
retired Tamagui and Flutter apps (sessions they made are still listed) -- so a list of them reads "Firefox 127 on Android 14", "Rellm Tamagui App ...", and so on; one the
server couldn't make anything of shows as "Unnamed device" until renamed.

State about one of *your* accounts is kept per account (`cardKey`) and tagged with the refresh token it was loaded under: an
answer for a session that has since been signed out and in again (a new token) finds the tag changed and is dropped, and the
account is fetched afresh. Tokens never go in a DOM `id` (the animation keys are built from the server and user only).

-}

import Components.Pages.ServerInformationPage.SignInAndContact.Status as Status
import Components.SessionPushRegistrations as SessionPushRegistrations
import Components.SignOut as SignOut
import Components.Users as Users
import Browser.Navigation as Nav
import Dict exposing (Dict)
import Effect exposing (Effect)
import Grpc
import Html exposing (Html, button, div, form, h1, input, option, p, select, span, text)
import Html.Attributes exposing (attribute, class, disabled, maxlength, placeholder, selected, title, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Html.Keyed
import Proto.Google.Protobuf
import Proto.Rellm exposing (AccountSessions, GetAccountSessionsResponse, RefreshTokenMetadata)
import Protobuf.Types.Int64 exposing (Int64)
import Set
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.Conversions exposing (int64ToInt, timestampToPosix)
import Shared.Time as SharedTime
import Task exposing (Task)
import Time
import UI
import Url.Builder
import UI.Classes exposing (classes, hostnameToCSSClass, openClosedClass)
import UI.Glyph as Glyph
import UI.FlipTracker as Flip


{-| What the server limits a device name to (`MAX_DEVICE_NAME_CHARS` in `logic/device_names.rs`).
-}
maxDeviceNameLength : Int
maxDeviceNameLength =
    100



-- MODEL


type Tab
    = Personal
    | Admin


type Interval
    = Seconds5
    | Seconds10
    | Seconds30
    | Minute1


intervalSeconds : Interval -> Int
intervalSeconds interval =
    case interval of
        Seconds5 ->
            5

        Seconds10 ->
            10

        Seconds30 ->
            30

        Minute1 ->
            60


type alias Model =
    { tab : Tab

    -- The server the Admin tab was asked to show (`?server=`), if it was asked: `Nothing` is the default, the host the page is served
    -- from (see `adminHostToShow`).
    , adminServer : Maybe String

    -- To mirror the tab and server in the URL (`path` includes the app's base path).
    , navKey : Nav.Key
    , path : String

    -- Your accounts' sessions, by `cardKey`.
    , cards : Dict String Card

    -- Each admin server's accounts-with-sessions, by server host.
    , adminLoads : Dict String AdminLoad

    -- How many admin list requests have been sent (each is numbered; see `AdminLoad.request`).
    , adminRequests : Int

    -- Accounts' sections opened or closed by hand, by animation key (see `isExpanded` for what the rest are).
    , expanded : Dict String Bool
    , interval : Interval
    , paused : Bool

    -- How many list requests are in flight (what the spinner is for).
    , refreshing : Int

    -- The clock, for "5 minutes ago": the app's startup time until the page's own ticks say otherwise.
    , now : Time.Posix
    , personal : Flip.Tracker Row
    , admin : Flip.Tracker Row
    }


{-| One of your accounts' cards.
-}
type alias Card =
    { -- The refresh token this was loaded under (see the module doc).
      forToken : String
    , load : Load

    -- Open rename forms, by session id (`sessionKey`).
    , renames : Dict String Rename

    -- A sign-out (and the reload after it) is in flight: the buttons that would start another wait.
    , signingOut : Bool

    -- Bumped whenever a change to the account's sessions (a rename, a sign-out) starts and again when it ends. Every list request
    -- carries the generation it was sent in, and an answer from an older one is dropped: a poll sent before a change can arrive
    -- after it, and would otherwise put the old names, or the device just signed out, back until the next refresh.
    , generation : Int

    -- Why the list couldn't be read again; the next read that works clears it.
    , error : Maybe String

    -- What the last sign-out was refused for. Kept through the reload that follows it, until another try.
    , refused : Maybe String
    }


type Load
    = Loading
    | LoadFailed String
    | Loaded (List RefreshTokenMetadata)


type alias AdminLoad =
    { forToken : String

    -- The number of the latest request sent for this server. Only its answer is used: switching the Admin server from A to B and back
    -- to A starts a second request while the first is still in flight (same token), and the older answer can arrive last.
    , request : Int
    , state : AdminState
    }


type AdminState
    = AdminLoading
    | AdminFailed String
    | AdminLoaded { response : GetAccountSessionsResponse, error : Maybe String }


type alias Rename =
    { input : String
    , saving : Bool
    , error : Maybe String
    }


{-| What the animated lists hold: an account's section, or one of its sessions.
-}
type Row
    = AccountRow AccountRowData
    | SessionRow SessionRowData
      -- "Sign Out Everywhere Else" or "Sign Out Sessions Inactive For A Month" (Personal only, see `personalSessionItems`).
    | SignOutRow SignOutRowData


type alias SignOutRowData =
    { cardKey : String
    , sessions : SignOut.Sessions
    }


type alias AccountRowData =
    { -- Personal: the account's `cardKey`. (Unused on the Admin tab.)
      cardKey : String
    , username : String
    , realName : String
    , avatarUrl : Maybe String
    , server : String
    , status : AccountStatus
    , lastActive : Maybe Time.Posix
    , body : Body
    , sessionCount : Int
    }


type AccountStatus
    = InUse
    | Disabled
    | SignedOut


type Body
    = BodyLoading
    | BodyFailed String
    | BodyReady (Maybe String) Bool


type alias SessionRowData =
    { session : RefreshTokenMetadata
    , cardKey : String
    }


type Msg
    = TabSelected Tab
    | AdminServerSelected String
    | IntervalChanged String
    | PauseToggled
    | PollTick Time.Posix
    | ClockTick Time.Posix
    | GotSessions String String Int (Result Grpc.Error ( Maybe AccountsPanel.Msg, List RefreshTokenMetadata ))
    | GotAdminSessions String String Int (Result Grpc.Error ( Maybe AccountsPanel.Msg, GetAccountSessionsResponse ))
    | RetryClicked String
    | AdminRetryClicked String
    | SectionToggled String
    | RenameClicked String RefreshTokenMetadata
    | RenameInputChanged String Int64 String
    | RenameCancelled String Int64
    | RenameSubmitted String Int64
    | GotRename String Int64 (Result Grpc.Error ( Maybe AccountsPanel.Msg, RefreshTokenMetadata ))
    | SignOutClicked String SignOut.Sessions
    | GotSignOut String (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Google.Protobuf.Empty ))
    | FlipMsg Tab Flip.Msg
    | SharedMsgReceived Shared.Msg


personalConfig : Flip.Config
personalConfig =
    { owner = "sessions-personal" }


adminConfig : Flip.Config
adminConfig =
    { owner = "sessions-admin" }


{-| Identifies one of your accounts: the server it signed in on and its user there. (Not its session: that is `Card.forToken`.)
Nothing private, so it can be the base of an animation key, which becomes a DOM `id`.
-}
cardKey : RellmAccount -> String
cardKey account =
    account.server ++ "/" ++ account.userId


{-| Drops the cards whose key isn't in `currentKeys` -- an account that has been removed.
-}
keepCurrent : List String -> Dict String v -> Dict String v
keepCurrent currentKeys cards =
    Dict.filter (\key _ -> List.member key currentKeys) cards


{-| A session's id as a `Dict` key (an `Int64` isn't `comparable`).
-}
sessionKey : Int64 -> String
sessionKey id =
    String.fromInt (int64ToInt id)


freshCard : String -> Card
freshCard token =
    { forToken = token, load = Loading, renames = Dict.empty, signingOut = False, generation = 0, error = Nothing, refused = Nothing }


{-| What went wrong, for the card to say: what a sign-out was refused for before why the list couldn't be read again.
-}
shownError : Card -> Maybe String
shownError card =
    case card.refused of
        Just _ ->
            card.refused

        Nothing ->
            card.error


{-| Marks a change to the account's sessions as started (or finished): list requests sent before now are out of date.
-}
bumpGeneration : Card -> Card
bumpGeneration card =
    { card | generation = card.generation + 1 }


{-| What a list reply does to a card. One for another session of the account (`token`), or sent before the latest change to its
sessions (`generation`, see `Card`), is out of date and changes nothing.
-}
applyListReply : String -> Int -> Result String (List RefreshTokenMetadata) -> Card -> Card
applyListReply token generation reply card =
    if card.forToken /= token || card.generation /= generation then
        card

    else
        case reply of
            Ok sessions ->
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
                        { card | signingOut = False, error = Just err }

                    _ ->
                        { card | load = LoadFailed err, signingOut = False }


{-| The tab to show: only an admin has the Admin tab, so Personal for anyone else -- including someone who was an admin a moment ago
(signed out of, or disabled, the admin account while the Admin tab was open).
-}
visibleTab : Bool -> Tab -> Tab
visibleTab isAdmin tab =
    if isAdmin then
        tab

    else
        Personal


{-| Whether an account's section is open: as the reader left it, else open on the Personal tab (keys start `p:`, see
`personalKey`) and closed on the Admin one -- a list of everyone is for looking *into*.
-}
isExpanded : Model -> String -> Bool
isExpanded model key =
    Dict.get key model.expanded |> Maybe.withDefault (String.startsWith "p:" key)


personalKey : String -> String
personalKey key =
    "p:" ++ key


init : Shared.Model -> Dict String String -> Nav.Key -> String -> ( Model, Effect Msg )
init shared query navKey path =
    let
        model : Model
        model =
            { tab = tabFromQuery query
            , adminServer = Dict.get "server" query |> Maybe.map (String.trim >> String.toLower) |> Maybe.andThen nonEmpty
            , navKey = navKey
            , path = path
            , cards = Dict.empty
            , adminLoads = Dict.empty
            , adminRequests = 0
            , expanded = Dict.empty
            , interval = Seconds10
            , paused = False
            , refreshing = 0
            , now = shared.time.now
            , personal = Flip.init
            , admin = Flip.init
            }

        ( synced, effect ) =
            syncAll shared model
    in
    withFlip shared synced (Effect.batch [ effect, Effect.fromCmd (Task.perform ClockTick Time.now) ])



nonEmpty : String -> Maybe String
nonEmpty value =
    if String.isEmpty value then
        Nothing

    else
        Just value


{-| The tab a URL's query asks for: `tab=admin` is the Admin tab, anything else (or nothing) the Personal one.
-}
tabFromQuery : Dict String String -> Tab
tabFromQuery query =
    case Dict.get "tab" query of
        Just "admin" ->
            Admin

        _ ->
            Personal


{-| The query string (with its `?`, or nothing at all) that says which view this is: only the Admin tab is spelled out, and only a
`server` other than the default is. So the plain page is `/sessions`.
-}
sessionsQuery : Tab -> Maybe String -> String
sessionsQuery tab adminServer =
    case ( tab, adminServer ) of
        ( Personal, _ ) ->
            ""

        ( Admin, Nothing ) ->
            Url.Builder.toQuery [ Url.Builder.string "tab" "admin" ]

        ( Admin, Just host ) ->
            Url.Builder.toQuery [ Url.Builder.string "tab" "admin", Url.Builder.string "server" host ]


{-| Which of the servers the reader is an admin on the Admin tab shows: the one asked for (`?server=`) if they are an admin there, else
the host the page is served from if they are, else the first. `Nothing` only when they are an admin nowhere.
-}
adminHostToShow : { asked : Maybe String, current : String, adminOn : List String } -> Maybe String
adminHostToShow { asked, current, adminOn } =
    [ asked, Just current ]
        |> List.filterMap identity
        |> List.filter (\host -> List.member host adminOn)
        |> List.head
        |> (\found ->
                case found of
                    Just host ->
                        Just host

                    Nothing ->
                        List.head adminOn
           )


{-| Mirrors the open tab and chosen server in the URL.
-}
mirrorUrl : Model -> Effect Msg
mirrorUrl model =
    Nav.replaceUrl model.navKey (model.path ++ sessionsQuery model.tab model.adminServer)
        |> Effect.fromCmd



{-| The tab that is open: the one asked for (by the URL, or a click), unless the reader isn't an admin (`visibleTab`). The model keeps
what was asked for, not this: at startup, while the accounts' permissions are still being fetched, nobody is an admin yet, and
`?tab=admin` has to survive that.
-}
openTab : Shared.Model -> Model -> Tab
openTab shared model =
    visibleTab (isAdminAnywhere shared) model.tab



-- LOADING


{-| Fetches what the page doesn't have (or has for another session of the account): all of it at `init`, and whatever signed
in, or whose server finished connecting, since on every message from `Shared`. Your accounts always; the admin servers' only
while the Admin tab is open. A no-op for the rest. An account whose server isn't connected yet waits: at startup the app only
has placeholders for its servers, and a request made against one fails at once and for good (see
`RellmServers.knownConnectedRellmServer`).
-}
syncAll : Shared.Model -> Model -> ( Model, Effect Msg )
syncAll shared model =
    let
        ( withCards, cardEffect ) =
            syncCards shared model
    in
    case openTab shared model of
        Admin ->
            let
                ( withAdmin, adminEffect ) =
                    syncAdmin shared withCards
            in
            ( withAdmin, Effect.batch [ cardEffect, adminEffect ] )

        Personal ->
            ( withCards, cardEffect )


connected : Shared.Model -> RellmAccount -> Bool
connected shared account =
    RellmServers.knownConnectedRellmServer shared.accounts.servers account.server /= Nothing


syncCards : Shared.Model -> Model -> ( Model, Effect Msg )
syncCards shared model =
    let
        accounts : List RellmAccount
        accounts =
            sessionAccounts shared

        kept : Dict String Card
        kept =
            keepCurrent (List.map cardKey accounts) model.cards

        toLoad : List RellmAccount
        toLoad =
            accounts
                |> List.filter
                    (\account ->
                        not account.needsPassword
                            && connected shared account
                            && (Dict.get (cardKey account) kept |> Maybe.map .forToken) /= Just account.refreshToken.token
                    )
    in
    ( { model
        | cards = List.foldl (\account -> Dict.insert (cardKey account) (freshCard account.refreshToken.token)) kept toLoad
        , refreshing = model.refreshing + List.length toLoad
      }
    , Effect.batch (List.map (\account -> fetchCard shared account 0) toLoad)
    )


fetchCard : Shared.Model -> RellmAccount -> Int -> Effect Msg
fetchCard shared account generation =
    Users.getRefreshTokens shared.accounts (accountServer account)
        |> Task.map (Tuple.mapSecond .refreshTokens)
        |> Task.attempt (GotSessions (cardKey account) account.refreshToken.token generation)
        |> Effect.fromCmd


{-| Your accounts' cards, refreshed quietly: no "Loading…", the lists stay up and animate to what comes back.
-}
generationOf : Model -> RellmAccount -> Int
generationOf model account =
    Dict.get (cardKey account) model.cards |> Maybe.map .generation |> Maybe.withDefault 0


pollCards : Shared.Model -> Model -> ( Model, Effect Msg )
pollCards shared model =
    let
        due : List RellmAccount
        due =
            sessionAccounts shared
                |> List.filter
                    (\account ->
                        not account.needsPassword
                            && connected shared account
                            && (case Dict.get (cardKey account) model.cards of
                                    Just card ->
                                        card.forToken == account.refreshToken.token && card.load /= Loading

                                    Nothing ->
                                        False
                               )
                    )
    in
    ( { model | refreshing = model.refreshing + List.length due }
    , Effect.batch (List.map (\account -> fetchCard shared account (generationOf model account)) due)
    )


{-| The accounts the reader is signed in to as an admin, in the Accounts panel's order.
-}
adminAccounts : Shared.Model -> List RellmAccount
adminAccounts shared =
    sessionAccounts shared
        |> List.filter (\account -> account.enabled && not account.needsPassword && RellmAccounts.isAdmin account)


{-| The first of each server's accounts (the one that makes the request there), with its server.
-}
firstPerServer : List RellmAccount -> List ( String, RellmAccount )
firstPerServer accounts =
    accounts
        |> List.foldl
            (\account ( seen, found ) ->
                if Set.member account.server seen then
                    ( seen, found )

                else
                    ( Set.insert account.server seen, found ++ [ ( account.server, account ) ] )
            )
            ( Set.empty, [] )
        |> Tuple.second


{-| Every server the reader is signed in to as an admin, connected yet or not.
-}
adminHosts : Shared.Model -> List String
adminHosts shared =
    adminAccounts shared |> firstPerServer |> List.map Tuple.first


{-| The ones of those that can be asked now (`connected`).
-}
adminSources : Shared.Model -> List ( String, RellmAccount )
adminSources shared =
    adminAccounts shared |> List.filter (connected shared) |> firstPerServer


{-| The server the page is being served from, as one of the app's servers (a CDN's backend host counts as the server it fronts), else
just the host. Deliberately not `mainFrontendHost`: a debug setting can switch that to any server.
-}
currentHost : Shared.Model -> String
currentHost shared =
    let
        browsing : String
        browsing =
            shared.accounts.browsingHost

        withPort : String
        withPort =
            RellmServers.returnHost browsing shared.accounts.browsingPort
    in
    shared.accounts.servers
        |> List.filter
            (\server ->
                server.frontendHost
                    == withPort
                    || server.frontendHost
                    == browsing
                    || (server.connected |> Maybe.map (\c -> c.backendHost == browsing) |> Maybe.withDefault False)
            )
        |> List.head
        |> Maybe.map .frontendHost
        |> Maybe.withDefault withPort


{-| The server the Admin tab shows now (`adminHostToShow`).
-}
selectedAdminHost : Shared.Model -> Model -> Maybe String
selectedAdminHost shared model =
    adminHostToShow { asked = model.adminServer, current = currentHost shared, adminOn = adminHosts shared }


{-| What the Admin tab loads and shows: the selected server's first admin account -- none until that server is connected (it isn't
swapped for another meanwhile, which would load, and drop, the wrong server's list).
-}
shownAdminSources : Shared.Model -> Model -> List ( String, RellmAccount )
shownAdminSources shared model =
    case selectedAdminHost shared model of
        Just host ->
            List.filter (\( h, _ ) -> h == host) (adminSources shared)

        Nothing ->
            []


syncAdmin : Shared.Model -> Model -> ( Model, Effect Msg )
syncAdmin shared model =
    let
        sources : List ( String, RellmAccount )
        sources =
            shownAdminSources shared model

        kept : Dict String AdminLoad
        kept =
            keepCurrent (List.map Tuple.first sources) model.adminLoads

        toLoad : List ( String, RellmAccount )
        toLoad =
            List.filter (\( host, account ) -> (Dict.get host kept |> Maybe.map .forToken) /= Just account.refreshToken.token) sources

        numbered : List ( Int, ( String, RellmAccount ) )
        numbered =
            List.indexedMap (\i source -> ( model.adminRequests + 1 + i, source )) toLoad
    in
    ( { model
        | adminLoads =
            List.foldl (\( request, ( host, account ) ) -> Dict.insert host { forToken = account.refreshToken.token, request = request, state = AdminLoading }) kept numbered
        , adminRequests = model.adminRequests + List.length toLoad
        , refreshing = model.refreshing + List.length toLoad
      }
    , Effect.batch (List.map (\( request, ( host, account ) ) -> fetchAdmin shared host request account) numbered)
    )


fetchAdmin : Shared.Model -> String -> Int -> RellmAccount -> Effect Msg
fetchAdmin shared host request account =
    Users.getAccountSessions shared.accounts (accountServer account) { limit = Nothing }
        |> Task.attempt (GotAdminSessions host account.refreshToken.token request)
        |> Effect.fromCmd


pollAdmin : Shared.Model -> Model -> ( Model, Effect Msg )
pollAdmin shared model =
    let
        due : List ( String, RellmAccount )
        due =
            shownAdminSources shared model
                |> List.filter
                    (\( host, account ) ->
                        case Dict.get host model.adminLoads of
                            Just load ->
                                load.forToken == account.refreshToken.token && load.state /= AdminLoading

                            Nothing ->
                                False
                    )

        numbered : List ( Int, ( String, RellmAccount ) )
        numbered =
            List.indexedMap (\i source -> ( model.adminRequests + 1 + i, source )) due
    in
    ( { model
        | refreshing = model.refreshing + List.length due
        , adminRequests = model.adminRequests + List.length due
        , adminLoads =
            List.foldl (\( request, ( host, _ ) ) -> Dict.update host (Maybe.map (\load -> { load | request = request }))) model.adminLoads numbered
      }
    , Effect.batch (List.map (\( request, ( host, account ) ) -> fetchAdmin shared host request account) numbered)
    )


{-| Everything the open tab shows, fetched again: what is missing, and quietly what is there.
-}
refreshTab : Shared.Model -> Model -> ( Model, Effect Msg )
refreshTab shared model =
    let
        ( synced, syncEffect ) =
            syncAll shared model

        ( polled, pollEffect ) =
            case openTab shared model of
                Personal ->
                    pollCards shared synced

                Admin ->
                    pollAdmin shared synced
    in
    ( polled, Effect.batch [ syncEffect, pollEffect ] )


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
        |> List.filter (\account -> not account.needsPassword && cardKey account == key)
        |> List.head


{-| Whether the reader is signed in as an admin anywhere (so there is an Admin tab).
-}
isAdminAnywhere : Shared.Model -> Bool
isAdminAnywhere shared =
    List.any (\account -> account.enabled && not account.needsPassword && RellmAccounts.isAdmin account) shared.accounts.accounts


accountsPanelEffect : Maybe AccountsPanel.Msg -> Effect Msg
accountsPanelEffect maybeAccountsPanelMsg =
    maybeAccountsPanelMsg
        |> Maybe.map (Shared.AccountsPanelMsg >> Effect.fromShared)
        |> Maybe.withDefault Effect.none



-- ORDER AND ACTIVITY


{-| When a session was last active, in epoch milliseconds (when it signed in, for one that has never said).
-}
activityMillis : RefreshTokenMetadata -> Int
activityMillis session =
    case session.lastActiveAt of
        Just at ->
            Time.posixToMillis (timestampToPosix at)

        Nothing ->
            createdMillis session


createdMillis : RefreshTokenMetadata -> Int
createdMillis session =
    session.createdAt |> Maybe.map (timestampToPosix >> Time.posixToMillis) |> Maybe.withDefault 0


{-| Most recently active first (then newest sign-in, then newest id, so the order is total and never flickers between
polls), with this browser's own session -- if it is one of them -- ahead of the rest.
-}
orderedSessions : List RefreshTokenMetadata -> List RefreshTokenMetadata
orderedSessions sessions =
    List.sortBy
        (\session ->
            ( if session.isThisDevice then
                0

              else
                1
            , ( negate (activityMillis session)
              , negate (createdMillis session)
              )
            , negate (int64ToInt session.id)
            )
        )
        sessions


{-| Whether a session has not been active for a month (30 days). Never this browser's own, nor one whose server doesn't say when it was
last active: when it signed in says nothing about whether it is still in use.
-}
isInactive : Time.Posix -> RefreshTokenMetadata -> Bool
isInactive now session =
    case session.lastActiveAt of
        Just at ->
            not session.isThisDevice && Time.posixToMillis now - Time.posixToMillis (timestampToPosix at) > 30 * 24 * 60 * 60 * 1000

        Nothing ->
            False


{-| When an account was last active: the latest of its sessions' times.
-}
latestActivity : List RefreshTokenMetadata -> Maybe Time.Posix
latestActivity sessions =
    sessions
        |> List.map activityMillis
        |> List.maximum
        |> Maybe.map Time.millisToPosix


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



-- THE ANIMATED LISTS


{-| Brings both lists in line with the data, after any change to it (everything but the animations' own steps): the
`UI.FlipTracker`s compare what they show with what is now wanted, and fade, collapse and slide the difference.
-}
withFlip : Shared.Model -> Model -> Effect Msg -> ( Model, Effect Msg )
withFlip shared model effect =
    let
        ( personal, personalCmd ) =
            Flip.reconcile personalConfig (personalItems shared model) model.personal

        ( admin, adminCmd ) =
            Flip.reconcile adminConfig (adminItems shared model) model.admin
    in
    ( { model | personal = personal, admin = admin }
    , Effect.batch
        [ effect
        , Effect.fromCmd (Cmd.map (FlipMsg Personal) personalCmd)
        , Effect.fromCmd (Cmd.map (FlipMsg Admin) adminCmd)
        ]
    )


accountsLevel : String
accountsLevel =
    "accounts"


adminLevel : String -> String
adminLevel host =
    "accounts:" ++ host


personalItems : Shared.Model -> Model -> List (Flip.Item Row)
personalItems shared model =
    sessionAccounts shared
        |> List.concatMap
            (\account ->
                let
                    ck : String
                    ck =
                        cardKey account

                    key : String
                    key =
                        personalKey ck

                    -- A card loaded for another session of the account is stale: nothing to show until it is fetched.
                    card : Maybe Card
                    card =
                        Dict.get ck model.cards |> Maybe.andThen (\c -> ifToken account c)

                    sessions : List RefreshTokenMetadata
                    sessions =
                        case card |> Maybe.map .load of
                            Just (Loaded loaded) ->
                                orderedSessions loaded

                            _ ->
                                []

                    body : Body
                    body =
                        case card of
                            Nothing ->
                                BodyLoading

                            Just c ->
                                case c.load of
                                    Loading ->
                                        BodyLoading

                                    LoadFailed err ->
                                        BodyFailed err

                                    Loaded _ ->
                                        BodyReady (shownError c) c.signingOut
                in
                { key = key
                , level = accountsLevel
                , parent = Nothing
                , data =
                    AccountRow
                        { cardKey = ck
                        , username = account.username
                        , realName = account.realName
                        , avatarUrl = RellmAccounts.rellmAccountAvatarUrl shared.accounts.servers account
                        , server = account.server
                        , status =
                            if account.needsPassword then
                                SignedOut

                            else if account.enabled then
                                InUse

                            else
                                Disabled
                        , lastActive = latestActivity sessions
                        , body = body
                        , sessionCount = List.length sessions
                        }
                }
                    :: personalSessionItems model.now key ck sessions
            )


ifToken : RellmAccount -> Card -> Maybe Card
ifToken account card =
    if card.forToken == account.refreshToken.token then
        Just card

    else
        Nothing


{-| One row of an account's sessions: a session, or a button that signs out those below it.
-}
type SessionListRow
    = ListedSession RefreshTokenMetadata
    | SignOutButton SignOut.Sessions


{-| Your account's sessions as every list of them shows them: this device's first, "Sign Out Everywhere Else" right under it, the other
ones, and the button that signs out the inactive ones above the first of those. A button is there only while it has any to sign out.
-}
sessionListRows : Time.Posix -> List RefreshTokenMetadata -> List SessionListRow
sessionListRows now sessions =
    let
        ( here, elsewhere ) =
            List.partition .isThisDevice (orderedSessions sessions)

        ( inactive, active ) =
            List.partition (isInactive now) elsewhere

        buttonFor : SignOut.Sessions -> List RefreshTokenMetadata -> List SessionListRow
        buttonFor which these =
            if List.isEmpty these then
                []

            else
                [ SignOutButton which ]
    in
    List.concat
        [ List.map ListedSession here
        , buttonFor SignOut.EverywhereElse elsewhere
        , List.map ListedSession active
        , buttonFor SignOut.InactiveSessions inactive
        , List.map ListedSession inactive
        ]


{-| What `UI.FlipTracker` knows such a row by, within its account.
-}
sessionListRowKey : SessionListRow -> String
sessionListRowKey row =
    case row of
        ListedSession { id } ->
            String.fromInt (int64ToInt id)

        SignOutButton SignOut.InactiveSessions ->
            "sign-out-inactive"

        SignOutButton _ ->
            "sign-out-elsewhere"


personalSessionItems : Time.Posix -> String -> String -> List RefreshTokenMetadata -> List (Flip.Item Row)
personalSessionItems now parentKey ck sessions =
    sessionListRows now sessions
        |> List.map
            (\row ->
                case row of
                    ListedSession session ->
                        sessionItem parentKey ck session

                    SignOutButton which ->
                        { key = parentKey ++ "|" ++ sessionListRowKey row
                        , level = parentKey
                        , parent = Just parentKey
                        , data = SignOutRow { cardKey = ck, sessions = which }
                        }
            )


sessionItem : String -> String -> RefreshTokenMetadata -> Flip.Item Row
sessionItem parentKey ck session =
    { key = parentKey ++ "|" ++ sessionKey session.id
    , level = parentKey
    , parent = Just parentKey
    , data = SessionRow { session = session, cardKey = ck }
    }


adminItems : Shared.Model -> Model -> List (Flip.Item Row)
adminItems shared model =
    shownAdminSources shared model
        |> List.concatMap
            (\( host, admin ) ->
                case Dict.get host model.adminLoads of
                    Just load ->
                        if load.forToken /= admin.refreshToken.token then
                            []

                        else
                            case load.state of
                                AdminLoaded { response } ->
                                    adminAccountItems shared host admin response

                                _ ->
                                    []

                    Nothing ->
                        []
            )


adminAccountItems : Shared.Model -> String -> RellmAccount -> GetAccountSessionsResponse -> List (Flip.Item Row)
adminAccountItems shared host admin response =
    let
        server : Maybe RellmServers.RellmServer
        server =
            RellmServers.rellmServerForHost shared.accounts.servers host

        -- The server sorts them already; sorting again here is what keeps the page's order its own business (and total).
        accounts : List AccountSessions
        accounts =
            response.accounts
                |> List.filterMap (\a -> a.user |> Maybe.map (\u -> ( u, a )))
                |> List.sortBy
                    (\( user, a ) ->
                        ( negate (a.lastActiveAt |> Maybe.map (timestampToPosix >> Time.posixToMillis) |> Maybe.withDefault 0), user.userId )
                    )
                |> List.map Tuple.second
    in
    accounts
        |> List.concatMap
            (\a ->
                case a.user of
                    Nothing ->
                        []

                    Just user ->
                        let
                            key : String
                            key =
                                "a:" ++ host ++ "/" ++ user.userId

                            sessions : List RefreshTokenMetadata
                            sessions =
                                orderedSessions a.sessions
                        in
                        { key = key
                        , level = adminLevel host
                        , parent = Nothing
                        , data =
                            AccountRow
                                { cardKey = ""
                                , username = Maybe.withDefault user.userId user.username
                                , realName = Maybe.withDefault "" user.realName
                                , avatarUrl = server |> Maybe.andThen (\s -> Users.authorAvatarUrl s (Just admin) user)
                                , server = host
                                , status = InUse
                                , lastActive = a.lastActiveAt |> Maybe.map timestampToPosix
                                , body = BodyReady Nothing False
                                , sessionCount = List.length sessions
                                }
                        }
                            :: List.map (sessionItem key "") sessions
            )



-- UPDATE


update : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
update shared msg model =
    case msg of
        FlipMsg tab flipMsg ->
            case tab of
                Personal ->
                    let
                        ( tracker, cmd ) =
                            Flip.update personalConfig flipMsg model.personal
                    in
                    ( { model | personal = tracker }, Effect.fromCmd (Cmd.map (FlipMsg Personal) cmd) )

                Admin ->
                    let
                        ( tracker, cmd ) =
                            Flip.update adminConfig flipMsg model.admin
                    in
                    ( { model | admin = tracker }, Effect.fromCmd (Cmd.map (FlipMsg Admin) cmd) )

        _ ->
            let
                ( changed, effect ) =
                    updateData shared msg model
            in
            withFlip shared changed effect


updateData : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
updateData shared msg model =
    case msg of
        FlipMsg _ _ ->
            ( model, Effect.none )

        TabSelected tab ->
            let
                ( changed, effect ) =
                    refreshTab shared { model | tab = tab }
            in
            ( changed, Effect.batch [ effect, mirrorUrl changed ] )

        AdminServerSelected host ->
            let
                -- The default needs no `?server=`.
                defaultHost : Maybe String
                defaultHost =
                    adminHostToShow { asked = Nothing, current = currentHost shared, adminOn = adminHosts shared }

                chosen : Model
                chosen =
                    { model
                        | adminServer =
                            if Just host == defaultHost then
                                Nothing

                            else
                                Just host
                    }

                ( changed, effect ) =
                    refreshTab shared chosen
            in
            ( changed, Effect.batch [ effect, mirrorUrl changed ] )

        IntervalChanged value ->
            ( { model
                | interval =
                    case value of
                        "5" ->
                            Seconds5

                        "30" ->
                            Seconds30

                        "60" ->
                            Minute1

                        _ ->
                            Seconds10
              }
            , Effect.none
            )

        PauseToggled ->
            if model.paused then
                -- Resuming brings the lists up to date at once rather than a whole interval from now.
                refreshTab shared { model | paused = False }

            else
                ( { model | paused = True }, Effect.none )

        PollTick now ->
            -- A request still out (a slow server) is left to finish rather than piled onto.
            if model.refreshing > 0 then
                ( { model | now = now }, Effect.none )

            else
                refreshTab shared { model | now = now }

        ClockTick now ->
            ( { model | now = now }, Effect.none )

        GotSessions key token generation result ->
            ( { model | refreshing = max 0 (model.refreshing - 1) }
                |> updateCard key
                    (applyListReply token
                        generation
                        (result |> Result.map Tuple.second |> Result.mapError AccountsPanel.grpcErrorToString)
                    )
            , accountsPanelEffect (AccountsPanel.tokenRefreshOf result)
            )

        GotAdminSessions host token request result ->
            let
                counted : Model
                counted =
                    { model | refreshing = max 0 (model.refreshing - 1) }
            in
            ( if (Dict.get host counted.adminLoads |> Maybe.map (\load -> ( load.forToken, load.request ))) == Just ( token, request ) then
                { counted
                    | adminLoads =
                        Dict.update host
                            (Maybe.map
                                (\load ->
                                    { load
                                        | state =
                                            case ( result, load.state ) of
                                                ( Ok ( _, response ), _ ) ->
                                                    AdminLoaded { response = response, error = Nothing }

                                                ( Err err, AdminLoaded loaded ) ->
                                                    AdminLoaded { loaded | error = Just (AccountsPanel.grpcErrorToString err) }

                                                ( Err err, _ ) ->
                                                    AdminFailed (AccountsPanel.grpcErrorToString err)
                                    }
                                )
                            )
                            counted.adminLoads
                }

              else
                counted
            , accountsPanelEffect (AccountsPanel.tokenRefreshOf result)
            )

        RetryClicked key ->
            case findAccount shared key of
                Just account ->
                    ( { model | refreshing = model.refreshing + 1 } |> updateCard key (\card -> { card | load = Loading, error = Nothing, refused = Nothing })
                    , fetchCard shared account (generationOf model account)
                    )

                Nothing ->
                    ( model, Effect.none )

        AdminRetryClicked host ->
            case List.filter (\( h, _ ) -> h == host) (shownAdminSources shared model) |> List.head of
                Just ( _, account ) ->
                    ( { model
                        | refreshing = model.refreshing + 1
                        , adminRequests = model.adminRequests + 1
                        , adminLoads = Dict.insert host { forToken = account.refreshToken.token, request = model.adminRequests + 1, state = AdminLoading } model.adminLoads
                      }
                    , fetchAdmin shared host (model.adminRequests + 1) account
                    )

                Nothing ->
                    ( model, Effect.none )

        SectionToggled key ->
            ( { model | expanded = Dict.insert key (not (isExpanded model key)) model.expanded }, Effect.none )

        RenameClicked key session ->
            ( updateCard key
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
            ( updateCard key (\card -> { card | renames = Dict.remove (sessionKey id) card.renames }) model, Effect.none )

        RenameSubmitted key id ->
            case ( findAccount shared key, Dict.get key model.cards |> Maybe.andThen (\card -> Dict.get (sessionKey id) card.renames) ) of
                ( Just account, Just rename ) ->
                    if rename.saving then
                        ( model, Effect.none )

                    else if String.length (String.trim rename.input) > maxDeviceNameLength then
                        ( updateRename key id (\r -> { r | error = Just ("Device names can be at most " ++ String.fromInt maxDeviceNameLength ++ " characters.") }) model
                        , Effect.none
                        )

                    else
                        ( model
                            |> updateRename key id (\r -> { r | saving = True, error = Nothing })
                            |> updateCard key bumpGeneration
                        , Users.updateRefreshToken shared.accounts
                            (accountServer account)
                            { id = Just id, deviceName = String.trim rename.input }
                            |> Task.attempt (GotRename key id)
                            |> Effect.fromCmd
                        )

                _ ->
                    ( model, Effect.none )

        GotRename key id result ->
            let
                renamed : Model
                renamed =
                    (case result of
                        Ok ( _, renamedSession ) ->
                            updateCard key
                                (\card ->
                                    { card
                                        | renames = Dict.remove (sessionKey id) card.renames
                                        , load =
                                            case card.load of
                                                Loaded sessions ->
                                                    Loaded (List.map (\session -> replaceIfSame renamedSession session) sessions)

                                                other ->
                                                    other
                                    }
                                )
                                model

                        Err err ->
                            updateRename key id (\rename -> { rename | saving = False, error = Just (AccountsPanel.grpcErrorToString err) }) model
                    )
                        -- (A poll sent while it was in flight may have read the old name.)
                        |> updateCard key bumpGeneration

                -- The bump above drops the answer of any reload already on its way -- including the one `GotSignOut` sent, whose answer
                -- is what ends `signingOut`. So while a sign-out is waiting on its reload, ask again at the new generation (also when
                -- polling is paused, which would otherwise leave nothing to ask).
                reload : ( Model, Effect Msg )
                reload =
                    case ( Dict.get key renamed.cards |> Maybe.map .signingOut, findAccount shared key ) of
                        ( Just True, Just account ) ->
                            ( { renamed | refreshing = renamed.refreshing + 1 }
                            , fetchCard shared account (generationOf renamed account)
                            )

                        _ ->
                            ( renamed, Effect.none )
            in
            Tuple.mapSecond
                (\reloadEffect -> Effect.batch [ accountsPanelEffect (AccountsPanel.tokenRefreshOf result), reloadEffect ])
                reload

        -- Asks first (the app's shared confirmation dialog); `SharedMsgReceived` has the answer.
        SignOutClicked key sessions ->
            case findAccount shared key of
                Just account ->
                    ( model
                    , { cardKey = key, account = account.username ++ "@" ++ account.server, sessions = sessions }
                        |> Shared.ConfirmSessionSignOut
                        |> Shared.RequestDelete
                        |> Effect.fromShared
                    )

                Nothing ->
                    ( model, Effect.none )

        GotSignOut key result ->
            let
                refused : Maybe String
                refused =
                    case result of
                        Ok _ ->
                            Nothing

                        Err err ->
                            Just (AccountsPanel.grpcErrorToString err)

                answered : Model
                answered =
                    updateCard key (\card -> { card | refused = refused } |> bumpGeneration) model
            in
            case findAccount shared key of
                -- Reload to see what is left (the list is the server's to say, not a guess of ours) -- after a failure too: some of
                -- several sessions may have been signed out before it.
                Just account ->
                    let
                        bumped : Model
                        bumped =
                            { answered | refreshing = answered.refreshing + 1 }
                    in
                    ( bumped
                    , Effect.batch [ accountsPanelEffect (AccountsPanel.tokenRefreshOf result), fetchCard shared account (generationOf bumped account) ]
                    )

                Nothing ->
                    ( updateCard key (\card -> { card | signingOut = False }) answered
                    , accountsPanelEffect (AccountsPanel.tokenRefreshOf result)
                    )

        SharedMsgReceived (Shared.SessionSignOutConfirmed request) ->
            signOut shared
                request.cardKey
                (case request.sessions of
                    SignOut.OneSession { id } ->
                        deleteSessions { ids = [ id ], others = False }

                    SignOut.EverywhereElse ->
                        deleteSessions { ids = [], others = True }

                    SignOut.InactiveSessions ->
                        Users.deleteRefreshTokensWhere (isInactive model.now)
                )
                model

        SharedMsgReceived subMsg ->
            let
                ( synced, syncEffect ) =
                    syncAll shared model
            in
            ( synced, Effect.batch [ Effect.fromShared subMsg, syncEffect ] )


{-| A sign-out of some of an account's sessions, as `Users.deleteRefreshTokens` and `Users.deleteRefreshTokensWhere` make it.
-}
type alias SignOut =
    AccountsPanel.Model -> AccountsPanel.MaybeAccountServer -> Task Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Google.Protobuf.Empty )


deleteSessions : { ids : List Int64, others : Bool } -> SignOut
deleteSessions request accounts server =
    Users.deleteRefreshTokens accounts server request


signOut : Shared.Model -> String -> SignOut -> Model -> ( Model, Effect Msg )
signOut shared key request model =
    case findAccount shared key of
        Just account ->
            ( model
                |> updateCard key (\card -> { card | signingOut = True, error = Nothing, refused = Nothing })
                |> updateCard key bumpGeneration
            , request shared.accounts (accountServer account)
                |> Task.attempt (GotSignOut key)
                |> Effect.fromCmd
            )

        Nothing ->
            ( model, Effect.none )


updateCard : String -> (Card -> Card) -> Model -> Model
updateCard key change model =
    { model | cards = Dict.update key (Maybe.map change) model.cards }


updateRename : String -> Int64 -> (Rename -> Rename) -> Model -> Model
updateRename key id change =
    updateCard key (\card -> { card | renames = Dict.update (sessionKey id) (Maybe.map change) card.renames })


replaceIfSame : RefreshTokenMetadata -> RefreshTokenMetadata -> RefreshTokenMetadata
replaceIfSame renamed session =
    if sessionKey renamed.id == sessionKey session.id then
        -- `isThisDevice` is the server's view from the request that renamed it; the list's own marking is kept.
        { session | deviceName = renamed.deviceName }

    else
        session


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Sub.map (FlipMsg Personal) (Flip.subscriptions model.personal)
        , Sub.map (FlipMsg Admin) (Flip.subscriptions model.admin)
        , Time.every 15000 ClockTick
        , if model.paused then
            Sub.none

          else
            Time.every (toFloat (intervalSeconds model.interval * 1000)) PollTick
        ]



-- VIEW


view : Shared.Model -> Model -> Html Msg
view shared model =
    let
        isAdmin : Bool
        isAdmin =
            isAdminAnywhere shared

        tab : Tab
        tab =
            openTab shared model
    in
    div [ class "sessions-page" ]
        [ headerView isAdmin tab model
        , case tab of
            Personal ->
                personalView shared model

            Admin ->
                adminView shared model
        ]


{-| The title row. Someone who isn't an admin gets the page's title; an admin gets the "My Sessions" and "Admin" tabs *instead*
-- no "Sessions" title, on a phone or anywhere else, the tabs saying what the page is -- and at the right the refresh controls.
-}
headerView : Bool -> Tab -> Model -> Html Msg
headerView isAdmin tab model =
    div [ classes [ "sessions-header", "sessions-header-" ++ (if isAdmin then "admin" else "plain") ] ]
        [ if isAdmin then
            div [ class "sessions-heading-and-tabs" ]
                [ div [ class "sessions-tabs", attribute "role" "tablist" ]
                    [ tabButton tab Personal "My Sessions"
                    , tabButton tab Admin "Admin"
                    ]
                ]

          else
            h1 [ class "sessions-title" ] [ text "Sessions" ]
        , controlsView model
        ]


tabButton : Tab -> Tab -> String -> Html Msg
tabButton current this label =
    button
        [ type_ "button"
        , classes [ "sessions-tab", if current == this then "selected" else "" ]
        , attribute "role" "tab"
        , attribute "aria-selected"
            (if current == this then
                "true"

             else
                "false"
            )
        , onClick (TabSelected this)
        ]
        [ text label ]


{-| At the top right: a "refreshing" spinner (the nav buttons' own `.starred-count-spinner`, which grows in while something is
loading and shrinks away after), how often to refresh, and pause/resume.
-}
controlsView : Model -> Html Msg
controlsView model =
    div [ class "sessions-controls" ]
        [ span
            [ classes [ "starred-count-spinner", "sessions-refreshing", if model.refreshing > 0 then "loading" else "" ]
            , attribute "role" "status"
            , attribute "aria-label"
                (if model.refreshing > 0 then
                    "Refreshing"

                 else
                    ""
                )
            ]
            [ text "↻" ]
        , select
            [ class "sessions-interval"
            , onInput IntervalChanged
            , title "How often the page refreshes"
            , attribute "aria-label" "Refresh interval"
            ]
            (List.map (intervalOption model.interval)
                [ ( Seconds5, "5 seconds" ), ( Seconds10, "10 seconds" ), ( Seconds30, "30 seconds" ), ( Minute1, "1 minute" ) ]
            )
        , button
            [ type_ "button"
            , class "sessions-pause"
            , onClick PauseToggled
            , title
                (if model.paused then
                    "Resume refreshing"

                 else
                    "Pause refreshing"
                )
            , attribute "aria-label"
                (if model.paused then
                    "Resume refreshing"

                 else
                    "Pause refreshing"
                )
            ]
            [ if model.paused then
                text Glyph.play

              else
                span [ class "audio-player-icon audio-player-icon-pause", attribute "aria-hidden" "true" ] []
            ]
        ]


intervalOption : Interval -> ( Interval, String ) -> Html msg
intervalOption current ( interval, label ) =
    option [ value (String.fromInt (intervalSeconds interval)), selected (current == interval) ] [ text label ]


personalView : Shared.Model -> Model -> Html Msg
personalView shared model =
    let
        accounts : List (Flip.Entry Row)
        accounts =
            Flip.levelEntries accountsLevel model.personal
    in
    div []
        [ p [ class "sessions-intro" ]
            [ text "Everywhere you're signed in. If you don't recognize a device, sign it out -- it stops working at once -- and change your password. Give a device a name you'll recognize by renaming it." ]
        , if List.isEmpty accounts then
            p [ class "sessions-empty" ] [ text "Sign in to an account to see where it's signed in." ]

          else
            accountsColumn shared model Personal personalConfig model.personal accounts
        ]


adminView : Shared.Model -> Model -> Html Msg
adminView shared model =
    let
        hosts : List String
        hosts =
            adminHosts shared

        sources : List ( String, RellmAccount )
        sources =
            shownAdminSources shared model
    in
    div []
        [ p [ class "sessions-intro" ]
            [ text "Every account on the server that is signed in anywhere, most recently active first. This is a view only: it signs no one out and changes nothing." ]
        , if List.length hosts > 1 then
            adminServerSelector (selectedAdminHost shared model) hosts

          else
            text ""
        , if List.isEmpty sources then
            p [ class "sessions-loading" ] [ text "Loading…" ]

          else
            div [] (List.map (adminServerView shared model) sources)
        ]


{-| For an admin on more than one server: which one the Admin tab shows.
-}
adminServerSelector : Maybe String -> List String -> Html Msg
adminServerSelector shown hosts =
    div [ class "sessions-admin-server-picker" ]
        [ Html.label [ class "sessions-admin-server-label" ]
            [ text "Server "
            , select
                [ class "sessions-admin-server-select"
                , onInput AdminServerSelected
                , attribute "aria-label" "Server to show"
                ]
                (List.map (\host -> option [ value host, selected (Just host == shown) ] [ text host ]) hosts)
            ]
        ]


adminServerView : Shared.Model -> Model -> ( String, RellmAccount ) -> Html Msg
adminServerView shared model ( host, admin ) =
    let
        load : Maybe AdminLoad
        load =
            Dict.get host model.adminLoads |> Maybe.andThen (\l -> if l.forToken == admin.refreshToken.token then Just l else Nothing)

        accounts : List (Flip.Entry Row)
        accounts =
            Flip.levelEntries (adminLevel host) model.admin
    in
    div [ class "sessions-admin-server" ]
        (case load |> Maybe.map .state of
            Nothing ->
                [ p [ class "sessions-loading" ] [ text "Loading…" ] ]

            Just AdminLoading ->
                if List.isEmpty accounts then
                    [ p [ class "sessions-loading" ] [ text "Loading…" ] ]

                else
                    [ accountsColumn shared model Admin adminConfig model.admin accounts ]

            Just (AdminFailed err) ->
                [ p [ class "sessions-error" ] [ text ("Couldn't load the server's sessions: " ++ err) ]
                , button [ type_ "button", class "profile-edit-button", onClick (AdminRetryClicked host) ] [ text "Try Again" ]
                ]

            Just (AdminLoaded loaded) ->
                (if List.isEmpty accounts then
                    [ p [ class "sessions-empty" ] [ text "No account is signed in anywhere." ] ]

                 else
                    [ accountsColumn shared model Admin adminConfig model.admin accounts ]
                )
                    ++ (case loaded.error of
                            Just err ->
                                [ p [ class "sessions-error" ] [ text ("Couldn't refresh: " ++ err) ] ]

                            Nothing ->
                                []
                       )
                    ++ (if loaded.response.hasMore then
                            [ p [ class "sessions-note" ]
                                [ text ("Showing the " ++ String.fromInt (List.length loaded.response.accounts) ++ " most recently active accounts.") ]
                        ]

                        else
                            []
                       )
        )


{-| A list of accounts: each a section (arrow, avatar, names, when it was last active) holding its sessions, all animated.
-}
accountsColumn : Shared.Model -> Model -> Tab -> Flip.Config -> Flip.Tracker Row -> List (Flip.Entry Row) -> Html Msg
accountsColumn shared model tab config tracker accounts =
    Html.Keyed.node "div"
        [ classes [ "flip-animated-column", "sessions-accounts" ] ]
        (List.filterMap
            (\entry ->
                case entry.item.data of
                    AccountRow row ->
                        Just ( entry.item.key, accountView shared model tab config tracker entry row )

                    _ ->
                        Nothing
            )
            accounts
        )


{-| One account's section. The body is always in the DOM and opens/closes with the same `grid-template-rows` 0fr/1fr
transition every other collapsible section uses (`expandable-section-*` in profiles.css, see
`Components.Pages.UserProfilePage`'s `expandableProfileSection`), rather than appearing and disappearing outright.
-}
accountView : Shared.Model -> Model -> Tab -> Flip.Config -> Flip.Tracker Row -> Flip.Entry Row -> AccountRowData -> Html Msg
accountView shared model tab config tracker entry row =
    let
        key : String
        key =
            entry.item.key

        expanded : Bool
        expanded =
            isExpanded model key
    in
    div (Flip.wrapperAttributes entry)
        [ -- Classless: `flip.css` clips and pads it.
          div []
            [ div (Flip.innerAttributes config entry)
                [ -- The server's host class: what the "This device" badge's `background-color-nav` takes its server's colors from
                  -- (the emitted per-host stylesheet, see `UI.EmittedStylesheet`).
                  div [ classes [ "sessions-account", hostnameToCSSClass row.server ] ]
                    [ div [ classes [ "expandable-section-title", "sessions-account-title" ], onClick (SectionToggled key) ]
                        [ span [ classes [ "expandable-section-arrow", openClosedClass expanded ] ] [ text "▼" ]
                        , accountHeader model.now row
                        ]
                    , div [ classes [ "expandable-section-content", openClosedClass expanded, "border-color-primary-anchor-50" ] ]
                        [ div [ class "expandable-section-content-inner" ] (accountBody shared model tab config tracker key row) ]
                    ]
                ]
            ]
        ]


{-| The avatar, username and real name laid out as atop the account's profile (`profile-header` and friends in profiles.css,
as `Components.Users.ProfileHeading.nameHeader` does), plus the server it is on, whether it is in use, and when it was last
active.
-}
accountHeader : Time.Posix -> AccountRowData -> Html msg
accountHeader now row =
    div [ class "profile-header" ]
        [ UI.imageOrInitial [ "profile-avatar" ] row.username row.avatarUrl
        , div [ class "profile-header-names" ]
            [ h1 [ class "profile-username" ] [ text row.username ]
            , if String.isEmpty (String.trim row.realName) then
                text ""

              else
                div [ class "profile-real-name-display" ] [ span [ class "profile-real-name" ] [ text row.realName ] ]
            , div [ class "sessions-account-server" ]
                [ text
                    (row.server
                        ++ (case row.status of
                                SignedOut ->
                                    " · signed out"

                                Disabled ->
                                    " · disabled (not in use, but still signed in)"

                                InUse ->
                                    ""
                           )
                    )
                ]
            , lastActiveView now row.lastActive
            ]
        ]


{-| "Last active 5 minutes ago" (hover for the exact time) -- nothing for an account whose sessions aren't known yet.
-}
lastActiveView : Time.Posix -> Maybe Time.Posix -> Html msg
lastActiveView now maybeAt =
    case maybeAt of
        Just at ->
            div [ class "sessions-last-active" ]
                [ text (lastActiveLabel now at) ]

        Nothing ->
            text ""


lastActiveLabel : Time.Posix -> Time.Posix -> String
lastActiveLabel now at =
    "Last active " ++ Status.ageLabel (Time.posixToMillis now - Time.posixToMillis at)


accountBody : Shared.Model -> Model -> Tab -> Flip.Config -> Flip.Tracker Row -> String -> AccountRowData -> List (Html Msg)
accountBody shared model tab config tracker key row =
    if row.status == SignedOut then
        [ p [ class "sessions-error" ] [ text "This account's session has ended. Sign in to it again, from the Accounts panel, to manage its sessions." ] ]

    else
        case row.body of
            BodyLoading ->
                [ p [ class "sessions-loading" ] [ text "Loading…" ] ]

            BodyFailed err ->
                [ p [ class "sessions-error" ] [ text ("Couldn't load sessions: " ++ err) ]
                , button [ type_ "button", class "profile-edit-button", onClick (RetryClicked row.cardKey) ] [ text "Try Again" ]
                ]

            BodyReady maybeError signingOut ->
                [ Html.Keyed.node "div"
                    [ classes [ "flip-animated-column", "sessions-list" ] ]
                    (List.filterMap
                        (\entry ->
                            case entry.item.data of
                                SessionRow sessionRow ->
                                    Just ( entry.item.key, sessionEntryView shared model tab config entry sessionRow )

                                SignOutRow signOutRow ->
                                    Just ( entry.item.key, signOutRowView config entry signingOut signOutRow )

                                AccountRow _ ->
                                    Nothing
                        )
                        (Flip.levelEntries key tracker)
                    )
                , case maybeError of
                    Just err ->
                        p [ class "sessions-error" ] [ text err ]

                    Nothing ->
                        text ""
                ]


{-| A row that is only a button: what it signs out is the sessions below it.
-}
signOutRowView : Flip.Config -> Flip.Entry Row -> Bool -> SignOutRowData -> Html Msg
signOutRowView config entry signingOut row =
    let
        ( name, label ) =
            case row.sessions of
                SignOut.InactiveSessions ->
                    ( "sessions-sign-out-inactive", SignOut.inactiveLabel )

                _ ->
                    ( "sessions-sign-out-others", SignOut.everywhereElseLabel )
    in
    div (Flip.wrapperAttributes entry)
        [ div []
            [ div (Flip.innerAttributes config entry)
                [ div [ class "sessions-sign-out-row" ]
                    [ button
                        [ type_ "button"
                        , classes [ "profile-edit-button", name ]
                        , disabled signingOut
                        , onClick (SignOutClicked row.cardKey row.sessions)
                        ]
                        [ text label ]
                    ]
                ]
            ]
        ]


sessionEntryView : Shared.Model -> Model -> Tab -> Flip.Config -> Flip.Entry Row -> SessionRowData -> Html Msg
sessionEntryView shared model tab config entry row =
    div (Flip.wrapperAttributes entry)
        [ div []
            [ div (Flip.innerAttributes config entry)
                [ sessionView shared.time.browserTimeZone model.now tab (Dict.get row.cardKey model.cards) row ]
            ]
        ]


sessionView : SharedTime.BrowserTimeZone -> Time.Posix -> Tab -> Maybe Card -> SessionRowData -> Html Msg
sessionView timeZone now tab maybeCard row =
    let
        session : RefreshTokenMetadata
        session =
            row.session

        -- Only your own sessions (the Personal tab) can be changed; the Admin tab's are for looking at.
        interactive : Bool
        interactive =
            tab == Personal

        renaming : Maybe Rename
        renaming =
            if interactive then
                maybeCard |> Maybe.andThen (\card -> Dict.get (sessionKey session.id) card.renames)

            else
                Nothing
    in
    div [ class "sessions-row" ]
        [ div [ class "sessions-row-main" ]
            [ div [ class "sessions-row-text" ]
                [ span [ class "sessions-device-name" ] [ text (deviceLabel session) ]
                , if session.isThisDevice then
                    span [ classes [ "sessions-this-device", "background-color-nav" ] ] [ text "This device" ]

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
                , case session.lastActiveAt of
                    Just at ->
                        div
                            [ class "sessions-last-active"
                            , title (SharedTime.formatDateTime timeZone (timestampToPosix at))
                            ]
                            [ text (lastActiveLabel now (timestampToPosix at)) ]

                    Nothing ->
                        text ""
                , case SessionPushRegistrations.summary session.pushRegistrations of
                    Just line ->
                        div [ class "sessions-push" ] [ text line ]

                    Nothing ->
                        text ""
                ]
            , if not interactive || renaming /= Nothing then
                text ""

              else
                div [ class "sessions-row-actions" ]
                    [ button
                        [ type_ "button"
                        , class "profile-edit-button"
                        , onClick (RenameClicked row.cardKey session)
                        ]
                        [ text "Rename" ]
                    , if session.isThisDevice then
                        text ""

                      else
                        button
                            [ type_ "button"
                            , class "profile-edit-cancel"
                            , disabled (maybeCard |> Maybe.map .signingOut |> Maybe.withDefault False)
                            , onClick (SignOutClicked row.cardKey (SignOut.OneSession { id = session.id, name = deviceLabel session }))
                            ]
                            [ text "Sign Out" ]
                    ]
            ]
        , case renaming of
            Just rename ->
                renameForm row.cardKey session.id rename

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
