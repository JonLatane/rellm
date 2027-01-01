module FeedPagesTests exposing (suite)

{-| The Posts and Events pages over everything the reader has on -- two Rellm servers, two Mastodon instances and Bluesky -- and
the Countabilibar above them.
-}

import Components.Pages.EventsPage as EventsPage
import Components.Pages.PostsPage as PostsPage exposing (FeedResult(..))
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Json.Encode as Encode
import Proto.Rellm exposing (Event, Post)
import Shared
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


suite : Test
suite =
    describe "Lists from every server"
        [ describe "posts" postsTests
        , describe "events" eventsTests
        , describe "the events calendar" calendarTests
        , describe "the Countabilibar" countabilibarTests
        ]


{-| Ada, with her Bluesky and Mastodon accounts connected.
-}
connected : String -> App
connected =
    let
        ada : App.Setup
        ada =
            App.setup Ada
    in
    App.openWith { ada | stored = World.networks }


{-| Gives a source's answer to whichever request is waiting for it (the page numbers its requests, and drops an answer to any other).
-}
answering : (Int -> App -> App) -> App -> App
answering answer app =
    List.foldl answer app (List.range 0 12)



-- POSTS


posts : PostsPage.Msg -> App -> App
posts =
    Gen.Msg.Posts >> App.page


feed : String -> List Post -> Maybe String -> App -> App
feed source page next =
    answering (\request -> posts (PostsPage.GotFeedPosts source request (FeedLoaded page next Nothing)))


networkPost : String -> String -> String -> Post
networkPost id username text =
    let
        plain : Post
        plain =
            World.post id (World.user username username) ""
    in
    { plain | title = Nothing, content = Just text, createdAt = Just (World.timestamp (World.hours -1)) }


everything : App -> App
everything =
    feed World.mainHost [ World.post "p1" World.ada "Hello" ] Nothing
        >> feed World.otherHost [ World.post "p2" World.mona "Elsewhere" ] Nothing
        >> feed "mastodon:masto.test" [ networkPost "77" "bo@masto.test" "From the herd" ] Nothing
        >> feed "mastodon:toot.test" [] Nothing
        >> feed "bluesky:ada.sky.test" [ networkPost "at://did:plc:cy/app.bsky.feed.post/r1" "cy.sky.test" "From the sky" ] Nothing


link : String -> App -> Expectation
link address =
    App.sees [ Selector.tag "a", Selector.attribute (Attributes.href address) ]


{-| How many posts or events are listed (the page's cards).
-}
cards : Int -> App -> Expectation
cards expected app =
    case app of
        Ok model ->
            App.html model
                |> Query.find [ Selector.tag "main" ]
                |> Query.findAll [ Selector.class "post-card" ]
                |> Query.count (Expect.equal expected)

        Err problem ->
            Expect.fail problem


postsTests : List Test
postsTests =
    [ test "come from every server and network, each linking to its page here" <|
        \_ ->
            connected "/posts"
                |> everything
                |> Expect.all
                    [ cards 4
                    , link "/post/p1"
                    , link "/post/p2@oak.test"
                    , link "/post/77@mastodon:masto.test"
                    , link "/post/did:plc:cy~r1@bluesky"
                    , App.shows [ "No more posts." ]
                    ]
    , test "a source that can't be read leaves the others" <|
        \_ ->
            connected "/posts"
                |> everything
                |> posts (PostsPage.SortChanged PostsPage.SortPopular)
                |> answering (\request -> posts (PostsPage.GotFeedPosts World.otherHost request (FeedFailed Nothing)))
                |> link "/post/p1"
    , test "a later page is added at the bottom" <|
        \_ ->
            App.open Guest "/posts"
                |> feed World.otherHost [] Nothing
                |> feed World.mainHost (List.map (\index -> older index (World.post ("p" ++ String.fromInt index) World.ada "Hello")) (List.range 1 30)) (Just "1")
                |> posts PostsPage.BottomReached
                |> feed World.mainHost [ older 50 (World.post "last" World.ada "The oldest") ] Nothing
                |> settle
                |> posts PostsPage.BottomReached
                |> settle
                |> Expect.all [ link "/post/last", App.shows [ "No more posts." ] ]
    , test "a search asks every server again, and shows only what it found" <|
        \_ ->
            connected "/posts"
                |> everything
                |> App.typeNth 0 "cake" [ Selector.attribute (Attributes.placeholder "Search posts...") ]
                |> (\app -> List.foldl (PostsPage.SearchDebounceElapsed >> posts) app (List.range 0 3))
                |> feed World.mainHost [ World.post "p9" World.ada "Cake recipes" ] Nothing
                |> Expect.all
                    [ link "/post/p9"
                    , App.sees [ Selector.attribute (Attributes.value "cake") ]
                    , App.clickTitled "Clear search" >> App.lacks [ Selector.attribute (Attributes.value "cake") ]
                    ]
    , test "sorting by what is followed is for someone signed in" <|
        \_ ->
            App.open Ada "/posts"
                |> Expect.all
                    [ App.shows [ "Following Posts" ]
                    , posts (PostsPage.SortChanged PostsPage.SortFollowing) >> App.sees [ Selector.class "posts-sort-select", Selector.attribute (Attributes.value "following") ]
                    ]
    , test "the address says what is listed" <|
        \_ ->
            App.open Guest "/posts?sort=popular&search_text=cake&context=reply"
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.value "cake") ]
                    , App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "Replies" ] ]
                    ]
    , test "a date shows only what is older" <|
        \_ ->
            App.open Guest "/posts"
                |> posts (PostsPage.TabChanged PostsPage.PostsBeforeDate)
                |> posts (PostsPage.GotNow (Time.millisToPosix World.now))
                |> App.sees [ Selector.class "filter-tab-date-input", Selector.attribute (Attributes.value "2027-01-15T08:00") ]
    , test "the feed's addresses are copied" <|
        \_ ->
            App.open Guest "/posts"
                |> App.clickTitled "Export posts (RSS/Atom)"
                |> App.clickText "Copy RSS Link"
                |> Expect.all
                    [ App.shows [ "https://rellm.test/rss.xml", "https://rellm.test/atom.xml", "Copied" ]
                    , \app -> List.foldl (PostsPage.CopyLinkCopyTimeoutElapsed >> posts) app (List.range 0 3) |> App.hides [ "Copied" ]
                    ]
    , test "a deleted post leaves" <|
        \_ ->
            App.open Ada "/posts"
                |> feed World.otherHost [] Nothing
                |> feed World.mainHost [ World.post "p1" World.ada "Hello" ] Nothing
                |> App.shared (Shared.GotPostDeleteResult (Ok ( Nothing, World.post "p1" World.ada "Hello" )))
                |> (\app -> List.foldl (PostsPage.RemovePost >> posts) app [ "rellm.test@p1" ])
                |> App.hides [ "Hello" ]
    ]


