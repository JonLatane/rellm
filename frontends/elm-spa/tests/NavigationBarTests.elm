module NavigationBarTests exposing (suite)

{-| What every page has around it: the bar at the top with its buttons, the Countabilibar below it, and the video that goes on in its
own little player.
-}

import Expect
import Html.Attributes as Attributes
import Json.Encode as Encode
import Proto.Rellm exposing (Author, defaultAuthor)
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.Countabilibar as Countabilibar
import Shared.VideoPlayerPanel as VideoPlayerPanel
import Support.App as App exposing (App)
import Support.Measured as Measured
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Around the page"
        [ describe "the Countabilibar" countabilibarTests
        , describe "the top bar" topBarTests
        , describe "an account's menu" accountMenuTests
        , describe "the little video player" videoTests
        ]



-- COUNTABILIBAR


count : Countabilibar.Msg -> App -> App
count =
    Shared.CountabilibarMsg >> App.shared


{-| This many posts each of Ada and Mona on the main server, and one of Mona's on the other.
-}
counted : Int -> Int -> App
counted adas monas =
    let
        by : { a | id : String, username : String } -> Int -> List ( Author, String )
        by { id, username } many =
            List.map (\n -> ( author id username, id ++ String.fromInt n )) (List.range 1 many)
    in
    App.quiet Ada
        |> count (Countabilibar.CountPosts World.mainHost (by World.ada adas ++ by World.mona monas))
        |> count (Countabilibar.CountPosts World.otherHost (by World.mona 1))
        -- Their own chips, from when theirs was the only server, have faded.
        |> count (Countabilibar.EntryRemoved "u:rellm.test|ada1")
        |> count (Countabilibar.EntryRemoved "u:rellm.test|mona1")


popover : App.Area
popover =
    App.within [ Selector.class "countabilibar-panel" ]


chips : List String -> App -> Expect.Expectation
chips names =
    App.look
        (Query.findAll [ Selector.class "countabilibar-entry" ]
            >> Expect.all (Query.count (Expect.equal (List.length names)) :: List.indexedMap (\n name -> Query.index n >> Query.has [ Selector.containing [ Selector.text name ] ]) names)
        )


slot : String -> List Selector
slot name =
    [ Selector.class "countabilibar-slot", Selector.containing [ Selector.text name ] ]


