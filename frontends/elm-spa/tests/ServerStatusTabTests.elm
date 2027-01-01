module ServerStatusTabTests exposing (suite)

import Components.Pages.ServerInformationPage.ServerStatusTab as ServerStatusTab
import Expect
import Proto.Rellm exposing (defaultServerFailure)
import Proto.Rellm.ServerFailureKind exposing (ServerFailureKind(..))
import Proto.Rellm.ServerFailureSource exposing (ServerFailureSource(..))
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
        ]
