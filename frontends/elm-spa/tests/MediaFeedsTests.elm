module MediaFeedsTests exposing (suite)

{-| The Video, Audio and Images pages: every server's media (and that of Mastodon and Bluesky posts) in one list, searched, paged, opened
and queued.
-}

import Components.MediaFeed as MediaFeed exposing (Msg(..))
import Components.Pages.MediaPage as MediaPage
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Http
import Main
import Proto.Rellm exposing (Media, MediaReference, Post, defaultGetMediaResponse, defaultMediaMetadata, defaultMediaSize)
import Proto.Rellm.Visibility exposing (Visibility(..))
import Shared
import Shared.Countabilibar as Countabilibar
import Shared.Federation.Media as FedMedia
import Shared.MediaViewerPanel as MediaViewerPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "The media pages"
        [ describe "list" listTests
        , describe "search and page" searchTests
        , describe "open" openTests
        , describe "other networks' media" networkTests
        ]


{-| One of the three pages, and how its feed's messages reach it.
-}
type alias Page =
    { path : String, toMsg : MediaFeed.Msg -> Gen.Msg.Msg }


videos : Page
videos =
    { path = "/video", toMsg = MediaPage.VideoMsg >> Gen.Msg.Video }


audio : Page
audio =
    { path = "/audio", toMsg = MediaPage.AudioMsg >> Gen.Msg.Audio }


images : Page
images =
    { path = "/images", toMsg = MediaPage.ImagesMsg >> Gen.Msg.Images }


send : Page -> MediaFeed.Msg -> App -> App
send page =
    page.toMsg >> App.page


{-| What `host` has answered Ada's request for one page of its media (whichever search the request was for).
-}
answered : Page -> String -> Int -> Bool -> List Media -> App -> App
answered page host number more media app =
    List.range 0 3
        |> List.foldl
            (\version ->
                send page (GotMediaResult host (Just World.ada.id) version number (Ok ( Nothing, { defaultGetMediaResponse | media = media, hasNextPage = more } )))
            )
            app


loaded : Page -> List Media -> App
loaded page media =
    App.open Ada page.path |> answered page World.mainHost 0 False media |> answered page World.otherHost 0 False []


clip : String -> Media
clip id =
    World.media id World.ada "video/mp4"


track : String -> Media
track id =
    World.media id World.ada "audio/mpeg"


photo : String -> Media
photo id =
    World.media id World.ada "image/png"


labelled : String -> List Selector
labelled label =
    [ Selector.attribute (Attributes.attribute "aria-label" label) ]


main_ : App.Area
main_ =
    App.within [ Selector.tag "main" ]


player : App.Area
player =
    App.within [ Selector.class "audio-player-panel" ]


viewer : App.Area
viewer =
    App.within [ Selector.class "media-viewer-panel" ]


listTests : List Test
listTests =
    [ describe "what the servers have"
        ([ ( "videos", videos, clip "m1" ), ( "audio", audio, track "m1" ), ( "images", images, photo "m1" ) ]
            |> List.map (\( name, page, media ) -> test name <| \_ -> loaded page [ media ] |> App.shows [ "File m1", "Ada Example", "rellm.test" ])
        )
    , describe "or say there is nothing"
        ([ ( "No videos yet.", videos ), ( "No audio yet.", audio ), ( "No images yet.", images ) ]
            |> List.map (\( message, page ) -> test message <| \_ -> loaded page [] |> App.shows [ message ])
        )
    , test "and that they are loading" <|
        \_ -> App.open Ada "/video" |> answered videos World.mainHost 0 False [] |> App.shows [ "Loading…" ]
    , test "the newest first, from every server" <|
        \_ ->
            let
                newer : Media
                newer =
                    let
                        media : Media
                        media =
                            clip "m2"
                    in
                    { media | createdAt = Just (World.timestamp (World.hours -1)) }
            in
            App.open Ada "/video"
                |> answered videos World.mainHost 0 False [ clip "m1" ]
                |> answered videos World.otherHost 0 False [ newer ]
                |> Expect.all
                    [ App.shows [ "File m1", "File m2", "oak.test" ]
                    , App.state >> Result.map (always ()) >> Expect.equal (Ok ())
                    , (App.within [ Selector.class "media-card" ]).shows [ "File m2" ]
                    ]
    , test "the credits that matter for the kind, and a licensed item as such" <|
        \_ ->
            let
                credited : Media -> Media
                credited media =
                    { media | visibility = LICENSED, metadata = Just { defaultMediaMetadata | artist = Just "The Adas", album = Just "Notes", director = Just "Mona", starring = Just "Ada" } }
            in
            Expect.all
                [ \_ -> loaded audio [ credited (track "m1") ] |> App.shows [ "The Adas · Notes", "Licensed" ]
                , \_ -> loaded videos [ credited (clip "m1") ] |> App.shows [ "Mona · Ada", "Licensed" ]
                ]
                ()
    , test "an item without a name" <|
        \_ ->
            let
                media : Media
                media =
                    clip "m1"
            in
            loaded videos [ { media | name = Just " " } ] |> App.shows [ "Untitled" ]
    , test "what a server that failed said, beside the others' media" <|
        \_ ->
            App.open Ada "/video"
                |> answered videos World.mainHost 0 False [ clip "m1" ]
                |> send videos (GotMediaResult World.otherHost (Just World.ada.id) 0 0 (Err (World.refused "not today")))
                |> App.shows [ "oak.test: not today", "File m1" ]
    , test "nothing of a server or person that is unchecked" <|
        \_ ->
            loaded videos [ clip "m1" ]
                |> App.shared (Shared.CountabilibarMsg (Countabilibar.ToggleHostVisibility World.mainHost))
                |> send videos (EntryGone (World.mainHost ++ "/m1"))
                |> App.shows [ "No videos yet." ]
    , test "a name changed in the viewer" <|
        \_ ->
            let
                media : Media
                media =
                    clip "m1"
            in
            loaded videos [ media ]
                |> App.shared (Shared.MediaViewerPanelMsg (MediaViewerPanel.GotEditSaveResult World.mainHost (Ok ( Nothing, { media | name = Just "Engine Film" } ))))
                |> App.page (Gen.Msg.Video (MediaPage.fromShared (Shared.MediaViewerPanelMsg (MediaViewerPanel.GotEditSaveResult World.mainHost (Ok ( Nothing, { media | name = Just "Engine Film" } ))))))
                |> App.shows [ "Engine Film" ]
    ]


