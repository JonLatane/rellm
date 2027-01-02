module HomeAndTabsTests exposing (suite)

{-| What an admin can make of a server's own addresses: the home page (`/`), the tabs and the short links.
-}

import Components.Pages.EventPage as EventPage
import Components.Pages.EventsPage as EventsPage
import Components.Pages.PostOrEventPage as PostOrEventPage
import Components.Pages.PostPage as PostPage
import Components.Pages.PostsPage as PostsPage
import Components.Pages.UserProfilePage as UserProfilePage
import Components.Users.Resolver as Resolver
import Components.PinnedPosts as PinnedPosts
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Json.Encode as Encode
import Pages.Home_ as Home
import Pages.UsernameOrCustomTab_ as CustomTab
import Proto.Rellm exposing (CustomHomePage, CustomNavigationTab, Post, defaultCustomHomePage, defaultCustomNavigationTab, defaultCustomNavigationTabSet, defaultGetEventsResponse)
import Proto.Rellm.CustomHomePage.Target as HomeTarget
import Proto.Rellm.CustomNavigationTab.Icon as Icon
import Proto.Rellm.CustomNavigationTab.Target as Target
import Proto.Rellm.NavigationTab exposing (NavigationTab(..))
import Proto.Rellm.PostContext exposing (PostContext(..))
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector
import Time


suite : Test
suite =
    describe "A server's own addresses"
        [ describe "the home page" homeTests
        , describe "its tabs" tabTests
        , describe "short links" shortLinkTests
        ]


{-| The main server with this home page and these tabs.
-}
arranged : CustomHomePage -> List CustomNavigationTab -> String -> App
arranged home tabs =
    let
        guest : App.Setup
        guest =
            App.setup Guest
    in
    App.openWith { guest | configure = \configuration -> { configuration | customTabs = Just { defaultCustomNavigationTabSet | home = Just home, tabs = tabs } } }


home_ : Home.Msg -> App -> App
home_ =
    Gen.Msg.Home_ >> App.page


answering : (Int -> App -> App) -> App -> App
answering answer app =
    List.foldl answer app (List.range 0 12)


type alias TabTarget =
    Target.Target NavigationTab String Bool


posts : List Post -> Int -> PostsPage.Msg
posts page request =
    PostsPage.GotFeedPosts World.mainHost request (PostsPage.FeedLoaded page Nothing Nothing)


events : Int -> EventsPage.Msg
events request =
    EventsPage.GotServerEvents World.mainHost Nothing request (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.ada "Block party" [ World.days 1 ] ] ))


began : EventsPage.Msg
began =
    EventsPage.GotStartNow (Time.millisToPosix World.now)


hello : Post
hello =
    World.post "p1" World.ada "Hello"


gotHello : PostPage.Msg
gotHello =
    PostPage.GotPost Nothing (Ok ( Nothing, World.postsResponse [ hello ] ))


link : String -> App -> Expectation
link address =
    App.sees [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.href address) ] ]