older : Int -> Post -> Post
older hours post =
    { post | createdAt = Just (World.timestamp (World.hours -hours)), publishedAt = Just (World.timestamp (World.hours -hours)), lastActivityAt = Just (World.timestamp (World.hours -hours)) }


{-| The new posts have finished appearing.
-}
settle : App -> App
settle app =
    List.foldl (PostsPage.RevealSettled >> posts) app (List.range 0 6)



-- EVENTS


events : EventsPage.Msg -> App -> App
events =
    Gen.Msg.Events >> App.page


listing : Viewer -> String -> List Event -> App -> App
listing viewer host page =
    answering (\request -> events (EventsPage.GotServerEvents host (World.account viewer host |> Maybe.map RellmAccounts.rellmAccountId) request (Ok ( Nothing, World.eventsResponse page ))))


began : App -> App
began =
    events (EventsPage.GotStartNow (Time.millisToPosix World.now))


upcoming : String -> App
upcoming path =
    App.open Ada path
        |> began
        |> listing Ada World.mainHost [ World.event "ev" World.ada "Block party" [ World.days 1, World.days 8 ] ]
        |> listing Ada World.otherHost [ World.event "gig" World.mona "Gig" [ World.hours 30 ], World.event "now" World.mona "Under way" [ World.hours -1 ] ]


eventsTests : List Test
eventsTests =
    [ test "come from every server, soonest first" <|
        \_ ->
            upcoming "/events?display=list"
                |> Expect.all
                    [ App.shows [ "Block party", "Gig", "Tomorrow, January 16, 8-10AM", "1 Main St, Durham" ]
                    , link "/event/ev-0"
                    , link "/event/gig-0@oak.test"
                    ]
    , test "a server with none says there are none" <|
        \_ ->
            App.open Guest "/events?display=list" |> began |> listing Guest World.mainHost [] |> listing Guest World.otherHost [] |> App.shows [ "No upcoming events." ]
    , test "can be a grid or a calendar" <|
        \_ ->
            upcoming "/events?display=grid"
                |> Expect.all
                    [ App.shows [ "Block party" ]
                    , App.clickText "Calendar" >> App.sees [ Selector.class "events-calendar" ]
                    ]
    , test "what has begun can be left out" <|
        \_ ->
            upcoming "/events?display=list"
                |> Expect.all
                    [ events EventsPage.HideStartedEventsToggled >> events (EventsPage.RemoveEvent "oak.test@now-0") >> Expect.all [ App.hides [ "Under way" ], App.shows [ "Gig" ] ]
                    , events EventsPage.HideStartedEventsToggled >> events EventsPage.HideStartedEventsToggled >> App.shows [ "Under way" ]
                    ]
    , test "a search shows only what it found" <|
        \_ ->
            upcoming "/events?display=list"
                |> App.typeNth 0 "cake" [ Selector.attribute (Attributes.placeholder "Search events...") ]
                |> (\app -> List.foldl (EventsPage.SearchDebounceElapsed >> events) app (List.range 0 3))
                |> listing Ada World.mainHost [ World.event "cake" World.ada "Cake sale" [ World.days 3 ] ]
                |> Expect.all [ link "/event/cake-0", App.clickTitled "Clear search" >> App.lacks [ Selector.attribute (Attributes.value "cake") ] ]
    , test "events after a date" <|
        \_ ->
            upcoming "/events?display=list"
                |> events (EventsPage.TabChanged EventsPage.EventsAfterDate)
                |> events (EventsPage.GotNow (Time.millisToPosix World.now))
                |> events (EventsPage.EndsAfterInputChanged "2026-12-01T00:00")
                |> App.sees [ Selector.class "filter-tab-date-input", Selector.attribute (Attributes.value "2026-12-01T00:00") ]
    , test "the calendar's address is copied" <|
        \_ ->
            upcoming "/events?display=list"
                |> App.clickTitled "Export calendar (ICS)"
                |> App.clickText "Copy Link"
                |> Expect.all
                    [ App.shows [ "https://rellm.test/calendar.ics", "Copied" ]
                    , \app -> List.foldl (EventsPage.CopyLinkCopyTimeoutElapsed >> events) app (List.range 0 3) |> App.hides [ "Copied" ]
                    ]
    , test "one date's own calendar links" <|
        \_ ->
            upcoming "/events?display=list" |> events (EventsPage.ExportOccasionToggled "rellm.test@ev-0") |> App.shows [ "iCal" ]
    ]


