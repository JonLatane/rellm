module Shared.AudioPlayerPanel exposing (CurrentVideo, Handoff, Model, Msg(..), Placement(..), TrackLink, VideoItem, currentMedia, currentVideo, handoffDecoder, handoffSubscription, hasNext, hasPrevious, inheritLinkData, init, notice, pendingLink, isExpanded, isLinkFragment, linkFragment, mediaFragment, queueIcon, subscriptions, trackLinkFromFragment, videoFragment, videoLinkFromFragment, viewerLinkFromFragment, update, view)

{-| A persistent, app-wide audio player -- the companion to `Shared.MediaViewerPanel`. Where the viewer is a
fullscreen, view-blocking carousel (with editing), this is a "now playing" bar docked to the bottom of the
page that keeps playing across route changes: prev / play-pause / next on the left, the track's waveform
(click to seek, with a progress tint) in the middle, and an expand arrow on the right. Expanded, it grows up
to 60% of the viewport height and shows the cover art (or a placeholder), title and artist -- plus an Edit button for the
item's owner/an Admin, which hands off to `Shared.MediaViewerPanel`'s own editor (see `Shared.update`).

The queue is the app's one queue, for audio *and* video: an entry is either a track (played here) or a video (`VideoItem`,
played by `Shared.VideoPlayerPanel`'s miniplayer, which `Shared.update` keeps showing whichever video is current). Starting
anything -- a track from the Audio page, a post card's audio or video handed over (`OpenAt`, `OpenVideo`) -- makes it the
current entry and puts the existing queue after it; Next/Prev and the end of an entry move through the queue, switching
between the bar and the miniplayer as the kinds change. The one real `<audio>`
element lives in `view` and is never unmounted, so playback survives navigation and autoplay permission
granted by the first tap carries over to every later track; its events feed `TimeUpdated`/
`PlayStateChanged`/`Ended`, and imperative commands (toggle, seek) go out through `Ports.controlAudioPlayer`.
The neighboring tracks of the queue are fetched ahead of time with hidden `preload` elements.

The queue pane (toggled from the expanded panel's top-left) lists the tracks to play, as the Audio page's track
chips; rows reorder with the Starred panel's arrows (tap, or drag them -- `UI.Drag`) with FLIP slides. Tracks join
it from the Audio page rows' add-to-queue picker (`Enqueue`); a queue can mix servers' tracks, so each entry
carries its host (`QueueItem`).

-}

import Animation
import Browser.Dom as Dom
import Browser.Events
import Components.Authors as Authors
import Components.MediaRenderer as MediaRenderer exposing (ResolutionTier(..))
import Components.Posts as Posts
import Dict exposing (Dict)
import Html exposing (Html, a, audio, button, div, h3, img, option, select, span, text)
import Html.Keyed
import Html.Attributes exposing (alt, attribute, class, href, id, selected, src, style, target, value)
import Html.Events exposing (on, onClick, onInput, stopPropagationOn)
import Json.Decode as Decode
import Json.Encode as Encode
import Ports
import Process
import Proto.Rellm exposing (Author, MediaMetadata, MediaReference, MediaSize, defaultMediaMetadata, defaultMediaReference, unwrapAuthor)
import Proto.Rellm.MediaConversion exposing (MediaConversion(..))
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.ByteFormat as ByteFormat
import Shared.Conversions exposing (int64ToInt)
import Shared.MediaViewerPanel as MediaViewerPanel
import Task
import UI.Classes exposing (classes, hostnameToCSSClass, openClosedClass)
import UI.Drag
import UI.Flip
import UI.Glyph as Glyph


{-| Which stored copy of a track to stream -- the audio `small`/`medium`/`large` AAC tiers the conversion job
makes (see `convert_media`), or the untouched original. A tier a given track lacks (e.g. `High` for a file
whose own bitrate is already under 256 kbps) falls back to the original, same as the server does.
-}
type Quality
    = High
    | Medium
    | Low
    | OriginalQuality


{-| Two `<audio>` elements ("slots") take turns being the one that's playing. To change quality (or to
ratchet up after starting low) without losing the user's place, the *other* slot loads the target copy in
the background, seeks to the playback point and buffers ahead; once `public/index.html` reports it has
enough buffered there (`CandidateReady`), playback is handed over to it at the exact current position and
the old slot is released.
-}
type Slot
    = SlotA
    | SlotB


{-| What a slot has loaded: a track at a quality. `Nothing` slots are empty. `requireFull` marks a background
slot that may only take over once its copy is *completely* downloaded (the automatic start-low-then-upgrade
ratchet); without it (the user explicitly picked a quality), ~15s buffered at the playback point is enough.
-}
type alias Source =
    { mediaId : String, host : String, quality : Quality, requireFull : Bool }


{-| A track in the queue, with the server it lives on -- a queue can mix servers' tracks (see `Enqueue`).
-}
type alias QueueItem =
    { media : MediaReference, host : String, video : Maybe VideoItem, postUrl : Maybe String }


{-| What a video queue entry plays in the miniplayer. Its `MediaReference` is a stand-in (`id` = the video's `src`, `name`
= its title) so the queue treats it like any entry; `host` is `""`, as it isn't on a server of ours. `returnUrl` is the
page it came from (the miniplayer's back arrow). `mediaId` is the id of the Rellm media it is, if it is one -- how an
inline thumbnail hands over to the media viewer's player (`public/rellm-media.js`'s `setEnlarge`). A video on one of our servers
(`host` isn't `""`) also has its `mediaId`-based link (`#video-<id>`) and the sizes it can be downloaded in (`downloads`, `size=`
values: `small`/`medium`/`large`/`original`), which are what the expanded player's Download/Share popover offers.
-}
type alias VideoItem =
    { src : String
    , poster : Maybe String
    , aspectRatio : Float
    , returnUrl : String
    , mediaId : Maybe String
    , host : String
    , downloads : List String

    -- The post (or event) page this video was opened from, as a link within the app: shown in the queue and the expanded player.
    , postUrl : Maybe String
    }


{-| "Opened from post": a link to the post page a track or video came from, if it's known. Used in the queue and the expanded player.
-}
openedFromPost : String -> Maybe String -> Html msg
openedFromPost cssClass postUrl =
    case postUrl of
        Just url ->
            a [ class cssClass, href url, attribute "title" "Open the post this video is from" ]
                [ text "Opened from post" ]

        Nothing ->
            text ""


{-| The current queue entry, if it's a video, and how the miniplayer should start it: where (seconds), whether to play,
and a counter that changes each time a video is begun (so beginning the same one again restarts the miniplayer).
-}
type alias CurrentVideo =
    { video : VideoItem
    , title : String
    , startAt : Float
    , resume : Bool
    , generation : Int
    }


{-| Where `Enqueue` puts a track: right after the one playing, or at the very end.
-}
type Placement
    = PlayNext
    | PlayLast


