module MyMediaTests exposing (suite)

{-| A reader's own media: the "My Media" panel (to browse, and to choose a picture or a post's attachments from), and the Media page's
My Media tab, which also manages what a connected Mastodon or Bluesky account has posted.
-}

import Browser.Dom as Dom
import Components.FederatedMyMedia as FedMyMedia
import Components.MarkedMedia as MarkedMedia
import Components.Pages.MediaPage as MediaPage
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Http
import Proto.Rellm exposing (Media, MediaReference, Post, defaultGetMediaResponse, defaultMediaSize)
import Shared
import Shared.AccountsPanel.RellmAccounts exposing (rellmAccountId)
import Shared.Federation.MediaId as MediaId
import Shared.MyMediaPanel as MyMediaPanel exposing (Msg(..), SelectionType(..))
import Shared.StarredPanel as StarredPanel
import Shared.Uploads as Uploads
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "My Media"
        [ describe "browsing" browsingTests
        , describe "an item's menu" menuTests
        , describe "deleting" deletingTests
        , describe "choosing one picture" chooserTests
        , describe "choosing a post's media" multiTests
        , describe "what was starred and saved" markedTests
        , describe "the Media page's tab" tabTests
        , describe "a Mastodon or Bluesky account's" federatedTests
        ]



-- THE PANEL


send : MyMediaPanel.Msg -> App -> App
send =
    Shared.MyMediaPanelMsg >> App.shared


panel : App.Area
panel =
    App.within [ Selector.class "my-media-panel" ]


opened : Maybe SelectionType -> App
opened selection =
    App.quiet Ada |> send (Open selection World.mainHost)


got : Int -> List Media -> App -> App
got version media =
    send (GotMediaResult version (Ok ( Nothing, { defaultGetMediaResponse | media = media } )))


photo : Media
photo =
    World.media "m1" World.ada "image/png"


track : Media
track =
    World.media "m2" World.ada "audio/mpeg"


browsing : App
browsing =
    opened Nothing |> got 0 [ photo, track ]


labelled : String -> List Selector
labelled label =
    [ Selector.attribute (Attributes.attribute "aria-label" label) ]


{-| How many of the panel's elements have this class.
-}
count : String -> Int -> App -> Expect.Expectation
count class expected app =
    App.look
        (\shown ->
            shown |> Query.findAll [ Selector.class class ] |> Query.count (Expect.equal expected)
        )
        app


browsingTests : List Test
browsingTests =
    [ test "loads first" <|
        \_ -> opened Nothing |> panel.shows [ "My Media", "ada", "Loading…" ]
    , test "lists each file with its type" <|
        \_ -> browsing |> panel.shows [ "File m1", "image/png", "File m2", "audio/mpeg" ]
    , test "says when there is nothing" <|
        \_ -> opened Nothing |> got 0 [] |> panel.shows [ "No media yet." ]
    , test "says why a list couldn't be read" <|
        \_ -> opened Nothing |> send (GotMediaResult 0 (Err (World.refused "not today"))) |> panel.shows [ "not today" ]
    , test "can't be of a server the reader isn't signed in to" <|
        \_ ->
            Expect.all
                [ \_ -> App.quiet Guest |> send (Open Nothing World.mainHost) |> panel.shows [ "You're not signed in on that server." ]
                , \_ -> App.quiet Ada |> send (Open Nothing "nowhere.test") |> panel.shows [ "That server isn't connected." ]
                ]
                ()
    , test "searches, keeping what is shown until the answer" <|
        \_ ->
            browsing
                |> panel.type_ "engine" (labelled "Search your media")
                |> send (SearchDebounced 1)
                |> Expect.all
                    [ panel.shows [ "File m1" ]
                    , got 0 [ World.media "m9" World.ada "image/png" ] >> panel.hides [ "File m9" ]
                    , got 1 [ World.media "m9" World.ada "image/png" ] >> panel.shows [ "File m9" ]
                    ]
    , test "says that no media matches" <|
        \_ -> opened Nothing |> panel.type_ "engine" (labelled "Search your media") |> send (SearchDebounced 1) |> got 1 [] |> panel.shows [ "No media matches your search." ]
    , test "opens a file in the media viewer" <|
        \_ -> browsing |> send (MediaItemClicked "m1") |> (App.within [ Selector.class "media-viewer-panel" ]).sees [ Selector.class "is-open" ]
    , test "has a size slider once there is something to size" <|
        \_ -> Expect.all [ \_ -> opened Nothing |> panel.lacks [ Selector.class "my-media-panel-zoom" ], \_ -> browsing |> send (ZoomChanged 200) |> panel.sees [ Selector.attribute (Attributes.attribute "style" "--my-media-zoom-size: 200px;") ] ] ()
    , test "is a place to drop files" <|
        \_ -> browsing |> send DragEnter |> Expect.all [ App.sees [ Selector.classes [ "my-media-panel", "is-dragging-over" ] ], send DragLeave >> App.lacks [ Selector.class "is-dragging-over" ] ]
    , test "closes" <|
        \_ -> browsing |> send CloseClicked |> App.sees [ Selector.classes [ "my-media-panel", "is-closed" ] ]
    ]


