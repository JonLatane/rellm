module BreadcrumbsTests exposing (suite)

{-| The trail under the navigation: where the post on screen is, and a look at any step of the way.
-}

import Expect
import Proto.Rellm exposing (Post)
import Shared
import Shared.Breadcrumbs as Breadcrumbs exposing (BreadcrumbRoot(..), Msg(..))
import Support.App as App exposing (App, Area)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector exposing (class)


suite : Test
suite =
    describe "Breadcrumbs"
        [ test "a reply's trail names the post and who answered whom" <|
            \_ -> deep World.mainHost |> trail.shows [ "Picnic", "mona", "boss" ]
        , test "on another server it starts with that server" <|
            \_ -> deep World.otherHost |> trail.shows [ "Oak City", "Picnic" ]
        , test "a post of the site itself has no trail" <|
            \_ -> at (FromPost picnic) World.mainHost [] |> App.lacks [ class "breadcrumbs-bar" ]
        , test "a person's own page names them, by their real name if they gave one" <|
            \_ ->
                Expect.all
                    [ \_ -> at (FromUser World.ada) World.mainHost [] |> trail.shows [ "Ada Example" ]
                    , \_ -> at (FromUser { ada | realName = "" }) World.mainHost [] |> trail.shows [ "ada" ]
                    ]
                    ()
        , test "a server's page names it only when it isn't the site's own" <|
            \_ ->
                Expect.all
                    [ \_ -> at (FromServerHost World.otherHost) "" [] |> trail.shows [ "Oak City" ]
                    , \_ -> at (FromServerHost World.mainHost) "" [] |> App.lacks [ class "breadcrumbs-bar" ]
                    ]
                    ()
        , test "one step opens what was written there, and puts it away again" <|
            \_ ->
                deep World.mainHost
                    |> trail.clickText "mona"
                    |> Expect.all
                        [ preview.sees [ class "is-open" ]
                        , content "I'll bring cake"
                        , preview.lacks [ class "breadcrumb-reply-card-title" ]
                        , trail.clickText "mona" >> preview.lacks [ class "breadcrumb-reply-card" ]
                        , trail.clickText "Picnic" >> Expect.all [ preview.sees [ class "breadcrumb-reply-card-title", Selector.containing [ Selector.text "Picnic" ] ], content "By the lake" ]
                        ]
        , test "the server's step tells about it, with a link to its page" <|
            \_ ->
                deep World.otherHost
                    |> trail.clickText "Oak City"
                    |> Expect.all
                        [ content ("All about " ++ World.otherHost)
                        , preview.sees [ class "info-button" ]
                        , preview.click [ class "info-button" ] >> preview.lacks [ class "is-open" ]
                        , trail.clickText "Oak City" >> preview.lacks [ class "is-open" ]
                        ]
        , test "leaving clears it" <|
            \_ -> deep World.otherHost |> send Clear |> App.lacks [ class "breadcrumbs-bar" ]
        ]


ada : Proto.Rellm.User
ada =
    World.ada


trail : Area
trail =
    App.within [ class "breadcrumbs-bar" ]


preview : Area
preview =
    App.within [ class "breadcrumb-reply-panel" ]


content : String -> App -> Expect.Expectation
content =
    App.readsIn [ class "breadcrumb-reply-panel" ]


send : Breadcrumbs.Msg -> App -> App
send =
    Shared.BreadcrumbsMsg >> App.shared


at : BreadcrumbRoot -> String -> List Post -> App
at root host replies =
    App.open Guest "/sessions" |> send (SetRoot root host replies)


picnic : Post
picnic =
    let
        post : Post
        post =
            World.post "p1" World.ada "Picnic"
    in
    { post | content = Just "By the lake" }


deep : String -> App
deep host =
    let
        reply : String -> Proto.Rellm.User -> String -> Post
        reply id author text =
            let
                post : Post
                post =
                    World.post id author ""
            in
            { post | title = Nothing, content = Just text }
    in
    at (FromPost picnic) host [ reply "r1" World.mona "I'll bring cake", reply "r2" World.admin "No cake" ]
