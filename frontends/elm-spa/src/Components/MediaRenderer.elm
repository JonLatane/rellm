module Components.MediaRenderer exposing (MediaSize(..), Model, Msg(..), ResolutionTier(..), SizeConstraint(..), contentTypeOf, init, naturalVideo, streamUrl, posterFrame, processingNote, videoCardShape, videoDownloadSizes, videoPosterUrl, update, view, viewAutoplay, viewInPost, viewWithResolution, authorizedUrl, coverArtUrl, thumbnailUrl, url)

{-| Renders a single `Proto.Rellm.MediaReference` -- an image, a video, or
(for anything else, e.g. a PDF) a browser-native `<object>` embed with a
download-link fallback for content types the browser can't render inline.

Takes a `Sizing` telling it how big to allow itself to get (see
`.media-renderer-*` in `media.css`) -- either way the media keeps its own
intrinsic aspect ratio (portrait, landscape, square, whatever); nothing here
ever stretches or crops it into a fixed box:

  - `Natural` caps it by the container's own width and a generous viewport-relative
    height (used for a post's single "focus" media item).
  - `Compact` instead caps both width and height to the same small square,
    so it ends up as narrow or as short as its own ratio calls for (used for
    every thumbnail in `Components.MultiMediaRenderer`'s scrolling strip and
    its `preview`).
  - `ExtraSmall` is the same width cap as `Compact`, just half its height --
    for contexts even tighter on vertical space than an ordinary preview
    (used by `Shared.StarredPanel`'s post rows, see
    `Components.MultiMediaRenderer.previewExtraSmall`).

Social embed providers (Twitter/Instagram/etc.) key off `Post.link`, not
`MediaReference`, and are handled one level up (see `SocialMediaEmbed`); video
uses no player library -- a plain HTML5 `<video>` covers the same MIME types Rellm
actually serves media as (plus Bluesky's HLS playlists, which `public/index.html`
hands to hls.js). Playback controls come from `<rellm-video>`, the custom element
every video is wrapped in (see `public/rellm-video.js`): the same bottom bar -- play/pause,
seek, time, mute, fullscreen -- for Rellm, Bluesky and Mastodon videos, instead of each
browser's native `controls`.

`onImageClicked` fires (with `media.id`) only for images -- tapping a video just
plays/pauses/scrubs it in place through those controls (see `Shared.MediaViewerPanel`,
the only caller today: tapping an image opens it fullscreen there).

`viewAutoplay` is the same rendering, just with a video's `autoplay`/`muted`/
`playsinline` set -- see its own doc.


## Click-to-play video previews

`view`/`viewAutoplay` also take `preloadVideo : Bool` and a play-clicked state (`Model`, read via
`isPlaying`/dispatched via `onPlayClicked`): when `preloadVideo` is `False` and video-only
`VIDEO_PREVIEW_THUMBNAIL_*` poster sizes exist for `media` (see `MediaConversion`'s own doc in
`media.proto`), a video renders as that poster `<img>` with a play button overlaid instead of a
live `<video>` element -- until `onPlayClicked` fires (from tapping the button) and the caller's
`Model` records `media.id` as playing, at which point it renders as a real (autoplaying, since a
click just asked for it) `<video>` from then on. This exists so a feed with several video posts
doesn't mount/preload several `<video>` elements at once -- see `Components.MultiMediaRenderer`'s
own doc for how `preloadVideo` gets decided (`True` only for the first media item of a given
Post/Event). `preloadVideo = True` (or no thumbnail available yet, e.g. not `processed`) skips all
of this and renders a live `<video>` immediately, same as before this existed.

Audio works the same way with `AUDIO_PREVIEW_THUMBNAIL_*` (square `image/png` waveforms, which
the CSS squashes vertically -- see `.media-renderer-audio-preview-image` in `media.css`), except the
waveform stays on screen once play is clicked, with a live (autoplaying) `<audio controls>` strip
beneath it, since there's no frame to "replace" the way a playing video replaces its poster.

`Model`/`Msg`/`update` are deliberately just a thin `Set String` of "clicked to play" media ids --
a single instance lives in `Shared.Model` (`Shared.Msg.MediaRendererMsg`, mirroring
`Shared.StarredPanel`/`Shared.MediaViewerPanel`'s own single-shared-instance panels), so every
caller reads/dispatches through it rather than owning a duplicate copy, and a video already
clicked-to-play in one place (e.g. a pinned post) shows as playing anywhere else it's also
rendered.

-}

import Html exposing (Html, a, audio, button, div, img, input, node, object, span, text, video)
import Html.Attributes exposing (alt, attribute, class, controls, href, property, src, style, target, type_)
import Html.Events exposing (on, onClick)
import Json.Decode as Decode
import Json.Encode as Encode
import Proto.Rellm as Rellm exposing (MediaReference, defaultMediaReference)
import Proto.Rellm.MediaConversion exposing (MediaConversion(..))
import Set exposing (Set)
import Shared.AccountsPanel.RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.Conversions exposing (int64ToInt)
import Shared.Federation.VideoPoster as VideoPoster
import UI.Glyph as Glyph


{-| Which media ids have been clicked to play -- see the module doc's "Click-to-play video
previews" section. Deliberately opaque (not a bare `Set String` alias) so callers can't reach in
and mutate it directly, same reasoning as `Shared.StarredPanel.Model` etc.
-}
type Model
    = Model (Set String)


init : Model
init =
    Model Set.empty


type Msg
    = PlayClicked String


update : Msg -> Model -> Model
update msg (Model playing) =
    case msg of
        PlayClicked id ->
            Model (Set.insert id playing)


isPlaying : String -> Model -> Bool
isPlaying id (Model playing) =
    Set.member id playing


{-| The `MEDIACONVERSIONORIGINAL` entry of `media.sizes`, if present -- generic over any record
carrying a `sizes` field (both `Proto.Rellm.Media` and `MediaReference` do), so it works for
either. Every `Media`/`MediaReference` this frontend ever renders should have one (the original
upload itself), but a `Nothing` here (e.g. `url`-only, externally-hosted media, once that's
actually populated) just falls back to an empty content type / no aspect ratio below.
-}
originalSize : { a | sizes : List Rellm.MediaSize } -> Maybe Rellm.MediaSize
originalSize media =
    media.sizes
        |> List.filter (\size -> size.conversion == MEDIACONVERSIONORIGINAL)
        |> List.head


{-| The original upload's MIME content type -- replaces the old flat `Media.contentType`/
`MediaReference.contentType` fields, now tracked per-size (see `Proto.Rellm.MediaSize`).
-}
contentTypeOf : { a | sizes : List Rellm.MediaSize } -> String
contentTypeOf media =
    originalSize media
        |> Maybe.map .contentType
        |> Maybe.withDefault ""


{-| The original upload's aspect ratio (width / height) -- replaces the old flat
`MediaReference.aspectRatio` field, now tracked per-size (see `Proto.Rellm.MediaSize`).
-}
aspectRatioOf : { a | sizes : List Rellm.MediaSize } -> Maybe Float
aspectRatioOf media =
    originalSize media |> Maybe.andThen .aspectRatio


{-| Whether a video's server is still making its first copies (smaller ones, a preview picture). Until then there is only the
original, which may start slowly or not play everywhere, so the video says so (`processingNote`). `processed` is unset by a server
from before the field, and false again after an edit, when the earlier copies are still there. The native apps' `VideoProcessing`
are the twins.
-}
stillProcessing : { a | sizes : List Rellm.MediaSize, url : Maybe String, processed : Maybe Bool } -> Bool
stillProcessing media =
    case media.sizes of
        [ only ] ->
            (media.processed == Just False)
                && (media.url == Nothing)
                && (only.conversion == MEDIACONVERSIONORIGINAL)
                && List.member only.contentType [ "video/mp4", "video/quicktime", "video/webm" ]

        _ ->
            False


{-| "Still processing…" over the top of a video that is (`stillProcessing`), else nothing.
-}
processingNote : { a | sizes : List Rellm.MediaSize, url : Maybe String, processed : Maybe Bool } -> Html msg
processingNote media =
    if stillProcessing media then
        span [ class "media-processing-note" ] [ text "Still processing…" ]

    else
        text ""


type MediaSize
    = Natural
    | Small
    | ExtraSmall


{-| Which of an image/video's two dimensions (see `.media-renderer-to-*` in
`media.css`) gets scaled to its `Sizing`'s bound, with the other left free to
whatever its own aspect ratio calls for -- `ToWidthAndHeight` (the default
everywhere except `Components.MultiMediaRenderer`'s scrolling strip) instead
bounds both, same as before this type existed.
-}
type SizeConstraint
    = ToHeight
    | ToWidthAndHeight


view : MediaSize -> SizeConstraint -> RellmServer -> Maybe RellmAccount -> Bool -> Model -> (String -> msg) -> (String -> msg) -> MediaReference -> Html msg
view =
    viewHelper False Nothing


{-| Same as `view`, except the stored rendition actually fetched (image/video `?size=`, or a video's
`VIDEO_PREVIEW_THUMBNAIL_*` poster) is `tier`'s, independent of `MediaSize`'s own CSS sizing -- for
callers (e.g. `Shared.MyMediaPanel`'s continuously zoomable grid) whose rendered size doesn't line
up with one of `MediaSize`'s three fixed steps, so they'd rather not download a bigger copy than
they're displaying.
-}
viewWithResolution : ResolutionTier -> MediaSize -> SizeConstraint -> RellmServer -> Maybe RellmAccount -> Bool -> Model -> (String -> msg) -> (String -> msg) -> MediaReference -> Html msg
viewWithResolution tier =
    viewHelper False (Just tier)


{-| Same as `view`, except a video renders with `autoplay`/`muted`/`playsinline`
set, so it starts playing (silently) as soon as it's mounted, rather than
waiting for a tap on its native controls -- used by `Shared.MediaViewerPanel`
for whichever media is actually on stage (never its own hidden preload
elements -- an invisible video isn't something the user is watching, so
starting playback -- and burning bandwidth -- on one would be pure waste).
`muted` is required for `autoplay` to actually take effect at all in every
browser tested (Chrome/Safari both silently ignore unmuted autoplay unless
it's the direct, synchronous result of a user gesture, which a virtual-dom-
inserted element never counts as, even from a click handler) -- the "tap
controls to unmute" affordance this leaves in place mirrors how e.g.
Twitter/Instagram's own feed autoplay behaves. `playsinline` is iOS Safari's
own opt-out from its default of forcing fullscreen for `autoplay` video,
without which it wouldn't play in this panel's own frame at all. `muted`
isn't in `elm/html`'s own `Html.Attributes` (unlike `autoplay`/`controls`),
and needs setting via `property` rather than `attribute` regardless -- see
`autoplayAttributes`'s own doc.
-}
viewAutoplay : MediaSize -> SizeConstraint -> RellmServer -> Maybe RellmAccount -> Bool -> Model -> (String -> msg) -> (String -> msg) -> MediaReference -> Html msg
viewAutoplay =
    viewHelper True Nothing


{-| `view` for a post's (or event's) media -- `Components.MultiMediaRenderer`. Identical except for audio on one of our own
servers: it renders as its waveform with a play button, and tapping it opens the track in the app-wide audio player
(`Shared.AudioPlayerPanel`, the bar over the page) rather than mounting an `<audio>` strip in the post. `public/rellm-media.js`
turns the click on `data-rellm-open-in-player` into the same `rellm-audio-handoff` a playing card makes. A federated
attachment (an external `url`, no server of ours to fetch it from) keeps the inline `<audio>`, since the bar can't open it.
The media viewer and the media lists use plain `view`: they have a player of their own.
-}
viewInPost : MediaSize -> SizeConstraint -> RellmServer -> Maybe RellmAccount -> Bool -> Model -> (String -> msg) -> (String -> msg) -> MediaReference -> Html msg
viewInPost mediaSize sizeConstraint server maybeAccount preloadVideo playState onPlayClicked onImageClicked media =
    if String.startsWith "audio/" (contentTypeOf media) && media.url == Nothing && server.frontendHost /= "" then
        let
            tier : ResolutionTier
            tier =
                thumbnailTier Nothing mediaSize

            sizeClass : String
            sizeClass =
                mediaSizeClass mediaSize ++ " " ++ sizeConstraintClass sizeConstraint

            title : String
            title =
                Maybe.withDefault "Audio" media.name
        in
        div
            [ class "media-renderer-audio-preview media-renderer-audio-in-player"
            , attribute "data-rellm-open-in-player" ""
            , attribute "data-media-id" media.id
            , attribute "data-host" server.frontendHost
            ]
            [ if media.sizes |> List.any (\size -> size.conversion == audioPreviewThumbnailConversion tier) then
                div [ class "media-renderer-audio-waveform" ]
                    [ img
                        [ class ("media-renderer-audio-preview-image " ++ sizeClass)
                        , src (thumbnailUrl "audio" tier server maybeAccount media)
                        , alt title
                        , attribute "loading" "lazy"
                        ]
                        []
                    ]

              else
                -- Not processed yet (or no waveform made): a plain tile of the same size, with the title.
                div [ class ("media-renderer-audio-preview-image media-renderer-audio-placeholder " ++ sizeClass) ] [ span [] [ text title ] ]
            , button
                [ class "media-renderer-play-button"
                , attribute "aria-label" ("Play " ++ title ++ " in the audio player")
                , attribute "title" "Play in the audio player"
                ]
                [ text Glyph.play ]
            ]

    else
        view mediaSize sizeConstraint server maybeAccount preloadVideo playState onPlayClicked onImageClicked media


viewHelper : Bool -> Maybe ResolutionTier -> MediaSize -> SizeConstraint -> RellmServer -> Maybe RellmAccount -> Bool -> Model -> (String -> msg) -> (String -> msg) -> MediaReference -> Html msg
viewHelper forceAutoplay tierOverride mediaSize sizeConstraint server maybeAccount preloadVideo playState onPlayClicked onImageClicked media =
    let
        mediaUrl : String
        mediaUrl =
            url (imageTier tierOverride mediaSize) server maybeAccount media

        sizeClass : String
        sizeClass =
            mediaSizeClass mediaSize ++ " " ++ sizeConstraintClass sizeConstraint
    in
    case String.split "/" (contentTypeOf media) |> List.head |> Maybe.withDefault "" of
        "image" ->
            img
                (List.filterMap identity
                    [ Just (class ("media-renderer-image " ++ sizeClass))
                    , Just (src mediaUrl)
                    , Just (alt (Maybe.withDefault "" media.name))
                    , Just (onClick (onImageClicked media.id))
                    , Just (attribute "loading" "lazy")
                    , aspectRatioStyle media
                    ]
                )
                []

        "video" ->
            let
                -- The `VIDEO_PREVIEW_THUMBNAIL_*` conversion matching `mediaSize`, if `media`
                -- actually has one (see `MediaConversion`'s own doc for why every video gets all 3
                -- tiers together, or none at all).
                hasPreviewThumbnail : Bool
                hasPreviewThumbnail =
                    media.sizes |> List.any (\size -> size.conversion == previewThumbnailConversion thumbTier)

                thumbTier : ResolutionTier
                thumbTier =
                    thumbnailTier tierOverride mediaSize

                clickedToPlay : Bool
                clickedToPlay =
                    isPlaying media.id playState

                -- A live `<video>` renders whenever the caller asked for one up front
                -- (`preloadVideo`), there's no poster to show instead (a not-yet-`processed` video,
                -- or one uploaded before this feature existed), or the user already tapped the play
                -- button on this exact item.
                showAsVideo : Bool
                showAsVideo =
                    preloadVideo || not hasPreviewThumbnail || clickedToPlay
            in
            if showAsVideo then
                let
                    -- A just-clicked-to-play video always autoplays (muted, same trick
                    -- `viewAutoplay` already relies on -- see its own doc), even under plain
                    -- `view`, so tapping the play button actually starts playback rather than
                    -- swapping in a paused `<video>` the user has to press play on again.
                    -- `viewAutoplay`'s own `forceAutoplay` behaves as before regardless.
                    autoplay : Bool
                    autoplay =
                        forceAutoplay || (not preloadVideo && clickedToPlay)
                in
                -- `<rellm-video>` (`public/rellm-video.js`) draws the playback controls over the bottom of the
                -- `<video>` it wraps -- the same for a Rellm, Bluesky or Mastodon video, instead of each
                -- browser's own `controls`. Its chrome lives in a shadow root, out of Elm's way.
                node "rellm-video"
                    (List.filterMap identity
                        [ Just (class "media-renderer-video-frame")
                        , Just (attribute "data-media-size" (mediaSizeName mediaSize))
                        , Just (attribute "data-media-id" media.id)

                        -- A video on one of our servers says which one, and what it can be downloaded as: what the miniplayer's
                        -- Download/Share popover needs (`public/rellm-video.js` passes them on with the miniplayer request).
                        , if media.url == Nothing && server.frontendHost /= "" then
                            Just (attribute "data-host" server.frontendHost)

                          else
                            Nothing
                        , if media.url == Nothing && server.frontendHost /= "" then
                            Just (attribute "data-downloads" (String.join "," (videoDownloadSizes media)))

                          else
                            Nothing

                        -- A long video changes from its MP4 to this as it is started (`public/rellm-video.js`).
                        , if media.url == Nothing && contentTypeOf media /= "video/webm" then
                            Maybe.map (attribute "data-stream-src") (streamUrl server maybeAccount media.id)

                          else
                            Nothing

                        -- The enlarge button (`public/rellm-video.js`) opens the media viewer, as tapping an image does.
                        , Just (on "rellm-video-enlarge" (Decode.succeed (onImageClicked media.id)))

                        -- A video someone pressed play on (it then autoplays, muted) is theirs to keep watching -- it follows
                        -- them to the miniplayer when they leave the page -- unlike a silent autoplay preview.
                        , if clickedToPlay then
                            Just (attribute "data-user-started" "")

                          else
                            Nothing
                        ]
                    )
                    [ video
                        (List.filterMap identity
                            [ Just (class ("media-renderer-video " ++ sizeClass))
                            , Just
                                (attribute "preload"
                                    (if autoplay then
                                        "auto"

                                     else
                                        "metadata"
                                    )
                                )
                            , Just (src (mediaUrl ++ previewTimeFragment media))

                            -- Always inline: without it iOS Safari takes any video that is played (rather than autoplayed) to
                            -- fullscreen, though `<rellm-video>` has its own fullscreen button.
                            , Just (attribute "playsinline" "true")
                            , Maybe.map (attribute "poster") (VideoPoster.posterUrl mediaUrl)
                            , aspectRatioStyle media
                            ]
                            ++ (if autoplay then
                                    autoplayAttributes

                                else
                                    []
                               )
                        )
                        [ text "Your browser doesn't support embedded video." ]
                    , processingNote media
                    ]

            else
                div [ class "media-renderer-video-preview" ]
                    [ img
                        (List.filterMap identity
                            [ Just (class ("media-renderer-image media-renderer-video-preview-image " ++ sizeClass))
                            , Just (src (thumbnailUrl "video" thumbTier server maybeAccount media))
                            , Just (alt (Maybe.withDefault "" media.name))
                            , Just (onClick (onPlayClicked media.id))
                            , Just (attribute "loading" "lazy")
                            , aspectRatioStyle media
                            ]
                        )
                        []
                    , button
                        [ class "media-renderer-play-button"
                        , onClick (onPlayClicked media.id)
                        , attribute "aria-label" "Play video"
                        ]
                        [ text Glyph.play ]
                    ]

        "audio" ->
            let
                thumbTier : ResolutionTier
                thumbTier =
                    thumbnailTier tierOverride mediaSize

                hasWaveform : Bool
                hasWaveform =
                    media.sizes |> List.any (\size -> size.conversion == audioPreviewThumbnailConversion thumbTier)

                clickedToPlay : Bool
                clickedToPlay =
                    isPlaying media.id playState

                -- Mirrors the video branch: a live `<audio>` only mounts (preloading, autoplaying)
                -- when asked for up front, when there's no waveform to show instead, or once the
                -- user taps play -- but the waveform itself stays put either way.
                showAsAudio : Bool
                showAsAudio =
                    preloadVideo || not hasWaveform || clickedToPlay

                -- The cover art picked for the track (an image of its own) wins over what's embedded.
                chosenCoverArt : Maybe String
                chosenCoverArt =
                    media.metadata |> Maybe.andThen .coverArtMediaId

                -- The file's embedded cover art, if the server extracted any. Shown only in the media
                -- viewer (see `media.css`); lists/posts keep their compact waveform-only layout.
                coverArt : List (Html msg)
                coverArt =
                    if chosenCoverArt /= Nothing || (media.sizes |> List.any (\size -> size.conversion == AUDIOCOVERARTMEDIUM)) then
                        [ img
                            [ class "media-renderer-audio-cover"
                            , src
                                (case chosenCoverArt of
                                    Just coverArtId ->
                                        coverArtUrl server maybeAccount coverArtId

                                    Nothing ->
                                        authorizedUrl [ "size=audio_cover_art_medium" ] server maybeAccount media
                                )
                            , alt (Maybe.withDefault "" media.name)
                            ]
                            []
                        ]

                    else
                        []

                waveform : List (Html msg)
                waveform =
                    if hasWaveform then
                        [ div [ class "media-renderer-audio-waveform" ]
                            [ img
                                [ class ("media-renderer-audio-preview-image " ++ sizeClass)
                                , src (thumbnailUrl "audio" thumbTier server maybeAccount media)
                                , alt (Maybe.withDefault "" media.name)
                                , onClick (onPlayClicked media.id)
                                , attribute "loading" "lazy"
                                ]
                                []

                            -- Playback progress: `public/index.html` sets `--audio-progress` (0..1) on the
                            -- `.media-renderer-audio-preview` ancestor as the `<audio>` plays/seeks.
                            , div [ class "media-renderer-audio-progress" ] []
                            ]
                        ]

                    else
                        []

                playButton : List (Html msg)
                playButton =
                    if showAsAudio then
                        []

                    else
                        [ button
                            [ class "media-renderer-play-button"
                            , onClick (onPlayClicked media.id)
                            , attribute "aria-label" "Play audio"
                            ]
                            [ text Glyph.play ]
                        ]

                player : List (Html msg)
                player =
                    if showAsAudio then
                        let
                            autoplay : Bool
                            autoplay =
                                forceAutoplay || (not preloadVideo && clickedToPlay)

                            -- What `public/rellm-media.js` needs to hand this track to `Shared.AudioPlayerPanel` (which fetches it by id):
                            -- its id and the server it lives on. Not for a federated attachment (an external `url`, no server of ours).
                            handoffAttributes : List (Html.Attribute msg)
                            handoffAttributes =
                                if media.url == Nothing && server.frontendHost /= "" then
                                    [ attribute "data-media-id" media.id, attribute "data-host" server.frontendHost ]

                                else
                                    []
                        in
                        [ -- Only shown inside the media viewer (see `media.css`); `public/index.html` keeps
                          -- it in sync with, and seeks, the `<audio>` below.
                          input [ class "media-renderer-audio-slider", type_ "range", Html.Attributes.min "0", Html.Attributes.max "1000", Html.Attributes.value "0", attribute "aria-label" "Seek" ] []
                        , audio
                            ([ class ("media-renderer-audio " ++ sizeClass)
                             , controls True
                             , attribute "preload"
                                (if autoplay then
                                    "auto"

                                 else
                                    "metadata"
                                )
                             , src mediaUrl
                             ]
                                ++ handoffAttributes
                                ++ (if autoplay then
                                        [ Html.Attributes.autoplay True ]

                                    else
                                        []
                                   )
                            )
                            [ text "Your browser doesn't support embedded audio." ]

                        -- Shown while it plays (`public/rellm-media.js` marks the card `is-playing`): moves the track to the
                        -- audio bar, as navigating away from the page does -- just as a video moves to the miniplayer.
                        , button
                            [ class "media-renderer-audio-handoff"
                            , attribute "data-rellm-handoff" ""
                            , attribute "aria-label" "Play in the audio player"
                            , attribute "title" "Play in the audio player"
                            ]
                            [ text "\u{2193}" ]
                        ]

                    else
                        []
            in
            div [ class "media-renderer-audio-preview" ]
                (coverArt ++ waveform ++ playButton ++ player)

        _ ->
            object [ class ("media-renderer-object " ++ sizeClass), attribute "data" mediaUrl, type_ (contentTypeOf media) ]
                [ div [ class "media-renderer-fallback" ]
                    [ text ("Can't preview " ++ contentTypeOf media ++ " here. ")
                    , a [ href mediaUrl, target "_blank" ] [ text "Download it instead." ]
                    ]
                ]


{-| `autoplay`/`muted`/`playsinline` for `viewHelper`'s autoplaying branches (`viewAutoplay`, and
any `view` item just clicked to play -- see `viewHelper`'s own `autoplay` binding) -- see
`viewAutoplay`'s own doc for why each is needed. `muted` has
to be `property`, not `attribute`: the `muted` _content_ attribute only sets
a `<video>`'s default muted state as parsed from literal HTML source: setting
it via `setAttribute` (what `Html.Attributes.attribute` boils down to) on an
already-constructed element -- exactly how virtual-dom always creates this
one -- does nothing, in every browser tested; only the `.muted` _IDL
property_ (what `Html.Attributes.property`/`boolProperty` -- see `autoplay`'s
own elm/html source -- assign instead) actually mutes an existing element.
`elm/html` doesn't expose `muted` itself the way it does `autoplay`/
`controls`/`loop`, so it's built here directly.
-}
autoplayAttributes : List (Html.Attribute msg)
autoplayAttributes =
    [ Html.Attributes.autoplay True
    , property "muted" (Encode.bool True)
    , attribute "playsinline" "true"
    ]


{-| `MediaSize` as `<rellm-video>`'s `data-media-size`: only `small`/`extra-small` (thumbnails) get its
enlarge button, which opens the media viewer on the video.
-}
mediaSizeName : MediaSize -> String
mediaSizeName mediaSize =
    case mediaSize of
        Natural ->
            "natural"

        Small ->
            "small"

        ExtraSmall ->
            "extra-small"


mediaSizeClass : MediaSize -> String
mediaSizeClass mediaSize =
    case mediaSize of
        Natural ->
            "media-renderer-natural"

        Small ->
            "media-renderer-small"

        ExtraSmall ->
            "media-renderer-extra-small"


sizeConstraintClass : SizeConstraint -> String
sizeConstraintClass sizeConstraint =
    case sizeConstraint of
        ToHeight ->
            "media-renderer-to-height"

        ToWidthAndHeight ->
            "media-renderer-to-width-and-height"


{-| The CSS `aspect-ratio` for `media`, from `MediaReference.aspectRatio` (width / height, set by
the backend's `convert_media_sizes` job once it's read the media's actual dimensions -- see
`protos/media.proto`). Reserves the right amount of space for an image/video whose own
`width`/`height` are left `auto` by `media.css`, so the page doesn't jump once it finishes loading
and the browser learns its real intrinsic size. `Nothing` (not yet processed, or a content type
the job doesn't inspect) just leaves sizing to load as before.
-}
aspectRatioStyle : MediaReference -> Maybe (Html.Attribute msg)
aspectRatioStyle media =
    aspectRatioOf media
        |> Maybe.map (\ratio -> style "aspect-ratio" (String.fromFloat ratio))


{-| The shape of a video's card on the Video page (`Components.MediaFeed`): the video's own, so its preview is the whole picture and
opening it changes nothing but its size (one too tall for the page is cut down to it, see media\_pages.css). Never so long or tall that
the card's buttons have no room. A video whose shape its server doesn't say gets that of its preview, once `<card-columns>`
(`public/index.html`) has seen it. The native apps' `VideoShape`.
-}
videoCardShape : MediaReference -> Html.Attribute msg
videoCardShape media =
    case aspectRatioOf media of
        Just ratio ->
            if ratio > 0 then
                style "aspect-ratio" (String.fromFloat (clamp 0.3 4 ratio))

            else
                attribute "data-learn-shape" ""

        Nothing ->
            attribute "data-learn-shape" ""


{-| A Media Fragments URI (`#t=<seconds>`) selecting the timestamp a `<video>` should show as its
preview/poster frame, per `media.metadata.videoPreviewTimeMs` -- empty (no fragment) if unset,
which leaves the browser's default first-frame preview in place. `npt-sec` (the fragment's time
format) is specified in whole-or-decimal seconds, so milliseconds are rendered as a fraction of a
second (1456ms -> "#t=1.456") rather than truncated to whole seconds. `videoPreviewTimeMs` is a
protobuf `uint64` (`Protobuf.Types.Int64.Int64` in Elm) -- `int64ToInt` unpacks it, safe here since
a video preview timestamp never approaches the 32-bit-until-2038 ceiling that caveat is about.
-}
previewTimeFragment : MediaReference -> String
previewTimeFragment media =
    media.metadata
        |> Maybe.andThen .videoPreviewTimeMs
        |> Maybe.map (\ms -> "#t=" ++ String.fromFloat (toFloat (int64ToInt ms) / 1000))
        |> Maybe.withDefault ""


{-| The `size=` values `media` (a video) can be downloaded in, smallest first: each stored conversion, then the original (always
there). What the Download/Share popover lists (`Shared.AudioPlayerPanel`).
-}
videoDownloadSizes : MediaReference -> List String
videoDownloadSizes media =
    [ ( MEDIACONVERSIONSMALL, "small" ), ( MEDIACONVERSIONMEDIUM, "medium" ), ( MEDIACONVERSIONLARGE, "large" ) ]
        |> List.filter (\( conversion, _ ) -> List.any (\size -> size.conversion == conversion) media.sizes)
        |> List.map Tuple.second
        |> (\stored -> stored ++ [ "original" ])


{-| The still a card (the Video page's, My Media's) shows for a video: a Rellm video's generated
`VIDEO_PREVIEW_THUMBNAIL_MEDIUM` (if the server has made one -- without it `size=` would just serve the whole video),
or, for a Mastodon/Bluesky video (it has an external `url`), the poster `Shared.Federation.VideoPoster` finds from that
URL. `Nothing` when there's neither, and the card shows a placeholder (see `posterFrame`).
-}
videoPosterUrl : Maybe RellmServer -> Maybe RellmAccount -> MediaReference -> Maybe String
videoPosterUrl maybeServer maybeAccount media =
    case media.url of
        Just externalUrl ->
            VideoPoster.posterUrl externalUrl

        Nothing ->
            case maybeServer of
                Just server ->
                    if List.any (\size -> size.conversion == VIDEOPREVIEWTHUMBNAILMEDIUM) media.sizes then
                        Just (thumbnailUrl "video" TierMedium server maybeAccount media)

                    else
                        Nothing

                Nothing ->
                    Nothing


{-| The contents of a video card's thumbnail button: its `poster` still -- or `placeholder` (a glyph) while it has
none -- with the play glyph overlaid. Every video card (Rellm, Mastodon, Bluesky; the Video page, My Media) draws
its thumbnail this way, from `videoPosterUrl`.
-}
posterFrame : String -> Maybe String -> List (Html msg)
posterFrame placeholder poster =
    [ case poster of
        Just posterSrc ->
            img [ src posterSrc, attribute "alt" "", attribute "loading" "lazy" ] []

        Nothing ->
            span [ class "media-card-thumb-placeholder" ] [ text placeholder ]
    , span [ class "media-card-play" ] [ text Glyph.play ]
    ]


{-| What the media viewer plays a video from (`Shared.VideoPlayerPanel`'s player): its URL at the `Natural` size, the poster
(an HLS rendition has one), and its shape.
-}
naturalVideo : RellmServer -> Maybe RellmAccount -> MediaReference -> { src : String, poster : Maybe String, aspectRatio : Float }
naturalVideo server maybeAccount media =
    let
        src : String
        src =
            url (imageTier Nothing Natural) server maybeAccount media
    in
    { src = src
    , poster = VideoPoster.posterUrl src
    , aspectRatio = Maybe.withDefault (16 / 9) (aspectRatioOf media)
    }


{-| The HLS playlist of a video on `server`, if that server streams (`MediaSettings.hls_streaming_enabled`). A video it can't
stream (not converted yet, WebM) is a 404 there, and `public/rellm-video.js` then stays with the MP4.
-}
streamUrl : RellmServer -> Maybe RellmAccount -> String -> Maybe String
streamUrl server maybeAccount mediaId =
    if server.connected /= Nothing && (RellmServers.configurationOf server |> .mediaSettings |> Maybe.map .hlsStreamingEnabled |> Maybe.withDefault False) then
        Just (authorizedUrl [] server maybeAccount { defaultMediaReference | id = "hls/" ++ mediaId ++ "/master.m3u8" })

    else
        Nothing


{-| Authorized URL for `media`, mirroring `Components.Users.mediaReferenceUrl`
-- media may be visibility-restricted, so this may still 403 for a
`maybeAccount` (or anonymous request) that isn't allowed to see it. `Natural`
sizing requests the server's larger rendition (`?size=large`) since it's used
for a post's single "focus" media item, rather than the server's default
size.
-}
url : ResolutionTier -> RellmServer -> Maybe RellmAccount -> MediaReference -> String
url tier server maybeAccount media =
    let
        sizeParam : List String
        sizeParam =
            case tier of
                TierSmall ->
                    [ "size=small" ]

                TierMedium ->
                    []

                TierLarge ->
                    [ "size=large" ]
    in
    authorizedUrl sizeParam server maybeAccount media


{-| Authorized URL for `media`'s `VIDEO_PREVIEW_THUMBNAIL_*` poster frame (`kind` = `"video"`) or
`AUDIO_PREVIEW_THUMBNAIL_*` waveform (`kind` = `"audio"`) matching `mediaSize` --
the `view mediaSize` a caller would otherwise get, but a still `image/jpeg` instead of the video
itself (see `MediaConversion`'s own doc, and `backend/src/web/media.rs`'s `resolve_media_size` for
the `video_preview_small`/`_medium`/`_large` query values this requests). Only ever called once
`viewHelper` has already confirmed (via `previewThumbnailConversion`/`hasPreviewThumbnail`) that
size actually exists on `media` -- unlike `url`'s ordinary sizes, there's no sensible default/
fallback tier to request blindly, since an unrecognized `size` value resolves server-side to
`MEDIA_CONVERSION_MEDIUM`, which for a video is a differently-_sized video_, not a poster image.
-}
thumbnailUrl : String -> ResolutionTier -> RellmServer -> Maybe RellmAccount -> MediaReference -> String
thumbnailUrl kind tier server maybeAccount media =
    let
        tierName : String
        tierName =
            case tier of
                TierSmall ->
                    "small"

                TierMedium ->
                    "medium"

                TierLarge ->
                    "large"

        sizeParam : List String
        sizeParam =
            [ "size=" ++ kind ++ "_preview_" ++ tierName ]
    in
    authorizedUrl sizeParam server maybeAccount media


{-| The URL of an audio track's chosen cover art (`MediaMetadata.cover_art_media_id`, an image `Media` of its
own), at `size=medium`.
-}
coverArtUrl : RellmServer -> Maybe RellmAccount -> String -> String
coverArtUrl server maybeAccount coverArtMediaId =
    authorizedUrl [ "size=medium" ] server maybeAccount { defaultMediaReference | id = coverArtMediaId }


{-| Shared by `url`/`thumbnailUrl` -- `media`'s base `/media/{id}` URL plus `sizeParam` and (if
`maybeAccount` is signed in) an `authorization` query param. `media.url` (set by federated media --
`Shared.Federation.Mastodon`/`Bluesky`'s own `toPost`, see that field's own doc in
`protos/media.proto`) is used as-is instead whenever present: it's already a full, foreign URL, so
neither `server`'s own `/media/{id}` path nor a Rellm `authorization` token (meaningless to a
non-Rellm host) apply to it, and `sizeParam` has no federated-side equivalent to request either.
-}
authorizedUrl : List String -> RellmServer -> Maybe RellmAccount -> MediaReference -> String
authorizedUrl sizeParam server maybeAccount media =
    case media.url of
        Just externalUrl ->
            externalUrl

        Nothing ->
            let
                base : String
                base =
                    RellmServers.mediaUrl server media.id |> Maybe.withDefault ""

                authParam : List String
                authParam =
                    case maybeAccount of
                        Just account ->
                            [ "authorization=" ++ account.accessToken.token ]

                        Nothing ->
                            []
            in
            case sizeParam ++ authParam of
                [] ->
                    base

                params ->
                    base ++ "?" ++ String.join "&" params