menuTests : List Test
menuTests =
    let
        menu : Media -> App -> App
        menu media =
            panel.click (labelled ("More options for " ++ Maybe.withDefault "" media.name))
    in
    [ test "queues a track, which a photo can't be" <|
        \_ ->
            browsing
                |> Expect.all
                    [ menu track >> panel.shows [ "Play Next", "Add to Queue", "Edit Details", "Copy Link", "Delete" ]
                    , menu photo >> Expect.all [ panel.shows [ "Edit Details", "Copy Link", "Delete" ], panel.hides [ "Play Next", "Add to Queue" ] ]
                    ]
    , test "puts the track in the player and closes" <|
        \_ -> browsing |> menu track |> panel.clickText "Add to Queue" |> Expect.all [ (App.within [ Selector.class "audio-player-panel" ]).shows [ "File m2" ], noMenu ]
    , test "opens the editor" <|
        \_ -> browsing |> menu photo |> panel.clickText "Edit Details" |> Expect.all [ (App.within [ Selector.class "media-viewer-panel" ]).shows [ "Save" ], noMenu ]
    , test "says the link was copied, then closes" <|
        \_ ->
            browsing
                |> menu photo
                |> panel.clickText "Copy Link"
                |> Expect.all
                    [ panel.shows [ "Link Copied!" ]
                    , send (MenuCopyTimeout "m2") >> panel.shows [ "Link Copied!" ]
                    , send (MenuCopyTimeout "m1") >> noMenu
                    ]
    , test "closes on a click beside it, on Escape, and with the file it is of off the page" <|
        \_ ->
            browsing
                |> menu photo
                |> Expect.all
                    [ send MenuClosed >> noMenu
                    , send MenuEscaped >> noMenu
                    , send (GotMenuPlace "m1" (Err (Dom.NotFound "gone"))) >> noMenu
                    ]
    , test "appears only once its place is known" <|
        \_ ->
            browsing
                |> menu photo
                |> Expect.all
                    [ panel.sees [ Selector.attribute (Attributes.attribute "role" "menu"), Selector.style "visibility" "hidden" ]
                    , send (GotMenuPlace "m1" (Ok (MyMediaPanel.menuPlace (box 400 100 30 30) (box 0 0 600 800) window))) >> panel.sees [ Selector.style "left" "238px", Selector.style "top" "134px" ]

                    -- (Above its button where there is no room below.)
                    , send (GotMenuPlace "m1" (Ok (MyMediaPanel.menuPlace (box 400 700 30 30) (box 0 0 600 800) window))) >> panel.sees [ Selector.style "bottom" "104px" ]
                    ]
    ]


