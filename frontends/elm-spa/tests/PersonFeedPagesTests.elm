module PersonFeedPagesTests exposing (suite)

{-| One person's own posts and events, by their name (`/ada/posts`) or their ID (`/user/ada1/posts`).
-}

import Components.Pages.EventsPage as EventsPage
import Components.Pages.PostsPage as PostsPage exposing (FeedResult(..))
import Components.Users.Resolver as Resolver
import Expect
import Gen.Msg
import Grpc
import Pages.User.UserId_.Events
import Pages.User.UserId_.Posts
import Pages.UsernameOrCustomTab_.Events
import Pages.UsernameOrCustomTab_.Posts
import Proto.Rellm exposing (User)
import Shared
import Shared.AccountsPanel as AccountsPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Time


type alias Case =
    { path : String
    , gone : Gen.Msg.Msg
    , resolved : Resolver.Msg -> Gen.Msg.Msg
    , found : Int -> Gen.Msg.Msg
    , heading : String
    , title : String
    }


suite : Test
suite =
    describe "A person's own feeds"
        (List.concatMap pageTests cases
            ++ List.map
                (\path -> test (path ++ " is nobody's: the name is a page's") <| \_ -> App.open Guest path |> App.shows [ "\"sessions\" isn't a user." ])
                [ "/sessions/posts", "/sessions/events" ]
        )


cases : List Case
cases =
    let
        posts : Int -> PostsPage.Msg
        posts request =
            PostsPage.GotFeedPosts World.mainHost request (FeedLoaded [ World.post "p1" World.ada "Hello there" ] Nothing Nothing)

        events : Int -> EventsPage.Msg
        events request =
            EventsPage.GotServerEvents World.mainHost Nothing request (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.ada "Block party" [ World.days 1 ] ] ))
    in
    [ Case "/ada/posts" (Gen.Msg.UsernameOrCustomTab___Posts (Pages.UsernameOrCustomTab_.Posts.PostsMsg (PostsPage.RemovePost "rellm.test@p1"))) (Pages.UsernameOrCustomTab_.Posts.ResolverMsg >> Gen.Msg.UsernameOrCustomTab___Posts) (posts >> Pages.UsernameOrCustomTab_.Posts.PostsMsg >> Gen.Msg.UsernameOrCustomTab___Posts) "Posts" "Hello there"
    , Case "/user/ada1/posts" (Gen.Msg.User__UserId___Posts (Pages.User.UserId_.Posts.PostsMsg (PostsPage.RemovePost "rellm.test@p1"))) (Pages.User.UserId_.Posts.ResolverMsg >> Gen.Msg.User__UserId___Posts) (posts >> Pages.User.UserId_.Posts.PostsMsg >> Gen.Msg.User__UserId___Posts) "Posts" "Hello there"
    , Case "/ada/events?display=list" (Gen.Msg.UsernameOrCustomTab___Events (Pages.UsernameOrCustomTab_.Events.EventsMsg (EventsPage.RemoveEvent "rellm.test@ev-0"))) (Pages.UsernameOrCustomTab_.Events.ResolverMsg >> Gen.Msg.UsernameOrCustomTab___Events) (events >> Pages.UsernameOrCustomTab_.Events.EventsMsg >> Gen.Msg.UsernameOrCustomTab___Events) "Events" "Block party"
    , Case "/user/ada1/events?display=list" (Gen.Msg.User__UserId___Events (Pages.User.UserId_.Events.EventsMsg (EventsPage.RemoveEvent "rellm.test@ev-0"))) (Pages.User.UserId_.Events.ResolverMsg >> Gen.Msg.User__UserId___Events) (events >> Pages.User.UserId_.Events.EventsMsg >> Gen.Msg.User__UserId___Events) "Events" "Block party"
    ]


pageTests : Case -> List Test
pageTests { path, gone, resolved, found, heading, title } =
    let
        answer : Result Grpc.Error (List User) -> App -> App
        answer result =
            App.page (resolved (Resolver.GotUser Nothing (Result.map (\users -> ( Nothing, { users = users, hasNextPage = Nothing } )) result)))

        listed : App
        listed =
            App.open Guest path
                |> answer (Ok [ World.ada ])
                |> start
                |> (\app -> List.foldl (found >> App.page) app (List.range 0 12))

        -- The events page asks nothing before it knows the time.
        start : App -> App
        start app =
            if heading == "Events" then
                List.foldl App.page
                    app
                    [ Gen.Msg.UsernameOrCustomTab___Events (Pages.UsernameOrCustomTab_.Events.EventsMsg (EventsPage.GotStartNow (Time.millisToPosix World.now)))
                    , Gen.Msg.User__UserId___Events (Pages.User.UserId_.Events.EventsMsg (EventsPage.GotStartNow (Time.millisToPosix World.now)))
                    ]

            else
                app
    in
    [ test (path ++ " says it is loading until the person is known") <|
        \_ -> App.open Guest path |> App.shows [ "Loading…" ]
    , test (path ++ " shows what they made, under their name") <|
        \_ -> listed |> Expect.all [ App.shows [ heading, "Ada Example", title ], App.hides [ "Loading…" ] ]
    , test (path ++ " stays loading when there is no such person") <|
        \_ -> App.open Guest path |> answer (Ok []) |> App.shows [ "Loading…" ]
    , test (path ++ " no longer lists them once their server is switched off") <|
        \_ -> listed |> App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleServerEnabled World.mainHost)) |> App.page gone |> App.hides [ title ]
    ]
