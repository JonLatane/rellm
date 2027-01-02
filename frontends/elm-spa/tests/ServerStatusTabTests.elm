module ServerStatusTabTests exposing (suite)

import Components.Pages.ServerInformationPage as ServerInformationPage
import Components.Pages.ServerInformationPage.ServerStatusTab as ServerStatusTab exposing (Msg(..))
import Expect
import Gen.Msg
import Grpc
import Proto.Rellm exposing (ServerFailure, defaultServerFailure)
import Proto.Rellm.ServerFailureKind exposing (ServerFailureKind(..))
import Proto.Rellm.ServerFailureSource exposing (ServerFailureSource(..))
import Protobuf.Types.Int64 as Int64
import Support.App as App exposing (App)
import Support.ServerEditor as ServerEditor
import Support.World as World
import Test exposing (Test, describe, test)


{-| The same cases as the native apps' `ServerFailuresTests`.
-}
suite : Test
suite =
    describe "ServerStatusTab"
        [ test "a failure is titled by where it came from" <|
            \_ ->
                [ ( SERVERFAILURERPC, "GetPosts" )
                , ( SERVERFAILUREWEB, "GET /posts" )
                , ( SERVERFAILUREBACKGROUNDJOB, "sync_sources" )
                , ( SERVERFAILURESERVERTASK, "" )
                , ( SERVERFAILURESOURCEUNKNOWN, "" )
                ]
                    |> List.map (\( source, component ) -> ServerStatusTab.failureTitle { defaultServerFailure | source = source, component = component })
                    |> Expect.equal [ "API: GetPosts", "Website: GET /posts", "Background Job: sync_sources", "Server Task", "Server" ]
        , test "panics are told from errors" <|
            \_ ->
                List.map ServerStatusTab.kindLabel [ SERVERFAILUREPANIC, SERVERFAILUREERROR ]
                    |> Expect.equal [ "Panic", "Error" ]
        , test "how often" <|
            \_ ->
                List.map ServerStatusTab.occurrencesLabel [ 1, 2 ]
                    |> Expect.equal [ "Once", "2 times" ]
        , describe "on the page" pageTests
        ]


pageTests : List Test
pageTests =
    let
        send : Msg -> App -> App
        send =
            ServerInformationPage.ServerStatusTabMsg >> Gen.Msg.About >> App.page

        asked : App
        asked =
            ServerEditor.admin ServerEditor.configured "status" |> send Activated

        answered : List ServerFailure -> App -> App
        answered failures =
            send (GotFailures ( World.mainHost, World.admin.id ) (Ok ( Nothing, { failures = failures, hasMore = List.length failures > 1 } )))

        panic : ServerFailure
        panic =
            { defaultServerFailure
                | kind = SERVERFAILUREPANIC
                , source = SERVERFAILURERPC
                , component = "GetPosts"
                , message = "index out of bounds"
                , location = "src/posts.rs:12"
                , occurrences = Int64.fromInts 0 3
                , firstAt = Just (World.timestamp (World.days -2))
                , lastAt = Just (World.timestamp (World.hours -1))
                , serverVersion = "1.2.3"
            }

        once : ServerFailure
        once =
            { panic | kind = SERVERFAILUREERROR, component = "GetEvents", occurrences = Int64.fromInts 0 1 }
    in
    [ test "says it is asking" <|
        \_ -> asked |> App.shows [ "Loading…" ]
    , test "lists what went wrong, how often and where" <|
        \_ -> asked |> answered [ panic, once ] |> App.shows [ "Panic", "API: GetPosts", "index out of bounds", "3 times", "First: ", "Last: ", "src/posts.rs:12", "v1.2.3", "API: GetEvents", "Once", "Only the latest 2 are shown.", "Refresh" ]
    , test "one that happened once has no first time" <|
        \_ -> asked |> answered [ once ] |> Expect.all [ App.shows [ "Once", "Last: " ], App.hides [ "First: ", "Only the latest" ] ]
    , test "a server that is fine" <|
        \_ -> asked |> answered [] |> App.shows [ "No panics or errors." ]
    , test "an answer about another server is dropped" <|
        \_ -> asked |> send (GotFailures ( World.otherHost, World.admin.id ) (Ok ( Nothing, { failures = [ panic ], hasMore = False } ))) |> Expect.all [ App.hides [ "index out of bounds" ], App.shows [ "Loading…" ] ]
    , test "a refusal says why, and keeps what is there when asked again" <|
        \_ ->
            asked
                |> answered [ panic ]
                |> App.clickText "Refresh"
                |> send (GotFailures ( World.mainHost, World.admin.id ) (Err (World.refused "not today")))
                |> App.shows [ "not today", "index out of bounds" ]
    , test "a server that is too old for this" <|
        \_ ->
            asked
                |> send (GotFailures ( World.mainHost, World.admin.id ) (Err (World.refusedAs Grpc.Unimplemented "")))
                |> App.shows [ "This server doesn't record its failures yet -- it may need to be updated." ]
    ]
