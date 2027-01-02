module StarredPanelTests exposing (suite)

{-| Stars and saves as the reader meets them: marking a post wherever it is shown, and the Starred panel that lists what was marked.
-}

import Browser.Dom as Dom
import Components.Pages.PostPage as PostPage
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Http
import Json.Encode as Encode
import Pages.About
import Pages.Post.PostId_ as PostRoute
import Proto.Rellm exposing (FederatedPostStars, GetFederatedStarsResponse, Post, defaultFederatedPostStars, defaultGetFederatedStarsResponse, defaultPostStar)
import Proto.Rellm.PostContext exposing (PostContext(..))
import Protobuf.Types.Int64 as Int64
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts exposing (RellmAccount, rellmAccountId)
import Shared.Federation.MediaId as MediaId
import Shared.StarredPanel as StarredPanel exposing (Mark(..), MarkReply(..), Msg(..), Place(..), StarredTab(..), ViewChange(..))
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Stars and saves"
        [ describe "without an account" deviceTests
        , describe "with an account" accountTests
        , describe "on other networks" networkTests
        , describe "what other servers say" otherServerTests
        , describe "the panel" panelTests
        , describe "an account's lists" listTests
        ]


send : StarredPanel.Msg -> App -> App
send =
    Shared.StarredPanelMsg >> App.shared


ada : RellmAccount
ada =
    World.accountOf World.ada World.mainHost


hello : Post
hello =
    World.post "p1" World.mona "Hello"


second : Post
second =
    World.post "p2" World.mona "Second"


with : Viewer -> App
with viewer =
    onPage viewer hello


onPage : Viewer -> Post -> App
onPage viewer post =
    App.open viewer ("/post/" ++ post.id)
        |> App.page (Gen.Msg.Post__PostId_ (PostRoute.RellmPostMsg (PostPage.GotPost (World.account viewer World.mainHost |> Maybe.map rellmAccountId) (Ok ( Nothing, World.postsResponse [ post ] )))))


{-| The panel, opened. A page closes every panel with its first message, so it gets that one before.
-}
panelOpened : App -> App
panelOpened =
    App.page (Gen.Msg.About (Pages.About.fromShared Shared.NoOp)) >> send ToggleStarredPanel


panel : App.Area
panel =
    App.within [ Selector.class "starred-panel" ]


starred : Int -> App -> Expect.Expectation
starred count =
    App.sees [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.title ("Unstar (" ++ String.fromInt count ++ ")")) ] ]


notStarred : Int -> App -> Expect.Expectation
notStarred count =
    App.sees [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.title ("Star (" ++ String.fromInt count ++ ")")) ] ]


refusal : Bool -> Result { unsupported : Bool, text : String, accountsPanelMsg : Maybe a } b
refusal unsupported =
    Err { unsupported = unsupported, text = "not today", accountsPanelMsg = Nothing }


{-| The server's answer to starring (or saving) the post.
-}
answer : Mark -> Bool -> Place -> Result { unsupported : Bool, text : String, accountsPanelMsg : Maybe a } MarkReply -> App -> App
answer mark on place result =
    send (GotMarkReply { mark = mark, on = on, host = World.mainHost, post = hello, place = place } (result |> Result.map (Tuple.pair Nothing) |> Result.mapError (\failure -> { unsupported = failure.unsupported, text = failure.text, accountsPanelMsg = Nothing })))


{-| Where the panel's rows are, as the browser measures them.
-}
measured : List ( String, Float ) -> App -> App
measured rows =
    let
        row : ( String, Float ) -> Encode.Value
        row ( name, y ) =
            Encode.object [ ( "key", Encode.string name ), ( "x", Encode.float 0 ), ( "y", Encode.float y ), ( "width", Encode.float 300 ), ( "height", Encode.float 80 ) ]
    in
    send (GotMeasuredGroupRects (Encode.object [ ( "owner", Encode.string "starred-panel" ), ( "results", Encode.list row rows ) ]))


