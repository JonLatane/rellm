module AudioPlayerTests exposing (suite)

{-| The audio player as the reader sees it: the bar, the expanded panel and its queue, the links that open media, and a post's audio
handed over to it. (`AudioPlayerPanelQueueTests` has the rules of the queue itself.)
-}

import Browser.Dom as Dom
import Expect
import Html.Attributes as Attributes
import Json.Encode as Encode
import Proto.Rellm exposing (GetMediaResponse, Media, MediaSize, defaultGetMediaResponse, defaultMediaMetadata, defaultMediaSize)
import Proto.Rellm.MediaConversion exposing (MediaConversion(..))
import Protobuf.Types.Int64 as Int64
import Shared exposing (Msg(..))
import Shared.AudioPlayerPanel as AudioPlayerPanel exposing (Msg(..), Placement(..))
import Shared.MediaViewerPanel as MediaViewerPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "The audio player"
        [ describe "the bar" barTests
        , describe "expanded" expandedTests
        , describe "the queue" queueTests
        , describe "a link to" linkTests
        , describe "a post's audio, tapped," handoffTests
        ]


player : App.Area
player =
    App.within [ Selector.class "audio-player-panel" ]


send : AudioPlayerPanel.Msg -> App -> App
send =
    Shared.AudioPlayerPanelMsg >> App.shared


labelled : String -> List Selector
labelled label =
    [ Selector.attribute (Attributes.attribute "aria-label" label) ]


song : String -> Media
song id =
    let
        file : Media
        file =
            World.media id World.ada "audio/flac"

        size : MediaConversion -> Int -> MediaSize
        size conversion kilobytes =
            { defaultMediaSize | conversion = conversion, contentType = "audio/mpeg", sizeBytes = Int64.fromInts 0 (kilobytes * 1024) }

        original : MediaSize
        original =
            size MEDIACONVERSIONORIGINAL 2048
    in
    { file
        | name = Just ("Song " ++ id)
        , metadata = Just { defaultMediaMetadata | artist = Just "The Adas", album = Just "Notes" }
        , sizes = [ { original | contentType = "audio/flac" }, size MEDIACONVERSIONLARGE 300, size MEDIACONVERSIONMEDIUM 200, size MEDIACONVERSIONSMALL 100 ]
    }


playing : List Media -> App
playing songs =
    App.quiet Ada |> send (Open (List.map MediaViewerPanel.mediaToReference songs) "m1" World.mainHost)


{-| What one of the two `<audio>` elements reports.
-}
reports : String -> String -> Encode.Value -> App -> App
reports slot event value =
    App.simulate (Event.custom event value)
        (Query.find [ Selector.class "audio-player-panel" ] >> Query.find [ Selector.tag "audio", Selector.attribute (Attributes.attribute "data-slot" slot) ])


at : Float -> Encode.Value
at seconds =
    Encode.object [ ( "target", Encode.object [ ( "currentTime", Encode.float seconds ), ( "duration", Encode.float 185 ) ] ) ]


active : String
active =
    "a"


other : String
other =
    "b"


barTests : List Test
barTests =
    [ test "is away until something plays, and after it is closed" <|
        \_ ->
            App.quiet Ada
                |> Expect.all
                    [ player.sees [ Selector.class "is-closed" ]
                    , always (playing [ song "m1" ]) >> player.sees [ Selector.class "is-open" ]
                    , always (playing [ song "m1" ]) >> player.click (labelled "Close player") >> player.sees [ Selector.class "is-closed" ]
                    ]
    , test "names the track, its artist and album" <|
        \_ -> playing [ song "m1" ] |> player.shows [ "Song m1", "The Adas · Notes" ]
    , test "plays and pauses as the browser says" <|
        \_ ->
            playing [ song "m1" ]
                |> reports active "pause" Encode.null
                |> Expect.all [ player.sees (labelled "Play"), reports active "play" Encode.null >> player.sees (labelled "Pause"), reports other "play" Encode.null >> player.sees (labelled "Play") ]
    , test "goes on to the next track when one ends, and stops after the last" <|
        \_ ->
            playing [ song "m1", song "m2" ]
                |> reports active "ended" Encode.null
                |> Expect.all [ nowPlaying "Song m2", reports active "ended" Encode.null >> Expect.all [ nowPlaying "Song m2", player.sees (labelled "Play") ] ]
    , test "has next and previous, the latter starting the track over once it is under way" <|
        \_ ->
            playing [ song "m1", song "m2" ]
                |> player.click (labelled "Next track")
                |> Expect.all
                    [ nowPlaying "Song m2"
                    , player.click (labelled "Previous track") >> nowPlaying "Song m1"
                    , reports active "timeupdate" (at 30) >> player.click (labelled "Previous track") >> nowPlaying "Song m2"
                    ]
    , test "expands by its name and its arrow" <|
        \_ ->
            playing [ song "m1" ]
                |> Expect.all
                    [ player.sees [ Selector.class "is-collapsed" ]
                    , player.click [ Selector.class "audio-player-now-playing" ] >> player.sees [ Selector.class "is-expanded" ]
                    , player.click (labelled "Expand player") >> player.click (labelled "Collapse player") >> player.sees [ Selector.class "is-collapsed" ]
                    ]
    ]