searchTests : List Test
searchTests =
    let
        searching : App
        searching =
            loaded videos [ clip "m1" ] |> main_.type_ "engine" (labelled "Search") |> send videos (SearchDebounced 1)

        answer : Int -> List Media -> App -> App
        answer version media =
            send videos (GotMediaResult World.mainHost (Just World.ada.id) version 0 (Ok ( Nothing, { defaultGetMediaResponse | media = media } )))

        gone : App -> App
        gone =
            send videos (EntryGone (World.mainHost ++ "/m1"))
    in
    [ test "keep what was found until the new answer is there" <|
        \_ -> searching |> App.shows [ "File m1" ]
    , test "take only the answer to the newest search" <|
        \_ -> searching |> Expect.all [ answer 0 [ clip "m3" ] >> App.hides [ "File m3" ], answer 1 [ clip "m2" ] >> App.shows [ "File m2" ] ]
    , test "say that nothing matches" <|
        \_ -> searching |> answer 1 [] |> gone |> App.shows [ "Nothing matches your search." ]
    , test "start from the search in the address" <|
        \_ -> App.open Ada "/video?search_text=engine" |> main_.sees [ Selector.attribute (Attributes.value "engine") ]
    , test "load further pages, adding to the list" <|
        \_ ->
            App.open Ada "/video"
                |> answered videos World.mainHost 0 True [ clip "m1" ]
                |> answered videos World.otherHost 0 False []
                |> App.clickText "Load more"
                |> Expect.all
                    [ App.shows [ "File m1", "Loading…" ]
                    , answered videos World.mainHost 1 False [ clip "m2" ] >> Expect.all [ App.shows [ "File m1", "File m2" ], App.hides [ "Load more" ] ]
                    ]
    ]


openTests : List Test
openTests =
    [ test "a photo among the others" <|
        \_ -> loaded images [ photo "m1", photo "m2" ] |> main_.click (labelled "View File m1") |> viewer.shows [ "1 / 2" ]
    , test "a video by itself" <|
        \_ -> loaded videos [ clip "m1", clip "m2" ] |> App.clickText "File m2" |> Expect.all [ viewer.sees [ Selector.class "is-open" ], viewer.hides [ "›" ] ]
    , test "a track in the player, which the list shows as playing" <|
        \_ -> loaded audio [ track "m1", track "m2" ] |> main_.click (labelled "Play File m1") |> Expect.all [ player.shows [ "File m1" ], main_.sees [ Selector.class "media-card-now-playing" ] ]
    , test "a track to play later" <|
        \_ ->
            loaded audio [ track "m1", track "m2", track "m3" ]
                |> main_.click (labelled "Play File m1")
                |> Expect.all
                    [ send audio (QueuePicked World.mainHost "m3" "next") >> queue >> Expect.equal (Ok [ "m1", "m3", "m2" ])
                    , main_.type_ "last" (labelled "Add File m2 to queue") >> queue >> Expect.equal (Ok [ "m1", "m3", "m2" ])
                    , send audio (QueuePicked World.mainHost "nowhere" "last") >> queue >> Expect.equal (Ok [ "m1", "m2", "m3" ])
                    ]
    , test "a video to watch later" <|
        \_ -> loaded videos [ clip "m1" ] |> main_.click (labelled "Add File m1 to queue") |> player.shows [ "File m1" ]
    ]