noMenu : App -> Expect.Expectation
noMenu =
    panel.lacks [ Selector.class "my-media-panel-menu" ]


deletingTests : List Test
deletingTests =
    let
        confirmed : App
        confirmed =
            browsing |> send (DeleteClicked photo) |> App.shared Shared.ConfirmDelete
    in
    [ test "asks first" <|
        \_ -> browsing |> send (DeleteClicked photo) |> (App.within [ Selector.class "confirm-delete-modal" ]).shows [ "File m1" ]
    , test "shows the file as being deleted" <|
        \_ -> confirmed |> panel.shows [ "Deleting…" ]
    , test "takes it out of the list at once" <|
        \_ -> confirmed |> send (GotDeleteResult photo (Ok ( Nothing, () ))) |> Expect.all [ panel.sees [ Selector.style "pointer-events" "none", Selector.containing [ Selector.text "File m1" ] ], send (RemoveMediaAnimation "m1") >> Expect.all [ panel.hides [ "File m1" ], panel.shows [ "File m2" ] ] ]
    , test "says why it couldn't, and keeps the file" <|
        \_ -> confirmed |> send (GotDeleteResult photo (Err (World.refused "in use"))) |> Expect.all [ panel.shows [ "Couldn't delete: in use", "File m1" ], panel.hides [ "Deleting…" ] ]
    ]


chooserTests : List Test
chooserTests =
    let
        choosing : App
        choosing =
            opened (Just (SingleSelect { imagesOnly = True, initialSelection = Nothing })) |> got 0 [ photo, track ]
    in
    [ test "offers pictures only" <|
        \_ -> choosing |> Expect.all [ panel.shows [ "Select Media", "File m1" ], panel.hides [ "File m2", "Starred" ] ]
    , test "closes with the choice, and opens nothing" <|
        \_ -> choosing |> send (MediaItemClicked "m1") |> Expect.all [ App.sees [ Selector.classes [ "my-media-panel", "is-closed" ] ], App.sees [ Selector.classes [ "media-viewer-panel", "is-closed" ] ] ]
    , test "has a menu without what would leave the chooser" <|
        \_ -> choosing |> panel.click (labelled "More options for File m1") |> Expect.all [ panel.shows [ "Copy Link", "Delete" ], panel.hides [ "Edit Details" ] ]
    ]


type alias Chosen =
    { host : String, userId : String, chooser : Maybe Int }


