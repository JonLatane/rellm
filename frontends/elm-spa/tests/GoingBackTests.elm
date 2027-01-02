module GoingBackTests exposing (suite)

{-| Moving between pages: what the browser's back button brings back, and what a feed does with the new things that happen while it is
open.
-}

import Components.Pages.EventPage as EventPage
import Components.Pages.EventsPage as EventsPage
import Components.Pages.PostsPage as PostsPage exposing (FeedResult(..))
import Components.Rsvps as Rsvps
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Json.Encode as Encode
import Proto.Rellm exposing (Event, Post, defaultRsvp, defaultUserAttendee)
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Rsvp.Attendee as Attendee
import Proto.Rellm.RsvpStatus exposing (RsvpStatus(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.CreateNewPanel as CreateNewPanel exposing (CreatedItem(..))
import Shared.UserPreferences as UserPreferences
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


suite : Test
suite =
    describe "Between pages"
        [ describe "the back button" backTests
        , describe "a posts page left open" openPostsTests
        , describe "a long posts page" longTests
        , describe "an events page left open" openEventsTests
        ]


posts : PostsPage.Msg -> App -> App
posts =
    Gen.Msg.Posts >> App.page


events : EventsPage.Msg -> App -> App
events =
    Gen.Msg.Events >> App.page


accounts : AccountsPanel.Msg -> App -> App
accounts =
    Shared.AccountsPanelMsg >> App.shared


adaId : String
adaId =
    RellmAccounts.rellmAccountId (World.accountOf World.ada World.mainHost)


{-| A card on its way out has faded. (One that is still listed comes back with the next message.)
-}
postGone : String -> App -> App
postGone key =
    posts (PostsPage.RemovePost key) >> accounts AccountsPanel.NoOp


eventGone : String -> App -> App
eventGone key =
    events (EventsPage.RemoveEvent key) >> accounts AccountsPanel.NoOp


{-| Every source numbers its requests, and takes only the answer to the newest.
-}
answering : (Int -> App -> App) -> App -> App
answering answer app =
    List.foldl answer app (List.range 0 20)


feed : String -> List Post -> Maybe String -> App -> App
feed host page next =
    answering (\request -> posts (PostsPage.GotFeedPosts host request (FeedLoaded page next Nothing)))


listing : Viewer -> String -> List Event -> App -> App
listing viewer host page =
    answering (\request -> events (EventsPage.GotServerEvents host (World.account viewer host |> Maybe.map RellmAccounts.rellmAccountId) request (Ok ( Nothing, World.eventsResponse page ))))


at : Int -> Time.Posix
at offset =
    Time.millisToPosix (World.now + offset)


minutes : Int -> Int
minutes n =
    n * 60 * 1000


link : String -> App -> Expectation
link address =
    App.sees [ Selector.tag "a", Selector.attribute (Attributes.href address) ]


noLink : String -> App -> Expectation
noLink address =
    App.lacks [ Selector.tag "a", Selector.attribute (Attributes.href address) ]


postsPage : App
postsPage =
    App.open Ada "/posts"
        |> feed World.mainHost [ World.post "p1" World.ada "Hello" ] Nothing
        |> feed World.otherHost [ World.post "p2" World.mona "Elsewhere" ] Nothing


eventsPage : App
eventsPage =
    App.open Ada "/events?display=list"
        |> events (EventsPage.GotStartNow (at 0))
        |> listing Ada World.mainHost [ World.event "ev" World.ada "Block party" [ World.days 1 ] ]
        |> listing Ada World.otherHost [ World.event "gig" World.mona "Gig" [ World.hours 30 ] ]


check : String -> Bool -> App -> App
check name isOn =
    App.simulate (Event.custom "change" (Encode.object [ ( "target", Encode.object [ ( "checked", Encode.bool isOn ) ] ) ]))
        (Query.findAll [ Selector.class "countabilibar-slot", Selector.containing [ Selector.text name ] ] >> Query.first >> Query.find [ Selector.tag "input" ])


backTests : List Test
backTests =
    [ test "(what is still listed survives its card's fading)" <|
        \_ ->
            Expect.all
                [ \_ -> postsPage |> postGone "rellm.test@p1" |> link "/post/p1"
                , \_ -> eventsPage |> eventGone "rellm.test@ev-0" |> App.shows [ "Block party" ]
                ]
                ()
    , test "shows the posts that were there, without asking again" <|
        \_ -> postsPage |> App.goTo "/post/p1" |> App.back "/posts" |> Expect.all [ link "/post/p1", link "/post/p2@oak.test" ]
    , test "a link to the same page starts over" <|
        \_ -> postsPage |> App.goTo "/post/p1" |> App.goTo "/posts" |> noLink "/post/p1"
    , test "says when the posts are more than five minutes old" <|
        \_ ->
            postsPage
                |> App.goTo "/post/p1"
                |> App.back "/posts"
                |> Expect.all
                    [ posts (PostsPage.GotNow (at (minutes 4))) >> App.lacks [ Selector.class "posts-cache-alert" ]
                    , posts (PostsPage.GotNow (at (minutes 6))) >> App.clickTitled "These posts are cached and may be old" >> App.sees [ Selector.classes [ "posts-cache-alert-popover", "is-open" ] ]
                    ]
    , test "reads posts again after more than four hours" <|
        \_ -> postsPage |> App.goTo "/post/p1" |> App.back "/posts" |> posts (PostsPage.GotNow (at (World.hours 5))) |> postGone "rellm.test@p1" |> noLink "/post/p1"
    , test "reads them again when the account was switched off meanwhile" <|
        \_ -> postsPage |> App.goTo "/post/p1" |> accounts (AccountsPanel.ToggleAccountEnabled adaId) |> App.back "/posts" |> noLink "/post/p1"
    , test "shows the events that were there" <|
        \_ ->
            eventsPage
                |> App.goTo "/event/ev-0"
                |> App.back "/events?display=list"
                |> events (EventsPage.GotStartNow (at 0))
                |> Expect.all [ App.shows [ "Block party", "Gig" ], App.lacks [ Selector.class "posts-cache-alert" ] ]
    , test "says when the events are more than five minutes old, and reads them again after four hours" <|
        \_ ->
            eventsPage
                |> App.goTo "/event/ev-0"
                |> App.back "/events?display=list"
                |> Expect.all
                    [ events (EventsPage.GotStartNow (at (minutes 6))) >> App.clickTitled "These events are cached and may be old" >> App.sees [ Selector.classes [ "posts-cache-alert-popover", "is-open" ] ]
                    , events (EventsPage.GotStartNow (at (World.hours 5))) >> eventGone "rellm.test@ev-0" >> App.hides [ "Block party" ]
                    ]
    , test "leaves unchecked what was unchecked; a link doesn't" <|
        \_ ->
            postsPage
                |> check "Oak City" False
                |> postGone "oak.test@p2"
                |> App.goTo "/post/p1"
                |> Expect.all
                    [ App.back "/posts" >> Expect.all [ link "/post/p1", noLink "/post/p2@oak.test" ]
                    , App.goTo "/posts" >> feed World.mainHost [] Nothing >> feed World.otherHost [ World.post "p2" World.mona "Elsewhere" ] Nothing >> link "/post/p2@oak.test"
                    ]
    , test "another date of the event on the page needs no loading" <|
        \_ ->
            App.open Guest "/event/ev-0"
                |> App.page (Gen.Msg.Event__PostId_ (EventPage.GotEvent Nothing (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.ada "Block party" [ World.days 1, World.days 8 ] ] ))))
                |> App.goTo "/event/ev-1"
                |> Expect.all
                    [ App.shows [ "Block party", "January 23, 8-10AM" ]
                    , App.back "/event/ev-0" >> App.shows [ "January 16, 8-10AM" ]
                    ]
    ]