nowPlaying : String -> App -> Expect.Expectation
nowPlaying name =
    App.within [ Selector.class "audio-player-now-playing" ] |> .shows |> (\shows -> shows [ name ])


expandedTests : List Test
expandedTests =
    let
        expanded : App
        expanded =
            playing [ song "m1" ] |> send ToggleExpanded

        quality : String -> App -> App
        quality =
            \value -> player.type_ value (labelled "Playback quality")
    in
    [ test "says how far the track has got" <|
        \_ -> expanded |> reports active "timeupdate" (at 65) |> Expect.all [ player.shows [ "1:05", "3:05" ], player.sees [ Selector.style "width" "35.13513513513514%" ] ]
    , test "offers the qualities there are" <|
        \_ -> expanded |> player.shows [ "High - AAC 256 kbps", "Medium - AAC 128 kbps", "Low - AAC 64 kbps", "Original -- FLAC, 2 MB", "Playing Medium - AAC 128 kbps" ]
    , test "gets the better copy once this one has loaded, and goes over to it when it can play" <|
        \_ ->
            expanded
                |> reports active "canplay" Encode.null
                |> reports active "play" Encode.null
                |> reports active "rellmactivefullyloaded" Encode.null
                |> Expect.all
                    [ player.shows [ "Playing Medium - AAC 128 kbps. Buffering High - AAC 256 kbps." ]
                    , reports other "rellmcandidateready" Encode.null >> player.shows [ "Playing High - AAC 256 kbps" ]
                    ]
    , test "changes quality when asked" <|
        \_ ->
            expanded
                |> Expect.all
                    [ quality "low" >> player.shows [ "Buffering Low - AAC 64 kbps." ]
                    , quality "original" >> player.shows [ "Buffering Original -- FLAC, 2 MB." ]
                    , quality "medium" >> player.hides [ "Buffering" ]
                    ]
    , test "shares a link to the track, and its files" <|
        \_ ->
            expanded
                |> player.click (labelled "Download or share")
                |> Expect.all
                    [ player.shows [ "/#track-m1", "Low (64 kbps)", "Medium (128 kbps)", "High (256 kbps)" ]
                    , player.clickText "Copy Link" >> Expect.all [ player.shows [ "Copied!" ], send (CopyLinkTimeout 0) >> player.shows [ "Copied!" ], send (CopyLinkTimeout 1) >> player.shows [ "Copy Link" ] ]
                    , send ShareClosed >> player.lacks [ Selector.class "audio-player-share-popover", Selector.class "is-open" ]
                    ]
    , test "has only the original to download of a track not converted yet" <|
        \_ -> playing [ World.media "m1" World.ada "audio/mpeg" ] |> Expect.all [ player.shows [ "Original" ], player.hides [ "Low (64 kbps)" ] ]
    , test "can be edited by its owner only" <|
        \_ ->
            Expect.all
                [ \_ -> expanded |> player.click (labelled "Edit track") |> (App.within [ Selector.class "media-viewer-panel-edit" ]).sees [ Selector.attribute (Attributes.value "Song m1") ]
                , \_ -> App.quiet Guest |> send (Open [ MediaViewerPanel.mediaToReference (song "m1") ] "m1" World.mainHost) |> player.lacks (labelled "Edit track")
                ]
                ()
    , test "shows its name as it was saved" <|
        \_ ->
            let
                saved : Media
                saved =
                    song "m1"
            in
            expanded
                |> App.shared (MediaViewerPanelMsg (MediaViewerPanel.GotEditSaveResult World.mainHost (Ok ( Nothing, { saved | name = Just "Engine Song" } ))))
                |> player.shows [ "Engine Song" ]
    ]


