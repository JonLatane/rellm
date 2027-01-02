module UploadsTests exposing (suite)

{-| Files on their way to a server's media, as the My Media panel tells of them. (What is sent when is `UploadChunksTests`'.)
-}

import Expect
import Grpc
import Http
import Json.Encode as Encode
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.MyMediaPanel as MyMediaPanel
import Shared.Uploads as Uploads exposing (Msg(..))
import Shared.Uploads.Chunks as Chunks
import Support.App as App exposing (App)
import Support.Fake as Fake
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


mb : Int
mb =
    1024 * 1024


send : Msg -> App -> App
send =
    Shared.UploadsMsg >> App.shared


panel : App.Area
panel =
    App.within [ Selector.class "my-media-panel" ]


opened : String -> App -> App
opened host =
    App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.Open Nothing host))


{-| Ada's My Media with these files just added.
-}
adding : List ( String, Int ) -> App
adding files =
    App.quiet Ada |> opened World.mainHost |> App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.FilesAdded (picked files)))


add : String -> List ( String, Int ) -> App -> App
add host files =
    send (Add { host = host, userId = World.ada.id, chooser = Nothing } (picked files))


picked : List ( String, Int ) -> List Uploads.Picked
picked =
    List.map (\( name, size ) -> { file = Fake.file { name = name, size = size }, raw = Encode.null })


{-| Hands the running attempt something: attempts are numbered, and only the running one's answer counts.
-}
running : (Int -> Msg) -> App -> App
running message =
    App.with (App.state >> Result.andThen (.panels >> .uploads >> .current >> Result.fromMaybe "nothing is being uploaded"))
        (\current -> send (message current.attempt))


allowed : App -> App
allowed =
    running (\attempt -> GotCredentials attempt (Ok ( Nothing, ( RellmServers.rellmServerFrom (World.connection World.mainHost) True (World.configuration World.mainHost), "token" ) )))


answered : Int -> String -> App -> App
answered status body =
    running (\attempt -> GotAnswer attempt (Chunks.Answered status body))


sent : Int -> Int -> Msg
sent done size =
    Progressed (Http.Sending { sent = done, size = size })


meters : Int -> App -> Expect.Expectation
meters expected =
    App.look (Query.findAll [ Selector.class "my-media-panel-upload-progress" ] >> Query.count (Expect.equal expected))