countabilibarTests : List Test
countabilibarTests =
    let
        uncheck : String -> App -> App
        uncheck name =
            App.simulate (Event.check False)
                (Query.find [ Selector.class "countabilibar-panel" ]
                    >> Query.find [ Selector.class "countabilibar-panel-row", Selector.containing [ Selector.text name ] ]
                    >> Query.find [ Selector.tag "input" ]
                )

        opened : App
        opened =
            counted 3 2 |> App.simulate Event.click (Query.findAll (slot "Rellm Test") >> Query.first >> Query.find [ Selector.tag "button" ])

        -- One more server overtakes the first.
        overtaken : App
        overtaken =
            counted 1 1 |> count (Countabilibar.CountPosts World.otherHost (List.map (\n -> ( author "sam1" "sam", "s" ++ String.fromInt n )) (List.range 1 5)))

        measured : List ( String, Float ) -> App -> App
        measured places =
            count (Countabilibar.GotMeasuredRects (Measured.at "countabilibar" (List.map (Tuple.mapSecond (\x -> ( x, 0 ))) places)))
    in
    [ test "a server's chip lists its people, most first, each linked to their profile" <|
        \_ ->
            opened
                |> Expect.all
                    [ popover.shows [ "ada", "3 posts", "mona", "2 posts" ]
                    , App.look (Query.find [ Selector.class "countabilibar-panel" ] >> Query.find [ Selector.class "countabilibar-info-button" ] >> Query.has [ Selector.attribute (Attributes.href "/server/https:rellm.test") ])
                    , App.look (Query.find [ Selector.class "countabilibar-panel" ] >> Query.findAll [ Selector.class "countabilibar-author-link" ] >> Query.first >> Query.has [ Selector.attribute (Attributes.href "/ada") ])
                    ]
    , test "going to one of them puts the list away" <|
        \_ ->
            opened
                |> App.simulate Event.click (Query.find [ Selector.class "countabilibar-panel" ] >> Query.findAll [ Selector.class "countabilibar-author-link" ] >> Query.first)
                |> App.lacks [ Selector.classes [ "countabilibar-panel", "is-open" ] ]
    , test "one person can be left out" <|
        \_ ->
            opened
                |> uncheck "mona"
                |> Expect.all
                    [ App.sees (slot "Rellm Test" ++ [ Selector.containing [ Selector.text "3 posts" ] ])
                    , App.sees [ Selector.class "countabilibar-panel-row", Selector.class "is-hidden", Selector.containing [ Selector.text "mona" ] ]
                    ]
    , test "a server that is left out keeps its people unchecked, for its own checkbox to bring back" <|
        \_ ->
            opened
                |> count (Countabilibar.HideHost World.mainHost)
                |> App.look
                    (Query.findAll [ Selector.class "countabilibar-panel-row" ]
                        >> Query.each (Query.has [ Selector.class "is-hidden", Selector.containing [ Selector.disabled True, Selector.attribute (Attributes.title "Hidden with its server – show the server first") ] ])
                    )
    , test "with one server only, the chips are its people" <|
        \_ ->
            App.quiet Ada
                |> count (Countabilibar.CountEvents World.mainHost [ ( author "mona1" "mona", "e1" ), ( author "mona1" "mona", "e2" ) ])
                |> count (Countabilibar.CountPosts World.mainHost [ ( author "ada1" "ada", "1" ), ( author "ada1" "ada", "2" ), ( author "mona1" "mona", "3" ) ])
                |> Expect.all [ chips [ "mona", "ada" ], App.sees (slot "mona" ++ [ Selector.containing [ Selector.text "1 post · 2 events" ] ]) ]
    , test "says what it counts, by kind" <|
        \_ ->
            App.quiet Ada
                |> count (Countabilibar.CountVideos "mastodon:toot.test" [ ( author "x" "x@toot.test", "1" ) ])
                |> count (Countabilibar.CountTracks "bluesky:api.bsky.app" [ ( author "x" "x", "1" ), ( author "x" "x", "2" ) ])
                |> count (Countabilibar.CountImages "nowhere.test" [ ( author "x" "x", "1" ) ])
                |> Expect.all
                    [ App.sees (slot "toot.test" ++ [ Selector.containing [ Selector.text "1 video" ], Selector.containing [ Selector.text "⇄ Mastodon" ] ])
                    , App.sees [ Selector.class "countabilibar-slot", Selector.containing [ Selector.text "2 tracks" ], Selector.containing [ Selector.text "⇄ Bluesky" ] ]
                    , App.sees (slot "nowhere.test" ++ [ Selector.containing [ Selector.text "1 image" ] ])
                    ]
    , test "one chip overtakes another only once both have been measured" <|
        \_ ->
            overtaken
                |> Expect.all
                    [ chips [ "Rellm Test", "Oak City" ]
                    , count (Countabilibar.GotMeasuredRects (Measured.at "someone else" [])) >> chips [ "Rellm Test", "Oak City" ]
                    , measured [ ( "s:rellm.test", 0 ), ( "s:oak.test", 200 ) ] >> chips [ "Oak City", "Rellm Test" ]
                    , count (Countabilibar.GotMeasuredRects (Encode.object [ ( "owner", Encode.string "countabilibar" ), ( "results", Encode.null ) ])) >> chips [ "Oak City", "Rellm Test" ]
                    ]
    , test "and slides there" <|
        \_ ->
            overtaken
                |> measured [ ( "s:rellm.test", 0 ), ( "s:oak.test", 200 ) ]
                |> count Countabilibar.ReadyToMeasureNew
                |> measured [ ( "s:rellm.test", 200 ), ( "s:oak.test", 0 ) ]
                |> Expect.all
                    [ App.look (Query.findAll [ Selector.class "flip-moving", Selector.containing [ Selector.class "countabilibar-slot" ] ] >> Query.count (Expect.equal 2))
                    , count (Countabilibar.MoveSettled "s:rellm.test")
                        >> App.look (Query.findAll [ Selector.class "flip-moving", Selector.containing [ Selector.class "countabilibar-slot" ] ] >> Query.count (Expect.equal 1))
                    ]
    ]


author : String -> String -> Author
author id username =
    { defaultAuthor | userId = id, username = Just username, realName = Just (String.toUpper username) }



-- TOP BAR