queueTests : List Test
queueTests =
    let
        queue : App.Area
        queue =
            App.within [ Selector.class "audio-player-queue" ]

        three : App
        three =
            playing [ song "m1", song "m2", song "m3" ] |> send ShowQueue

        order : List String -> App -> Expect.Expectation
        order names app =
            app
                |> App.state
                |> Result.map (.panels >> .audioPlayerPanel >> .queue >> List.map (.media >> .id))
                |> Expect.equal (Ok names)

        row : Int -> List Selector -> App -> App
        row index target =
            App.simulate Event.click (Query.find [ Selector.class "audio-player-queue" ] >> Query.findAll [ Selector.class "audio-queue-row" ] >> Query.index index >> Query.findAll target >> Query.first)
    in
    [ test "lists what plays next, with its people" <|
        \_ -> three |> queue.shows [ "Queue", "3", "Song m1", "Song m2", "Song m3", "Ada Example", "The Adas · Notes" ]
    , test "plays the one that is tapped" <|
        \_ -> three |> row 2 (labelled "Play Song m3") |> nowPlaying "Song m3"
    , test "can be put in another order" <|
        \_ ->
            three
                |> Expect.all
                    [ send (GotPreMovePositions (World.mainHost ++ "/m1") (World.mainHost ++ "/m2") 1 (Err (Dom.NotFound "x"))) >> order [ "m2", "m1", "m3" ]
                    , row 0 [ Selector.attribute (Attributes.title "Move down") ] >> order [ "m1", "m2", "m3" ]
                    ]
    , test "takes a track to play next or last" <|
        \_ ->
            three
                |> Expect.all
                    [ send (Enqueue PlayNext (MediaViewerPanel.mediaToReference (song "m4")) World.otherHost) >> Expect.all [ order [ "m1", "m4", "m2", "m3" ], queue.shows [ "oak.test" ] ]
                    , send (Enqueue PlayLast (MediaViewerPanel.mediaToReference (song "m4")) World.mainHost) >> order [ "m1", "m2", "m3", "m4" ]
                    ]
    ]


found : List Media -> Result error ( Maybe a, GetMediaResponse )
found media =
    Ok ( Nothing, { defaultGetMediaResponse | media = media } )


notice : App.Area
notice =
    App.within [ Selector.attribute (Attributes.attribute "role" "status") ]


linkTests : List Test
linkTests =
    let
        viewer : App.Area
        viewer =
            App.within [ Selector.class "media-viewer-panel" ]

        followed : String -> App
        followed fragment =
            App.open Ada ("/#" ++ fragment)
    in
    [ test "a track has it ready, not playing, in the open player" <|
        \_ -> App.quiet Ada |> App.shared (GotLinkedTrack World.mainHost 0 (found [ song "m1" ])) |> Expect.all [ player.sees [ Selector.class "is-expanded" ], player.sees (labelled "Play"), nowPlaying "Song m1" ]
    , test "a video has it ready in the open player" <|
        \_ ->
            App.quiet Ada
                |> App.shared (GotLinkedVideo World.mainHost 0 (found [ World.media "v1" World.ada "video/mp4" ]))
                |> Expect.all [ player.sees [ Selector.class "is-expanded" ], player.sees [ Selector.class "video-stage" ], nowPlaying "File v1", player.shows [ "/#video-v1" ] ]
    , test "an image opens it in the viewer" <|
        \_ -> followed "image-m1" |> App.shared (GotLinkedMedia ( "image", { id = "m1", host = Nothing } ) World.mainHost 0 (found [ World.media "m1" World.ada "image/png" ])) |> viewer.sees [ Selector.class "is-open" ]
    , test "a file that is really a track or a video opens it in the player" <|
        \_ ->
            let
                answered : String -> App
                answered contentType =
                    followed "media-m1" |> App.shared (GotLinkedMedia ( "media", { id = "m1", host = Nothing } ) World.mainHost 0 (found [ World.media "m1" World.ada contentType ]))
            in
            Expect.all
                [ \_ -> answered "audio/mpeg" |> nowPlaying "File m1"
                , \_ -> answered "video/mp4" |> player.sees [ Selector.class "video-stage" ]
                ]
                ()
    , test "a file that can't be had says so" <|
        \_ ->
            let
                link : ( String, AudioPlayerPanel.TrackLink )
                link =
                    ( "image", { id = "m1", host = Nothing } )
            in
            Expect.all
                [ \_ -> followed "image-m1" |> App.shared (GotLinkedMedia link World.mainHost 0 (found [])) |> notice.shows [ "That media couldn't be opened. It may be private or deleted." ]
                , \_ -> followed "image-m1" |> App.shared (GotLinkedMedia link World.mainHost 0 (Err (World.refused "no"))) |> notice.shows [ "That media couldn't be opened." ]
                , \_ -> followed "image-m2" |> App.shared (GotLinkedMedia link World.mainHost 0 (Err (World.refused "no"))) |> notice.hides [ "That media couldn't be opened." ]
                ]
                ()
    , test "something on a server the reader doesn't have offers to add it" <|
        \_ ->
            let
                prompt : App.Area
                prompt =
                    App.within [ Selector.class "link-server-prompt" ]
            in
            followed "track-m1@elsewhere.example.org"
                |> Expect.all
                    [ prompt.shows [ "A shared track link", "elsewhere.example.org" ]
                    , prompt.click [ Selector.class "link-server-prompt-dismiss" ] >> App.lacks [ Selector.class "link-server-prompt" ]
                    ]
    , test "something else, followed on the same page, waits for that instead" <|
        \_ ->
            let
                pending : App -> Result String (Maybe ( String, AudioPlayerPanel.TrackLink ))
                pending =
                    App.state >> Result.map (.panels >> .audioPlayerPanel >> AudioPlayerPanel.pendingLink)

                changed : String -> App
                changed fragment =
                    App.quiet Ada |> App.shared (TrackLinkChanged (Just (fragment ++ "-m9@elsewhere.example.org")))
            in
            [ "track", "video", "image", "events" ]
                |> List.map (changed >> pending >> Result.map (Maybe.map Tuple.first))
                |> Expect.equal [ Ok (Just "track"), Ok (Just "video"), Ok (Just "image"), Ok Nothing ]
    ]


