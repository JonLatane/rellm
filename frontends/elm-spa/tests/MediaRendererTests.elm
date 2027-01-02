module MediaRendererTests exposing (suite)

{-| `Components.MediaRenderer`'s video rendering: every video -- Rellm's own, Bluesky's HLS stream, Mastodon's -- sits
inside `<rellm-video>`, whose playback controls (`public/index.html`) replace the browser's native `controls`.
-}

import Components.MediaRenderer as MediaRenderer
import Expect
import Html
import Html.Attributes
import Json.Encode as Encode
import Proto.Rellm exposing (MediaReference, defaultMediaReference, defaultMediaSize)
import Proto.Rellm.MediaConversion exposing (MediaConversion(..))
import Shared.AccountsPanel.RellmServers exposing (RellmServer)
import Support.RellmServerFactory as RellmServerFactory
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


media : String -> String -> MediaReference
media contentType url =
    { defaultMediaReference
        | id = "m1"
        , url = Just url
        , sizes = [ { defaultMediaSize | conversion = MEDIACONVERSIONORIGINAL, contentType = contentType } ]
    }


render : MediaReference -> Query.Single ()
render =
    renderFrom (RellmServerFactory.connected "rellm.org")


renderFrom : RellmServer -> MediaReference -> Query.Single ()
renderFrom server mediaReference =
    Html.div
        []
        [ MediaRenderer.view MediaRenderer.Natural
            MediaRenderer.ToWidthAndHeight
            server
            Nothing
            True
            MediaRenderer.init
            (\_ -> ())
            (\_ -> ())
            mediaReference
        ]
        |> Query.fromHtml
        |> Query.children []
        |> Query.first


ownVideo : String -> MediaReference
ownVideo contentType =
    { defaultMediaReference | id = "m1", sizes = [ { defaultMediaSize | conversion = MEDIACONVERSIONORIGINAL, contentType = contentType } ] }


withProcessed : Maybe Bool -> MediaReference -> MediaReference
withProcessed processed reference =
    { reference | processed = processed }


withPreview : MediaReference -> MediaReference
withPreview reference =
    { reference | sizes = reference.sizes ++ [ { defaultMediaSize | conversion = VIDEOPREVIEWTHUMBNAILMEDIUM, contentType = "image/jpeg" } ] }


processingNote : Selector.Selector
processingNote =
    Selector.class "media-processing-note"


streamAttribute : Selector.Selector
streamAttribute =
    Selector.attribute (Html.Attributes.attribute "data-stream-src" "https://rellm.org/media/hls/m1/master.m3u8")


