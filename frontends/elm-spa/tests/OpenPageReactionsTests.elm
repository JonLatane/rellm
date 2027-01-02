module OpenPageReactionsTests exposing (suite)

{-| How the page of a post or an event takes what happens around it while it is open: another account, a server that wasn't there yet,
a setting changed twice, a push elsewhere.
-}

import Components.Pages.EventPage as EventPage exposing (RsvpSettingEdit(..))
import Components.Pages.PostPage as PostPage
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Json.Encode as Encode
import Pages.Post.PostId_ as PostRoute
import Proto.Rellm exposing (Event, EventInfo, Post, defaultGetSyncDestinationsResponse, defaultSyncDestination, defaultSyncDestinationStatus)
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.PostMediaLayout exposing (PostMediaLayout(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.Federation.FederatedLinks as FederatedLinks
import Shared.Federation.RellmLinks as RellmLinks
import Shared.QuoteLinks as QuoteLinks
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "A page that is open"
        [ describe "a post's" postTests
        , describe "a post's that quotes another" quoteTests
        , describe "an event's" eventTests
        , describe "an event's limits" limitTests
        ]


accounts : AccountsPanel.Msg -> App -> App
accounts =
    Shared.AccountsPanelMsg >> App.shared


adaId : String
adaId =
    RellmAccounts.rellmAccountId (World.accountOf World.ada World.mainHost)


newServer : RellmServers.RellmServer
newServer =
    RellmServers.rellmServerFrom (World.connection "new.test") True (World.configuration "new.test")


{-| The prompt of a page on a server the reader doesn't have: asked to connect, refused, and connected.
-}
connecting : { clicked : App -> App, refused : App -> App, connected : App -> App } -> App -> Expectation
connecting { clicked, refused, connected } =
    Expect.all
        [ App.shows [ "This is on new.test, which isn't one of your servers yet." ]
        , clicked
            >> Expect.all
                [ App.shows [ "Connecting…" ]
                , refused >> Expect.all [ App.shows [ "not today" ], App.hides [ "Connecting…" ] ]
                , connected >> Expect.all [ App.shows [ "Loading…" ], App.hides [ "isn't one of your servers yet" ] ]
                ]
        ]


add : String -> App -> App
add host =
    App.simulate Event.click (Query.find [ Selector.tag "main" ] >> Query.find [ Selector.attribute (Attributes.title host) ])



-- QUOTES


quoteTests : List Test
quoteTests =
    let
        quotes : QuoteLinks.Msg -> App -> App
        quotes =
            Shared.QuoteLinksMsg >> App.shared

        target : RellmLinks.Target
        target =
            { host = World.mainHost, id = "q1" }

        quoting : String -> App
        quoting link =
            let
                quoter : Post
                quoter =
                    World.post "p1" World.ada "Hello"
            in
            App.open Guest "/post/p1"
                |> App.page (Gen.Msg.Post__PostId_ (PostRoute.RellmPostMsg (PostPage.GotPost Nothing (Ok ( Nothing, World.postsResponse [ { quoter | link = Just link } ] )))))
                |> quotes (QuoteLinks.RequestLinks [ ( World.mainHost, link ) ])

        quoted : Post
        quoted =
            World.post "q1" World.mona "The first word"

        eventPost : Post
        eventPost =
            { quoted | context = EVENT }
    in
    [ test "loads it, then shows who wrote it" <|
        \_ ->
            quoting "/post/q1"
                |> Expect.all
                    [ App.shows [ "Loading quoted post…" ]
                    , quotes (QuoteLinks.GotPost target (Ok ( Nothing, World.postsResponse [ quoted ] ))) >> App.shows [ "The first word", "mona" ]
                    ]
    , test "shows nothing of one that is gone or can't be read" <|
        \_ ->
            quoting "/post/q1"
                |> Expect.all
                    [ quotes (QuoteLinks.GotPost target (Ok ( Nothing, World.postsResponse [] ))) >> App.hides [ "The first word", "mona", "Loading quoted post…" ]
                    , quotes (QuoteLinks.GotPost target (Err (World.refused "not today"))) >> App.hides [ "not today", "mona", "Loading quoted post…" ]
                    ]
    , test "shows an event as an event, or as its post where that can't be read" <|
        \_ ->
            quoting "/event/q1"
                |> quotes (QuoteLinks.GotPost target (Ok ( Nothing, World.postsResponse [ eventPost ] )))
                |> Expect.all
                    [ quotes (QuoteLinks.GotEvent target eventPost (Ok ( Nothing, World.eventsResponse [ World.event "q1" World.mona "Block party" [ World.days 1 ] ] ))) >> App.shows [ "Block party", "1 Main St, Durham" ]
                    , quotes (QuoteLinks.GotEvent target eventPost (Err (World.refused "not today"))) >> App.shows [ "The first word" ]
                    ]
    , test "one on a server the reader doesn't have waits to be asked for" <|
        \_ -> quoting "https://new.test/post/q1" |> App.shows [ "new.test" ]
    , test "one on Bluesky is read from there" <|
        \_ ->
            quoting "https://bsky.app/profile/did:plc:a/post/q1"
                |> quotes (QuoteLinks.GotFederated (FederatedLinks.key (FederatedLinks.BlueskyUri "at://did:plc:a/app.bsky.feed.post/q1")) (Ok quoted))
                |> App.shows [ "The first word" ]
    ]



-- POSTS


post : PostPage.Msg -> App -> App
post =
    PostRoute.RellmPostMsg >> Gen.Msg.Post__PostId_ >> App.page


hello : (Post -> Post) -> Post
hello change =
    change (World.post "p1" World.ada "Hello")


gotPost : Maybe String -> Post -> App -> App
gotPost account got =
    post (PostPage.GotPost account (Ok ( Nothing, World.postsResponse [ got ] )))


postTests : List Test
postTests =
    let
        mine : App
        mine =
            App.open Ada "/post/p1" |> gotPost (Just adaId) (hello identity)

        pictured : Post
        pictured =
            hello (\p -> { p | media = [ World.mediaReference (World.media "m1" World.ada "image/png"), World.mediaReference (World.media "m2" World.ada "image/png") ] })

        layout : String -> App -> Expectation
        layout name =
            App.look (Query.find [ Selector.class "post-media-layout-selector" ] >> Query.has [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text name ] ])
    in
    [ test "is read again as whoever is signed in now" <|
        \_ ->
            mine
                |> accounts (AccountsPanel.ToggleAccountEnabled adaId)
                |> gotPost Nothing (hello (\p -> { p | title = Just "For everyone" }))
                |> gotPost (Just adaId) (hello (\p -> { p | title = Just "For Ada" }))
                |> Expect.all [ App.shows [ "For everyone" ], App.hides [ "For Ada", "Edit Content" ] ]
    , test "asks to add the server it is on" <|
        \_ ->
            App.open Ada "/post/p1@new.test"
                |> connecting
                    { clicked = add "Add new.test"
                    , refused = post (PostPage.GotConnectResult (Err (World.refused "not today")))
                    , connected = post (PostPage.GotConnectResult (Ok newServer))
                    }
    , test "asks to switch that server back on" <|
        \_ ->
            App.open Guest ("/post/p1@" ++ World.otherHost)
                |> accounts (AccountsPanel.ToggleServerEnabled World.otherHost)
                |> Expect.all
                    [ App.shows [ "oak.test is disabled. Re-enable it in your Servers to see it." ]
                    , add "Enable oak.test" >> App.hides [ "is disabled" ]
                    ]
    , test "its pictures' layout stays as it was until the server has it" <|
        \_ ->
            App.open Ada "/post/p1"
                |> gotPost (Just adaId) pictured
                |> App.simulate (Event.input "Dynamic Vertically-Scrolling") (Query.find [ Selector.class "post-media-layout-selector" ] >> Query.find [ Selector.tag "select" ])
                |> Expect.all
                    [ layout "Standard"
                    , post (PostPage.GotMediaLayoutSaveResult (Err (World.refused "not today"))) >> layout "Standard"
                    , post (PostPage.GotMediaLayoutSaveResult (Ok ( Nothing, { pictured | postMediaLayout = MEDIALAYOUTDYNAMICVERTICALSCROLL } ))) >> layout "Dynamic Vertically-Scrolling"
                    ]
    , test "says where it has just been posted" <|
        \_ ->
            mine
                |> post (PostPage.GotSyncDestinationsResult (Ok ( Nothing, { defaultGetSyncDestinationsResponse | destinations = [ { defaultSyncDestination | id = "sync-1" } ] } )))
                |> post (PostPage.PushSyncDestinationClicked "sync-1")
                |> post
                    (PostPage.GotSyncDestinationPushResult "sync-1"
                        (Ok ( Nothing, hello (\p -> { p | syncDestinations = [ { defaultSyncDestinationStatus | syncDestinationId = "sync-1", destinationUrl = Just "https://elsewhere.test/1", syncedAt = Just (World.timestamp 0) } ] }) ))
                    )
                |> App.sees [ Selector.attribute (Attributes.href "https://elsewhere.test/1") ]
    ]



-- EVENTS


event : EventPage.Msg -> App -> App
event =
    Gen.Msg.Event__PostId_ >> App.page


party : Event
party =
    World.event "ev" World.ada "Block party" [ World.days 1, World.days 8, World.days -3 ]


titled : String -> Event
titled title =
    World.event "ev" World.ada title [ World.days 1, World.days 8 ]


gotEvent : Maybe String -> Event -> App -> App
gotEvent account got =
    event (EventPage.GotEvent account (Ok ( Nothing, World.eventsResponse [ got ] )))


mineToEdit : App
mineToEdit =
    App.open Ada "/event/ev-0" |> gotEvent (Just adaId) party


eventTests : List Test
eventTests =
    [ test "is read again as whoever is signed in now" <|
        \_ ->
            mineToEdit
                |> accounts (AccountsPanel.ToggleAccountEnabled adaId)
                |> gotEvent Nothing (titled "For everyone")
                |> gotEvent (Just adaId) (titled "For Ada")
                |> Expect.all [ App.shows [ "For everyone" ], App.hides [ "For Ada", "Edit Title" ] ]
    , test "asks to add the server it is on" <|
        \_ ->
            App.open Ada "/event/ev-0@new.test"
                |> connecting
                    { clicked = add "Add new.test"
                    , refused = event (EventPage.GotConnectResult (Err (World.refused "not today")))
                    , connected = event (EventPage.GotConnectResult (Ok newServer))
                    }
    , test "asks to switch that server back on" <|
        \_ ->
            App.open Guest ("/event/ev-0@" ++ World.otherHost)
                |> accounts (AccountsPanel.ToggleServerEnabled World.otherHost)
                |> Expect.all
                    [ App.shows [ "oak.test is disabled. Re-enable it in your Servers to see it." ]
                    , add "Enable oak.test" >> App.hides [ "is disabled" ]
                    ]
    , test "another of its dates closes the editors of this one" <|
        \_ ->
            mineToEdit
                |> App.clickText "Edit Location"
                |> Expect.all
                    [ App.shows [ "Cancel" ]
                    , event (EventPage.OccasionUrlChanged "ev-1") >> Expect.all [ App.shows [ "Block party", "January 23, 8-10AM" ], App.hides [ "Cancel" ] ]
                    ]
    , test "another event is loaded anew" <|
        \_ ->
            mineToEdit
                |> event (EventPage.OccasionUrlChanged "other-0")
                |> Expect.all
                    [ App.hides [ "Block party" ]
                    , App.shows [ "Loading…" ]
                    , gotEvent (Just adaId) (World.event "other" World.ada "Another party" [ World.days 2 ]) >> App.shows [ "Another party" ]
                    ]
    , test "says where it has just been posted" <|
        \_ ->
            mineToEdit
                |> event (EventPage.GotSyncDestinationsResult (Ok ( Nothing, { defaultGetSyncDestinationsResponse | destinations = [ { defaultSyncDestination | id = "sync-1" } ] } )))
                |> event (EventPage.PushSyncDestinationClicked "sync-1")
                |> App.with (\_ -> party.occasions |> List.head |> Result.fromMaybe "no date")
                    (\occasion ->
                        event
                            (EventPage.GotSyncDestinationPushResult "sync-1"
                                (Ok ( Nothing, { occasion | syncDestinations = [ { defaultSyncDestinationStatus | syncDestinationId = "sync-1", destinationUrl = Just "https://elsewhere.test/1", syncedAt = Just (World.timestamp 0) } ] } ))
                            )
                    )
                |> App.sees [ Selector.attribute (Attributes.href "https://elsewhere.test/1") ]
    , test "its pictures are generated in the panel for it" <|
        \_ ->
            mineToEdit
                |> App.with (\_ -> party.occasions |> List.head |> Result.fromMaybe "no date") (EventPage.GenerateMediaClicked party >> event)
                |> App.sees [ Selector.classes [ "media-generator-panel", "is-open" ] ]
    ]



-- LIMITS


limitTests : List Test
limitTests =
    let
        limited : Int -> Event
        limited most =
            let
                info : EventInfo
                info =
                    Maybe.withDefault Proto.Rellm.defaultEventInfo party.info
            in
            { party | info = Just { info | maxAttendees = Just most } }

        box : List Selector
        box =
            [ Selector.class "event-rsvp-max-attendees" ]

        settings : App
        settings =
            App.open Ada "/event/ev-0" |> gotEvent (Just adaId) (limited 20) |> event EventPage.RsvpSettingsToggled

        -- Typed into the whole event's field, which is then left.
        typed : String -> App -> App
        typed text =
            App.typeNth 0 text box
                >> App.simulate (Event.custom "change" Encode.null) (Query.find [ Selector.tag "main" ] >> Query.findAll box >> Query.first)

        showsLimit : String -> App -> Expectation
        showsLimit expected =
            App.look (Query.find [ Selector.tag "main" ] >> Query.findAll box >> Query.first >> Query.has [ Selector.attribute (Attributes.value expected) ])

        asked : Int -> App -> App
        asked most =
            event (EventPage.GotFreshEventForRsvpEdit (SetEventMaxAttendees (Just most)) (Ok ( Nothing, World.eventsResponse [ limited 20 ] )))

        saved : Int -> App -> App
        saved most =
            event (EventPage.GotRsvpSettingSaveResult (Ok ( Nothing, limited most )))
    in
    [ test "a typed one is kept once the field is left, whatever the server still says" <|
        \_ -> settings |> typed "35" |> Expect.all [ showsLimit "35", asked 35 >> showsLimit "35", asked 35 >> saved 35 >> showsLimit "35" ]
    , test "nonsense goes back to what it was" <|
        \_ -> [ "", "none", "0", "-3", "20" ] |> List.map (\text () -> settings |> typed text |> showsLimit "20") |> (\checks -> Expect.all checks ())
    , test "the last of two wins, though the first is saved after it was made" <|
        \_ ->
            settings
                |> typed "35"
                |> typed "50"
                |> Expect.all
                    [ asked 35 >> saved 35 >> showsLimit "50"
                    , asked 35 >> saved 35 >> asked 50 >> saved 50 >> showsLimit "50"
                    ]
    , test "a refused one says why, and goes back when the event has been read again" <|
        \_ ->
            settings
                |> typed "35"
                |> asked 35
                |> event (EventPage.GotRsvpSettingSaveResult (Err (World.refused "not today")))
                |> Expect.all [ App.shows [ "not today" ], gotEvent (Just adaId) (limited 20) >> showsLimit "20" ]
    , test "an event or a date that is gone meanwhile says so" <|
        \_ ->
            let
                found : List Event -> App -> App
                found events =
                    event (EventPage.GotFreshEventForRsvpEdit (SetEventMaxAttendees (Just 35)) (Ok ( Nothing, World.eventsResponse events )))
            in
            settings
                |> typed "35"
                |> Expect.all
                    [ found [] >> App.shows [ "Couldn't reload this event." ]
                    , found [ { party | occasions = [] } ] >> App.shows [ "This occasion no longer exists." ]
                    ]
    ]