homeTests : List Test
homeTests =
    [ test "is events above posts unless the admin says otherwise" <|
        \_ ->
            App.open Guest "/?display=row"
                |> home_ (Home.EventsMsg began)
                |> answering (events >> Home.EventsMsg >> home_)
                |> answering (posts [ hello ] >> Home.PostsMsg >> home_)
                |> Expect.all [ link "/event/ev-0", link "/post/p1" ]
    , test "can be the events" <|
        \_ ->
            arranged { defaultCustomHomePage | target = Just (HomeTarget.Tab EVENTSTAB) } [] "/"
                |> home_ (Home.HomeEventsMsg began)
                |> answering (events >> Home.HomeEventsMsg >> home_)
                |> Expect.all [ App.shows [ "Upcoming Events" ], App.hides [ "Recent Posts" ] ]
    , test "can be the posts" <|
        \_ ->
            arranged { defaultCustomHomePage | target = Just (HomeTarget.Tab POSTSTAB) } [] "/"
                |> answering (posts [ hello ] >> Home.HomePostsMsg >> home_)
                |> Expect.all [ link "/post/p1", App.shows [ "Recent Posts" ], App.hides [ "Upcoming Events" ] ]
    , test "can be one post" <|
        \_ ->
            arranged { defaultCustomHomePage | target = Just (HomeTarget.PostId "p1") } [] "/"
                |> home_ (Home.HomePostMsg gotHello)
                |> Expect.all [ App.shows [ "Hello" ], App.reads "The text of Hello", App.hides [ "Recent Posts", "Upcoming Events" ] ]
    , test "can be one post under the events" <|
        \_ ->
            arranged { defaultCustomHomePage | target = Just (HomeTarget.PostId "p1"), showEventsStrip = True, defaultEventsStripToRow = True } [] "/"
                |> home_ (Home.HomePostMsg gotHello)
                |> home_ (Home.HomePostEventsMsg began)
                |> answering (events >> Home.HomePostEventsMsg >> home_)
                |> Expect.all [ App.reads "The text of Hello", link "/event/ev-0" ]
    , test "shows its pinned posts and events first, which can be folded" <|
        \_ ->
            arranged { defaultCustomHomePage | pinnedPostIds = [ "p1", "ev" ] } [] "/"
                |> home_ (Home.PinnedPostsMsg (PinnedPosts.GotPinnedPost "p1" (Ok ( Nothing, World.postsResponse [ hello ] ))))
                |> home_ (Home.PinnedPostsMsg (PinnedPosts.GotPinnedEvents [ "ev" ] (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.ada "Block party" [ World.days 1 ] ] ))))
                |> Expect.all
                    [ App.shows [ "Pinned Posts", "Hello" ]
                    , App.sees [ Selector.class "pinned-posts-content", Selector.class "is-open" ]
                    , App.clickText "Pinned Posts" >> App.sees [ Selector.class "pinned-posts-content", Selector.class "is-closed" ]
                    ]
    , test "a long pinned post is cut short until asked for all of it" <|
        \_ ->
            arranged { defaultCustomHomePage | pinnedPostIds = [ "p1" ] } [] "/"
                |> home_ (Home.PinnedPostsMsg (PinnedPosts.GotPinnedPost "p1" (Ok ( Nothing, World.postsResponse [ hello ] ))))
                |> Expect.all
                    [ App.hides [ "Show more" ]
                    , tall "pinned-posts" 90 >> App.hides [ "Show more" ]
                    , tall "someone else" 9000 >> App.hides [ "Show more" ]
                    , tall "pinned-posts" 9000
                        >> Expect.all
                            [ App.shows [ "Show more" ]
                            , App.clickText "Show more" >> Expect.all [ App.shows [ "Show less" ], App.clickText "Show less" >> App.shows [ "Show more" ] ]
                            ]
                    ]
    , test "a pinned date is shown as its event" <|
        \_ ->
            arranged { defaultCustomHomePage | pinnedPostIds = [ "ev-0" ] } [] "/"
                |> home_ (Home.PinnedPostsMsg (PinnedPosts.GotPinnedPost "ev-0" (Ok ( Nothing, World.postsResponse [ datesPost ] ))))
                |> Expect.all
                    [ App.shows [ "Loading…" ]
                    , home_ (Home.PinnedPostsMsg (PinnedPosts.GotPinnedEvents [ "ev-0" ] (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.ada "Block party" [ World.days 1 ] ] ))))
                        >> Expect.all [ link "/event/ev-0", App.shows [ "1 Main St, Durham" ] ]
                    , home_ (Home.PinnedPostsMsg (PinnedPosts.GotPinnedEvents [ "ev-0" ] (Err (World.refused "not today")))) >> App.shows [ "Couldn't load Event for pinned Post ev-0." ]
                    ]
    , test "a pinned post that can't be read says so" <|
        \_ ->
            arranged { defaultCustomHomePage | pinnedPostIds = [ "p1" ] } [] "/"
                |> home_ (Home.PinnedPostsMsg (PinnedPosts.GotPinnedPost "p1" (Err (World.refused "not today"))))
                |> App.shows [ "Couldn't load" ]
    ]


{-| The pinned post turns out to be this tall, as `owner` measured.
-}
tall : String -> Float -> App -> App
tall owner height =
    home_
        (Home.PinnedPostsMsg
            (PinnedPosts.GotContentHeights
                (Encode.object [ ( "owner", Encode.string owner ), ( "results", Encode.list identity [ Encode.object [ ( "key", Encode.string "p1" ), ( "height", Encode.float height ) ] ] ) ])
            )
        )