created : CreatedItem -> App -> App
created item =
    App.shared (Shared.CreateNewPanelMsg (CreateNewPanel.GotSaveResult (Ok ( Nothing, item ))))


openPostsTests : List Test
openPostsTests =
    let
        new : CreatedItem
        new =
            CreatedPost World.mainHost (World.post "new" World.ada "Fresh")

        before : PostsPage.Msg
        before =
            PostsPage.PublishedBeforeInputChanged "2027-01-01T00:00"
    in
    [ test "has the reader's new post at once" <|
        \_ -> postsPage |> created new |> link "/post/new"
    , test "but not among what was found, or among older ones" <|
        \_ ->
            Expect.all
                [ \_ -> App.open Ada "/posts?search_text=cake" |> feed World.mainHost [ World.post "p1" World.ada "Cake" ] Nothing |> created new |> noLink "/post/new"
                , \_ -> postsPage |> posts before |> created new |> noLink "/post/new"
                , \_ -> postsPage |> created (CreatedEvent World.mainHost (World.event "ev" World.ada "Picnic" [ World.days 1 ])) |> noLink "/event/ev-0"
                ]
                ()
    , test "a date asks for older posts once it is typed in full" <|
        \_ ->
            postsPage
                |> posts before
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.value "2027-01-01T00:00") ]
                    , posts (PostsPage.PublishedBeforeInputChanged "2027-") >> App.sees [ Selector.attribute (Attributes.value "2027-01-01T00:00") ]
                    , posts (PostsPage.PublishedBeforeDebounceElapsed 1) >> feed World.mainHost [ World.post "old" World.ada "Long ago" ] Nothing >> feed World.otherHost [] Nothing >> link "/post/old"
                    ]
    , test "the newest posts are a tab away again" <|
        \_ ->
            postsPage
                |> posts before
                |> posts (PostsPage.TabChanged PostsPage.RecentPosts)
                |> Expect.all
                    [ feed World.mainHost [ World.post "p3" World.ada "Newest" ] Nothing >> feed World.otherHost [] Nothing >> link "/post/p3"
                    , posts (PostsPage.TabChanged PostsPage.PostsBeforeDate) >> App.sees [ Selector.attribute (Attributes.value "2027-01-01T00:00") ]
                    ]
    , test "replies are listed apart from posts" <|
        \_ ->
            postsPage
                |> posts (PostsPage.ContextChanged "reply")
                |> Expect.all
                    [ App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "Replies" ] ]
                    , posts (PostsPage.ContextChanged "nonsense") >> App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "Replies" ] ]
                    ]
    ]