topBarTests : List Test
topBarTests =
    let
        appearance : String -> List Selector
        appearance name =
            [ Selector.attribute (Attributes.title ("Appearance: " ++ name ++ " (click to change)")) ]

        press : App -> App
        press =
            App.simulate Event.click (Query.find [ Selector.class "theme-toggle" ])

        home : App -> App
        home =
            App.simulate Event.click (Query.findAll [ Selector.class "nav-link-home" ] >> Query.first)

        collapsed : List Selector
        collapsed =
            [ Selector.class "nav-link-home", Selector.style "max-width" "64px" ]

        scroll : Float -> App -> App
        scroll left =
            App.simulate (Event.custom "scroll" (Encode.object [ ( "target", Encode.object [ ( "scrollLeft", Encode.float left ), ( "scrollWidth", Encode.float 900 ), ( "clientWidth", Encode.float 300 ) ] ) ]))
                (Query.find [ Selector.class "nav-links-scroll" ])
    in
    [ test "the appearance goes round auto, dark and light" <|
        \_ ->
            App.open Guest "/about"
                |> Expect.all
                    [ App.sees (appearance "Auto")
                    , \app -> List.foldl (\_ -> press) app (List.range 1 3) |> App.sees (appearance "Auto")
                    , \app ->
                        [ press app, press (press app) ]
                            |> List.map (\shown -> App.state shown |> Result.map (.theme >> .preference >> Shared.themePreferenceLabel))
                            |> List.sortBy (Result.withDefault "")
                            |> Expect.equal [ Ok "Dark", Ok "Light" ]
                    ]
    , test "the appearance chosen last time is kept" <|
        \_ ->
            let
                guest : App.Setup
                guest =
                    App.setup Guest
            in
            [ ( "light", "Light" ), ( "dark", "Dark" ), ( "sepia", "Auto" ) ]
                |> List.map (\( kept, shown ) -> \_ -> App.openWith { guest | stored = [ ( "themePreference", Encode.string kept ) ] } "/about" |> App.sees (appearance shown))
                |> (\checks -> Expect.all checks ())
    , test "on auto it follows the device" <|
        \_ ->
            App.open Guest "/about"
                |> Expect.all
                    [ App.shared (Shared.SystemPrefersDarkChanged True) >> App.state >> Result.map Shared.effectiveDarkMode >> Expect.equal (Ok True)
                    , App.shared (Shared.SystemPrefersDarkChanged False) >> App.state >> Result.map Shared.effectiveDarkMode >> Expect.equal (Ok False)
                    ]
    , test "the server's name makes room as the tabs are scrolled, until Home is pressed" <|
        \_ ->
            App.open Guest "/about"
                |> Expect.all
                    [ App.lacks collapsed
                    , scroll 3 >> App.lacks collapsed
                    , scroll 40 >> App.sees collapsed
                    , scroll 40 >> home >> App.lacks collapsed
                    , scroll 40 >> App.shared Shared.UncollapseHome >> App.lacks collapsed
                    ]
    , test "Home puts the Starred list away" <|
        \_ -> App.quiet Guest |> App.simulate Event.click (Query.find [ Selector.attribute (Attributes.title "Starred") ]) |> Expect.all [ starredIsOpen True, home >> starredIsOpen False ]
    ]


starredIsOpen : Bool -> App -> Expect.Expectation
starredIsOpen expected =
    App.state >> Result.map (.panels >> .starredPanel >> .showStarredPanel) >> Expect.equal (Ok expected)



-- AN ACCOUNT'S MENU