type alias Model =
    { -- The tracks on the list the user started playback from (plus any they've queued since), in play
      -- order. At most one entry per track (see `Enqueue`).
      queue : List QueueItem

    -- The current track is the queue item with this media id on `targetHost`.
    , currentId : Maybe String

    -- Same convention as `Shared.MediaViewerPanel.Model.targetHost`: resolves to the `Server`/`Account`
    -- the current track belongs to.
    , targetHost : String
    , expanded : Bool

    -- Mirrors the `<audio>` element, via its events.
    , playing : Bool
    , positionMs : Float
    , durationMs : Float

    -- The quality the user wants (kept across tracks). Tracks *start* one tier lower than a `High`
    -- preference (smaller, faster to get going) and are upgraded in the background -- see `Slot`.
    , quality : Quality
    , activeSlot : Slot
    , slotA : Maybe Source
    , slotB : Maybe Source

    -- A freshly loaded track should start playing once its active slot can (`CanPlay`).
    , autoStart : Bool

    -- Changes whenever something else becomes the current entry, or the player is closed -- so a reply that was
    -- waiting on a fetch (a post card's audio being handed over) can tell the user has since moved on.
    , selectionGeneration : Int

    -- How the miniplayer is to start the current video entry (see `CurrentVideo`).
    , videoStartAt : Float
    , videoResume : Bool
    , videoGeneration : Int

    -- The video that was current (and where it had got to, in ms) when the media viewer took over with one of its own
    -- (`OpenViewerVideo`): what comes back, paused, when the viewer pages away from its video to something else (`LeaveViewerVideo`).
    , videoPrior : Maybe { item : QueueItem, positionMs : Float }

    -- Where to seek to once the freshly loaded track can (`CanPlay`): the position a post card's audio was at when it
    -- was handed over (`OpenAt`).
    , pendingSeekMs : Maybe Float

    -- The higher-quality copy to upgrade to, held back until the active slot has *finished* downloading
    -- (`ActiveFullyLoaded`) -- starting it earlier makes two big downloads fight over the connection from
    -- the first byte, which stalls playback (badly on iOS Safari). Same gate for the neighbors' preloads.
    , pendingUpgrade : Maybe Source
    , activeLoaded : Bool

    -- A `#track-<id>[@host]` link (see `trackLinkFromFragment`) waiting for its server to connect so the track
    -- can be fetched; `Shared.update` clears it when it starts that fetch.
    , pendingTrackLink : Maybe TrackLink

    -- Same for a `#video-<id>[@host]` link (see `videoLinkFromFragment`).
    , pendingVideoLink : Maybe TrackLink

    -- And for an `#image-<id>[@host]` or `#media-<id>[@host]` one (see `viewerLinkFromFragment`), with its kind.
    , pendingViewerLink : Maybe ( String, TrackLink )

    -- `scheme://host[:port]` this app is served from -- what a shared link to a track starts with.
    , origin : String

    -- The Download/Share popover (top-left of the expanded panel): whether it's open, and whether "Copy Link" was
    -- pressed in the last 5s (`copyGeneration` debounces that "Copied!" label, as on the Posts page).
    , sharePopoverOpen : Bool
    , linkCopied : Bool
    , copyGeneration : Int

    -- A short "couldn't open that track" line (a post's audio tile whose track lookup failed or came back empty), shown by
    -- `UI.audioNotice` even while no track is loaded; it clears itself after 6s (`noticeGeneration` debounces that) or when
    -- dismissed.
    , notice : Maybe String
    , noticeGeneration : Int

    -- While expanded, the URL fragment (`Just Nothing` = none) that was in place before `Shared.update` set
    -- `#track-<id>`, so collapsing can put it back. `Nothing` when not expanded.
    , savedFragment : Maybe (Maybe String)

    -- The queue pane (a split pane on the left of the expanded panel on wide screens, the whole panel on
    -- narrow ones), its rows' FLIP slide animations and its drag-to-reorder state (see `UI.Drag`).
    , queueOpen : Bool
    , moveAnimations : Dict String (UI.Flip.MoveState Msg)
    , drag : UI.Drag.State

    -- Post links noted when a post card's video was enlarged (`NotePostLink`), by media id.
    , postLinks : Dict String String
    }


type Msg
    = -- queue, id to start playing, host
      Open (List MediaReference) String String
      -- A post card's audio moving to the bar: queue, id, host, position (ms) to carry on from, and whether it was playing.
    | OpenAt (List MediaReference) String String Float Bool
      -- A video moving to the miniplayer (its title, where it had got to in seconds, whether it was playing).
    | OpenVideo VideoItem (Maybe String) Float Bool
      -- The same, for the media viewer showing a video: the last Bool is whether this starts a stay in the viewer on videos (not a
      -- page from one video to the next), which remembers the video that was current, to bring back with `LeaveViewerVideo`.
    | OpenViewerVideo VideoItem (Maybe String) Float Bool Bool
      -- The viewer paged from its video to something else (an image): the miniplayer closes, bringing back the video that was
      -- current before the viewer took over, paused, if there was one.
    | LeaveViewerVideo
      -- What the miniplayer's video reports as it plays (`Shared.update` forwards it): playing?, position and duration (ms).
    | VideoState Bool Float Float
    | VideoEnded
      -- The miniplayer's queue button: the bar expands to show the queue.
    | ShowQueue
      -- Like `Open`, but doesn't start playback and leaves the player expanded: a `#track-<id>` link (browsers
      -- block autoplay from links anyway). Playback -- and the higher-quality upgrade -- wait for the first Play.
    | Load (List MediaReference) String String
      -- The same for a video: a `#video-<id>` link (or a share link to one) loads it, paused, in the expanded player.
    | LoadVideo VideoItem (Maybe String)
      -- The "this link is on a server you haven't added" prompt (`UI`) was dismissed: forget the link.
    | LinkPromptDismissed
      -- Adds a track (and the host it's on) to the queue -- starting it if nothing's loaded yet.
    | Enqueue Placement MediaReference String
      -- The same for a video (and its title): it joins the queue, to play in the miniplayer when its turn comes -- starting it if
      -- nothing's loaded yet. `Shared.update` fills a blank `returnUrl` with the page the click came from.
    | EnqueueVideo Placement VideoItem (Maybe String)
      -- Notes the post a queued track was opened from (a post card's audio handed over): `id` on `host`, and its post link.
    | AttachPostUrl String String (Maybe String)
    | ToggleQueue
      -- A queue row was tapped: play it (queue item key).
    | PlayQueued String
    | MoveUpClicked String
    | MoveDownClicked String
    | GotPreMovePositions String String Int (Result Dom.Error ( Dom.Element, Dom.Element ))
    | DragMsg UI.Drag.Msg
    | AnimateMove Animation.Msg
    | MoveSettled String
    | Next
    | Prev
    | TogglePlay
    | ToggleExpanded
    | Close
    | ToggleShare
    | ShareClosed
      -- The link text to copy (built in `view`, which knows the main server).
    | CopyLinkClicked String
      -- The star and save buttons: `Shared.StarredPanel`'s to do, for the item `Shared.playerItem` says.
    | StarClicked
    | SaveClicked
    | CopyLinkTimeout Int
      -- Copies the link to a media item on a server (`mediaFragment`, with this app's own address): a media menu's "Copy Link",
      -- which says so itself (the popover's "Copied!" is not this one's).
    | CopyMediaLink String MediaReference
    | NoticeShown String
    | NoticeTimeout Int
    | NoticeDismissed
      -- 0..1 through the track
    | SeekToFraction Float
    | TimeUpdated Slot Float Float
    | PlayStateChanged Slot Bool
    | Ended Slot
    | CanPlay Slot
      -- The active slot's whole file has downloaded (reported by index.html).
    | ActiveFullyLoaded Slot
    | CandidateReady Slot
    | QualityChanged String
    | EditClicked
      -- The viewer saved an edit to a track: refresh this panel's copy of it (see `Shared.update`).
    | MediaUpdated MediaReference
      -- A post card's video (media id) is on this post (link): remembered for when its queue entry is made.
    | NotePostLink String String
    | NoOp


init : Model
init =
    { queue = [], currentId = Nothing, targetHost = "", expanded = False, playing = False, positionMs = 0, durationMs = 0, quality = High, activeSlot = SlotA, slotA = Nothing, slotB = Nothing, autoStart = False, selectionGeneration = 0, videoStartAt = 0, videoResume = True, videoGeneration = 0, videoPrior = Nothing, pendingSeekMs = Nothing, pendingUpgrade = Nothing, activeLoaded = False, pendingTrackLink = Nothing, pendingVideoLink = Nothing, pendingViewerLink = Nothing, origin = "", sharePopoverOpen = False, linkCopied = False, copyGeneration = 0, notice = Nothing, noticeGeneration = 0, savedFragment = Nothing, queueOpen = False, moveAnimations = Dict.empty, drag = UI.Drag.init, postLinks = Dict.empty }


{-| Whether the panel is actually shown expanded: the user's choice (`Model.expanded`), unless the fullscreen
media viewer is open (`viewerOpen`) -- then it's forced down to the collapsed bar (which stays on top of the
viewer, so playback can still be controlled) and springs back to expanded when the viewer closes.
-}
isExpanded : Bool -> Model -> Bool
isExpanded viewerOpen model =
    model.expanded && not viewerOpen && model.currentId /= Nothing


{-| The track being played, if any.
-}
currentMedia : Model -> Maybe MediaReference
currentMedia model =
    currentItem model |> Maybe.map .media


currentItem : Model -> Maybe QueueItem
currentItem model =
    model.queue |> List.filter (isCurrent model) |> List.head


{-| Whether the current entry is the video at `src`.
-}
isCurrentVideoSrc : String -> Model -> Bool
isCurrentVideoSrc src model =
    case currentVideo model of
        Just current ->
            current.video.src == src

        Nothing ->
            False


{-| The current entry, if it's a video -- what `Shared.update` keeps the miniplayer showing.
-}
currentVideo : Model -> Maybe CurrentVideo
currentVideo model =
    currentItem model
        |> Maybe.andThen
            (\item ->
                item.video
                    |> Maybe.map
                        (\video ->
                            { video = video
                            , title = item.media.name |> Maybe.withDefault "Video"
                            , startAt = model.videoStartAt
                            , resume = model.videoResume
                            , generation = model.videoGeneration
                            }
                        )
            )


hasPrevious : Model -> Bool
hasPrevious model =
    adjacent -1 model /= Nothing


hasNext : Model -> Bool
hasNext model =
    adjacent 1 model /= Nothing


{-| `item` starts; whatever follows it (the rest of the list it was chosen from) and then the existing queue come after, each
entry once. The previous current entry is just one of the existing ones, so it ends up after the new one.
-}
playNowQueue : QueueItem -> List QueueItem -> List QueueItem -> List QueueItem
playNowQueue item following existing =
    List.foldl
        (\queued kept ->
            if List.any (\other -> itemKey other == itemKey queued) kept then
                kept

            else
                kept ++ [ queued ]
        )
        []
        (item :: following ++ existing)


{-| Starts whichever kind of entry `item` is: a track on the bar's own `<audio>` slots, a video in the miniplayer.
-}
beginItem : QueueItem -> Model -> ( Model, Cmd Msg )
beginItem item model =
    case item.video of
        Just _ ->
            beginVideo item 0 True model

        Nothing ->
            beginTrack item model


{-| The queue entry for `video`: a stand-in `MediaReference` (`id` = the video's `src`, `name` = its title) so the queue treats it
like any other entry, on no server of ours (`host` `""`).
-}
videoQueueItem : VideoItem -> Maybe String -> QueueItem
videoQueueItem video title =
    { media = { defaultMediaReference | id = video.src, name = Just (Maybe.withDefault "Video" title) }
    , host = ""
    , video = Just video
    , postUrl = video.postUrl
    }


{-| Makes a video entry current. The audio slots are let go (nothing here plays); `Shared.update` shows the miniplayer, which
reports back with `VideoState`/`VideoEnded`.
-}
beginVideo : QueueItem -> Float -> Bool -> Model -> ( Model, Cmd Msg )
beginVideo item startAtSeconds resume model =
    ( { model
        | currentId = Just item.media.id
        , targetHost = item.host
        , positionMs = startAtSeconds * 1000
        , durationMs = 0
        , playing = resume
        , autoStart = False
        , pendingSeekMs = Nothing
        , pendingUpgrade = Nothing
        , activeLoaded = False
        , slotA = Nothing
        , slotB = Nothing
        , selectionGeneration = model.selectionGeneration + 1
        , pendingTrackLink = Nothing
        , pendingVideoLink = Nothing
        , pendingViewerLink = Nothing
        , videoStartAt = startAtSeconds
        , videoResume = resume
        , videoGeneration = model.videoGeneration + 1
      }
    , Cmd.batch [ releaseIfEmptied SlotA model { model | slotA = Nothing }, releaseIfEmptied SlotB model { model | slotB = Nothing } ]
    )


isCurrent : Model -> QueueItem -> Bool
isCurrent model item =
    Just item.media.id == model.currentId && item.host == model.targetHost


{-| Identifies a queue entry (ids are only unique per server).
-}
itemKey : QueueItem -> String
itemKey item =
    item.host ++ "/" ++ item.media.id


queueDomId : String -> String
queueDomId key =
    "audio-queue-" ++ String.map (\c -> if Char.isAlphaNum c then c else '-') key


adjacent : Int -> Model -> Maybe QueueItem
adjacent offset model =
    model.queue
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, item ) -> isCurrent model item)
        |> List.head
        |> Maybe.map (\( i, _ ) -> i + offset)
        |> Maybe.andThen
            (\target ->
                if target < 0 then
                    Nothing

                else
                    model.queue |> List.drop target |> List.head
            )


{-| Puts `item` in the queue: removed from wherever it was, then right after the current track (`PlayNext`) or at the
end (`PlayLast`). The current track itself stays put.
-}
enqueue : Placement -> QueueItem -> Model -> Model
enqueue placement item model =
    let
        others : List QueueItem
        others =
            List.filter (\queued -> itemKey queued /= itemKey item) model.queue
    in
    case placement of
        PlayLast ->
            { model | queue = others ++ [ item ] }

        PlayNext ->
            let
                after : Int
                after =
                    others
                        |> List.indexedMap Tuple.pair
                        |> List.filter (\( _, queued ) -> isCurrent model queued)
                        |> List.head
                        |> Maybe.map (\( i, _ ) -> i + 1)
                        |> Maybe.withDefault (List.length others)
            in
            { model | queue = List.take after others ++ item :: List.drop after others }


has : MediaConversion -> MediaReference -> Bool
has conversion media =
    List.any (\size -> size.conversion == conversion) media.sizes


{-| What `quality` actually resolves to for `media`: the tier itself if the conversion job stored it, else the
original (which is also what the server falls back to).
-}
resolve : MediaReference -> Quality -> Quality
resolve media quality =
    let
        stored : MediaConversion -> Quality
        stored conversion =
            if has conversion media then
                quality

            else
                OriginalQuality
    in
    case quality of
        High ->
            stored MEDIACONVERSIONLARGE

        Medium ->
            stored MEDIACONVERSIONMEDIUM

        Low ->
            stored MEDIACONVERSIONSMALL

        OriginalQuality ->
            OriginalQuality


{-| Where playback of `media` begins for a `desired` preference: one tier below `High` (when the track has it),
else the desired quality itself.
-}
startQuality : MediaReference -> Quality -> Quality
startQuality media desired =
    case resolve media desired of
        High ->
            case resolve media Medium of
                OriginalQuality ->
                    High

                medium ->
                    medium

        other ->
            other


{-| The stream URL for `media` at `quality` (a tier the track lacks is served as the original by the server).
-}
urlFor : RellmServer -> Maybe RellmAccount -> MediaReference -> Quality -> String
urlFor server maybeAccount media quality =
    case quality of
        High ->
            MediaRenderer.url TierLarge server maybeAccount media

        Medium ->
            MediaRenderer.url TierMedium server maybeAccount media

        Low ->
            MediaRenderer.url TierSmall server maybeAccount media

        OriginalQuality ->
            MediaRenderer.authorizedUrl [ "size=original" ] server maybeAccount media


{-| Starts the held-back higher-quality download (`pendingUpgrade`) once the active copy has fully downloaded AND
playback is under way.
-}
releaseUpgradeIfPlaying : Model -> Model
releaseUpgradeIfPlaying model =
    case model.pendingUpgrade of
        Just upgrade ->
            if model.activeLoaded && model.playing then
                { model | pendingUpgrade = Nothing } |> setSlot (otherSlot model.activeSlot) (Just upgrade)

            else
                model

        Nothing ->
            model


{-| A parsed `#track-<id>[@host]` link: the track, and (federated links) the server it lives on -- `Nothing` meaning
the server the link was opened on.
-}
type alias TrackLink =
    { id : String, host : Maybe String }


{-| `<kind>-<id>` or `<kind>-<id>@<host>` in a URL fragment (`https://rellm.org/#track-abcd123@other.example`) -> the
link; `Nothing` for any other fragment (other pages use fragments of their own).
-}
linkFromFragment : String -> Maybe String -> Maybe TrackLink
linkFromFragment kind fragment =
    fragment
        |> Maybe.andThen
            (\f ->
                if String.startsWith (kind ++ "-") f then
                    case String.split "@" (String.dropLeft (String.length kind + 1) f) of
                        [ id ] ->
                            nonEmpty id |> Maybe.map (\i -> { id = i, host = Nothing })

                        [ id, host ] ->
                            nonEmpty id |> Maybe.map (\i -> { id = i, host = nonEmpty host })

                        _ ->
                            Nothing

                else
                    Nothing
            )


trackLinkFromFragment : Maybe String -> Maybe TrackLink
trackLinkFromFragment =
    linkFromFragment "track"


{-| An `image-<id>[@host]` link (a picture) or a `media-<id>[@host]` one (anything that is none of the others, such as a PDF),
with which kind it says it is. Both open in the media viewer -- unless the media turns out to be a track or a video, which
opens as a `track-` / `video-` link would.
-}
viewerLinkFromFragment : Maybe String -> Maybe ( String, TrackLink )
viewerLinkFromFragment fragment =
    [ "image", "media" ]
        |> List.filterMap (\kind -> linkFromFragment kind fragment |> Maybe.map (Tuple.pair kind))
        |> List.head


{-| The fragment (without `#`) that links to `media` on `mediaHost`, as seen from `mainHost`: `video-`, `track-`, `image-` or
(for any other file) `media-<id>`, plus `@<mediaHost>` for another server's. The native apps make and open the same links
(`MediaLink` in each core).
-}
mediaFragment : String -> String -> { a | id : String, sizes : List MediaSize } -> String
mediaFragment mainHost mediaHost media =
    let
        kind : String
        kind =
            case String.split "/" (MediaRenderer.contentTypeOf media) |> List.head of
                Just "video" ->
                    "video"

                Just "audio" ->
                    "track"

                Just "image" ->
                    "image"

                _ ->
                    "media"
    in
    fragmentFor kind mainHost mediaHost media.id


fragmentFor : String -> String -> String -> String -> String
fragmentFor kind mainHost mediaHost id =
    kind
        ++ "-"
        ++ id
        ++ (if mediaHost == mainHost || mediaHost == "" then
                ""

            else
                "@" ++ mediaHost
           )


{-| The fragment (without `#`) that links to track `id` on `trackHost`, as seen from `mainHost` (the server this app
was opened on): `track-<id>`, plus `@<trackHost>` when the track is on another server.
-}
trackFragment : String -> String -> String -> String
trackFragment =
    fragmentFor "track"


{-| The "couldn't open that track" line to show, if any (see `Model.notice`).
-}
notice : Model -> Maybe String
notice model =
    model.notice



{-| The media link waiting for its server to connect, with which kind it is (`"track"`, `"video"`, `"image"` or `"media"`).
-}
pendingLink : Model -> Maybe ( String, TrackLink )
pendingLink model =
    case ( model.pendingTrackLink, model.pendingVideoLink ) of
        ( Just link, _ ) ->
            Just ( "track", link )

        ( Nothing, Just link ) ->
            Just ( "video", link )

        ( Nothing, Nothing ) ->
            model.pendingViewerLink


{-| A video being (re)opened as a bare URL -- the miniplayer's enlarge button hands the media viewer just its URL -- keeps the server
and download sizes the queue's current entry already has for that same video, so Download/Share and its `#video-` link survive.
-}
inheritLinkData : Model -> VideoItem -> VideoItem
inheritLinkData model video =
    case currentVideo model of
        Just current ->
            if current.video.src == video.src && video.host == "" then
                withNotedPostUrl model { video | host = current.video.host, downloads = current.video.downloads, postUrl = current.video.postUrl }

            else
                withNotedPostUrl model video

        Nothing ->
            withNotedPostUrl model video


{-| A video with no post link of its own gets the one noted when its card was enlarged (`NotePostLink`), if any.
-}
withNotedPostUrl : Model -> VideoItem -> VideoItem
withNotedPostUrl model video =
    case ( video.postUrl, video.mediaId |> Maybe.andThen (\id -> Dict.get id model.postLinks) ) of
        ( Nothing, Just url ) ->
            { video | postUrl = Just url }

        _ ->
            video


{-| `video-<id>` or `video-<id>@<host>` in a URL fragment -> the link, like `trackLinkFromFragment` (for a video on one of
our servers, as opposed to a track).
-}
videoLinkFromFragment : Maybe String -> Maybe TrackLink
videoLinkFromFragment =
    linkFromFragment "video"


{-| Whether a fragment is a link to some media: the player's own (`track-` / `video-`) or the viewer's (`image-` / `media-`).
-}
isLinkFragment : Maybe String -> Bool
isLinkFragment fragment =
    trackLinkFromFragment fragment /= Nothing || videoLinkFromFragment fragment /= Nothing || viewerLinkFromFragment fragment /= Nothing


{-| The fragment that links to video `id` on `videoHost`, as seen from `mainHost`: `video-<id>`, plus `@<videoHost>` for
another server's.
-}
videoFragment : String -> String -> String -> String
videoFragment =
    fragmentFor "video"


{-| The fragment (without `#`) that links to the current entry -- a track, or a video on one of our servers -- seen from
`mainHost`; `Nothing` when nothing is loaded or the entry has no link (a video that is just a URL).
-}
linkFragment : String -> Model -> Maybe String
linkFragment mainHost model =
    case ( currentItem model, model.currentId ) of
        ( Just item, Just id ) ->
            case item.video of
                Just video ->
                    Maybe.map (videoFragment mainHost video.host) video.mediaId |> Maybe.andThen (\f -> if video.host == "" then Nothing else Just f)

                Nothing ->
                    Just (trackFragment mainHost model.targetHost id)

        _ ->
            Nothing


{-| The shareable link to `media`'s track: this app's own origin plus its (federated) track fragment.
-}
shareLink : Model -> MediaReference -> String
shareLink model media =
    model.origin ++ "/#" ++ trackFragment (originHost model) model.targetHost media.id


{-| The host in this app's own address, which is the server a copied link means when it names none. Not `mainFrontendHost`: the
reader can pick another main server without leaving this address, and whoever they send the link to hasn't.
-}
originHost : Model -> String
originHost model =
    model.origin |> String.split "://" |> List.drop 1 |> String.concat


slotSource : Slot -> Model -> Maybe Source
slotSource slot model =
    case slot of
        SlotA ->
            model.slotA

        SlotB ->
            model.slotB


setSlot : Slot -> Maybe Source -> Model -> Model
setSlot slot source model =
    case slot of
        SlotA ->
            { model | slotA = source }

        SlotB ->
            { model | slotB = source }


otherSlot : Slot -> Slot
otherSlot slot =
    case slot of
        SlotA ->
            SlotB

        SlotB ->
            SlotA


slotName : Slot -> String
slotName slot =
    case slot of
        SlotA ->
            "a"

        SlotB ->
            "b"


{-| Starts `media`: the active slot loads it at `startQuality`, and, if that's below what's wanted, the other
slot starts loading the wanted quality right away to take over once it's buffered. (A slot is only
released -- `Cmd`ed to drop its media -- when it goes from loaded to empty.)
-}
beginTrack : QueueItem -> Model -> ( Model, Cmd Msg )
beginTrack item model =
    let
        media : MediaReference
        media =
            item.media

        wanted : Quality
        wanted =
            resolve media model.quality

        start : Quality
        start =
            startQuality media model.quality

        startSource : Source
        startSource =
            { mediaId = media.id, host = item.host, quality = start, requireFull = False }

        sameAsLoaded : Bool
        sameAsLoaded =
            slotSource model.activeSlot model == Just startSource

        upgrade : Maybe Source
        upgrade =
            if wanted /= start then
                Just { mediaId = media.id, host = item.host, quality = wanted, requireFull = True }

            else
                Nothing

        withTrack : Model
        withTrack =
            { model
                | currentId = Just media.id
                , targetHost = item.host
                , positionMs = 0
                , durationMs = 0
                , playing = True
                , autoStart = not sameAsLoaded

                -- A seek meant for the track that was loading doesn't carry over to this one (`OpenAt` sets it after this).
                , pendingSeekMs = Nothing
                , selectionGeneration = model.selectionGeneration + 1
                , pendingTrackLink = Nothing
                , pendingVideoLink = Nothing
                , pendingViewerLink = Nothing

                -- The upgrade (and neighbor preloads) wait for the active download to finish -- see
                -- `Model.pendingUpgrade`. An already-loaded identical track has finished, so no wait.
                , pendingUpgrade =
                    if sameAsLoaded then
                        Nothing

                    else
                        upgrade
                , activeLoaded = sameAsLoaded
            }
                |> setSlot model.activeSlot (Just startSource)
                |> setSlot (otherSlot model.activeSlot)
                    (if sameAsLoaded then
                        upgrade

                     else
                        Nothing
                    )
    in
    ( withTrack
    , Cmd.batch
        [ releaseIfEmptied (otherSlot model.activeSlot) model withTrack
        , if sameAsLoaded then
            -- Already loaded (the same track chosen again): just restart it.
            Cmd.batch [ command "seek" (Just 0), command "play" Nothing ]

          else
            Cmd.none
        ]
    )


{-| Releases `slot`'s `<audio>` if `after` emptied it (it held something `before`).
-}
releaseIfEmptied : Slot -> Model -> Model -> Cmd msg
releaseIfEmptied slot before after =
    if slotSource slot before /= Nothing && slotSource slot after == Nothing then
        releaseSlot slot

    else
        Cmd.none


releaseSlot : Slot -> Cmd msg
releaseSlot slot =
    Ports.controlAudioPlayer (Encode.object [ ( "action", Encode.string "release" ), ( "slot", Encode.string (slotName slot) ) ])


{-| What a post card's `<audio>` hands over when it moves to the bar (`public/rellm-media.js`'s `rellm-audio-handoff`
event, over `Ports.audioHandoffRequested`): the track, the server it's on, where it had got to, and whether it was playing.
`Shared.update` fetches the track by id (a card only knows its id) and opens it with `OpenAt`.
-}
type alias Handoff =
    { id : String
    , host : String
    , positionMs : Float
    , playing : Bool
    , postUrl : Maybe String
    }


handoffDecoder : Decode.Decoder Handoff
handoffDecoder =
    Decode.map5 Handoff
        (Decode.field "id" Decode.string |> Decode.andThen nonBlank)
        (Decode.field "host" Decode.string |> Decode.andThen nonBlank)
        (Decode.field "positionMs" Decode.float |> Decode.map (max 0))
        (Decode.field "playing" Decode.bool)
        (Decode.oneOf [ Decode.field "postUrl" (Decode.nullable Decode.string), Decode.succeed Nothing ]
            |> Decode.map (Maybe.andThen nonEmpty)
        )


nonBlank : String -> Decode.Decoder String
nonBlank value =
    if String.isEmpty (String.trim value) then
        Decode.fail "empty"

    else
        Decode.succeed value


{-| `Ports.audioHandoffRequested`, decoded; anything malformed is dropped.
-}
handoffSubscription : (Maybe Handoff -> msg) -> Sub msg
handoffSubscription toMsg =
    Ports.audioHandoffRequested
        (\value ->
            case Decode.decodeValue handoffDecoder value of
                Ok handoff ->
                    toMsg (Just handoff)

                Err _ ->
                    toMsg Nothing
        )


{-| While expanded: Esc collapses it, Space plays/pauses, Left/Right go to the previous/next track. Not while typing in (or
operating) a text field or `<select>`. `public/index.html` suppresses the keys' default effects (page
scroll, button activation) -- a `Browser.Events` subscription can't.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ if model.expanded && model.currentId /= Nothing then
            Browser.Events.onKeyDown keyDecoder

          else
            Sub.none
        , Ports.postLinkNoted
            (\value ->
                case Decode.decodeValue (Decode.map2 NotePostLink (Decode.field "mediaId" Decode.string) (Decode.field "postUrl" Decode.string)) value of
                    Ok msg ->
                        msg

                    Err _ ->
                        NoOp
            )
        , if model.queueOpen then
            Sub.batch
                [ UI.Flip.moveSubscription AnimateMove (Dict.values model.moveAnimations)
                , Sub.map DragMsg (UI.Drag.subscriptions model.drag)
                ]

          else
            Sub.none
        ]