handoffTests : List Test
handoffTests =
    let
        handoff : AudioPlayerPanel.Handoff
        handoff =
            { id = "m1", host = World.mainHost, positionMs = 12000, playing = True, postUrl = Just "/post/p1" }

        tapped : App
        tapped =
            App.quiet Ada |> App.shared (AudioHandoffRequested (Just handoff))
    in
    [ test "plays in the player, which links back to the post" <|
        \_ ->
            tapped
                |> App.shared (GotHandoffTrack handoff 1 (found [ song "m1" ]))
                |> Expect.all [ nowPlaying "Song m1", player.sees [ Selector.attribute (Attributes.href "/post/p1") ], player.sees (labelled "Pause") ]
    , test "is only got ready when it was paused" <|
        \_ -> tapped |> App.shared (GotHandoffTrack { handoff | playing = False } 1 (found [ song "m1" ])) |> player.sees (labelled "Play")
    , test "says when it couldn't be opened, until dismissed or it works" <|
        \_ ->
            [ found [], Err (World.refused "no") ]
                |> List.map
                    (\answer ->
                        \_ ->
                            tapped
                                |> App.shared (GotHandoffTrack handoff 1 answer)
                                |> Expect.all
                                    [ notice.shows [ "Couldn't open that track." ]
                                    , notice.click [ Selector.class "audio-notice-dismiss" ] >> notice.hides [ "Couldn't open that track." ]
                                    , App.shared (AudioHandoffRequested (Just handoff)) >> App.shared (GotHandoffTrack handoff 2 (found [ song "m1" ])) >> nowPlaying "Song m1"
                                    ]
                    )
                |> (\checks -> Expect.all checks ())
    , test "gives way to a later tap, whichever answer comes first" <|
        \_ ->
            tapped
                |> App.shared (AudioHandoffRequested (Just { handoff | id = "m2" }))
                |> App.shared (GotHandoffTrack { handoff | id = "m2" } 2 (found [ song "m2" ]))
                |> App.shared (GotHandoffTrack handoff 1 (found [ song "m1" ]))
                |> nowPlaying "Song m2"
    , test "is left alone on a server the reader doesn't have" <|
        \_ -> App.quiet Ada |> App.shared (AudioHandoffRequested (Just { handoff | host = "elsewhere.test" })) |> App.shared (GotHandoffTrack handoff 1 (found [ song "m1" ])) |> player.sees [ Selector.class "is-closed" ]
    ]