multiTests : List Test
multiTests =
    let
        reference : Media -> MediaReference
        reference =
            World.mediaReference

        choosing : App
        choosing =
            opened (Just (MultiSelect { initialSelection = [ reference track ] })) |> got 0 [ photo, track ]

        selected : App -> Result String (List String)
        selected =
            App.state >> Result.map (.panels >> .myMediaPanel >> .selectedMedia >> List.map .id)

        -- "m7" is in Ada's media, added from this chooser unless `change` says otherwise.
        uploaded : (Chosen -> Chosen) -> App -> App
        uploaded change =
            App.with (App.state >> Result.map (.panels >> .myMediaPanel >> .opening))
                (\opening -> App.shared (Shared.UploadsMsg (Uploads.Finished (change { host = World.mainHost, userId = World.ada.id, chooser = Just opening }) "m7")))
    in
    [ test "starts from what is already attached" <|
        \_ -> choosing |> Expect.all [ count "my-media-panel-selected-item" 1, panel.shows [ "Cancel", "Save Media" ] ]
    , test "adds a tapped file, once" <|
        \_ -> choosing |> send (MediaItemClicked "m1") |> send (MediaItemClicked "m1") |> selected |> Expect.equal (Ok [ "m1", "m2" ])
    , test "ignores a file that isn't there" <|
        \_ -> choosing |> send (MediaItemClicked "nowhere") |> selected |> Expect.equal (Ok [ "m2" ])
    , test "reorders, and takes out" <|
        \_ ->
            choosing
                |> send (MediaItemClicked "m1")
                |> Expect.all
                    [ send (GotPreMoveSelectedMediaPositions "m1" "m2" 1 (Err (Dom.NotFound "m1"))) >> selected >> Expect.equal (Ok [ "m2", "m1" ])
                    , send (GotPreMoveSelectedMediaPositions "m1" "m2" 1 (Ok ( place 0, place 100 ))) >> selected >> Expect.equal (Ok [ "m2", "m1" ])
                    , send (RemoveSelectedMediaClicked "m2") >> send (RemoveSelectedMediaAnimation "m2") >> selected >> Expect.equal (Ok [ "m1" ])
                    ]
    , test "adds what was just uploaded, when the list has it" <|
        \_ ->
            choosing
                |> uploaded identity
                |> Expect.all
                    [ got 0 [ photo, track, World.media "m7" World.ada "image/png" ] >> selected >> Expect.equal (Ok [ "m7", "m2" ])
                    , got 0 [ photo, track ] >> selected >> Expect.equal (Ok [ "m2" ])

                    -- (The list may be one that a newer search has replaced since.)
                    , send (SearchChanged "x") >> got 0 [ World.media "m7" World.ada "image/png" ] >> Expect.all [ selected >> Expect.equal (Ok [ "m7", "m2" ]), panel.hides [ "File m7" ] ]
                    ]
    , test "but not what was added somewhere else, or by another account" <|
        \_ ->
            choosing
                |> Expect.all
                    (List.map
                        (\elsewhere -> uploaded elsewhere >> got 0 [ photo, track, World.media "m7" World.ada "image/png" ] >> selected >> Expect.equal (Ok [ "m2" ]))
                        [ \upload -> { upload | chooser = Nothing }
                        , \upload -> { upload | chooser = Just 99 }
                        , \upload -> { upload | userId = "mona1" }
                        , \upload -> { upload | host = World.otherHost }
                        ]
                    )
    , test "closes when saved" <|
        \_ -> choosing |> panel.clickText "Save Media" |> App.sees [ Selector.classes [ "my-media-panel", "is-closed" ] ]
    ]


place : Float -> Dom.Element
place x =
    box x 0 100 100


box : Float -> Float -> Float -> Float -> Dom.Element
box x y width height =
    { scene = window.scene, viewport = window.viewport, element = { x = x, y = y, width = width, height = height } }


window : Dom.Viewport
window =
    { scene = { width = 1000, height = 800 }, viewport = { x = 0, y = 0, width = 1000, height = 800 } }


markedTests : List Test
markedTests =
    let
        listed : String -> List Media -> App -> App
        listed name media =
            App.shared
                (Shared.StarredPanelMsg
                    (StarredPanel.GotServerStars name
                        (rellmAccountId (World.accountOf World.ada World.mainHost))
                        (Ok
                            ( Nothing
                            , { posts = List.map (\item -> { host = World.mainHost, id = item.id, post = MediaId.asPost item, loaded = True }) media
                              , more = False
                              , olderMedia = []
                              }
                            )
                        )
                    )
                )

        starred : App -> App
        starred =
            send (TabClicked MarkedMedia.Starred)
    in
    [ test "says when it is nothing" <|
        \_ ->
            browsing
                |> Expect.all
                    [ listed World.mainHost [] >> starred >> panel.shows [ "No starred media yet." ]
                    , listed ("saved|" ++ World.mainHost) [] >> send (TabClicked MarkedMedia.Saved) >> panel.shows [ "No saved media yet." ]
                    ]
    , test "lists other people's files, and searches them" <|
        \_ ->
            browsing
                |> listed World.mainHost [ World.media "m5" World.mona "image/png" ]
                |> starred
                |> Expect.all
                    [ panel.shows [ "File m5" ]
                    , send (SearchChanged "nothing like it") >> panel.shows [ "No media matches your search." ]
                    , send (SearchChanged "file") >> panel.shows [ "File m5" ]
                    ]
    , test "opens one in the media viewer" <|
        \_ ->
            browsing
                |> listed World.mainHost [ World.media "m5" World.mona "image/png" ]
                |> starred
                |> App.clickIn [ Selector.class "my-media-panel-grid" ] [ Selector.class "my-media-panel-item" ]
                |> (App.within [ Selector.class "media-viewer-panel" ]).sees [ Selector.class "is-open" ]
    ]