keyDecoder : Decode.Decoder Msg
keyDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "key" Decode.string)
        (Decode.at [ "target", "tagName" ] Decode.string |> Decode.maybe)
        |> Decode.andThen
            (\( key, maybeTag ) ->
                if key == "Escape" then
                    -- Collapses even from inside the quality `<select>`. (Only subscribed while expanded.)
                    Decode.succeed ToggleExpanded

                else if List.member (Maybe.withDefault "" maybeTag) [ "INPUT", "TEXTAREA", "SELECT" ] then
                    Decode.fail "typing"

                else
                    case key of
                        " " ->
                            Decode.succeed TogglePlay

                        "ArrowRight" ->
                            Decode.succeed Next

                        "ArrowLeft" ->
                            Decode.succeed Prev

                        _ ->
                            Decode.fail "unhandled key"
            )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( updated, cmd ) =
            updateHelp msg model
    in
    case msg of
        -- A post link noted for an enlargement is for that one opening (and whatever is queued then): once a video has been begun
        -- or the player closed it is spent, so opening the same video later from somewhere else (My Media) doesn't bring it back.
        OpenVideo _ _ _ _ ->
            ( { updated | postLinks = Dict.empty }, cmd )

        OpenViewerVideo _ _ _ _ _ ->
            ( { updated | postLinks = Dict.empty }, cmd )

        LoadVideo _ _ ->
            ( { updated | postLinks = Dict.empty }, cmd )

        Close ->
            ( { updated | postLinks = Dict.empty }, cmd )

        _ ->
            ( updated, cmd )