calendarTests : List Test
calendarTests =
    let
        preview : String -> App -> App
        preview =
            EventsPage.CalendarEventClicked >> events

        opened : () -> App
        opened () =
            upcoming "/events" |> preview "rellm.test@ev-0"
    in
    [ test "an event opens as a card among its neighbors" <|
        \_ ->
            opened ()
                |> Expect.all
                    [ App.shows [ "Block party", "Gig" ]
                    , App.sees [ Selector.attribute (Attributes.title "Next event (→)"), Selector.disabled False ]
                    , App.clickTitled "Next event (→)" >> App.sees [ Selector.attribute (Attributes.title "Previous event (←)"), Selector.disabled False ]
                    , events EventsPage.CalendarPreviewClosed >> App.sees [ Selector.attribute (Attributes.title "Next event (→)"), Selector.disabled True ]
                    ]
    , test "a group of events opens alone" <|
        \_ ->
            upcoming "/events"
                |> events (EventsPage.CalendarGroupClicked [ "rellm.test@ev-0", "oak.test@gig-0" ] Nothing)
                |> Expect.all [ App.shows [ "Block party", "Gig" ], App.hides [ "January 23" ] ]
    , test "grouping can be switched off" <|
        \_ ->
            upcoming "/events"
                |> App.clickTitled "Showing crowded events grouped"
                |> App.sees [ Selector.attribute (Attributes.title "Group crowded events") ]
    , test "going back in time asks for what wasn't loaded" <|
        \_ ->
            upcoming "/events"
                |> events (EventsPage.CalendarRangeChanged { start = World.now - World.days 40, end = World.now - World.days 10 })
                |> listing Ada World.mainHost [ World.event "old" World.ada "Long ago" [ World.days -20 ] ]
                |> events (EventsPage.CalendarEventClicked "rellm.test@old-0")
                |> App.shows [ "Long ago" ]
    , test "the address opens a preview" <|
        \_ -> upcoming "/events?calendar_preview=rellm.test@ev-0" |> Expect.all [ App.shows [ "Block party" ] ]
    ]



-- COUNTABILIBAR


countabilibarTests : List Test
countabilibarTests =
    let
        slot : String -> List Selector.Selector
        slot name =
            [ Selector.class "countabilibar-slot", Selector.containing [ Selector.text name ] ]

        check : String -> Bool -> App -> App
        check name isOn =
            App.simulate (Event.custom "change" (Encode.object [ ( "target", Encode.object [ ( "checked", Encode.bool isOn ) ] ) ]))
                (Query.findAll (slot name) >> Query.first >> Query.find [ Selector.tag "input" ])
    in
    [ test "counts what each server and network shows" <|
        \_ ->
            connected "/posts"
                |> everything
                |> Expect.all
                    [ App.sees (slot "Rellm Test" ++ [ Selector.containing [ Selector.text "1 post" ] ])
                    , App.sees (slot "Oak City" ++ [ Selector.containing [ Selector.text "1 post" ] ])
                    , App.sees (slot "masto.test" ++ [ Selector.containing [ Selector.text "⇄ Mastodon" ] ])
                    , App.sees (slot "Ada of the Sky" ++ [ Selector.containing [ Selector.text "⇄ Bluesky" ] ])
                    ]
    , test "an unchecked server's posts leave, and come back" <|
        \_ ->
            connected "/posts"
                |> everything
                |> check "Oak City" False
                |> posts (PostsPage.RemovePost "oak.test@p2")
                |> Expect.all
                    [ App.hides [ "Elsewhere" ]
                    , App.shows [ "Hello" ]
                    , check "Oak City" True >> App.shows [ "Elsewhere" ]
                    ]
    , test "counts events as events" <|
        \_ ->
            upcoming "/events?display=list" |> App.sees (slot "Rellm Test" ++ [ Selector.containing [ Selector.text "1 event" ] ])
    ]
