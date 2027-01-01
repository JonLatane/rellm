module ManageSessionsTests exposing (suite)

{-| The `/sessions` page as it is used: an account's devices listed, renamed and signed out, and the admin's view of everyone's.
-}

import Components.Pages.SessionsPage as SessionsPage exposing (Msg(..))
import Components.SignOut as SignOut
import Expect
import Gen.Msg
import Grpc
import Html.Attributes as Attributes
import Proto.Google.Protobuf
import Proto.Rellm exposing (AccountSessions, GetAccountSessionsResponse, RefreshTokenMetadata, defaultRefreshTokenMetadata)
import Protobuf.Types.Int64 as Int64
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts exposing (RellmAccount)
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector
import Time


suite : Test
suite =
    describe "The sessions page"
        [ describe "one's own" ownTests
        , describe "renaming" renameTests
        , describe "signing out" signOutTests
        , describe "refreshing" refreshTests
        , describe "everyone's, for an admin" adminTests
        ]


page : SessionsPage.Msg -> App -> App
page =
    Gen.Msg.Sessions >> App.page


session : Int -> String -> Int -> RefreshTokenMetadata
session id name daysAgo =
    { defaultRefreshTokenMetadata
        | id = Int64.fromInts 0 id
        , deviceName = Just name
        , isThisDevice = id == 1
        , createdAt = Just (World.timestamp (World.days -200))
        , lastActiveAt = Just (World.timestamp (World.days -daysAgo))
    }


devices : List RefreshTokenMetadata
devices =
    [ session 1 "Firefox on Linux" 0, session 2 "Chrome on Android" 2, session 3 "Safari on macOS" 60 ]


ada : RellmAccount
ada =
    World.accountOf World.ada World.mainHost


card : String
card =
    "rellm.test/ada1"


{-| Every list is numbered; only the one asked for last counts.
-}
listed : Result Grpc.Error ( Maybe AccountsPanel.Msg, List RefreshTokenMetadata ) -> App -> App
listed result app =
    List.foldl (\request -> page (GotSessions card ada.refreshToken.token request result)) app (List.range 0 8)


opened : App
opened =
    App.open Ada "/sessions"
        |> page (ClockTick (Time.millisToPosix World.now))
        |> listed (Ok ( Nothing, devices ))


android : Int64.Int64
android =
    Int64.fromInts 0 2


ownTests : List Test
ownTests =
    [ test "a guest has none" <|
        \_ -> App.open Guest "/sessions" |> Expect.all [ App.shows [ "Sign in to an account to see where it's signed in." ], App.hides [ "Admin" ] ]
    , test "load" <|
        \_ -> App.open Ada "/sessions" |> App.shows [ "Ada Example", "rellm.test", "oak.test", "Loading…" ]
    , test "list each device and when it was last used" <|
        \_ -> opened |> App.shows [ "Firefox on Linux", "This device", "Chrome on Android", "Last active 2 days ago", "Safari on macOS" ]
    , test "can't be listed once the session has ended" <|
        \_ ->
            App.open Ada "/sessions"
                |> App.shared (Shared.AccountsPanelMsg (AccountsPanel.GotSessionKeptFresh "rellm.test|ada1" ada (Err World.signedOut)))
                |> App.shows [ "This account's session has ended." ]
    , test "can be tried again when they don't load" <|
        \_ ->
            App.open Ada "/sessions"
                |> listed (Err Grpc.NetworkError)
                |> Expect.all
                    [ App.shows [ "Couldn't reach the server.", "Try Again" ]
                    , App.clickText "Try Again" >> listed (Ok ( Nothing, devices )) >> App.shows [ "Chrome on Android" ]
                    ]
    , test "stay listed when a refresh fails" <|
        \_ -> opened |> page (PollTick (Time.millisToPosix World.now)) |> listed (Err Grpc.NetworkError) |> App.shows [ "Chrome on Android" ]
    , test "fold away under their account" <|
        \_ -> opened |> Expect.all [ App.sees [ Selector.class "expandable-section-content", Selector.class "is-open" ], page (SectionToggled card) >> App.sees [ Selector.class "expandable-section-content", Selector.class "is-closed" ] ]
    ]


renameTests : List Test
renameTests =
    let
        renaming : App
        renaming =
            opened |> page (RenameClicked card (session 2 "Chrome on Android" 2)) |> page (RenameInputChanged card android "Kitchen tablet")
    in
    [ test "a new name is kept once the server has it" <|
        \_ ->
            renaming
                |> page (RenameSubmitted card android)
                |> page (GotRename card android (Ok ( Nothing, session 2 "Kitchen tablet" 2 )))
                |> listed (Ok ( Nothing, [ session 1 "Firefox on Linux" 0, session 2 "Kitchen tablet" 2 ] ))
                |> Expect.all [ App.shows [ "Kitchen tablet" ], App.hides [ "Save" ] ]
    , test "says why it couldn't be" <|
        \_ ->
            renaming
                |> page (RenameSubmitted card android)
                |> page (GotRename card android (Err (World.refused "device_name_too_long")))
                |> Expect.all [ App.shows [ "device_name_too_long" ], App.sees [ Selector.attribute (Attributes.value "Kitchen tablet") ] ]
    , test "can be called off" <|
        \_ -> renaming |> App.clickText "Cancel" |> Expect.all [ App.shows [ "Chrome on Android" ], App.hides [ "Save" ] ]
    ]