datesPost : Post
datesPost =
    let
        post : Post
        post =
            World.post "ev-0" World.ada "Block party"
    in
    { post | context = OCCASION }


tabTests : List Test
tabTests =
    let
        tab : String -> TabTarget -> CustomNavigationTab
        tab path target =
            { defaultCustomNavigationTab | path = path, target = Just target, title = Just ("The " ++ path), icon = Just (Icon.EmojiIcon "🎸") }

        custom : CustomTab.Msg -> App -> App
        custom =
            Gen.Msg.UsernameOrCustomTab_ >> App.page

        opened : TabTarget -> App
        opened target =
            arranged defaultCustomHomePage [ tab "place" target ] "/place"
    in
    [ test "are in the navigation, under their own names" <|
        \_ -> opened (Target.Tab POSTSTAB) |> App.sees [ Selector.tag "a", Selector.attribute (Attributes.href "/place"), Selector.containing [ Selector.text "The place" ] ]
    , test "one can be the posts" <|
        \_ -> opened (Target.Tab POSTSTAB) |> answering (posts [ hello ] >> CustomTab.PostsMsg >> custom) |> link "/post/p1"
    , test "one can be the events" <|
        \_ -> opened (Target.Tab EVENTSTAB) |> custom (CustomTab.EventsMsg began) |> answering (events >> CustomTab.EventsMsg >> custom) |> App.shows [ "Upcoming Events" ]
    , test "one can be a post" <|
        \_ -> opened (Target.PostId "p1") |> custom (CustomTab.EmbeddedPostMsg gotHello) |> App.reads "The text of Hello"
    , describe "one can be any of the app's pages"
        (List.map
            (\( name, target, shown ) -> test name <| \_ -> opened (Target.Tab target) |> App.sees [ Selector.tag "main", Selector.containing [ shown ] ])
            [ ( "the people", PEOPLETAB, Selector.text "No people yet." )
            , ( "the server's information", ABOUTTAB, Selector.text "About" )
            , ( "the market", MARKETTAB, Selector.text "Loading products" )
            , ( "the videos", VIDEOTAB, Selector.attribute (Attributes.placeholder "Search videos") )
            , ( "the music", AUDIOTAB, Selector.attribute (Attributes.placeholder "Search audio") )
            , ( "the pictures", IMAGESTAB, Selector.attribute (Attributes.placeholder "Search images") )
            , ( "all media", MEDIATAB, Selector.text "My Media" )
            ]
        )
    , test "one can be somebody's profile, whose name is then its address" <|
        \_ ->
            arranged defaultCustomHomePage [ tab "ada" (Target.IsProfile True) ] "/ada"
                |> custom (CustomTab.EmbeddedProfileMsg (UserProfilePage.ResolverMsg (Resolver.GotUser Nothing (Ok ( Nothing, { users = [ World.ada ], hasNextPage = Nothing } )))))
                |> App.shows [ "Ada Example" ]
    , test "one without a name of its own goes by its address" <|
        \_ ->
            arranged defaultCustomHomePage [ { defaultCustomNavigationTab | path = "place", target = Just (Target.Tab POSTSTAB) } ] "/place"
                |> App.title
                |> Expect.equal (Ok "place | Rellm Test")
    ]


shortLinkTests : List Test
shortLinkTests =
    let
        custom : PostOrEventPage.Msg -> App -> App
        custom =
            CustomTab.EmbeddedPostOrEventMsg >> Gen.Msg.UsernameOrCustomTab_ >> App.page
    in
    [ test "one to an event opens the event" <|
        \_ ->
            App.open Guest "/~ev"
                |> custom (PostOrEventPage.GotResolveResult (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.ada "Block party" [ World.days 1 ] ] )))
                |> custom (PostOrEventPage.EventMsg (EventPage.GotEvent Nothing (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.ada "Block party" [ World.days 1 ] ] ))))
                |> App.shows [ "Block party", "Tomorrow, January 16" ]
    , test "one to anything else opens the post" <|
        \_ ->
            App.open Guest "/~p1"
                |> custom (PostOrEventPage.GotResolveResult (Ok ( Nothing, defaultGetEventsResponse )))
                |> custom (PostOrEventPage.PostMsg gotHello)
                |> App.reads "The text of Hello"
    ]