longTests : List Test
longTests =
    let
        older : Int -> Post
        older index =
            World.post ("p" ++ String.fromInt index) World.ada "Hello"
                |> (\post -> { post | createdAt = Just (World.timestamp (World.hours -index)), publishedAt = Just (World.timestamp (World.hours -index)), lastActivityAt = Just (World.timestamp (World.hours -index)) })

        settled : App -> App
        settled app =
            List.foldl (PostsPage.RevealSettled >> posts) app (List.range 0 400)

        scrolled : Int -> App -> App
        scrolled times app =
            List.foldl (\_ -> posts PostsPage.BottomReached >> settled) app (List.range 1 times)

        long : App
        long =
            App.open Ada "/posts" |> feed World.otherHost [] Nothing |> feed World.mainHost (List.map older (List.range 1 200)) Nothing |> settled

        -- Cards on their way out stay until they have faded.
        faded : App -> App
        faded app =
            List.foldl (\index -> posts (PostsPage.RemovePost ("rellm.test@p" ++ String.fromInt index))) app (List.range 1 200) |> accounts AccountsPanel.NoOp |> settled
    in
    [ test "shows more as the end is reached, and lets go of the first posts" <|
        \_ ->
            long
                |> Expect.all
                    [ Expect.all [ link "/post/p25", noLink "/post/p26" ]
                    , scrolled 1 >> Expect.all [ link "/post/p1", link "/post/p50" ]
                    , scrolled 5 >> faded >> Expect.all [ link "/post/p150", noLink "/post/p1", App.shows [ "↑ Return to top" ] ]
                    ]
    , test "brings the first ones back at the top" <|
        \_ ->
            long
                |> scrolled 5
                |> faded
                |> Expect.all
                    [ posts PostsPage.TopReached >> settled >> link "/post/p26"
                    , App.clickText "↑ Return to top" >> Expect.all [ link "/post/p1", App.hides [ "↑ Return to top" ] ]
                    ]
    ]