deviceTests : List Test
deviceTests =
    [ test "a star is this device's own, and counted once the server has it" <|
        \_ -> with Guest |> App.clickTitled "Star (2)" |> Expect.all [ starred 2, answer Star True OnThisDevice (Ok (PostReply { hello | unauthenticatedStarCount = Int64.fromInts 0 3 })) >> starred 3 ]
    , test "and can be taken off again" <|
        \_ -> with Guest |> App.clickTitled "Star (2)" |> send (MarkAnswered (key "p1") NoOp) |> App.clickTitled "Unstar (2)" |> notStarred 2
    , test "the server's count is taken over" <|
        \_ -> with Guest |> App.clickTitled "Star (2)" |> answer Star True OnThisDevice (Ok (PostReply { hello | unauthenticatedStarCount = Int64.fromInts 0 9 })) |> starred 9
    , test "a star that was refused comes off" <|
        \_ -> with Guest |> send (ToggleStar World.mainHost second) |> App.clickTitled "Star (2)" |> answer Star True OnThisDevice (refusal False) |> Expect.all [ notStarred 2, App.sees [ Selector.text "Couldn't star: not today" ] ]
    , test "there is nowhere to save to" <|
        \_ -> with Guest |> App.lacks [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.title "Save") ] ]
    ]


{-| An account's list, read from its server.
-}
listed : String -> RellmAccount -> String -> Bool -> List Post -> App -> App
listed name account host more posts =
    send
        (GotServerStars name
            (rellmAccountId account)
            (Ok ( Nothing, { posts = List.map (\post -> { host = host, id = post.id ++ "@" ++ host, post = post, loaded = True }) posts, more = more, olderMedia = [] } ))
        )


saved : App -> Expect.Expectation
saved =
    App.sees [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.title "Unsave") ] ]


notSaved : App -> Expect.Expectation
notSaved =
    App.sees [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.title "Save") ] ]


accountTests : List Test
accountTests =
    [ test "a post is starred on its own server" <|
        \_ ->
            with Ada
                |> App.clickTitled "Star (2)"
                |> Expect.all
                    [ starred 3
                    , answer Star True (OnItsServer ada) (Ok (PostReply { hello | currentUserStarredAt = Just (World.timestamp 0), authenticatedStarCount = Int64.fromInts 0 5 })) >> starred 7
                    ]
    , test "a post is saved on its own server, and that isn't counted" <|
        \_ -> with Ada |> App.clickTitled "Save" |> Expect.all [ saved, notStarred 2, answer Save True (OnItsServer ada) (refusal False) >> notSaved ]
    , test "a mark that was refused is put back" <|
        \_ ->
            onPage Ada { hello | currentUserStarredAt = Just (World.timestamp 0), authenticatedStarCount = Int64.fromInts 0 1 }
                |> listed World.mainHost ada World.mainHost False [ second ]
                |> App.clickTitled "Unstar (3)"
                |> Expect.all
                    [ notStarred 2
                    , answer Star False (OnItsServer ada) (refusal False) >> Expect.all [ starred 3, App.sees [ Selector.text "Couldn't unstar: not today" ] ]
                    ]
    , test "a server that can't keep saves says so" <|
        \_ -> with Ada |> App.clickTitled "Save" |> answer Save True (OnItsServer ada) (refusal True) |> send (ClearServerStarError 99) |> App.lacks [ Selector.text "Couldn't save: not today" ]
    , test "an old server's anonymous star is remembered on this device" <|
        \_ -> with Ada |> App.clickTitled "Star (2)" |> answer Star True (OnItsServer ada) (Ok (PostReply { hello | unauthenticatedStarCount = Int64.fromInts 0 3 })) |> starred 3
    , test "an answer to an account that was switched off says nothing any more" <|
        \_ -> with Ada |> answer Star True (OnItsServer (World.accountOf World.mona World.mainHost)) (Ok (PostReply { hello | currentUserStarredAt = Just (World.timestamp 0) })) |> notStarred 2
    ]