queue : App -> Result String (List String)
queue =
    App.state >> Result.map (.panels >> .audioPlayerPanel >> .queue >> List.map (.media >> .id))


networkTests : List Test
networkTests =
    let
        ada : App.Setup
        ada =
            App.setup Ada

        connected : Page -> App
        connected page =
            App.openWith { ada | stored = World.networks } page.path

        masto : String
        masto =
            "mastodon:masto.test"

        item : String -> FedMedia.Kind -> String -> String -> FedMedia.Item
        item host kind contentType id =
            let
                reference : MediaReference
                reference =
                    let
                        plain : MediaReference
                        plain =
                            World.mediaReference (World.media ("https://files.test/" ++ id) World.ada contentType)
                    in
                    { plain | name = Nothing, url = Just ("https://files.test/" ++ id), sizes = [ { defaultMediaSize | contentType = contentType } ] }

                post : Post
                post =
                    let
                        plain : Post
                        plain =
                            World.post id (World.user "77" "ada@masto.test") ""
                    in
                    { plain | title = Nothing, content = Just ("Post of " ++ id) }
            in
            { host = host, id = id ++ "/0", kind = kind, media = reference, post = post }

        got : Page -> String -> Bool -> Maybe String -> List FedMedia.Item -> App -> App
        got page key append next items app =
            List.foldl (\request -> send page (GotFederated key request append (Ok ( Nothing, items, next )))) app (List.range 0 3)
    in
    [ describe "is listed, titled by its post"
        ([ ( "videos", videos, ( FedMedia.VideoKind, "video/mp4" ) ), ( "audio", audio, ( FedMedia.AudioKind, "audio/mpeg" ) ), ( "images", images, ( FedMedia.ImageKind, "image/png" ) ) ]
            |> List.map (\( name, page, ( kind, contentType ) ) -> test name <| \_ -> connected page |> got page masto False Nothing [ item masto kind contentType "77" ] |> App.shows [ "Post of 77", "masto.test" ])
        )
    , test "goes on with the next page, each post once" <|
        \_ ->
            connected images
                |> got images masto False (Just "cursor") [ item masto FedMedia.ImageKind "image/png" "77" ]
                |> App.clickText "Load more"
                |> got images masto True Nothing [ item masto FedMedia.ImageKind "image/png" "77", item masto FedMedia.ImageKind "image/png" "78" ]
                |> onMain (Query.findAll [ Selector.class "image-tile" ] >> Query.count (Expect.equal 2))
    , test "that couldn't be read says why" <|
        \_ ->
            [ ( Http.BadStatus 503, "masto.test: the server answered 503" ), ( Http.Timeout, "it took too long to respond" ), ( Http.NetworkError, "couldn't reach it" ) ]
                |> List.map
                    (\( error, message ) ->
                        \_ ->
                            List.foldl (\request -> send images (GotFederated masto request False (Err error))) (connected images) (List.range 0 3)
                                |> App.shows [ message ]
                    )
                |> (\checks -> Expect.all checks ())
    , test "opens with a way to its post" <|
        \_ ->
            connected images
                |> got images masto False Nothing [ item masto FedMedia.ImageKind "image/png" "77", item masto FedMedia.ImageKind "image/png" "78" ]
                |> main_.click (labelled "View Post of 77")
                |> viewer.shows [ "1 / 2", "View post" ]
    , test "plays, and waits its turn, like any other track" <|
        \_ ->
            connected audio
                |> got audio masto False Nothing [ item masto FedMedia.AudioKind "audio/mpeg" "77", item masto FedMedia.AudioKind "audio/mpeg" "78" ]
                |> main_.click (labelled "Play Post of 78")
                |> Expect.all
                    [ queue >> Expect.equal (Ok [ "https://files.test/78" ])
                    , player.shows [ "Opened from post" ]
                    , send audio (FedQueuePicked masto "https://files.test/77" "last") >> queue >> Expect.equal (Ok [ "https://files.test/78", "https://files.test/77" ])
                    ]
    , test "shows the image itself when its small copy doesn't load" <|
        \_ ->
            connected images
                |> got images masto False Nothing [ item masto FedMedia.ImageKind "image/png" "77" ]
                |> send images (ThumbnailFailed "77/0")
                |> main_.sees [ Selector.attribute (Attributes.src "https://files.test/77") ]
    ]


onMain : (Query.Single Main.Msg -> Expect.Expectation) -> App -> Expect.Expectation
onMain expectation app =
    case app of
        Ok model ->
            App.html model |> Query.find [ Selector.tag "main" ] |> expectation

        Err problem ->
            Expect.fail problem