accountMenuTests : List Test
accountMenuTests =
    let
        adaId : String
        adaId =
            RellmAccounts.rellmAccountId (World.accountOf World.ada World.mainHost)

        menuOf : App -> App
        menuOf =
            App.shared (Shared.AccountsPanelMsg (AccountsPanel.AccountAvatarClicked (World.accountOf World.ada World.mainHost)))

        media : App -> App
        media =
            App.with (App.state >> Result.andThen (.accounts >> .accounts >> List.filter (RellmAccounts.rellmAccountId >> (==) adaId) >> List.head >> Result.fromMaybe "no account"))
                (Shared.MyMediaPanelOpenForAccount >> App.shared)

        focused : App -> Expect.Expectation
        focused =
            App.state >> Result.map (.accounts >> .focusedAccount >> (==) Nothing) >> Expect.equal (Ok True)

        contactMethods : App
        contactMethods =
            App.quiet Ada |> menuOf |> App.shared (Shared.AccountsPanelMsg AccountsPanel.ContactMethodsMenuToggled)
    in
    [ test "opens that account's media, and closes" <|
        \_ -> App.quiet Ada |> menuOf |> media |> Expect.all [ (App.within [ Selector.class "my-media-panel" ]).shows [ "ada" ], focused ]
    , test "switches an account on whose media is opened" <|
        \_ ->
            App.quiet Ada
                |> App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleAccountEnabled adaId))
                |> media
                |> App.state
                |> Result.map (\state -> RellmAccounts.enabledRellmAccountForServer state.accounts.accounts World.mainHost |> Maybe.map .username)
                |> Expect.equal (Ok (Just "ada"))
    , test "a number or an email is being saved" <|
        \_ ->
            contactMethods
                |> Expect.all
                    [ App.shared (Shared.AccountsPanelMsg AccountsPanel.ContactMethodPhoneEditClicked) >> App.shared Shared.ContactMethodPhoneSaveClicked >> App.sees [ Selector.text "Saving…" ]
                    , App.shared (Shared.AccountsPanelMsg AccountsPanel.ContactMethodEmailEditClicked) >> App.shared Shared.ContactMethodEmailSaveClicked >> App.sees [ Selector.text "Saving…" ]
                    , App.shared Shared.ContactMethodPhoneSaveClicked >> App.shared Shared.ContactMethodEmailSaveClicked >> App.lacks [ Selector.text "Saving…" ]
                    ]
    , test "a link to one of its profile's sections closes the panel" <|
        \_ ->
            App.quiet Ada
                |> App.shared (Shared.AccountsPanelMsg AccountsPanel.ToggleAccountsPanel)
                |> Expect.all
                    [ App.state >> Result.map (.accounts >> .showAccountsPanel) >> Expect.equal (Ok True)
                    , App.shared (Shared.ProfileSectionLinkClicked (World.accountOf World.ada World.mainHost) "sync-sources") >> App.state >> Result.map (.accounts >> .showAccountsPanel) >> Expect.equal (Ok False)
                    ]
    ]



-- THE LITTLE VIDEO PLAYER


videoTests : List Test
videoTests =
    let
        send : VideoPlayerPanel.Msg -> App -> App
        send =
            Shared.VideoPlayerPanelMsg >> App.shared

        film : VideoPlayerPanel.MiniVideo
        film =
            { src = "https://files.test/film.mp4"
            , poster = Nothing
            , title = Just "A film"
            , startAt = 12
            , resume = True
            , aspectRatio = 1.5
            , returnUrl = "https://rellm.test/post/p1"
            , mediaId = Nothing
            , host = World.mainHost
            , downloads = []
            , postUrl = Nothing
            }

        playing : App
        playing =
            App.quiet Guest |> send (VideoPlayerPanel.Requested film)

        player : List Selector
        player =
            [ Selector.class "video-player-panel" ]

        report : Bool -> Bool -> VideoPlayerPanel.Msg
        report isPlaying ended =
            VideoPlayerPanel.Reported { playing = isPlaying, positionMs = 20000, durationMs = 60000, ended = ended }

        viewer : List Selector
        viewer =
            [ Selector.classes [ "media-viewer-panel", "is-open" ], Selector.containing [ Selector.class "media-viewer-panel-media-stage" ] ]
    in
    [ test "takes a video over from where it was" <|
        \_ ->
            playing
                |> Expect.all
                    [ App.sees (player ++ [ Selector.containing [ Selector.attribute (Attributes.attribute "data-start-at" "12"), Selector.attribute (Attributes.attribute "data-resume" "") ] ])
                    , send (report True False) >> App.state >> Result.map (.panels >> .audioPlayerPanel >> .playing) >> Expect.equal (Ok True)
                    , send (report False False) >> App.state >> Result.map (.panels >> .audioPlayerPanel >> .playing) >> Expect.equal (Ok False)
                    ]
    , test "goes when it is closed" <|
        \_ -> playing |> send VideoPlayerPanel.CloseClicked |> App.lacks player
    , test "stays when it ends with nothing after it" <|
        \_ -> playing |> send (report False True) |> App.sees player
    , test "opens the queue" <|
        \_ -> playing |> send VideoPlayerPanel.QueueClicked |> App.state |> Result.map (.panels >> .audioPlayerPanel >> .expanded) |> Expect.equal (Ok True)
    , test "opens in the viewer and comes back" <|
        \_ ->
            playing
                |> send VideoPlayerPanel.EnlargeClicked
                |> Expect.all
                    [ App.sees viewer
                    , send VideoPlayerPanel.ShrinkClicked >> Expect.all [ App.lacks viewer, App.sees player ]
                    ]
    , test "has nothing to enlarge when nothing plays" <|
        \_ -> App.quiet Guest |> send VideoPlayerPanel.EnlargeClicked |> send VideoPlayerPanel.NoOp |> App.lacks player
    ]