openEventsTests : List Test
openEventsTests =
    let
        picnic : CreatedItem
        picnic =
            CreatedEvent World.mainHost (World.event "new" World.ada "Picnic" [ World.days 3 ])

        rects : List ( String, Float ) -> EventsPage.Msg
        rects cards =
            EventsPage.GotMeasuredRects
                (Encode.object
                    [ ( "owner", Encode.string "events-page" )
                    , ( "results"
                      , Encode.list
                            (\( key, x ) -> Encode.object [ ( "key", Encode.string key ), ( "x", Encode.float x ), ( "y", Encode.float 0 ), ( "width", Encode.float 100 ), ( "height", Encode.float 50 ) ])
                            cards
                      )
                    ]
                )

        modeIs : String -> App -> Expectation
        modeIs name =
            App.sees [ Selector.tag "button", Selector.class "active", Selector.containing [ Selector.text name ] ]
    in
    [ test "has the reader's new event at once, but not among what was found" <|
        \_ ->
            Expect.all
                [ \_ -> eventsPage |> created picnic |> App.shows [ "Picnic" ]
                , \_ -> eventsPage |> created (CreatedPost World.mainHost (World.post "new" World.ada "Fresh")) |> App.hides [ "Fresh" ]
                , \_ -> eventsPage |> events (EventsPage.TabChanged EventsPage.EventsAfterDate) |> created picnic |> App.hides [ "Picnic" ]
                ]
                ()
    , test "drops an event once it is over" <|
        \_ -> eventsPage |> events (EventsPage.Poll (at (World.days 2))) |> eventGone "rellm.test@ev-0" |> App.hides [ "Block party" ]
    , test "keeps showing its events when asking again fails, but not under a search" <|
        \_ ->
            let
                failing : App -> App
                failing =
                    answering (\request -> events (EventsPage.GotServerEvents World.mainHost (Just adaId) request (Err (World.refused "no"))))
            in
            Expect.all
                [ \_ -> eventsPage |> events (EventsPage.Poll (at (minutes 6))) |> failing |> App.shows [ "Block party" ]
                , \_ ->
                    eventsPage
                        |> App.typeNth 0 "cake" [ Selector.attribute (Attributes.placeholder "Search events...") ]
                        |> (\app -> List.foldl (EventsPage.SearchDebounceElapsed >> events) app (List.range 0 3))
                        |> failing
                        |> eventGone "rellm.test@ev-0"
                        |> App.hides [ "Block party" ]
                ]
                ()
    , test "the date chosen for later events is remembered" <|
        \_ ->
            eventsPage
                |> events (EventsPage.TabChanged EventsPage.EventsAfterDate)
                |> events (EventsPage.EndsAfterInputChanged "2026-12-01T00:00")
                |> events (EventsPage.EndsAfterDebounceElapsed 1)
                |> App.shared (Shared.UserPreferencesMsg (UserPreferences.SetEventsAfter (Just (at (World.days -40)))))
                |> events (EventsPage.TabChanged EventsPage.UpcomingEvents)
                |> events (EventsPage.TabChanged EventsPage.EventsAfterDate)
                |> App.sees [ Selector.attribute (Attributes.value "2026-12-06T08:00") ]
    , test "cards slide into another layout once they are measured" <|
        \_ ->
            eventsPage
                |> events (EventsPage.DisplayModeChanged EventsPage.Grid)
                |> Expect.all
                    [ modeIs "List"
                    , events (rects [ ( "rellm.test@ev-0", 0 ), ( "oak.test@gig-0", 0 ) ])
                        >> events EventsPage.ReadyToMeasureNew
                        >> events (rects [ ( "rellm.test@ev-0", 110 ), ( "oak.test@gig-0", 0 ) ])
                        >> modeIs "Grid"
                    , events (EventsPage.GotMeasuredRects (Encode.object [ ( "owner", Encode.string "events-page" ), ( "results", Encode.string "?" ) ])) >> modeIs "Grid"
                    , events (EventsPage.GotMeasuredRects (Encode.object [ ( "owner", Encode.string "someone else" ), ( "results", Encode.list identity [] ) ])) >> modeIs "List"
                    ]
    , test "an RSVP is made from the event's card" <|
        \_ ->
            let
                going : EventsPage.Msg
                going =
                    EventsPage.RsvpsMsg World.otherHost
                        "gig-0"
                        (Rsvps.GotUpsert True
                            (Ok
                                ( Nothing
                                , { defaultRsvp
                                    | id = "r1"
                                    , occasionId = "gig-0"
                                    , attendee = Just (Attendee.UserAttendee { defaultUserAttendee | userId = World.ada.id, username = Just "ada", realName = Just "Ada Example" })
                                    , numberOfGuests = 1
                                    , status = GOING
                                    , moderation = APPROVED
                                  }
                                )
                            )
                        )
            in
            eventsPage
                |> Expect.all
                    [ App.hides [ "1 RSVP" ]
                    , events going >> App.shows [ "1 RSVP" ]
                    , events (EventsPage.RsvpsMsg World.otherHost "nowhere" Rsvps.ToggleDetails) >> App.hides [ "1 RSVP" ]
                    ]
    ]