updateHelp : Msg -> Model -> ( Model, Cmd Msg )
updateHelp msg model =
    case msg of
        Open queue id host ->
            let
                items : List QueueItem
                items =
                    List.map (\media -> { media = media, host = host, video = Nothing, postUrl = Nothing }) queue
            in
            case items |> List.filter (\item -> item.media.id == id) |> List.head of
                Just item ->
                    let
                        -- The list it was chosen from carries on after it (`Audio` page: "play from here"), then the existing queue.
                        following : List QueueItem
                        following =
                            items
                                |> List.foldl
                                    (\other ( seen, rest ) ->
                                        if seen then
                                            ( True, rest ++ [ other ] )

                                        else
                                            ( other.media.id == id, rest )
                                    )
                                    ( False, [] )
                                |> Tuple.second
                    in
                    beginItem item { model | queue = playNowQueue item following model.queue }

                Nothing ->
                    ( model, Cmd.none )

        OpenVideo video title startAtSeconds resume ->
            let
                item : QueueItem
                item =
                    videoQueueItem video title
            in
            if isCurrentVideoSrc video.src model then
                -- Already the miniplayer's video: its player stays (a new one would reload the stream and leave a gap), and is
                -- moved to where this says instead.
                ( { model | queue = playNowQueue item [] model.queue, positionMs = startAtSeconds * 1000, playing = resume }
                , Cmd.batch [ command "seek" (Just (startAtSeconds * 1000)), command (if resume then "play" else "pause") Nothing ]
                )

            else
                beginVideo item startAtSeconds resume { model | queue = playNowQueue item [] model.queue }

        OpenViewerVideo video title startAtSeconds resume startsStay ->
            let
                prior : Maybe { item : QueueItem, positionMs : Float }
                prior =
                    if startsStay then
                        currentItem model
                            |> Maybe.andThen
                                (\item ->
                                    case item.video of
                                        Just current ->
                                            if current.src == video.src then
                                                Nothing

                                            else
                                                Just { item = item, positionMs = model.positionMs }

                                        Nothing ->
                                            Nothing
                                )

                    else
                        model.videoPrior
            in
            if isCurrentVideoSrc video.src model then
                -- The viewer opening on the video the miniplayer already has (its enlarge button): the same player carries on,
                -- gliding to the viewer's stage, from wherever it is.
                let
                    item : QueueItem
                    item =
                        videoQueueItem video title
                in
                ( { model | queue = playNowQueue item [] model.queue, videoPrior = prior }, Cmd.none )

            else
                update (OpenVideo video title startAtSeconds resume) { model | videoPrior = prior }

        LeaveViewerVideo ->
            case model.videoPrior of
                Just prior ->
                    beginVideo prior.item (prior.positionMs / 1000) False { model | videoPrior = Nothing }

                Nothing ->
                    ( { model | currentId = Nothing, playing = False, positionMs = 0, durationMs = 0, expanded = False, selectionGeneration = model.selectionGeneration + 1 }
                    , Cmd.none
                    )

        VideoState playing positionMs durationMs ->
            if currentVideo model /= Nothing then
                ( { model | playing = playing, positionMs = positionMs, durationMs = durationMs }, Cmd.none )

            else
                ( model, Cmd.none )

        VideoEnded ->
            if currentVideo model == Nothing then
                ( model, Cmd.none )

            else
                case adjacent 1 model of
                    Just next ->
                        beginItem next model

                    Nothing ->
                        ( { model | playing = False }, Cmd.none )

        ShowQueue ->
            ( { model | expanded = True, queueOpen = True }, Cmd.none )

        OpenAt queue id host positionMs playing ->
            let
                ( opened, openCmd ) =
                    update (Open queue id host) model

                -- A track that's already loaded and ready won't report `CanPlay` again: seek it now.
                ( withSeek, seekCmd ) =
                    if positionMs <= 0 then
                        ( opened, Cmd.none )

                    else if opened.autoStart then
                        ( { opened | pendingSeekMs = Just positionMs }, Cmd.none )

                    else
                        ( opened, command "seek" (Just positionMs) )
            in
            if playing then
                ( withSeek, Cmd.batch [ openCmd, seekCmd ] )

            else
                -- It was paused: the bar just has it ready, not playing.
                ( { withSeek | playing = False, autoStart = False }, Cmd.batch [ openCmd, seekCmd, command "pause" Nothing ] )

        Load queue id host ->
            let
                items : List QueueItem
                items =
                    List.map (\media -> { media = media, host = host, video = Nothing, postUrl = Nothing }) queue
            in
            case items |> List.filter (\item -> item.media.id == id) |> List.head of
                Just item ->
                    if model.currentId == Just id && model.targetHost == host then
                        -- Already the loaded track: just show it.
                        ( { model | expanded = True }, Cmd.none )

                    else
                        beginTrack item { model | queue = items }
                            |> Tuple.mapFirst (\loaded -> { loaded | playing = False, autoStart = False, expanded = True })

                Nothing ->
                    ( model, Cmd.none )

        LinkPromptDismissed ->
            ( { model | pendingTrackLink = Nothing, pendingVideoLink = Nothing, pendingViewerLink = Nothing }, Cmd.none )

        LoadVideo video title ->
            if model.currentId == Just video.src then
                -- Already the loaded video: just show it.
                ( { model | expanded = True }, Cmd.none )

            else
                let
                    item : QueueItem
                    item =
                        { media = { defaultMediaReference | id = video.src, name = Just (Maybe.withDefault "Video" title) }
                        , host = ""
                        , video = Just video
                        , postUrl = video.postUrl
                        }
                in
                beginVideo item 0 False { model | queue = playNowQueue item [] model.queue, expanded = True }

        NotePostLink mediaId postUrl ->
            ( { model
                | postLinks = Dict.insert mediaId postUrl model.postLinks
                , queue =
                    model.queue
                        |> List.map
                            (\item ->
                                case item.video of
                                    Just video ->
                                        if video.mediaId == Just mediaId && item.postUrl == Nothing then
                                            { item | postUrl = Just postUrl, video = Just { video | postUrl = Just postUrl } }

                                        else
                                            item

                                    Nothing ->
                                        item
                            )
              }
            , Cmd.none
            )

        AttachPostUrl id host postUrl ->
            ( { model
                | queue =
                    model.queue
                        |> List.map (\item -> if item.media.id == id && item.host == host && item.video == Nothing then { item | postUrl = postUrl } else item)
              }
            , Cmd.none
            )

        Enqueue placement media host ->
            let
                item : QueueItem
                item =
                    { media = media, host = host, video = Nothing, postUrl = Nothing }
            in
            if model.currentId == Nothing then
                -- Nothing loaded: the queued track just starts. (The queue can still hold entries -- the viewer closing its video
                -- leaves them -- and they follow it, like anything else started.)
                beginItem item { model | queue = playNowQueue item [] model.queue }

            else if isCurrent model item then
                ( model, Cmd.none )

            else
                ( enqueue placement item model, Cmd.none )

        EnqueueVideo placement video title ->
            let
                item : QueueItem
                item =
                    videoQueueItem video title
            in
            if model.currentId == Nothing then
                -- Nothing loaded: the queued video just starts.
                beginItem item { model | queue = playNowQueue item [] model.queue }

            else if isCurrentVideoSrc video.src model || isCurrent model item then
                ( model, Cmd.none )

            else
                ( enqueue placement item model, Cmd.none )

        ToggleQueue ->
            ( { model | queueOpen = not model.queueOpen, sharePopoverOpen = False }, Cmd.none )

        PlayQueued key ->
            case model.queue |> List.filter (\item -> itemKey item == key) |> List.head of
                Just item ->
                    if isCurrent model item then
                        ( model, command "toggle" Nothing )

                    else
                        beginItem item model

                Nothing ->
                    ( model, Cmd.none )

        MoveUpClicked key ->
            ( model, UI.Flip.beginReorder itemKey queueDomId GotPreMovePositions -1 key model.queue )

        MoveDownClicked key ->
            ( model, UI.Flip.beginReorder itemKey queueDomId GotPreMovePositions 1 key model.queue )

        GotPreMovePositions key _ offset (Err _) ->
            -- Couldn't measure: reorder without the slide.
            ( { model | queue = UI.Flip.moveListItemBy itemKey offset key model.queue }, Cmd.none )

        GotPreMovePositions key neighborKey offset (Ok ( entryEl, neighborEl )) ->
            -- Same as `Shared.StarredPanel`: both rows' post-swap positions follow from this one pre-swap
            -- measurement, so the slide's starting transform is set in the same update as the reorder.
            ( { model
                | queue = UI.Flip.moveListItemBy itemKey offset key model.queue
                , moveAnimations = UI.Flip.applyReorder UI.Flip.Vertical MoveSettled key neighborKey entryEl neighborEl model.moveAnimations
              }
            , Cmd.none
            )

        DragMsg dragMsg ->
            let
                ( newDrag, dragCmd, outputs ) =
                    UI.Drag.update (dragConfig model) dragMsg model.drag

                applyOutput : UI.Drag.Output -> Model -> Model
                applyOutput output current =
                    case output of
                        UI.Drag.Reordered newOrder ->
                            { current | queue = UI.Drag.reorderByKeys itemKey newOrder current.queue }

                        UI.Drag.Slide slides ->
                            { current | moveAnimations = UI.Drag.applySlides MoveSettled slides current.moveAnimations }
            in
            ( List.foldl applyOutput { model | drag = newDrag } outputs, Cmd.map DragMsg dragCmd )

        AnimateMove animMsg ->
            let
                step : String -> UI.Flip.MoveState Msg -> ( Dict String (UI.Flip.MoveState Msg), List (Cmd Msg) ) -> ( Dict String (UI.Flip.MoveState Msg), List (Cmd Msg) )
                step key state ( states, cmds ) =
                    let
                        ( newState, cmd ) =
                            UI.Flip.moveAnimate animMsg state
                    in
                    ( Dict.insert key newState states, cmd :: cmds )

                ( newAnimations, moveCmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.moveAnimations
            in
            ( { model | moveAnimations = newAnimations }, Cmd.batch moveCmds )

        MoveSettled key ->
            ( { model | moveAnimations = Dict.update key (Maybe.map (\state -> { state | moving = False })) model.moveAnimations }, Cmd.none )

        Next ->
            case adjacent 1 model of
                Just media ->
                    beginItem media model

                Nothing ->
                    ( model, Cmd.none )

        Prev ->
            -- Like most players: past the first few seconds, "previous" restarts the track.
            case ( model.positionMs > 3000, adjacent -1 model ) of
                ( False, Just media ) ->
                    beginItem media model

                _ ->
                    ( model, command "seek" (Just 0) )

        TogglePlay ->
            ( model, command "toggle" Nothing )

        ToggleExpanded ->
            ( { model | expanded = not model.expanded, sharePopoverOpen = False }, Cmd.none )

        ToggleShare ->
            ( { model | sharePopoverOpen = not model.sharePopoverOpen }, Cmd.none )

        ShareClosed ->
            ( { model | sharePopoverOpen = False }, Cmd.none )

        StarClicked ->
            ( model, Cmd.none )

        SaveClicked ->
            ( model, Cmd.none )

        CopyLinkClicked link ->
            ( { model | linkCopied = True, copyGeneration = model.copyGeneration + 1 }
            , Cmd.batch
                [ Ports.copyToClipboard link
                , Process.sleep 5000 |> Task.perform (\_ -> CopyLinkTimeout (model.copyGeneration + 1))
                ]
            )

        CopyMediaLink host media ->
            ( model, Ports.copyToClipboard (model.origin ++ "/#" ++ mediaFragment (originHost model) host media) )

        NoticeShown message ->
            ( { model | notice = Just message, noticeGeneration = model.noticeGeneration + 1 }
            , Process.sleep 6000 |> Task.perform (\_ -> NoticeTimeout (model.noticeGeneration + 1))
            )

        NoticeTimeout generation ->
            if generation == model.noticeGeneration then
                ( { model | notice = Nothing }, Cmd.none )

            else
                ( model, Cmd.none )

        NoticeDismissed ->
            ( { model | notice = Nothing, noticeGeneration = model.noticeGeneration + 1 }, Cmd.none )

        CopyLinkTimeout generation ->
            if generation == model.copyGeneration then
                ( { model | linkCopied = False }, Cmd.none )

            else
                ( model, Cmd.none )

        Close ->
            ( { model | queue = [], currentId = Nothing, expanded = False, queueOpen = False, moveAnimations = Dict.empty, drag = UI.Drag.init, sharePopoverOpen = False, playing = False, positionMs = 0, durationMs = 0, slotA = Nothing, slotB = Nothing, autoStart = False, pendingSeekMs = Nothing, pendingUpgrade = Nothing, activeLoaded = False, selectionGeneration = model.selectionGeneration + 1, pendingTrackLink = Nothing, pendingVideoLink = Nothing, pendingViewerLink = Nothing }
            , Cmd.batch [ releaseSlot SlotA, releaseSlot SlotB ]
            )

        SeekToFraction fraction ->
            ( model, command "seek" (Just (clamp 0 1 fraction * model.durationMs)) )

        TimeUpdated slot positionMs durationMs ->
            if slot == model.activeSlot then
                ( { model | positionMs = positionMs, durationMs = durationMs }, Cmd.none )

            else
                ( model, Cmd.none )

        PlayStateChanged slot playing ->
            if slot == model.activeSlot then
                ( releaseUpgradeIfPlaying { model | playing = playing }, Cmd.none )

            else
                ( model, Cmd.none )

        Ended slot ->
            if slot /= model.activeSlot then
                ( model, Cmd.none )

            else
                case adjacent 1 model of
                    Just next ->
                        beginItem next model

                    Nothing ->
                        ( { model | playing = False }, Cmd.none )

        CanPlay slot ->
            if slot == model.activeSlot && (model.autoStart || model.pendingSeekMs /= Nothing) then
                ( { model | autoStart = False, pendingSeekMs = Nothing }
                , Cmd.batch
                    [ case model.pendingSeekMs of
                        Just ms ->
                            command "seek" (Just ms)

                        Nothing ->
                            Cmd.none
                    , if model.autoStart then
                        command "play" Nothing

                      else
                        Cmd.none
                    ]
                )

            else
                ( model, Cmd.none )

        ActiveFullyLoaded slot ->
            if slot /= model.activeSlot then
                ( model, Cmd.none )

            else
                -- Now it's safe to start the upgrade download (if any), once something is actually playing --
                -- a freshly opened `#track-` link downloads nothing beyond its first copy until Play. The
                -- preloads render once `activeLoaded`.
                ( releaseUpgradeIfPlaying { model | activeLoaded = True }, Cmd.none )

        CandidateReady slot ->
            -- The background slot has enough buffered at the playback point: hand playback over to it.
            if slot /= model.activeSlot && slotSource slot model /= Nothing then
                ( { model | activeSlot = slot, activeLoaded = False } |> setSlot (otherSlot slot) Nothing
                , command "handoff" Nothing
                )

            else
                ( model, Cmd.none )

        QualityChanged raw ->
            let
                quality : Quality
                quality =
                    qualityFromValue raw
            in
            case ( currentMedia model, slotSource model.activeSlot model ) of
                ( Just media, Just playingSource ) ->
                    let
                        wanted : Quality
                        wanted =
                            resolve media quality

                        candidate : Maybe Source
                        candidate =
                            if wanted == playingSource.quality then
                                Nothing

                            else
                                Just { mediaId = media.id, host = model.targetHost, quality = wanted, requireFull = False }

                        updated : Model
                        updated =
                            { model | quality = quality, pendingUpgrade = Nothing } |> setSlot (otherSlot model.activeSlot) candidate
                    in
                    ( updated, releaseIfEmptied (otherSlot model.activeSlot) model updated )

                _ ->
                    ( { model | quality = quality }, Cmd.none )

        EditClicked ->
            -- Handled by `Shared.update` (it needs `Shared.MediaViewerPanel`'s model too).
            ( model, Cmd.none )

        MediaUpdated updated ->
            ( { model | queue = model.queue |> List.map (\item -> if item.media.id == updated.id then { item | media = updated } else item) }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| The queue as `UI.Drag` sees it: one free-for-all column.
-}
dragConfig : Model -> UI.Drag.Config
dragConfig model =
    { axis = UI.Flip.Vertical
    , owner = "audio-player-queue"
    , domId = queueDomId
    , keys = List.map itemKey model.queue
    , groupOf = \_ -> ""
    }


{-| See `Ports.controlAudioPlayer`.
-}
command : String -> Maybe Float -> Cmd msg
command action maybeMs =
    Ports.controlAudioPlayer
        (Encode.object
            (( "action", Encode.string action )
                :: (case maybeMs of
                        Just ms ->
                            [ ( "timeMs", Encode.float ms ) ]

                        Nothing ->
                            []
                   )
            )
        )


view : Maybe ( String, Posts.StarsView Msg ) -> Bool -> AccountsPanel.Model -> Model -> Html Msg
view maybeStars viewerOpen accountsPanelModel model =
    let
        expanded : Bool
        expanded =
            isExpanded viewerOpen model

        maybeServer : Maybe RellmServer
        maybeServer =
            Posts.mediaServer (RellmServers.rellmServerForHost accountsPanelModel.servers model.targetHost) model.targetHost

        maybeAccount : Maybe RellmAccount
        maybeAccount =
            RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts model.targetHost

        maybeMedia : Maybe MediaReference
        maybeMedia =
            currentMedia model

        serverFor : String -> Maybe RellmServer
        serverFor host =
            Posts.mediaServer (RellmServers.rellmServerForHost accountsPanelModel.servers host) host

        accountFor : String -> Maybe RellmAccount
        accountFor host =
            RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host

        sourceUrl : Source -> String
        sourceUrl source =
            case
                ( serverFor source.host
                , model.queue |> List.filter (\item -> item.media.id == source.mediaId && item.host == source.host) |> List.head
                )
            of
                ( Just server, Just item ) ->
                    urlFor server (accountFor source.host) item.media source.quality

                _ ->
                    ""

        isOpen : Bool
        isOpen =
            maybeMedia /= Nothing

        -- The current entry is a video (playing in the miniplayer): no cover art, quality choice or track link for it.
        currentVideoItem : Maybe VideoItem
        currentVideoItem =
            currentItem model |> Maybe.andThen .video

        fraction : Float
        fraction =
            if model.durationMs > 0 then
                clamp 0 1 (model.positionMs / model.durationMs)

            else
                0

        -- The waveform image (when generated) with a progress tint over it; clicking anywhere on it
        -- seeks. With no waveform it's a plain progress track, so seeking always works.
        seekTrack : String -> MediaReference -> Html Msg
        seekTrack extraClass media =
            div [ classes [ "audio-player-seek", extraClass ] ]
                [ case ( maybeServer, has AUDIOPREVIEWTHUMBNAILMEDIUM media ) of
                    ( Just server, True ) ->
                        img [ class "audio-player-waveform", src (MediaRenderer.thumbnailUrl "audio" TierMedium server maybeAccount media), alt "" ] []

                    _ ->
                        text ""
                , div [ class "audio-player-buffered" ]
                    (List.map (\name -> div [ class ("audio-player-buffered-band audio-player-buffered-" ++ name) ] [])
                        [ "low", "medium", "high", "original" ]
                    )
                , -- A plain `width`, not a CSS variable: Elm's `style` can't set custom properties.
                  div [ class "audio-player-progress", style "width" (String.fromFloat (fraction * 100) ++ "%") ] []
                , div [ class "audio-player-seek-hit", on "click" seekDecoder ] []
                ]

        transport : Html Msg
        transport =
            div [ class "audio-player-transport" ]
                [ button [ class "audio-player-button", attribute "aria-label" "Previous track", onClick Prev ] [ prevIcon ]
                , button
                    [ classes [ "audio-player-button", "audio-player-play" ]
                    , attribute "aria-label"
                        (if model.playing then
                            "Pause"

                         else
                            "Play"
                        )
                    , onClick TogglePlay
                    ]
                    [ if model.playing then
                        pauseIcon

                      else
                        text Glyph.play
                    ]
                , button
                    [ class "audio-player-button"
                    , attribute "aria-label" "Next track"
                    , onClick Next
                    ]
                    [ nextIcon ]
                ]

        -- The cover art picked for the track (`MediaMetadata.cover_art_media_id`) wins over the art embedded in
        -- the file, then the placeholder.
        coverArtSrc : MediaReference -> Maybe String
        coverArtSrc media =
            case ( maybeServer, media.metadata |> Maybe.andThen .coverArtMediaId, has AUDIOCOVERARTMEDIUM media ) of
                ( Just server, Just coverArtId, _ ) ->
                    Just (MediaRenderer.coverArtUrl server maybeAccount coverArtId)

                ( Just server, Nothing, True ) ->
                    Just (MediaRenderer.authorizedUrl [ "size=audio_cover_art_medium" ] server maybeAccount media)

                _ ->
                    Nothing

        coverArt : MediaReference -> Html Msg
        coverArt media =
            case ( currentVideoItem, coverArtSrc media ) of
                ( Just video, _ ) ->
                    case video.poster of
                        Just url ->
                            img [ class "audio-player-cover", src url, alt "" ] []

                        Nothing ->
                            div [ classes [ "audio-player-cover", "placeholder" ] ] [ text "🎬" ]

                ( Nothing, Just url ) ->
                    img [ class "audio-player-cover", src url, alt "" ] []

                ( Nothing, Nothing ) ->
                    div [ classes [ "audio-player-cover", "placeholder" ] ] [ text "🎵" ]

        -- What `public/index.html` publishes to the browser's Media Session (the lock screen / Control Center
        -- "now playing" card): read off the panel's data attributes whenever they change.
        mediaSessionAttributes : List (Html.Attribute Msg)
        mediaSessionAttributes =
            case maybeMedia of
                Just media ->
                    [ attribute "data-session-title" (title media)
                    , attribute "data-session-artist" (artist media)
                    , attribute "data-session-album" ((Maybe.withDefault defaultMediaMetadata media.metadata).album |> Maybe.withDefault "")
                    , attribute "data-session-artwork" (coverArtSrc media |> Maybe.withDefault "")
                    ]

                Nothing ->
                    []

        -- The qualities this track actually has stored (always the original). The selection shown is the
        -- chosen one if available, else the original -- which is what the server falls back to.
        qualityOptions : MediaReference -> List ( Quality, String )
        qualityOptions media =
            List.filterMap identity
                [ if has MEDIACONVERSIONLARGE media then
                    Just ( High, "High - AAC 256 kbps" )

                  else
                    Nothing
                , if has MEDIACONVERSIONMEDIUM media then
                    Just ( Medium, "Medium - AAC 128 kbps" )

                  else
                    Nothing
                , if has MEDIACONVERSIONSMALL media then
                    Just ( Low, "Low - AAC 64 kbps" )

                  else
                    Nothing
                , Just
                    ( OriginalQuality
                    , "Original -- "
                        ++ formatName (MediaRenderer.contentTypeOf media)
                        ++ (media.sizes
                                |> List.filter (\size -> size.conversion == MEDIACONVERSIONORIGINAL)
                                |> List.head
                                |> Maybe.map (\size -> ", " ++ ByteFormat.formatBytes (int64ToInt size.sizeBytes))
                                |> Maybe.withDefault ""
                           )
                    )
                ]

        qualitySelect : MediaReference -> Html Msg
        qualitySelect media =
            let
                options : List ( Quality, String )
                options =
                    qualityOptions media

                shown : Quality
                shown =
                    resolve media model.quality

                label : Quality -> String
                label quality =
                    options |> List.filter (\( q, _ ) -> q == quality) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

                playingQuality : Maybe Quality
                playingQuality =
                    slotSource model.activeSlot model |> Maybe.map .quality

                loadingQuality : Maybe Quality
                loadingQuality =
                    slotSource (otherSlot model.activeSlot) model |> Maybe.map .quality
            in
            div [ class "audio-player-quality" ]
                [ text "Quality "
                , select [ onInput QualityChanged, attribute "aria-label" "Playback quality" ]
                    (options
                        |> List.map
                            (\( quality, optionLabel ) ->
                                option [ value (qualityValue quality), selected (quality == shown) ] [ text optionLabel ]
                            )
                    )
                , div [ class "audio-player-quality-status" ]
                    [ text
                        (case ( playingQuality, loadingQuality ) of
                            ( Just playing, Just loading ) ->
                                "Playing " ++ label playing ++ ". Buffering " ++ label loading ++ "."

                            ( Just playing, Nothing ) ->
                                "Playing " ++ label playing

                            _ ->
                                ""
                        )
                    ]
                ]

        -- "Download/Share" (top-left of the expanded panel), modelled on the Posts page's Export popover (see
        -- `ui/popover.css`) but opening down-right, since this button is on the left: a link to just this track
        -- (federated when it's on another server), a copy button, and downloads of the low/medium/high copies.
        sharePopover : MediaReference -> Html Msg
        sharePopover media =
            let
                link : String
                link =
                    shareLink model media

                downloads : List ( String, String )
                downloads =
                    [ ( MEDIACONVERSIONSMALL, "small", "Low (64 kbps)" )
                    , ( MEDIACONVERSIONMEDIUM, "medium", "Medium (128 kbps)" )
                    , ( MEDIACONVERSIONLARGE, "large", "High (256 kbps)" )
                    ]
                        |> List.filter (\( conversion, _, _ ) -> has conversion media)
                        |> List.map (\( _, sizeParam, label ) -> ( sizeParam, label ))
                        |> (\stored ->
                                if List.isEmpty stored then
                                    -- Nothing converted (yet): the original is all there is.
                                    [ ( "original", "Original" ) ]

                                else
                                    stored
                           )

                downloadUrl : String -> String
                downloadUrl sizeParam =
                    maybeServer
                        |> Maybe.map (\server -> MediaRenderer.authorizedUrl [ "size=" ++ sizeParam, "download=true" ] server maybeAccount media)
                        |> Maybe.withDefault ""
            in
            sharePopoverWith link (List.map (\( sizeParam, label ) -> ( downloadUrl sizeParam, label )) downloads)

        -- The same popover for a video on one of our servers: its `#video-<id>` link, and a download for each size it has.
        videoSharePopover : VideoItem -> Html Msg
        videoSharePopover video =
            case ( video.mediaId, serverFor video.host ) of
                ( Just id, Just server ) ->
                    let
                        standIn : MediaReference
                        standIn =
                            { defaultMediaReference | id = id }

                        label : String -> String
                        label sizeParam =
                            case sizeParam of
                                "small" ->
                                    "Small"

                                "medium" ->
                                    "Medium"

                                "large" ->
                                    "Large"

                                _ ->
                                    "Original"
                    in
                    sharePopoverWith
                        (model.origin ++ "/#" ++ videoFragment (originHost model) video.host id)
                        (video.downloads
                            |> List.map
                                (\sizeParam ->
                                    ( MediaRenderer.authorizedUrl [ "size=" ++ sizeParam, "download=true" ] server (accountFor video.host) standIn
                                    , label sizeParam
                                    )
                                )
                        )

                _ ->
                    text ""

        -- "Download/Share" (top-left of the expanded panel), modelled on the Posts page's Export popover (see
        -- `ui/popover.css`) but opening down-right, since this button is on the left: a link, a copy button, and a download
        -- link for each (url, label) given.
        sharePopoverWith : String -> List ( String, String ) -> Html Msg
        sharePopoverWith link downloads =
            div [ classes [ "audio-player-share", "popover-anchor" ] ]
                [ button
                    [ classes [ "audio-player-button", "audio-player-corner-button", "popover-toggle", openClosedClass model.sharePopoverOpen ]
                    , attribute "aria-label" "Download or share"
                    , attribute "title" "Download or share"
                    , onClick ToggleShare
                    ]
                    [ text "\u{2913}" ]
                , div [ classes [ "popover-backdrop", openClosedClass model.sharePopoverOpen ], onClick ShareClosed ] []
                , div [ classes [ "audio-player-share-popover", "popover", openClosedClass model.sharePopoverOpen ] ]
                    [ h3 [ class "audio-player-share-heading" ] [ text "Share" ]
                    , a [ href link, class "audio-player-share-link" ] [ text link ]
                    , button
                        [ classes [ "audio-player-share-copy", hostnameToCSSClass accountsPanelModel.mainFrontendHost, "background-color-primary" ]
                        , onClick (CopyLinkClicked link)
                        ]
                        [ span [ class "audio-player-share-copy-icon" ] [ text "\u{2398}" ]
                        , span []
                            [ text
                                (if model.linkCopied then
                                    "Copied!"

                                 else
                                    "Copy Link"
                                )
                            ]
                        ]
                    , h3 [ class "audio-player-share-heading" ] [ text "Download" ]
                    , div [ class "audio-player-share-downloads" ]
                        (downloads
                            |> List.map
                                (\( url, label ) ->
                                    a
                                        [ href url
                                        , attribute "download" ""
                                        , target "_blank"
                                        , class "audio-player-share-link"
                                        ]
                                        [ text label ]
                                )
                        )
                    ]
                ]

        title : MediaReference -> String
        title media =
            media.name |> Maybe.map String.trim |> Maybe.andThen nonEmpty |> Maybe.withDefault "Untitled"

        artist : MediaReference -> String
        artist media =
            (Maybe.withDefault defaultMediaMetadata media.metadata).artist |> Maybe.withDefault ""

        -- Small title / "artist · album" text between the transport buttons and the seek track.
        nowPlaying : MediaReference -> Html Msg
        nowPlaying media =
            let
                metadata : MediaMetadata
                metadata =
                    Maybe.withDefault defaultMediaMetadata media.metadata

                credits : String
                credits =
                    [ metadata.artist, metadata.album ]
                        |> List.filterMap (Maybe.andThen (String.trim >> nonEmpty))
                        |> String.join " · "
            in
            div
                [ class "audio-player-now-playing"
                , attribute "role" "button"
                , -- Same as the arrow button on the right: expands, or collapses once expanded.
                  onClick
                    (if viewerOpen then
                        NoOp

                     else
                        ToggleExpanded
                    )
                ]
                [ div [ class "audio-player-now-playing-title" ] [ text (title media) ]
                , if credits == "" then
                    text ""

                  else
                    div [ class "audio-player-now-playing-credits" ] [ text credits ]
                ]

        bar : MediaReference -> Html Msg
        bar media =
            div [ class "audio-player-bar" ]
                [ transport
                , nowPlaying media
                , seekTrack "audio-player-seek-bar" media
                , button
                    [ class "audio-player-button audio-player-expand"
                    , attribute "aria-label"
                        (if expanded then
                            "Collapse player"

                         else
                            "Expand player"
                        )

                    -- Inert while the viewer is up: the player is forced collapsed then.
                    , Html.Attributes.disabled viewerOpen
                    , onClick ToggleExpanded
                    ]
                    [ text "⌃" ]
                ]

        expandedContent : MediaReference -> Html Msg
        expandedContent media =
            div [ class "audio-player-body" ]
                [ queuePane
                , nowPlayingPane media
                , cornerButtons media
                ]

        nowPlayingPane : MediaReference -> Html Msg
        nowPlayingPane media =
            case currentVideoItem of
                -- A video plays in `Shared.VideoPlayerPanel`'s player, which glides over the stage placeholder
                -- (`public/rellm-video.js`) -- with its own controls, so no cover art, scrubber or times here. When the queue
                -- pane is open beside it, the stage is narrower, and the player follows it.
                Just video ->
                    div [ class "audio-player-expanded audio-player-expanded-video" ]
                        [ div
                            (class "video-stage"
                                :: style "--video-ratio" (String.fromFloat video.aspectRatio)
                                -- Only once the panel is open: collapsed, the video is in the corner.
                                :: (if expanded then
                                        [ attribute "data-video-stage" "" ]

                                    else
                                        []
                                   )
                            )
                            []
                        , div [ class "audio-player-title" ] [ text (title media) ]
                        , openedFromPost "audio-player-opened-from" video.postUrl
                        , marks
                        ]

                Nothing ->
                    div [ class "audio-player-expanded" ]
                        [ coverArt media
                        , div [ class "audio-player-title" ] [ text (title media) ]
                        , openedFromPost "audio-player-opened-from" (currentItem model |> Maybe.andThen .postUrl)
                        , marks
                        , if artist media == "" then
                            text ""

                          else
                            div [ class "audio-player-artist" ] [ text (artist media) ]
                        , seekTrack "audio-player-seek-large" media
                        , qualitySelect media
                        , div [ class "audio-player-times" ]
                            [ span [] [ text (formatTime model.positionMs) ]
                            , span [] [ text (formatTime model.durationMs) ]
                            ]
                        ]

        marks : Html Msg
        marks =
            case maybeStars of
                Just ( host, stars ) ->
                    div [ class "audio-player-marks" ] [ Posts.starButton host stars ]

                Nothing ->
                    text ""

        cornerButtons : MediaReference -> Html Msg
        cornerButtons media =
            div [ class "audio-player-corners" ]
                [ -- Circular glyph buttons in the panel's top corners: edit (left, for whoever can edit the
                  -- track) and close player (right, red).
                  div [ class "audio-player-corner-left-group" ]
                    [ case currentVideoItem of
                        Nothing ->
                            sharePopover media

                        Just video ->
                            videoSharePopover video
                    , button
                        [ classes [ "audio-player-button", "audio-player-corner-button", "audio-player-queue-toggle" ]
                        , attribute "aria-label" "Queue"
                        , attribute "aria-pressed"
                            (if model.queueOpen then
                                "true"

                             else
                                "false"
                            )
                        , attribute "title" "Queue"
                        , onClick ToggleQueue
                        ]
                        [ queueIcon ]
                    , if MediaViewerPanel.canEditMedia maybeAccount media then
                        button
                            [ classes [ "audio-player-button", "audio-player-corner-button" ]
                            , attribute "aria-label" "Edit track"
                            , attribute "title" "Edit track"
                            , onClick EditClicked
                            ]
                            [ text "✎" ]

                      else
                        text ""
                    ]
                , button
                    [ classes [ "audio-player-button", "audio-player-corner-button", "audio-player-corner-right", "audio-player-close" ]
                    , attribute "aria-label" "Close player"
                    , attribute "title" "Close player"
                    , onClick Close
                    ]
                    [ text "✕" ]
                ]

        -- The queue: the Audio page's track chips (see `media_pages.css`'s `.audio-row`), each with the
        -- Starred panel's reorder arrows -- tap to move one slot, or press and drag them to carry the row
        -- anywhere (`UI.Drag`), with the rows FLIP-sliding into place.
        queuePane : Html Msg
        queuePane =
            div [ class "audio-player-queue" ]
                [ div [ class "audio-player-queue-header" ]
                    [ text "Queue"
                    , span [ class "audio-player-queue-count" ] [ text (String.fromInt (List.length model.queue)) ]
                    ]
                , Html.Keyed.node "div"
                    [ classes [ "audio-player-queue-list", "flip-animated-column" ] ]
                    (List.indexedMap queueRow model.queue
                        ++ (UI.Drag.overlay DragMsg UI.Flip.Vertical model.drag |> List.map (Tuple.pair "drag-overlay"))
                    )
                ]

        queueRow : Int -> QueueItem -> ( String, Html Msg )
        queueRow index item =
            let
                key : String
                key =
                    itemKey item

                media : MediaReference
                media =
                    item.media

                server : Maybe RellmServer
                server =
                    serverFor item.host

                account : Maybe RellmAccount
                account =
                    accountFor item.host

                nowPlayingState : Maybe Bool
                nowPlayingState =
                    if isCurrent model item then
                        Just model.playing

                    else
                        Nothing

                thumbUrl : Maybe String
                thumbUrl =
                    case ( item.video, server, media.metadata |> Maybe.andThen .coverArtMediaId ) of
                        ( Just video, _, _ ) ->
                            video.poster

                        ( Nothing, Just srv, Just coverArtId ) ->
                            Just (MediaRenderer.authorizedUrl [ "size=small" ] srv account { defaultMediaReference | id = coverArtId })

                        ( Nothing, Just srv, Nothing ) ->
                            if has AUDIOCOVERARTSMALL media then
                                Just (MediaRenderer.authorizedUrl [ "size=audio_cover_art_small" ] srv account media)

                            else if has AUDIOPREVIEWTHUMBNAILSMALL media then
                                Just (MediaRenderer.thumbnailUrl "audio" TierSmall srv account media)

                            else
                                Nothing

                        _ ->
                            Nothing

                metadata : MediaMetadata
                metadata =
                    Maybe.withDefault defaultMediaMetadata media.metadata

                credits : String
                credits =
                    [ metadata.artist, metadata.album ]
                        |> List.filterMap (Maybe.andThen (String.trim >> nonEmpty))
                        |> String.join " · "

                author : Maybe Author
                author =
                    Maybe.map unwrapAuthor media.author

                authorName : Maybe String
                authorName =
                    author
                        |> Maybe.andThen
                            (\a ->
                                a.realName
                                    |> Maybe.andThen (String.trim >> nonEmpty)
                                    |> Maybe.map Just
                                    |> Maybe.withDefault a.username
                            )

                moveAttrs : List (Html.Attribute Msg)
                moveAttrs =
                    model.moveAnimations
                        |> Dict.get key
                        |> Maybe.map UI.Flip.moveAttributes
                        |> Maybe.withDefault []
            in
            ( key
            , div
                (id (queueDomId key)
                    :: classes
                        ([ "media-card", "audio-row", "audio-queue-row" ]
                            ++ (case nowPlayingState of
                                    Just True ->
                                        [ "is-now-playing", "is-playing" ]

                                    Just False ->
                                        [ "is-now-playing" ]

                                    Nothing ->
                                        []
                               )
                            ++ (if UI.Drag.isDragging model.drag key then
                                    [ "reorder-dragging" ]

                                else
                                    []
                               )
                        )
                    :: moveAttrs
                )
                [ UI.Flip.reorderButtons
                    { moveUp = UI.Drag.onClick model.drag (MoveUpClicked key)
                    , moveDown = UI.Drag.onClick model.drag (MoveDownClicked key)
                    , canMoveUp = index > 0
                    , canMoveDown = index < List.length model.queue - 1
                    , dragAttrs = UI.Drag.handleAttrs DragMsg UI.Flip.Vertical key model.drag
                    }
                , button [ class "media-card-thumb", onClick (PlayQueued key), attribute "aria-label" ("Play " ++ title media) ]
                    [ case thumbUrl of
                        Just url ->
                            img [ src url, alt "", attribute "loading" "lazy" ] []

                        Nothing ->
                            span [ class "media-card-thumb-placeholder" ]
                                [ text
                                    (if item.video /= Nothing then
                                        "🎬"

                                     else
                                        "🎵"
                                    )
                                ]
                    , case nowPlayingState of
                        Just _ ->
                            span [ class "media-card-now-playing", attribute "role" "img", attribute "aria-label" "Now playing" ]
                                [ span [] [], span [] [], span [] [], span [] [] ]

                        Nothing ->
                            span [ class "media-card-play" ] [ text Glyph.play ]
                    ]
                , div [ class "media-card-meta" ]
                    [ button [ class "media-card-title", onClick (PlayQueued key) ] [ text (title media) ]
                    , openedFromPost "media-card-opened-from" item.postUrl
                    , if credits == "" then
                        text ""

                      else
                        div [ class "media-card-credits" ] [ text credits ]
                    , div [ class "media-card-sub" ]
                        [ case authorName of
                            Just name ->
                                span [ class "media-card-author media-card-author-with-avatar" ]
                                    [ Authors.avatar name (Authors.avatarUrl server Nothing author), text name ]

                            Nothing ->
                                text ""
                        , if item.host /= accountsPanelModel.mainFrontendHost && item.host /= "" then
                            span [ classes [ "media-card-host", hostnameToCSSClass item.host, "background-color-primary" ] ] [ text item.host ]

                          else
                            text ""
                        ]
                    ]
                ]
            )

        -- Neighboring tracks, fetched ahead so Next/Prev (and the end of a track) start instantly. Only
        -- the next track gets a full `auto` preload; the previous one just its metadata -- every preloading
        -- element holds a connection open, and over HTTP/1.1 (6 per host) too many of them starve the
        -- track that's actually playing.
        preloads : List (Html Msg)
        preloads =
            (if model.activeLoaded then
                [ ( adjacent -1 model, "metadata" ), ( adjacent 1 model, "auto" ) ]

             else
                -- Not until the playing track has fully downloaded -- see `Model.pendingUpgrade`.
                []
            )
                -- (A video neighbor is the miniplayer's to load.)
                |> List.filterMap (\( maybeItem, preload ) -> maybeItem |> Maybe.andThen (\item -> if item.video == Nothing then Just ( item, preload ) else Nothing))
                |> List.map
                    (\( item, preload ) ->
                        audio
                            [ class "audio-player-preload"
                            , attribute "preload" preload
                            , src (sourceUrl { mediaId = item.media.id, host = item.host, quality = startQuality item.media model.quality, requireFull = False })
                            ]
                            []
                    )

        -- One of the two slot `<audio>`s -- see `Slot`. Only the active one's events drive the UI; the
        -- other loads its copy in the background and reports `rellmcandidateready` (a custom event
        -- from index.html) once it's buffered enough at the playback point.
        slotAudio : Slot -> Html Msg
        slotAudio slot =
            audio
                ([ classes
                    [ "audio-player-audio"
                    , if slot == model.activeSlot then
                        "audio-player-audio-active"

                      else
                        "audio-player-audio-candidate"
                    ]
                 , attribute "data-slot" (slotName slot)
                 , attribute "preload" "auto"
                 , attribute "data-require-full"
                    (if slotSource slot model |> Maybe.map .requireFull |> Maybe.withDefault False then
                        "true"

                     else
                        "false"
                    )
                 , on "timeupdate" (timeDecoder slot)
                 , on "durationchange" (timeDecoder slot)
                 , on "play" (Decode.succeed (PlayStateChanged slot True))
                 , on "pause" (Decode.succeed (PlayStateChanged slot False))
                 , on "ended" (Decode.succeed (Ended slot))
                 , on "canplay" (Decode.succeed (CanPlay slot))
                 , on "rellmactivefullyloaded" (Decode.succeed (ActiveFullyLoaded slot))
                 , on "rellmcandidateready" (Decode.succeed (CandidateReady slot))
                 ]
                    ++ (slotSource slot model |> Maybe.map (\source -> [ src (sourceUrl source) ]) |> Maybe.withDefault [])
                )
                []
    in
    div
        (mediaSessionAttributes
            ++ [ classes
                [ "audio-player-panel"
            , openClosedClass isOpen
            , if viewerOpen then
                -- Sits above the fullscreen viewer then (see audio_player_panel.css).
                "is-above-viewer"

              else
                ""
            , if model.queueOpen then
                "is-queue-open"

              else
                ""
            , if expanded then
                "is-expanded"

              else
                "is-collapsed"
            ]
            , stopPropagationOn "click" (Decode.succeed ( NoOp, True ))
            ]
        )
        (slotAudio SlotA
            :: slotAudio SlotB
            :: preloads
            ++ (case maybeMedia of
                    Just media ->
                        [ expandedContent media, bar media ]

                    Nothing ->
                        []
               )
        )


{-| Transport glyphs drawn with CSS shapes (see `audio_player_panel.css`): iOS renders the Unicode ⏮ ⏸ ⏭ as
color emoji, which no text-variation selector reliably fixes (they're emoji by default -- see `UI.Glyph`). (▶ is a
text-by-default character, so `UI.Glyph.play`'s variation selector does fix it.) They size with the button's font size and take its text color.
-}
prevIcon : Html msg
prevIcon =
    span [ class "audio-player-icon audio-player-icon-prev", attribute "aria-hidden" "true" ] []


nextIcon : Html msg
nextIcon =
    span [ class "audio-player-icon audio-player-icon-next", attribute "aria-hidden" "true" ] []


{-| The queue glyph (three list lines) -- also what the Audio page's rows' add-to-queue buttons show.
-}
queueIcon : Html msg
queueIcon =
    span [ class "audio-player-icon audio-player-icon-queue", attribute "aria-hidden" "true" ] []


pauseIcon : Html msg
pauseIcon =
    span [ class "audio-player-icon audio-player-icon-pause", attribute "aria-hidden" "true" ] []


timeDecoder : Slot -> Decode.Decoder Msg
timeDecoder slot =
    Decode.map2 (\position duration -> TimeUpdated slot (finiteOrZero position * 1000) (finiteOrZero duration * 1000))
        (Decode.at [ "target", "currentTime" ] Decode.float)
        (Decode.at [ "target", "duration" ] Decode.float)


finiteOrZero : Float -> Float
finiteOrZero x =
    if isNaN x || isInfinite x then
        0

    else
        x


{-| Click position along `.audio-player-seek-hit`, as a fraction of its width.
-}
seekDecoder : Decode.Decoder Msg
seekDecoder =
    Decode.map2 (\x width -> SeekToFraction (x / max 1 width))
        (Decode.field "offsetX" Decode.float)
        (Decode.at [ "target", "clientWidth" ] Decode.float)


qualityValue : Quality -> String
qualityValue quality =
    case quality of
        High ->
            "high"

        Medium ->
            "medium"

        Low ->
            "low"

        OriginalQuality ->
            "original"


qualityFromValue : String -> Quality
qualityFromValue raw =
    case raw of
        "medium" ->
            Medium

        "low" ->
            Low

        "original" ->
            OriginalQuality

        _ ->
            High


formatName : String -> String
formatName contentType =
    case contentType of
        "audio/mpeg" ->
            "MP3"

        "audio/ogg" ->
            "Ogg Vorbis"

        "audio/flac" ->
            "FLAC"

        "audio/x-flac" ->
            "FLAC"

        "audio/mp4" ->
            "AAC"

        other ->
            if String.contains "wav" other then
                "WAV"

            else
                other


nonEmpty : String -> Maybe String
nonEmpty s =
    if String.isEmpty s then
        Nothing

    else
        Just s


{-| `m:ss`.
-}
formatTime : Float -> String
formatTime ms =
    let
        totalSeconds : Int
        totalSeconds =
            floor (ms / 1000)

        seconds : Int
        seconds =
            modBy 60 totalSeconds
    in
    String.fromInt (totalSeconds // 60)
        ++ ":"
        ++ (if seconds < 10 then
                "0"

            else
                ""
           )
        ++ String.fromInt seconds