suite : Test
suite =
    describe "Uploads"
        [ test "a file's progress is shown" <|
            \_ ->
                adding [ ( "cat.png", 4 * mb ) ]
                    |> Expect.all
                        [ Expect.all [ panel.shows [ "Uploading cat.png… 0%", "Cancel" ], meters 1 ]
                        , allowed >> send (sent 1 4) >> panel.shows [ "Uploading cat.png… 25%" ]
                        , allowed >> send (sent 0 0) >> panel.shows [ "Uploading cat.png… 0%" ]
                        , allowed >> send (sent 1 4) >> send (Progressed (Http.Receiving { received = 1, size = Nothing })) >> panel.shows [ "Uploading cat.png… 25%" ]
                        ]
        , test "nothing chosen is nothing uploaded" <|
            \_ -> adding [] |> Expect.all [ panel.hides [ "Uploading" ], send (sent 1 2) >> panel.hides [ "Uploading" ] ]
        , test "the smallest goes first, with the whole batch's progress beside it" <|
            \_ ->
                adding [ ( "film.mp4", 30 * mb ), ( "cat.png", 10 * mb ) ]
                    |> Expect.all
                        [ Expect.all [ panel.shows [ "Uploading cat.png… 0%", "Overall 0% (1 more)", "Cancel 1 Waiting" ], meters 2 ]
                        , allowed >> answered 200 "m1" >> panel.shows [ "Uploading film.mp4… 0%", "Overall 25% (0 more)" ]
                        , allowed >> answered 200 "m1" >> allowed >> answered 200 "m2" >> panel.hides [ "Uploading" ]
                        , add World.mainHost [ ( "dog.png", 40 * mb ) ] >> panel.shows [ "Uploading cat.png… 0%", "(2 more)", "Cancel 2 Waiting" ]
                        ]
        , test "once the whole file is sent it is too late to cancel" <|
            \_ ->
                adding [ ( "cat.png", mb ) ]
                    |> allowed
                    |> send (sent 4 4)
                    |> Expect.all
                        [ panel.hides [ "Cancel" ]
                        , send CancelClicked >> panel.shows [ "Uploading cat.png… 100%" ]
                        ]
        , test "canceling one goes on with the next; canceling those waiting leaves the one on its way" <|
            \_ ->
                adding [ ( "film.mp4", 30 * mb ), ( "cat.png", 10 * mb ) ]
                    |> Expect.all
                        [ panel.clickText "Cancel" >> panel.shows [ "Uploading film.mp4… 0%" ]
                        , panel.clickText "Cancel 1 Waiting" >> Expect.all [ panel.shows [ "Uploading cat.png… 0%" ], panel.hides [ "Waiting", "Overall", "film.mp4" ] ]
                        , panel.clickText "Cancel" >> panel.clickText "Cancel" >> panel.hides [ "Uploading" ]
                        , send CancelClicked >> send CancelClicked >> send CancelClicked >> send Canceled >> panel.hides [ "Uploading" ]
                        ]
        , test "an answer to an upload since canceled changes nothing" <|
            \_ ->
                adding [ ( "cat.png", mb ), ( "dog.png", 2 * mb ) ]
                    |> send CancelClicked
                    |> send (GotAnswer 1 (Chunks.Answered 500 "broken"))
                    |> Expect.all
                        [ panel.shows [ "Uploading dog.png… 0%" ]
                        , send CancelClicked >> send (GotAnswer 2 (Chunks.Answered 500 "broken")) >> panel.hides [ "Couldn't upload" ]
                        ]
        , test "a large file goes in chunks" <|
            \_ ->
                let
                    started : App
                    started =
                        adding [ ( "film.mp4", 64 * mb ) ]
                            |> allowed
                            |> answered 200 """{"upload_id":"u","chunk_bytes":33554432,"chunk_count":2}"""
                in
                started
                    |> Expect.all
                        [ panel.shows [ "Uploading film.mp4… 0%" ]
                        , allowed >> send (sent 1 2) >> panel.shows [ "Uploading film.mp4… 25%" ]
                        , allowed >> send (GotSlice Encode.null) >> panel.shows [ "Uploading film.mp4… 0%" ]
                        , allowed >> answered 200 "" >> panel.shows [ "Uploading film.mp4… 50%" ]
                        , allowed >> answered 200 "" >> allowed >> answered 200 "" >> Expect.all [ panel.shows [ "Uploading film.mp4… 100%" ], panel.hides [ "Cancel" ] ]
                        , allowed >> answered 200 "" >> allowed >> answered 200 "" >> allowed >> answered 200 "m3" >> panel.hides [ "Uploading" ]
                        , panel.clickText "Cancel" >> panel.hides [ "Uploading" ]
                        ]
        , test "a lost connection is tried again, and given up after a while" <|
            \_ ->
                let
                    lost : App -> App
                    lost =
                        running (\attempt -> GotCredentials attempt (Err Grpc.NetworkError)) >> running RetryDue

                    timedOut : App -> App
                    timedOut =
                        running (\attempt -> GotCredentials attempt (Err Grpc.Timeout)) >> running RetryDue
                in
                adding [ ( "film.mp4", 64 * mb ) ]
                    |> Expect.all
                        [ lost >> timedOut >> panel.shows [ "Uploading film.mp4… 0%" ]
                        , \app ->
                            List.foldl (\_ -> lost) app (List.range 1 7)
                                |> running (\attempt -> GotCredentials attempt (Err Grpc.NetworkError))
                                |> panel.shows [ "Couldn't upload film.mp4: Couldn't reach the server. Check your connection, then try again." ]
                        ]
        , test "a refusal says why, and ends the batch" <|
            \_ ->
                adding [ ( "cat.png", mb ), ( "dog.png", 2 * mb ) ]
                    |> Expect.all
                        [ running (\attempt -> GotCredentials attempt (Err (World.refused "not today"))) >> Expect.all [ panel.shows [ "Couldn't upload cat.png: not today" ], panel.hides [ "dog.png" ] ]
                        , running (\attempt -> GotCredentials attempt (Err (World.refused "not today"))) >> add World.mainHost [ ( "cow.png", mb ) ] >> Expect.all [ panel.hides [ "Couldn't upload" ], panel.shows [ "Uploading cow.png… 0%" ] ]
                        ]
        , test "a signed-out account's files aren't sent" <|
            \_ ->
                let
                    switch : App -> App
                    switch =
                        App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleAccountEnabled (RellmAccounts.rellmAccountId (World.accountOf World.ada World.mainHost))))
                in
                adding [ ( "cat.png", mb ), ( "dog.png", 2 * mb ) ]
                    |> switch
                    |> allowed
                    |> answered 200 "m1"
                    |> switch
                    |> panel.shows [ "Couldn't upload dog.png: You're not signed in on that server." ]
        , test "files for another server wait their turn" <|
            \_ ->
                adding [ ( "cat.png", mb ) ]
                    |> add World.otherHost [ ( "dog.png", mb ) ]
                    |> Expect.all
                        [ panel.hides [ "Waiting for" ]
                        , opened World.otherHost >> panel.shows [ "Waiting for an upload to another server…", "Cancel 1 Waiting" ]
                        , opened World.otherHost >> allowed >> answered 200 "m1" >> panel.shows [ "Uploading dog.png… 0%" ]
                        ]
        ]
