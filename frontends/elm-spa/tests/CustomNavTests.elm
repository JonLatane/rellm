module CustomNavTests exposing (suite)

import Expect
import Gen.Route as Route
import Proto.Rellm.NavigationTab exposing (NavigationTab(..))
import Test exposing (Test, describe, test)
import UI.CustomNav as CustomNav


suite : Test
suite =
    describe "UI.CustomNav target kinds"
        [ describe "subdomainTargetKinds (what a Rellm Subdomain's tab editor offers)"
            [ test "has no People, Market or Profile tab -- a one-user site has none of them" <|
                \_ ->
                    CustomNav.subdomainTargetKinds
                        |> List.filter (\kind -> List.member kind [ CustomNav.KindTab PEOPLETAB, CustomNav.KindTab MARKETTAB, CustomNav.KindProfile ])
                        |> Expect.equal []
            , test "keeps every other page and Custom Post" <|
                \_ ->
                    CustomNav.subdomainTargetKinds
                        |> List.sortBy CustomNav.targetKindText
                        |> Expect.equal
                            (List.sortBy CustomNav.targetKindText
                                [ CustomNav.KindTab EVENTSTAB
                                , CustomNav.KindTab POSTSTAB
                                , CustomNav.KindTab VIDEOTAB
                                , CustomNav.KindTab AUDIOTAB
                                , CustomNav.KindTab IMAGESTAB
                                , CustomNav.KindTab MEDIATAB
                                , CustomNav.KindTab ABOUTTAB
                                , CustomNav.KindPost
                                ]
                            )
            , test "is a subset of what a full server offers" <|
                \_ ->
                    CustomNav.subdomainTargetKinds
                        |> List.all (\kind -> List.member kind CustomNav.selectableTargetKinds)
                        |> Expect.equal True
            ]
        , describe "dynamicTabFor (a page the nav doesn't account for)"
            [ test "/audio on a server with no Audio tab gets an Audio tab, named after the address" <|
                \_ ->
                    CustomNav.dynamicTabFor (onlyTabs [ EVENTSTAB, POSTSTAB ]) Route.Audio
                        |> Maybe.map (\tab -> ( CustomNav.resolvedTitle tab, tab.path, tab.target ))
                        |> Expect.equal (Just ( "Audio", "audio", CustomNav.TargetTab AUDIOTAB ))
            , test "/videos is Videos and /video is Video, both the video page" <|
                \_ ->
                    ( CustomNav.dynamicTabFor [] Route.Videos |> Maybe.map CustomNav.resolvedTitle
                    , CustomNav.dynamicTabFor [] Route.Video |> Maybe.map CustomNav.resolvedTitle
                    )
                        |> Expect.equal ( Just "Videos", Just "Video" )
            , test "a tab that already leads to the page means no extra tab" <|
                \_ ->
                    CustomNav.dynamicTabFor (onlyTabs [ AUDIOTAB ]) Route.Audio |> Expect.equal Nothing
            , test "a custom path pointed at the same page counts as covering it, and so does /videos for the Video tab" <|
                \_ ->
                    ( CustomNav.dynamicTabFor [ { target = CustomNav.TargetTab AUDIOTAB, icon = CustomNav.EmojiIcon "x", title = Nothing, path = "music" } ] Route.Audio
                    , CustomNav.dynamicTabFor (onlyTabs [ VIDEOTAB ]) Route.Videos
                    )
                        |> Expect.equal ( Nothing, Nothing )
            , test "Home, posts and other routes that aren't nav pages get none" <|
                \_ ->
                    [ CustomNav.dynamicTabFor [] Route.Home_, CustomNav.dynamicTabFor [] Route.Messages ]
                        |> Expect.equal [ Nothing, Nothing ]
            ]
        , describe "smartTabTitle"
            [ test "capitalizes the last segment" <|
                \_ ->
                    List.map CustomNav.smartTabTitle [ "audio", "videos", "/images/", "a/b/market" ]
                        |> Expect.equal [ "Audio", "Videos", "Images", "Market" ]
            , test "turns hyphens and underscores into spaces" <|
                \_ ->
                    List.map CustomNav.smartTabTitle [ "live-music", "open_mic_night" ]
                        |> Expect.equal [ "Live Music", "Open Mic Night" ]
            , test "an empty address is Page" <|
                \_ -> CustomNav.smartTabTitle "" |> Expect.equal "Page"
            ]
        ]


onlyTabs : List NavigationTab -> List CustomNav.CustomTab
onlyTabs navTabs =
    navTabs
        |> List.map (\navTab -> { target = CustomNav.TargetTab navTab, icon = CustomNav.EmojiIcon "x", title = Nothing, path = CustomNav.defaultPathFor (CustomNav.TargetTab navTab) })