networkTests : List Test
networkTests =
    let
        setup : App.Setup
        setup =
            App.setup Ada

        connected : App
        connected =
            App.openWith { setup | stored = World.networks } "/about"
                |> listed World.mainHost ada World.mainHost False [ hello ]
                |> network "mastodon:masto.test"
                |> network "saved|mastodon:masto.test"

        network : String -> App -> App
        network name =
            send (GotServerStars name "masto.test/ada" (Ok ( Nothing, { posts = [], more = False, olderMedia = [] } )))

        toot : Post
        toot =
            let
                post : Post
                post =
                    World.post "77" World.mona "A toot"
            in
            { post | link = Just "https://masto.test/@mona/77" }

        host : String
        host =
            "mastodon:masto.test"
    in
    [ test "a toot is starred on its own network and listed there" <|
        \_ -> connected |> send (ToggleStar host toot) |> panelOpened |> Expect.all [ panel.shows [ "masto.test" ], panel.sees [ Selector.attribute (Attributes.href "/post/77@mastodon:masto.test") ] ]
    , test "one that couldn't be is taken off the list, with why" <|
        \_ ->
            connected
                |> send (ToggleStar host toot)
                |> send (ServerStarFailed host "mastodon:masto.test" True 1 toot "Couldn't favourite on Mastodon: network error." Nothing)
                |> panelOpened
                |> App.sees [ Selector.text "Couldn't favourite on Mastodon: network error." ]
    , describe "why one couldn't be"
        (List.map
            (\( name, error, reason ) -> test name <| \_ -> StarredPanel.pushFailureText "like on Bluesky" error |> Expect.equal ("Couldn't like on Bluesky: " ++ reason))
            [ ( "401", Http.BadStatus 401, "the account needs to be reconnected." )
            , ( "403", Http.BadStatus 403, "the account needs to be reconnected." )
            , ( "404", Http.BadStatus 404, "the post wasn't found." )
            , ( "429", Http.BadStatus 429, "rate limited -- try again in a bit." )
            , ( "another status", Http.BadStatus 500, "the server returned an error (500)." )
            , ( "an answer that makes no sense", Http.BadBody "", "the account's server couldn't find or fetch this post." )
            , ( "no answer", Http.Timeout, "the server took too long to respond." )
            , ( "no connection", Http.NetworkError, "network error." )
            , ( "no address", Http.BadUrl "", "bad address." )
            ]
        )
    , test "a saved one is listed as saved" <|
        \_ -> connected |> send (ToggleSave host toot) |> panelOpened |> panel.shows [ "Saved" ]
    ]


otherServerTests : List Test
otherServerTests =
    let
        stars : Int -> Bool -> FederatedPostStars
        stars count mine =
            { defaultFederatedPostStars
                | postId = "p1@rellm.test"
                , starCount = Int64.fromInts 0 count
                , currentUserStarredAt =
                    if mine then
                        Just (World.timestamp 0)

                    else
                        Nothing
            }

        said : Result { unsupported : Bool, text : String, accountsPanelMsg : Maybe a } GetFederatedStarsResponse -> App -> App
        said result =
            send FetchOtherServers
                >> send (GotOtherServerStars World.otherHost "ada1" [ "p1@rellm.test" ] (result |> Result.map (Tuple.pair Nothing) |> Result.mapError (\failure -> { unsupported = failure.unsupported, text = failure.text, accountsPanelMsg = Nothing })))

        people : List String -> Bool -> GetFederatedStarsResponse
        people names more =
            { defaultGetFederatedStarsResponse
                | starredBy = List.map (\name -> { defaultPostStar | user = Just (World.author (World.user (name ++ "1") name)) }) names
                , hasNextPage = more
            }

        opened : App
        opened =
            onPage Ada { hello | authenticatedStarCount = Int64.fromInts 0 2 } |> App.clickIn [ Selector.tag "main" ] [ Selector.class "starred-by-toggle" ]

        by : Int -> Result { unsupported : Bool, text : String, accountsPanelMsg : Maybe Never } GetFederatedStarsResponse -> App -> App
        by from result =
            send (GotStarredBy "p1@rellm.test" World.mainHost "ada1" from (result |> Result.map (Tuple.pair Nothing) |> Result.mapError (\failure -> { unsupported = failure.unsupported, text = failure.text, accountsPanelMsg = Nothing })))
    in
    [ test "is added to the post's own count" <|
        \_ -> with Ada |> said (Ok { defaultGetFederatedStarsResponse | stars = [ stars 4 False ] }) |> notStarred 6
    , test "a star given there is the reader's star here" <|
        \_ -> with Ada |> said (Ok { defaultGetFederatedStarsResponse | stars = [ stars 4 True ] }) |> starred 6
    , test "a server that knows nothing of stars is passed over" <|
        \_ -> with Ada |> said (refusal True) |> notStarred 2
    , test "who starred a post is listed, server by server" <|
        \_ ->
            opened
                |> Expect.all
                    [ App.shows [ "Starred by", "Loading…" ]
                    , by 0 (Ok (people [ "bob", "cy" ] True))
                        >> Expect.all
                            [ App.shows [ "bob", "cy", "More" ]
                            , App.clickText "More" >> by 1 (Ok (people [ "dee" ] False)) >> App.shows [ "bob", "dee" ]
                            ]
                    , by 0 (refusal False) >> App.shows [ "Couldn't load. Try Again" ]
                    , App.clickIn [ Selector.tag "main" ] [ Selector.class "starred-by-toggle" ] >> App.hides [ "Loading…" ]
                    ]
    , test "someone whose profile is hidden isn't named" <|
        \_ ->
            opened
                |> by 0 (Ok (people [] False))
                |> send (GotStarredBy "p1@rellm.test" World.otherHost "ada1" 0 (Ok ( Nothing, people [] False )))
                |> App.shows [ "Nobody whose profile you can see." ]
    ]