-- THE MEDIA PAGE


page : MediaPage.Msg -> App -> App
page =
    Gen.Msg.Media >> App.page


tabTests : List Test
tabTests =
    let
        mine : App
        mine =
            App.open Ada "/media?tab=my"
                |> page (MediaPage.AccountSelected World.mainHost)
                |> page (MediaPage.MyMediaMsg (GotMediaResult 0 (Ok ( Nothing, { defaultGetMediaResponse | media = [ photo ] } ))))
    in
    [ test "is there beside the others" <|
        \_ -> App.open Ada "/media" |> App.shows [ "Video", "Audio", "Images", "My Media" ]
    , test "is only there for who has an account" <|
        \_ -> App.open Guest "/media" |> Expect.all [ App.shows [ "Video", "Audio", "Images" ], App.hides [ "My Media" ] ]
    , test "shows the media of the account chosen" <|
        \_ -> mine |> App.shows [ "File m1" ]
    , test "opens from its tab" <|
        \_ -> App.open Ada "/media" |> page (MediaPage.TabClicked MediaPage.MyMediaTab) |> App.sees [ Selector.class "my-media-page" ]
    , test "asks before deleting" <|
        \_ ->
            mine
                |> page (MediaPage.MyMediaMsg (DeleteClicked photo))
                |> Expect.all
                    [ App.shows [ "Delete \"File m1\" permanently?" ]
                    , page MediaPage.DeleteCancelled >> App.hides [ "permanently?" ]
                    , page MediaPage.DeleteConfirmed >> Expect.all [ App.hides [ "permanently?" ], App.shows [ "Deleting…" ] ]
                    ]
    ]


