module AppPagesTests exposing (suite)

{-| Every page opens, for a guest, someone signed in and an admin, under its own title and with the navigation around it; and what
`Main` itself does when the address changes.
-}

import Expect
import Support.App as App
import Support.World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (class, containing, text)


pages : List ( String, String )
pages =
    [ ( "/", "Rellm Test" )
    , ( "/about", "About | Rellm Test" )
    , ( "/posts", "Posts | Rellm Test" )
    , ( "/events", "Events | Rellm Test" )
    , ( "/people", "People | Rellm Test" )
    , ( "/market", "Market | Rellm Test" )
    , ( "/market/fulfillment", "Rellm Hosting Fulfillment | Rellm Test" )
    , ( "/market/product/1", "Market | Rellm Test" )
    , ( "/media", "Media | Rellm Test" )
    , ( "/video", "Video | Rellm Test" )
    , ( "/videos", "Video | Rellm Test" )
    , ( "/audio", "Audio | Rellm Test" )
    , ( "/images", "Images | Rellm Test" )
    , ( "/messages", "Messages | Rellm Test" )
    , ( "/sessions", "Sessions | Rellm Test" )
    , ( "/post/p1", "Post p1 | Rellm Test" )
    , ( "/post/p1@oak.test", "Post p1 | Rellm Test" )
    , ( "/post/did:plc:abc~rk@bluesky", "Post | Rellm Test" )
    , ( "/post/12@mastodon:masto.test", "Post | Rellm Test" )
    , ( "/event/e1", "Event e1 | Rellm Test" )
    , ( "/server/https:oak.test", "Oak City | Rellm Test" )
    , ( "/server/nonsense", "nonsense | Rellm Test" )
    , ( "/user/ada1", "User ada1 | Rellm Test" )
    , ( "/ada", "ada | Rellm Test" )
    , ( "/mona@oak.test", "mona | Rellm Test" )
    , ( "/~p1", "Loading… | Rellm Test" )
    , ( "/al.bsky.social@bluesky", "Profile | Rellm Test" )
    , ( "/al@mastodon:masto.test", "Profile | Rellm Test" )
    , ( "/auth/to/key@oak.test", "Sign in | Rellm Test" )
    , ( "/auth/from/abc.def", "Sign in | Rellm Test" )
    , ( "/auth/app/abc", "Sign in | Rellm Test" )
    ]


suite : Test
suite =
    describe "The app's pages"
        [ describe "open under their own title" <|
            List.concatMap
                (\( path, title ) ->
                    List.map
                        (\( name, viewer ) ->
                            test (path ++ " for " ++ name) <|
                                \_ -> App.open viewer path |> App.title |> Expect.equal (Ok title)
                        )
                        [ ( "a guest", Guest ), ( "a member", Ada ), ( "an admin", Admin ) ]
                )
                pages
        , describe "the navigation around them"
            [ test "marks the tab of the page that is open" <|
                \_ ->
                    App.open Guest "/posts"
                        |> Result.map (App.html >> Query.find [ class "nav-tabs" ] >> Query.find [ class "nav-link", class "background-color-nav" ] >> Query.has [ text "Posts" ])
                        |> Result.withDefault (Expect.fail "no page")
            , test "a guest gets no Create button" <|
                \_ -> App.open Guest "/posts" |> App.sees [ class "create-new-button", class "hidden" ]
            , test "someone who may post does" <|
                \_ -> App.open Ada "/posts" |> App.lacks [ class "create-new-button", class "hidden" ]
            , test "an address nothing answers to says so" <|
                \_ -> App.open Guest "/no/such/page/at/all" |> App.title |> Expect.equal (Ok "Page not found.")
            , test "a page that lacks a server the address names still says which" <|
                \_ -> App.open Guest "/server/nonsense" |> App.sees [ containing [ text "nonsense" ] ]
            ]
        ]