key : String -> String
key id =
    id ++ "@" ++ World.mainHost


panelTests : List Test
panelTests =
    let
        two : App
        two =
            App.open Guest "/about" |> send (ToggleStar World.mainHost second) |> send (ToggleStar World.mainHost hello) |> panelOpened

        first : String -> App -> Expect.Expectation
        first name =
            App.sees
                [ Selector.class "starred-post-row"
                , Selector.containing [ Selector.attribute (Attributes.title "Move up"), Selector.disabled True ]
                , Selector.containing [ Selector.attribute (Attributes.title "Move down"), Selector.disabled False ]
                , Selector.containing [ Selector.text name ]
                ]

        restored : List String -> App
        restored ids =
            App.open Guest "/about" |> send (StarredPostsBroadcastReceived (Encode.list Encode.string ids)) |> panelOpened

        picnicRead : App -> App
        picnicRead =
            send (GotStarredEvents World.mainHost [ "ev-0" ] (Ok ( Nothing, World.eventsResponse [ World.event "ev" World.mona "Picnic" [ World.hours 20 ] ] )))

        occasionPost : Post
        occasionPost =
            let
                post : Post
                post =
                    World.post "ev-0" World.mona "Picnic"
            in
            { post | context = OCCASION }
    in
    [ test "lists what was starred, newest first" <|
        \_ -> two |> Expect.all [ panel.sees [ Selector.class "is-open" ], panel.shows [ "Hello", "Second" ], first "Hello" ]
    , test "closes" <|
        \_ -> two |> send CloseStarredPanel |> panel.sees [ Selector.class "is-closed" ]
    , test "its order is the reader's" <|
        \_ -> two |> send (MoveStarDownClicked (key "p1")) |> send (GotPreMoveStarPositions (key "p1") (key "p2") 1 (Err (Dom.NotFound "x"))) |> first "Second"
    , test "its order changes when the rows could be measured too" <|
        \_ -> two |> send (GotPreMoveStarPositions (key "p1") (key "p2") 1 (Ok ( World.element 0, World.element 100 ))) |> send (MoveSettled (key "p1")) |> first "Second"
    , test "a post that is unstarred there leaves the list" <|
        \_ ->
            two
                |> panel.click [ Selector.attribute (Attributes.title "Unstar (2)") ]
                |> send (FinishUnstar (key "p1"))
                |> Expect.all [ panel.hides [ "Hello" ], panel.shows [ "Second" ] ]
    , test "stars from an earlier visit are read again" <|
        \_ ->
            restored [ key "p1", key "p2" ]
                |> Expect.all
                    [ panel.shows [ "Loading…" ]
                    , send (GotStarredPost (key "p1") (Ok ( Nothing, World.postsResponse [ hello ] ))) >> panel.shows [ "Hello", "Loading…" ]
                    ]
    , test "one that can't be read any more can only be removed" <|
        \_ ->
            restored [ key "p1", key "p2" ]
                |> send (GotStarredPost (key "p1") (Err (World.refused "post_not_found")))
                |> Expect.all
                    [ panel.shows [ "Couldn't load Post p1@rellm.test. Maybe it doesn't exist, or maybe you need to be logged in?" ]
                    , send (RemoveFailedPost Star (key "p1")) >> send (FinishUnstar (key "p1")) >> panel.hides [ "Couldn't load Post" ]
                    ]
    , test "one on a server that isn't connected says so" <|
        \_ -> restored [ "p1@elsewhere.test" ] |> panel.shows [ "That post's server isn't reachable right now." ]
    , test "one on a server that is switched off offers to switch it on" <|
        \_ ->
            App.open Guest "/about"
                |> App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleServerEnabled World.otherHost))
                |> send (StarredPostsBroadcastReceived (Encode.list Encode.string [ "p1@oak.test" ]))
                |> panelOpened
                |> Expect.all
                    [ panel.shows [ "Enable" ]
                    , panel.click [ Selector.attribute (Attributes.title "Enable oak.test") ] >> panel.hides [ "Enable" ]
                    ]
    , test "an event is shown as the date that was starred" <|
        \_ ->
            restored [ key "ev-0" ]
                |> send (GotStarredPost (key "ev-0") (Ok ( Nothing, World.postsResponse [ occasionPost ] )))
                |> Expect.all
                    [ panel.shows [ "Loading…" ]
                    , send (GotStarredEvents World.mainHost [ "ev-0" ] (Err (World.refused "x"))) >> panel.shows [ "Couldn't load Event for Post ev-0@rellm.test." ]
                    , picnicRead >> panel.shows [ "Picnic" ]
                    ]
    , test "events and posts can be sorted apart" <|
        \_ ->
            App.open Guest "/about"
                |> send (ToggleStar World.mainHost occasionPost)
                |> send (ToggleStar World.mainHost hello)
                |> picnicRead
                |> panelOpened
                |> panel.click [ Selector.attribute (Attributes.title "Organize") ]
                |> measured [ ( key "p1", 0 ), ( key "ev-0", 100 ) ]
                |> send ReadyToMeasureNewGroupPositions
                |> measured [ ( key "ev-0", 0 ), ( key "p1", 100 ) ]
                |> first "Picnic"
    , test "a media item is shown by its name and kind" <|
        \_ ->
            App.open Ada "/about"
                |> listed World.mainHost ada World.mainHost False []
                |> send (ToggleStar World.mainHost (MediaId.asPost (World.media "m1" World.mona "image/png")))
                |> panelOpened
                |> panel.shows [ "Image", "File m1" ]
    ]