federatedTests : List Test
federatedTests =
    let
        ada : App.Setup
        ada =
            App.setup Ada

        account : String -> App
        account key =
            App.openWith { ada | stored = World.networks } "/media?tab=my" |> page (MediaPage.FederatedAccountSelected key)

        masto : App
        masto =
            account mastoKey

        sky : App
        sky =
            account "bluesky:ada.sky.test"

        mastoKey : String
        mastoKey =
            "mastodon:masto.test/ada"

        fed : FedMyMedia.Msg -> App -> App
        fed =
            MediaPage.FedMyMediaMsg >> page

        post : String -> String -> Post
        post id contentType =
            let
                plain : Post
                plain =
                    World.post id (World.user "77" "ada@masto.test") ""

                file : MediaReference
                file =
                    World.mediaReference (World.media ("https://files.test/" ++ id) World.ada contentType)
            in
            { plain | title = Nothing, content = Just ("Post of " ++ id), media = [ { file | name = Nothing, url = Just ("https://files.test/" ++ id), sizes = [ { defaultMediaSize | contentType = contentType } ] } ] }

        listed : Maybe String -> List Post -> App -> App
        listed next posts =
            fed (FedMyMedia.GotPage mastoKey 1 False (Ok ( Nothing, posts, next )))

        two : App
        two =
            masto |> listed Nothing [ post "77" "image/png", post "78" "audio/mpeg" ]
    in
    [ test "warns that an upload is a post" <|
        \_ ->
            Expect.all
                [ \_ -> masto |> App.shows [ "Uploading here creates a post for you on masto.test", "Loading…" ]
                , \_ -> sky |> Expect.all [ App.shows [ "Images only for now." ], App.lacks (labelled "Who can see the post") ]
                ]
                ()
    , test "lists the files of its posts, or says there are none" <|
        \_ -> Expect.all [ \_ -> two |> App.shows [ "Post of 77", "Post of 78" ], \_ -> masto |> listed Nothing [] |> App.shows [ "None of your posts on masto.test have media yet." ] ] ()
    , test "says why they couldn't be read" <|
        \_ -> masto |> fed (FedMyMedia.GotPage mastoKey 1 False (Err Http.NetworkError)) |> App.sees [ Selector.class "media-feed-error", Selector.containing [ Selector.text "masto.test: " ] ]
    , test "ignores another account's answer" <|
        \_ -> masto |> fed (FedMyMedia.GotPage "other.test/ada" 1 False (Ok ( Nothing, [ post "79" "image/png" ], Nothing ))) |> App.hides [ "Post of 79" ]
    , test "loads more, each file once" <|
        \_ ->
            masto
                |> listed (Just "next") [ post "77" "image/png" ]
                |> App.clickText "Load more"
                |> fed (FedMyMedia.GotPage mastoKey 2 True (Ok ( Nothing, [ post "77" "image/png", post "80" "video/mp4" ], Nothing )))
                |> Expect.all [ count "federated-my-media-tile" 2, App.hides [ "Load more" ] ]
    , test "opens a picture in the viewer and a track in the player" <|
        \_ ->
            two
                |> Expect.all
                    [ App.clickIn [ Selector.tag "main" ] (labelled "Open Post of 77") >> (App.within [ Selector.class "media-viewer-panel" ]).sees [ Selector.class "is-open" ]
                    , App.clickIn [ Selector.tag "main" ] (labelled "Open Post of 78") >> App.state >> Result.map (.panels >> .audioPlayerPanel >> .queue >> List.length) >> Expect.equal (Ok 1)
                    ]
    , test "deletes a post only when sure" <|
        \_ ->
            two
                |> fed (FedMyMedia.DeleteClicked "77")
                |> Expect.all
                    [ App.shows [ "Delete this post?" ]
                    , fed FedMyMedia.DeleteCancelled >> App.hides [ "Delete this post?" ]
                    , fed FedMyMedia.DeleteConfirmed >> fed (FedMyMedia.GotDeleteResult mastoKey "77" (Ok Nothing)) >> Expect.all [ App.hides [ "Post of 77" ], App.shows [ "Post of 78" ] ]
                    , fed FedMyMedia.DeleteConfirmed >> fed (FedMyMedia.GotDeleteResult mastoKey "77" (Err Http.Timeout)) >> Expect.all [ App.shows [ "Post of 77" ], App.sees [ Selector.class "media-feed-error" ] ]
                    ]
    , test "keeps the caption of an upload that failed, and clears it after one that worked" <|
        \_ ->
            masto
                |> App.type_ "My film" [ Selector.attribute (Attributes.placeholder "Caption (the post's text)") ]
                |> App.type_ "A cat" [ Selector.attribute (Attributes.placeholder "Description of the media (alt text)") ]
                |> Expect.all
                    [ fed (FedMyMedia.GotUploadResult mastoKey (Err (Http.BadBody "unsupported-media-type"))) >> Expect.all [ App.shows [ "Bluesky takes images only here." ], App.sees [ Selector.attribute (Attributes.value "My film") ] ]
                    , fed (FedMyMedia.GotUploadResult mastoKey (Ok Nothing)) >> App.lacks [ Selector.attribute (Attributes.value "My film") ]
                    ]
    , test "posts to whom the reader says" <|
        \_ -> masto |> App.type_ "Public" (labelled "Who can see the post") |> App.sees [ Selector.tag "option", Selector.attribute (Attributes.value "Public"), Selector.selected True ]
    , test "has the account's stars and saves too" <|
        \_ -> two |> fed (FedMyMedia.TabClicked MarkedMedia.Saved) |> Expect.all [ App.shows [ "Loading…" ], App.hides [ "Post of 77", "Uploading here" ] ]
    ]