suite : Test
suite =
    describe "Components.MediaRenderer"
        [ describe "video"
            [ test "is wrapped in <rellm-video>, which draws the playback controls" <|
                \_ ->
                    render (media "video/mp4" "https://rellm.org/media/m1")
                        |> Expect.all
                            [ Query.has [ Selector.tag "rellm-video" ]
                            , Query.find [ Selector.tag "video" ] >> Query.has [ Selector.attribute (Html.Attributes.src "https://rellm.org/media/m1") ]
                            ]
            , test "doesn't also turn on the browser's native controls" <|
                \_ ->
                    render (media "video/mp4" "https://rellm.org/media/m1")
                        |> Query.find [ Selector.tag "video" ]
                        |> Query.hasNot [ Selector.attribute (Html.Attributes.controls True) ]
            , test "a Mastodon video (a bare video/* type) gets the same wrapper" <|
                \_ ->
                    render (media "video/*" "https://mastodon.social/system/media_attachments/1/original.mp4")
                        |> Query.has [ Selector.tag "rellm-video" ]
            , test "a Bluesky HLS playlist gets the wrapper and its thumbnail as the poster" <|
                \_ ->
                    render (media "video/*" "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/playlist.m3u8")
                        |> Expect.all
                            [ Query.has [ Selector.tag "rellm-video" ]
                            , Query.find [ Selector.tag "video" ]
                                >> Query.has [ Selector.attribute (Html.Attributes.attribute "poster" "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/thumbnail.jpg") ]
                            ]
            , test "a Mastodon video gets its thumbnail (the small/ copy, as a png) as the poster" <|
                \_ ->
                    render (media "video/*" "https://s3.example.com/mastodonworld/cache/media_attachments/files/117/554/560/original/1eb5c8d5.mp4?X=1")
                        |> Query.find [ Selector.tag "video" ]
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "poster" "https://s3.example.com/mastodonworld/cache/media_attachments/files/117/554/560/small/1eb5c8d5.png?X=1") ]
            , test "a video that is not laid out the Mastodon way gets no poster at all" <|
                \_ ->
                    -- (`naturalVideo` takes the same poster the `<video poster>` attribute does, and says plainly when there is none.)
                    [ "https://example.com/uploads/original/clip.mp4"
                    , "https://example.com/media_attachments/files/1/clip.mp4"
                    , "https://example.com/media_attachments/files/1/original/clip.txt"
                    ]
                        |> List.map (\videoUrl -> (MediaRenderer.naturalVideo (RellmServerFactory.connected "rellm.org") Nothing (media "video/*" videoUrl)).poster)
                        |> Expect.equal [ Nothing, Nothing, Nothing ]
            , test "videoPosterUrl: an external (Mastodon/Bluesky) video's poster is derived from its URL; one with no layout we know has none" <|
                \_ ->
                    [ media "video/*" "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/playlist.m3u8?token=1"
                    , media "video/*" "https://m.example/media_attachments/files/1/2/original/clip.mp4"
                    , media "video/*" "https://example.com/clip.mp4"
                    ]
                        |> List.map (MediaRenderer.videoPosterUrl (Just (RellmServerFactory.connected "rellm.org")) Nothing)
                        |> Expect.equal
                            [ Just "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/thumbnail.jpg"
                            , Just "https://m.example/media_attachments/files/1/2/small/clip.png"
                            , Nothing
                            ]
            , test "videoPosterUrl: a Rellm video's poster is its generated preview thumbnail, and only once that exists" <|
                \_ ->
                    let
                        rellmVideo : List MediaConversion -> MediaReference
                        rellmVideo conversions =
                            { defaultMediaReference
                                | id = "v1"
                                , url = Nothing
                                , sizes = List.map (\conversion -> { defaultMediaSize | conversion = conversion, contentType = "video/mp4" }) conversions
                            }

                        server : Maybe RellmServer
                        server =
                            Just (RellmServerFactory.connected "rellm.org")
                    in
                    ( MediaRenderer.videoPosterUrl server Nothing (rellmVideo [ MEDIACONVERSIONORIGINAL ])
                    , MediaRenderer.videoPosterUrl server Nothing (rellmVideo [ MEDIACONVERSIONORIGINAL, VIDEOPREVIEWTHUMBNAILMEDIUM ])
                        |> Maybe.map (String.contains "size=video_preview_medium")
                    )
                        |> Expect.equal ( Nothing, Just True )
            , test "tells <rellm-video> its MediaSize, so only thumbnails get the enlarge button" <|
                \_ ->
                    let
                        sizeOf : MediaRenderer.MediaSize -> Query.Single ()
                        sizeOf mediaSize =
                            Html.div []
                                [ MediaRenderer.view mediaSize
                                    MediaRenderer.ToWidthAndHeight
                                    (RellmServerFactory.connected "rellm.org")
                                    Nothing
                                    True
                                    MediaRenderer.init
                                    (\_ -> ())
                                    (\_ -> ())
                                    (media "video/mp4" "https://rellm.org/media/m1")
                                ]
                                |> Query.fromHtml
                                |> Query.find [ Selector.tag "rellm-video" ]
                    in
                    Expect.all
                        [ \_ -> sizeOf MediaRenderer.Natural |> Query.has [ Selector.attribute (Html.Attributes.attribute "data-media-size" "natural") ]
                        , \_ -> sizeOf MediaRenderer.Small |> Query.has [ Selector.attribute (Html.Attributes.attribute "data-media-size" "small") ]
                        , \_ -> sizeOf MediaRenderer.ExtraSmall |> Query.has [ Selector.attribute (Html.Attributes.attribute "data-media-size" "extra-small") ]
                        ]
                        ()
            , test "a video someone pressed play on is marked as theirs (it autoplays muted), a preview isn't" <|
                \_ ->
                    let
                        viewWith : MediaRenderer.Model -> Query.Single ()
                        viewWith playState =
                            Html.div []
                                [ MediaRenderer.view MediaRenderer.Small
                                    MediaRenderer.ToWidthAndHeight
                                    (RellmServerFactory.connected "rellm.org")
                                    Nothing
                                    False
                                    playState
                                    (\_ -> ())
                                    (\_ -> ())
                                    (media "video/mp4" "https://rellm.org/media/m1")
                                ]
                                |> Query.fromHtml
                    in
                    -- Without a preview thumbnail the video renders live either way, so what tells them apart is the click.
                    Expect.all
                        [ \_ -> viewWith MediaRenderer.init |> Query.find [ Selector.tag "rellm-video" ] |> Query.hasNot [ Selector.attribute (Html.Attributes.attribute "data-user-started" "") ]
                        , \_ ->
                            viewWith (MediaRenderer.update (MediaRenderer.PlayClicked "m1") MediaRenderer.init)
                                |> Query.find [ Selector.tag "rellm-video" ]
                                |> Query.has [ Selector.attribute (Html.Attributes.attribute "data-user-started" "") ]
                        ]
                        ()
            , test "carries its media's id, and its enlarge button opens the media viewer like tapping an image does" <|
                \_ ->
                    Html.div []
                        [ MediaRenderer.view MediaRenderer.Small
                            MediaRenderer.ToWidthAndHeight
                            (RellmServerFactory.connected "rellm.org")
                            Nothing
                            True
                            MediaRenderer.init
                            (\_ -> "play")
                            (\id -> "open " ++ id)
                            (media "video/mp4" "https://rellm.org/media/m1")
                        ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "rellm-video" ]
                        |> Expect.all
                            [ Query.has [ Selector.attribute (Html.Attributes.attribute "data-media-id" "m1") ]
                            , Event.simulate (Event.custom "rellm-video-enlarge" (Encode.object [])) >> Event.expect "open m1"
                            ]
            , test "naturalVideo is what the viewer plays: the Natural-size URL, an HLS poster, and a 16:9 guess without a size" <|
                \_ ->
                    let
                        natural : { src : String, poster : Maybe String, aspectRatio : Float }
                        natural =
                            MediaRenderer.naturalVideo (RellmServerFactory.connected "rellm.org")
                                Nothing
                                (media "video/*" "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/playlist.m3u8")
                    in
                    Expect.equal
                        ( "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/playlist.m3u8"
                        , Just "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/thumbnail.jpg"
                        , 16 / 9
                        )
                        ( natural.src, natural.poster, natural.aspectRatio )
            , test "videoDownloadSizes lists the conversions it has, smallest first, and always the original" <|
                \_ ->
                    let
                        sized : List MediaConversion -> MediaReference
                        sized conversions =
                            { defaultMediaReference | sizes = List.map (\conversion -> { defaultMediaSize | conversion = conversion }) conversions }
                    in
                    Expect.all
                        [ \_ -> MediaRenderer.videoDownloadSizes (sized [ MEDIACONVERSIONORIGINAL ]) |> Expect.equal [ "original" ]
                        , \_ -> MediaRenderer.videoDownloadSizes (sized [ MEDIACONVERSIONLARGE, MEDIACONVERSIONORIGINAL, MEDIACONVERSIONSMALL ]) |> Expect.equal [ "small", "large", "original" ]
                        ]
                        ()
            , test "a video's card takes the video's own shape, within reason, or is marked to learn it from the preview" <|
                \_ ->
                    let
                        card : Maybe Float -> Query.Single ()
                        card ratio =
                            Html.div [ MediaRenderer.videoCardShape { defaultMediaReference | sizes = [ { defaultMediaSize | conversion = MEDIACONVERSIONORIGINAL, aspectRatio = ratio } ] } ] []
                                |> Query.fromHtml

                        learns : Selector.Selector
                        learns =
                            Selector.attribute (Html.Attributes.attribute "data-learn-shape" "")
                    in
                    Expect.all
                        [ \_ -> card (Just 0.5625) |> Query.has [ Selector.style "aspect-ratio" "0.5625" ]
                        , \_ -> card (Just 0.5625) |> Query.hasNot [ learns ]
                        , \_ -> card (Just 20) |> Query.has [ Selector.style "aspect-ratio" "4" ]
                        , \_ -> card (Just 0) |> Query.has [ learns ]
                        , \_ -> card Nothing |> Query.has [ learns ]
                        ]
                        ()
            , test "a video on one of our servers says which, and what it can be downloaded as; a URL-only one doesn't" <|
                \_ ->
                    let
                        ours : MediaReference
                        ours =
                            media "video/mp4" ""
                                |> (\m -> { m | url = Nothing })

                        viewOf : MediaReference -> Query.Single ()
                        viewOf mediaReference =
                            Html.div []
                                [ MediaRenderer.view MediaRenderer.Small
                                    MediaRenderer.ToWidthAndHeight
                                    (RellmServerFactory.connected "rellm.org")
                                    Nothing
                                    True
                                    MediaRenderer.init
                                    (\_ -> ())
                                    (\_ -> ())
                                    mediaReference
                                ]
                                |> Query.fromHtml
                                |> Query.find [ Selector.tag "rellm-video" ]
                    in
                    Expect.all
                        [ \_ ->
                            viewOf ours
                                |> Expect.all
                                    [ Query.has [ Selector.attribute (Html.Attributes.attribute "data-host" "rellm.org") ]
                                    , Query.has [ Selector.attribute (Html.Attributes.attribute "data-downloads" "original") ]
                                    ]
                        , \_ -> viewOf (media "video/mp4" "https://mastodon.social/v.mp4") |> Query.hasNot [ Selector.attribute (Html.Attributes.attribute "data-host" "rellm.org") ]
                        ]
                        ()
            , test "of a server that streams says where its stream is" <|
                \_ -> renderFrom (RellmServerFactory.streaming "rellm.org") (ownVideo "video/mp4") |> Query.has [ streamAttribute ]
            , test "of a server that doesn't stream has no stream" <|
                \_ -> render (ownVideo "video/mp4") |> Query.hasNot [ streamAttribute ]
            , test "that is WebM, which can't be streamed, has no stream" <|
                \_ -> renderFrom (RellmServerFactory.streaming "rellm.org") (ownVideo "video/webm") |> Query.hasNot [ streamAttribute ]
            , test "from elsewhere has no stream" <|
                \_ -> renderFrom (RellmServerFactory.streaming "rellm.org") (media "video/mp4" "https://mastodon.social/v.mp4") |> Query.hasNot [ streamAttribute ]
            , test "always plays inline (iOS Safari otherwise goes fullscreen when it is played), preloaded or not" <|
                \_ ->
                    render (media "video/mp4" "https://rellm.org/media/m1")
                        |> Query.find [ Selector.tag "video" ]
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "playsinline" "true") ]
            , test "an ordinary video has no poster of its own" <|
                \_ ->
                    render (media "video/mp4" "https://rellm.org/media/m1")
                        |> Query.find [ Selector.tag "video" ]
                        |> Query.hasNot [ Selector.attribute (Html.Attributes.attribute "poster" "") ]
            ]
        , describe "a video still being processed"
            [ test "says so while it has only its original" <|
                \_ -> render (withProcessed (Just False) (ownVideo "video/mp4")) |> Query.has [ processingNote ]
            , test "doesn't once its copies are there, or were deleted" <|
                \_ ->
                    Expect.all
                        [ \_ -> render (withProcessed (Just True) (ownVideo "video/mp4")) |> Query.hasNot [ processingNote ]

                        -- An edit: the copies are made again while the earlier ones are served.
                        , \_ -> render (withProcessed (Just False) (withPreview (ownVideo "video/mp4"))) |> Query.hasNot [ processingNote ]
                        ]
                        ()
            , test "says nothing of what no server converts, or doesn't tell" <|
                \_ ->
                    Expect.all
                        [ \_ -> render (withProcessed (Just False) (ownVideo "video/x-matroska")) |> Query.hasNot [ processingNote ]
                        , \_ -> render (withProcessed (Just False) (media "video/mp4" "https://mastodon.social/v.mp4")) |> Query.hasNot [ processingNote ]
                        , \_ -> render (ownVideo "video/mp4") |> Query.hasNot [ processingNote ]
                        ]
                        ()
            ]
        , test "an image isn't wrapped" <|
            \_ ->
                render (media "image/jpeg" "https://rellm.org/media/m2")
                    |> Query.hasNot [ Selector.tag "rellm-video" ]
        ]