listTests : List Test
listTests =
    let
        loaded : App
        loaded =
            App.open Ada "/about"
                |> listed World.mainHost ada World.mainHost False [ hello ]
                |> listed World.otherHost (World.accountOf World.ada World.otherHost) World.otherHost True [ World.post "o1" World.mona "From the oaks" ]
                |> listed "saved|rellm.test" ada World.mainHost False [ second ]
                |> panelOpened

        row : String -> List Selector.Selector
        row name =
            [ Selector.class "flip-animated-item", Selector.containing [ Selector.text name ] ]

        switched : App
        switched =
            loaded |> panel.clickText "Saved" |> send (EnterTabItems (SwitchTab SavedTab)) |> send (TabLeaveFinished (SwitchTab SavedTab)) |> measured [] |> send ReadyToMeasureNewGroupPositions |> measured []
    in
    [ test "have a section each, and say how many there are at least" <|
        \_ -> loaded |> panel.shows [ "Server", "2+", "Saved", "oak.test", "Hello", "From the oaks" ]
    , test "what was saved is on a tab of its own" <|
        \_ ->
            switched
                |> Expect.all
                    [ panel.sees [ Selector.class "starred-panel-tab", Selector.class "active", Selector.containing [ Selector.text "Saved" ] ]
                    , panel.sees (Selector.class "flip-collapsed" :: row "Hello")
                    ]
    , test "a section folds away" <|
        \_ -> loaded |> send (ToggleServerGroupCollapsed World.mainHost) |> panel.sees (Selector.class "flip-collapsed" :: row "Hello")
    , test "one that couldn't be read says so" <|
        \_ ->
            App.open Ada "/about"
                |> listed World.otherHost (World.accountOf World.ada World.otherHost) World.otherHost False [ World.post "o1" World.mona "From the oaks" ]
                |> send (GotServerStars World.mainHost (rellmAccountId ada) (refusal False))
                |> panelOpened
                |> panel.shows [ "From the oaks" ]
    , test "only what is the account's is listed" <|
        \_ ->
            App.open Ada "/about"
                |> listed World.mainHost (World.accountOf World.mona World.mainHost) World.mainHost False [ hello ]
                |> panelOpened
                |> App.hides [ "Hello" ]
    , test "the nav button counts them" <|
        \_ -> loaded |> App.sees [ Selector.class "starred-menu", Selector.containing [ Selector.text "2+" ] ]
    ]
