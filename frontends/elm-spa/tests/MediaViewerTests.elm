module MediaViewerTests exposing (suite)

{-| The full-screen media viewer: paging, swiping and closing, and the form its owner edits an item with.
-}

import Dict
import Expect
import Html.Attributes as Attributes
import Json.Encode as Encode
import Proto.Rellm exposing (Media, MediaMetadata, defaultMediaMetadata, defaultMediaSize)
import Proto.Rellm.MediaConversion exposing (MediaConversion(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Protobuf.Types.Int64 as Int64
import Shared
import Shared.MediaViewerPanel as Viewer exposing (Msg(..))
import Shared.MyMediaPanel as MyMediaPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "The media viewer"
        [ describe "shows a post's media" viewingTests
        , describe "its edit form" editingTests
        , describe "stored versions" versionTests
        , describe "cover art" coverArtTests
        ]


viewer : App.Area
viewer =
    App.within [ Selector.class "media-viewer-panel" ]


send : Viewer.Msg -> App -> App
send =
    Shared.MediaViewerPanelMsg >> App.shared


sendAll : List Viewer.Msg -> App -> App
sendAll messages app =
    List.foldl send app messages


opened : Viewer -> List Media -> App
opened who media =
    App.quiet who
        |> send (Open (List.map Viewer.mediaToReference media) (Just (World.post "p1" World.ada "Holiday")) "m1" World.mainHost)


closed : App -> Expect.Expectation
closed =
    viewer.sees [ Selector.class "is-closed" ]


photos : List Media
photos =
    [ World.media "m1" World.ada "image/png", World.media "m2" World.mona "image/png", World.media "m3" World.ada "image/png" ]


swipe : ( Float, Float ) -> App -> App
swipe ( x, y ) =
    sendAll [ TouchStart 200 200, TouchMove, TouchEnd (200 + x) (200 + y) ]


viewingTests : List Test
viewingTests =
    let
        gallery : App
        gallery =
            opened Ada photos

        at : String -> App -> Expect.Expectation
        at position =
            viewer.shows [ position ]
    in
    [ test "with the post's title and the place in the list" <|
        \_ -> gallery |> viewer.shows [ "1 / 3", "Holiday" ]
    , describe "and pages through them, round and round"
        (List.map
            (\( name, move, position ) -> test name <| \_ -> gallery |> move |> at position)
            [ ( "by the button to the next", viewer.clickText "›", "2 / 3" )
            , ( "by the button to the one before", viewer.clickText "‹", "3 / 3" )
            , ( "by a swipe to the left", swipe ( -120, 10 ), "2 / 3" )
            , ( "by a swipe to the right", swipe ( 120, 10 ), "3 / 3" )
            , ( "not by a tap that hardly moved", swipe ( 20, 10 ), "1 / 3" )
            , ( "not by a touch that began elsewhere", send (TouchEnd 0 0), "1 / 3" )
            , ( "to one of them by name", send (SetCurrent "m3"), "3 / 3" )
            , ( "not to one it doesn't have", send (SetCurrent "nowhere"), "1 / 3" )
            ]
        )
    , describe "until it is closed"
        (List.map
            (\( name, close ) -> test name <| \_ -> gallery |> close |> closed)
            [ ( "by its button", viewer.clickText "✕" )
            , ( "by a swipe down", swipe ( 10, 120 ) )
            , ( "by a swipe up", swipe ( 10, -120 ) )
            , ( "by escape", send EscapePressed )
            , ( "by a tap on the photo", viewer.click [ Selector.class "media-viewer-panel-media" ] )
            ]
        )
    , test "fetches its neighbors ahead, once the reader has stopped on it" <|
        \_ ->
            gallery
                |> Expect.all
                    [ viewer.lacks [ Selector.class "media-viewer-panel-preload" ]
                    , send (PreloadReady "m2") >> viewer.lacks [ Selector.class "media-viewer-panel-preload" ]
                    , send (PreloadReady "m1") >> viewer.sees [ Selector.class "media-viewer-panel-preload" ]
                    ]
    , test "has nowhere to page to with a single item" <|
        \_ -> opened Ada (List.take 1 photos) |> viewer.hides [ "›", "1 / 1" ]
    , test "links to the post of a file from another network" <|
        \_ ->
            App.open Guest "/about"
                |> send (OpenWithPostLinks (List.map Viewer.mediaToReference photos) (Dict.fromList [ ( "m1", "/post/r1@bluesky" ) ]) "m1" World.mainHost)
                |> Expect.all
                    [ viewer.sees [ Selector.attribute (Attributes.href "/post/r1@bluesky") ]
                    , viewer.clickText "›" >> viewer.lacks [ Selector.text "View post" ]
                    ]
    , test "a video plays in the app's one player, in the place kept for it" <|
        \_ -> opened Ada [ World.media "m1" World.ada "video/mp4" ] |> viewer.sees [ Selector.attribute (Attributes.attribute "data-video-stage" "") ]
    , test "only the owner and admins can edit" <|
        \_ ->
            Expect.all
                [ \_ -> opened Ada photos |> Expect.all [ viewer.shows [ "Edit" ], send Next >> viewer.hides [ "Edit" ] ]
                , \_ -> opened Admin photos |> send Next |> viewer.shows [ "Edit" ]
                , \_ -> opened Guest photos |> viewer.hides [ "Edit" ]
                ]
                ()
    ]


song : Media
song =
    let
        file : Media
        file =
            World.media "m1" World.ada "audio/mpeg"

        metadata : MediaMetadata
        metadata =
            { defaultMediaMetadata | artist = Just "The Adas", startKey = Just "F♯m" }
    in
    { file | name = Just "Engine Song", description = Just "Live", metadata = Just metadata }


holding : String -> Selector
holding text =
    Selector.attribute (Attributes.value text)


disabledSave : Selector
disabledSave =
    Selector.all [ Selector.class "media-viewer-panel-edit-save", Selector.disabled True ]


editingTests : List Test
editingTests =
    let
        editing : App
        editing =
            opened Ada [ song ] |> viewer.clickText "Edit"

        field : String -> List Selector
        field placeholder =
            [ Selector.attribute (Attributes.placeholder placeholder) ]

        typed : String -> String -> App -> App
        typed placeholder text =
            viewer.type_ text (field placeholder)

        slider : Int -> String -> App -> App
        slider index value =
            App.simulate (Event.input value) (Query.findAll [ Selector.class "media-viewer-panel-edit-slider" ] >> Query.index index >> Query.find [ Selector.tag "input" ])
    in
    [ test "starts from what the item says now" <|
        \_ -> editing |> Expect.all [ viewer.sees [ holding "Engine Song" ], viewer.sees [ holding "The Adas" ], viewer.sees [ holding "F♯m" ], viewer.shows [ "Add Album" ], viewer.hides [ "Add Artist" ] ]
    , test "keeps what is typed, until it is given up" <|
        \_ ->
            editing
                |> typed "Untitled" "Difference Engine"
                |> viewer.type_ "Studio" [ Selector.tag "textarea" ]
                |> viewer.type_ "Private" [ Selector.tag "select" ]
                |> Expect.all
                    [ viewer.sees [ holding "Difference Engine" ]
                    , viewer.sees [ holding "Studio" ]
                    , viewer.sees [ holding "Private", Selector.selected True ]
                    , viewer.clickText "Cancel" >> viewer.lacks [ holding "Difference Engine" ]
                    , send EscapePressed >> Expect.all [ viewer.lacks [ holding "Difference Engine" ], viewer.sees [ Selector.class "is-open" ] ]
                    ]
    , test "an unheard-of visibility changes nothing" <|
        \_ -> editing |> send (VisibilityChanged "Sideways") |> viewer.sees [ holding "Global Public", Selector.selected True ]
    , test "has one blank credit at a time" <|
        \_ ->
            editing
                |> viewer.clickText "Add Album"
                |> Expect.all
                    [ viewer.sees (field "Album")
                    , viewer.clickText "Add Composer" >> Expect.all [ viewer.sees (field "Composer"), viewer.lacks (field "Album") ]
                    , typed "Album" "Notes" >> viewer.clickText "Add Composer" >> Expect.all [ viewer.sees (field "Composer"), viewer.sees [ holding "Notes" ] ]
                    , typed "Album" "Notes" >> typed "Album" "" >> viewer.sees (field "Album")
                    ]
    , test "won't save a key that isn't one" <|
        \_ ->
            editing
                |> Expect.all
                    [ viewer.lacks [ disabledSave ]
                    , typed "e.g. F♯m" "H" >> Expect.all [ viewer.sees [ disabledSave ], send EditSaveClicked >> viewer.hides [ "Saving…" ] ]
                    ]
    , test "lets the previewed part be set once the length is known" <|
        \_ ->
            editing
                |> Expect.all
                    [ viewer.hides [ "Unlicensed preview start" ]
                    , send (MediaDurationReported 60000)
                        >> Expect.all
                            [ viewer.shows [ "Unlicensed preview start", "0:00.0", "0:30.0" ]
                            , viewer.hides [ "Video preview frame" ]
                            , slider 1 "20000" >> viewer.shows [ "0:20.0" ]
                            , slider 1 "20000" >> slider 0 "25000" >> viewer.shows [ "0:25.0", "0:26.0" ]
                            , slider 0 "25000" >> slider 1 "20000" >> viewer.shows [ "0:19.0", "0:20.0" ]
                            , slider 0 "5000" >> slider 1 "20000" >> slider 0 "6000" >> viewer.shows [ "0:06.0", "0:20.0" ]
                            ]
                    ]
    , test "a video has a picture to choose too" <|
        \_ ->
            opened Ada [ World.media "m1" World.ada "video/mp4" ]
                |> viewer.clickText "Edit"
                |> send (MediaDurationReported 60000)
                |> Expect.all [ viewer.shows [ "Video preview frame", "0:01.0" ], slider 0 "4200" >> viewer.shows [ "0:04.2" ], viewer.hides [ "Cover art" ] ]
    , test "saves, and shows the item as the server has it" <|
        \_ ->
            editing
                |> typed "Untitled" "Difference Engine"
                |> viewer.clickText "Save"
                |> Expect.all
                    [ viewer.shows [ "Saving…" ]
                    , send (GotEditSaveResult World.mainHost (Err (World.refused "not today"))) >> Expect.all [ viewer.shows [ "not today" ], viewer.sees [ holding "Difference Engine" ] ]
                    , send (GotEditSaveResult World.mainHost (Ok ( Nothing, { song | name = Just "Difference Engine (live)" } )))
                        >> Expect.all [ viewer.shows [ "Edit" ], viewer.hides [ "Save" ], viewer.clickText "Edit" >> viewer.sees [ holding "Difference Engine (live)" ] ]
                    ]
    , test "stays open from one of the reader's items to the next, and closes on someone else's" <|
        \_ ->
            opened Ada photos
                |> viewer.clickText "Edit"
                |> Expect.all
                    [ viewer.clickText "‹" >> viewer.sees [ holding "File m3" ]
                    , viewer.clickText "›" >> viewer.lacks [ Selector.class "media-viewer-panel-edit" ]
                    ]
    , test "opened only to edit, closes with the save and has nothing to go back to" <|
        \_ ->
            App.quiet Ada
                |> send (OpenForEditing (Viewer.mediaToReference song) World.mainHost)
                |> Expect.all
                    [ viewer.sees [ holding "Engine Song" ]
                    , viewer.hides [ "Cancel" ]
                    , send EscapePressed >> closed
                    , send (GotEditSaveResult World.mainHost (Ok ( Nothing, song ))) >> closed
                    ]
    , test "opened from the audio player, leaves the playing to it" <|
        \_ ->
            App.quiet Ada
                |> send (OpenForEditingInPlayer (Viewer.mediaToReference song) World.mainHost)
                |> Expect.all [ viewer.sees [ holding "Engine Song" ], viewer.lacks [ Selector.tag "audio" ] ]
    ]


versionTests : List Test
versionTests =
    let
        sized : List ( MediaConversion, Int ) -> Media
        sized sizes =
            { song | sizes = sizes |> List.map (\( conversion, bytes ) -> { defaultMediaSize | conversion = conversion, sizeBytes = Int64.fromInts 0 bytes, contentType = "audio/mpeg" }) }

        both : Media
        both =
            sized [ ( MEDIACONVERSIONORIGINAL, 3 * 1024 * 1024 ), ( MEDIACONVERSIONMEDIUM, 1024 * 1024 ) ]

        unfold : App -> App
        unfold =
            viewer.click [ Selector.class "media-viewer-panel-edit-sizes-toggle" ]
    in
    [ test "show their total, and are listed when unfolded" <|
        \_ ->
            opened Ada [ sized [ ( MEDIACONVERSIONORIGINAL, 3 * 1024 * 1024 ), ( MEDIACONVERSIONMEDIUM, 1024 * 1024 ), ( AUDIOPREVIEWTHUMBNAILSMALL, 1024 ), ( AUDIOCOVERARTLARGE, 2048 ), ( UNLICENSEDPREVIEWMEDIUM, 1024 ) ] ]
                |> viewer.clickText "Edit"
                |> Expect.all
                    [ viewer.shows [ "4 MB" ]
                    , viewer.hides [ "Delete" ]
                    , unfold >> viewer.shows [ "Original (3 MB)", "Medium (1 MB)", "Audio Waveform (Small) (1 KB)", "Cover Art (Large) (2 KB)", "Unlicensed Preview (Medium) (1 KB)" ]
                    ]
    , test "can each be deleted, one at a time" <|
        \_ ->
            opened Ada [ both ]
                |> viewer.clickText "Edit"
                |> unfold
                |> viewer.clickText "Delete"
                |> Expect.all
                    [ viewer.sees [ disabledSave ]
                    , viewer.shows [ "Deleting…" ]
                    , send (DeleteSizeClicked MEDIACONVERSIONMEDIUM)
                        >> send (GotDeleteSizeResult MEDIACONVERSIONORIGINAL (Ok ( Nothing, sized [ ( MEDIACONVERSIONMEDIUM, 1024 * 1024 ) ] )))
                        >> Expect.all [ viewer.hides [ "3 MB", "Deleting…" ], viewer.shows [ "Medium (1 MB)" ], viewer.lacks [ disabledSave ] ]
                    , send (GotDeleteSizeResult MEDIACONVERSIONORIGINAL (Err (World.refused "not today"))) >> viewer.shows [ "not today", "3 MB" ]
                    ]
    ]


coverArtTests : List Test
coverArtTests =
    let
        choosing : App
        choosing =
            opened Ada [ song ] |> viewer.clickText "Edit" |> viewer.clickText "Choose…"

        art : Selector
        art =
            Selector.class "media-viewer-panel-edit-cover-art-remove"
    in
    [ test "is chosen from the reader's media, the viewer stepping aside" <|
        \_ ->
            choosing
                |> Expect.all
                    [ viewer.sees [ Selector.class "is-yielding" ]
                    , App.within [ Selector.class "my-media-panel" ] |> (\panel -> panel.sees [ Selector.class "is-open" ])
                    , send EscapePressed >> viewer.sees [ Selector.class "is-open" ]
                    , App.shared (Shared.MyMediaPanelMsg MyMediaPanel.CloseClicked) >> Expect.all [ viewer.lacks [ Selector.class "is-yielding" ], viewer.lacks [ art ] ]
                    ]
    , test "can be taken off again" <|
        \_ -> choosing |> send (CoverArtChosen "art1") |> Expect.all [ viewer.sees [ art ], viewer.clickText "Remove" >> viewer.lacks [ art ] ]
    ]