{-| The `VIDEO_PREVIEW_THUMBNAIL_*` conversion matching `tier`.
-}
previewThumbnailConversion : ResolutionTier -> MediaConversion
previewThumbnailConversion tier =
    case tier of
        TierLarge ->
            VIDEOPREVIEWTHUMBNAILLARGE

        TierMedium ->
            VIDEOPREVIEWTHUMBNAILMEDIUM

        TierSmall ->
            VIDEOPREVIEWTHUMBNAILSMALL


{-| The `AUDIO_PREVIEW_THUMBNAIL_*` conversion matching `tier`.
-}
audioPreviewThumbnailConversion : ResolutionTier -> MediaConversion
audioPreviewThumbnailConversion tier =
    case tier of
        TierLarge ->
            AUDIOPREVIEWTHUMBNAILLARGE

        TierMedium ->
            AUDIOPREVIEWTHUMBNAILMEDIUM

        TierSmall ->
            AUDIOPREVIEWTHUMBNAILSMALL


{-| Which stored rendition to fetch -- `MEDIA_CONVERSION_SMALL`/`MEDIUM`/`LARGE` (320/800/1600 px) and
their `VIDEO_PREVIEW_THUMBNAIL_*`/`AUDIO_PREVIEW_THUMBNAIL_*` counterparts. Normally implied by `MediaSize` (see
`imageTier`/`thumbnailTier`); `viewWithResolution` overrides it.
-}
type ResolutionTier
    = TierSmall
    | TierMedium
    | TierLarge


{-| Tier for the image/video file itself: `Natural` requests `large`, everything else the server's
default (`medium`) -- unchanged from before `ResolutionTier` existed.
-}
imageTier : Maybe ResolutionTier -> MediaSize -> ResolutionTier
imageTier tierOverride mediaSize =
    case ( tierOverride, mediaSize ) of
        ( Just tier, _ ) ->
            tier

        ( Nothing, Natural ) ->
            TierLarge

        ( Nothing, _ ) ->
            TierMedium


{-| Tier for a video's poster: `Natural`'s `large`/`Small`'s `medium`/`ExtraSmall`'s `small`.
-}
thumbnailTier : Maybe ResolutionTier -> MediaSize -> ResolutionTier
thumbnailTier tierOverride mediaSize =
    case ( tierOverride, mediaSize ) of
        ( Just tier, _ ) ->
            tier

        ( Nothing, Natural ) ->
            TierLarge

        ( Nothing, Small ) ->
            TierMedium

        ( Nothing, ExtraSmall ) ->
            TierSmall