signOutTests : List Test
signOutTests =
    let
        asked : SignOut.Sessions -> App
        asked sessions =
            opened |> page (SignOutClicked card sessions)

        dialog : App.Area
        dialog =
            App.within [ Selector.class "confirm-delete-modal" ]
    in
    [ describe "asks first"
        (List.map
            (\( name, sessions, question ) -> test name <| \_ -> asked sessions |> dialog.shows [ question ])
            [ ( "about one device", SignOut.OneSession { id = android, name = "Chrome on Android" }, "Sign Out “Chrome on Android”?" )
            , ( "about every other", SignOut.EverywhereElse, "Sign Out Everywhere Else?" )
            , ( "about the unused ones", SignOut.InactiveSessions, "Sign Out Sessions Inactive For A Month?" )
            ]
        )
    , test "a device that is signed out is gone from the next list" <|
        \_ ->
            asked (SignOut.OneSession { id = android, name = "Chrome on Android" })
                |> dialog.clickText "Sign Out"
                |> page (GotSignOut card (Ok ( Nothing, Proto.Google.Protobuf.defaultEmpty )))
                |> listed (Ok ( Nothing, [ session 1 "Firefox on Linux" 0 ] ))
                |> App.sees [ Selector.class "flip-collapsed", Selector.containing [ Selector.text "Chrome on Android" ] ]
    , test "says why it couldn't be" <|
        \_ ->
            asked (SignOut.OneSession { id = android, name = "Chrome on Android" })
                |> dialog.clickText "Sign Out"
                |> page (GotSignOut card (Err (World.refused "not today")))
                |> App.shows [ "not today", "Chrome on Android" ]
    , test "the unused ones are offered only when there are any" <|
        \_ ->
            Expect.all
                [ \_ -> opened |> App.shows [ "Sign Out Sessions Inactive For A Month" ]
                , \_ -> App.open Ada "/sessions" |> page (ClockTick (Time.millisToPosix World.now)) |> listed (Ok ( Nothing, [ session 1 "Firefox on Linux" 0 ] )) |> App.hides [ "Sign Out Sessions Inactive For A Month", "Sign Out Everywhere Else" ]
                ]
                ()
    ]


refreshTests : List Test
refreshTests =
    [ test "can be paused, and taken up again" <|
        \_ ->
            opened
                |> Expect.all
                    [ App.clickTitled "Pause refreshing" >> App.sees [ Selector.attribute (Attributes.title "Resume refreshing") ]
                    , App.clickTitled "Pause refreshing" >> App.clickTitled "Resume refreshing" >> App.sees [ Selector.attribute (Attributes.title "Pause refreshing") ]
                    ]
    , test "how often is the reader's choice" <|
        \_ -> opened |> page (IntervalChanged "30") |> App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "30 seconds" ] ]
    ]


adminTests : List Test
adminTests =
    let
        admin : RellmAccount
        admin =
            World.accountOf World.admin World.mainHost

        bob : AccountSessions
        bob =
            { user = Just (World.author (World.user "bob1" "bob")), lastActiveAt = Just (World.timestamp (World.days -1)), sessions = [ session 7 "Edge on Windows" 1 ] }

        everyone : Result Grpc.Error ( Maybe AccountsPanel.Msg, GetAccountSessionsResponse ) -> App -> App
        everyone result app =
            List.foldl (\request -> page (GotAdminSessions World.mainHost admin.refreshToken.token request result)) app (List.range 0 8)

        tab : App
        tab =
            App.open Admin "/sessions?tab=admin" |> page (ClockTick (Time.millisToPosix World.now))
    in
    [ test "are behind a tab of their own" <|
        \_ -> App.open Admin "/sessions" |> page (TabSelected SessionsPage.Admin) |> App.shows [ "Every account on the server that is signed in anywhere" ]
    , test "aren't there for anyone else, whatever the address says" <|
        \_ -> App.open Ada "/sessions?tab=admin" |> App.hides [ "Every account on the server" ]
    , test "list who is signed in, and where" <|
        \_ ->
            tab
                |> everyone (Ok ( Nothing, { accounts = [ bob ], hasMore = True } ))
                |> Expect.all
                    [ App.shows [ "bob", "Last active 1 day ago", "Edge on Windows" ]
                    , App.hides [ "Sign Out", "Rename" ]
                    , App.sees [ Selector.class "expandable-section-content", Selector.class "is-closed" ]
                    ]
    , test "nobody is signed in" <|
        \_ -> tab |> everyone (Ok ( Nothing, { accounts = [], hasMore = False } )) |> App.shows [ "No account is signed in anywhere." ]
    , test "can be tried again when they don't load" <|
        \_ -> tab |> everyone (Err Grpc.NetworkError) |> Expect.all [ App.shows [ "Couldn't reach the server." ], App.clickText "Try Again" >> App.shows [ "Loading…" ] ]
    , test "another server is picked from the list" <|
        \_ -> tab |> page (AdminServerSelected World.otherHost) |> App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text World.otherHost ] ]
    ]
