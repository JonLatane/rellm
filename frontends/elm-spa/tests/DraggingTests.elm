module DraggingTests exposing (suite)

{-| Every list whose items can be dragged into another order by their arrows: pressed, moved and let go through the page's own pointer
events. Where things are on screen is made up: each list's items lie on a diagonal, 100 px apart, so the same numbers serve a row and
a column.
-}

import Browser.Dom as Dom
import Components.Pages.ServerInformationPage as ServerInformationPage
import Components.Pages.ServerInformationPage.FederationTab as FederationTab
import Components.Pages.ServerInformationPage.ThemeTab as ThemeTab
import Components.Pages.ServerInformationPage.ThemeTab.CustomTabsConfiguration as CustomTabs
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Json.Encode as Encode
import Main
import Pages.About
import Proto.Rellm exposing (defaultCustomNavigationTab, defaultCustomNavigationTabSet, defaultFederatedServer, defaultFederationInfo, defaultMastodonServer)
import Proto.Rellm.CustomNavigationTab.Icon as Icon
import Proto.Rellm.CustomNavigationTab.Target as Target
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AudioPlayerPanel as AudioPlayerPanel
import Shared.MyMediaPanel as MyMediaPanel
import Shared.StarredPanel as StarredPanel
import Support.App as App exposing (App)
import Support.ServerEditor as ServerEditor
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector, class)
import UI.Drag


type alias Dragged =
    { start : () -> App
    , list : List Selector
    , owner : String
    , keys : List String

    -- Which of the list's arrows is held.
    , handle : Int
    , measured : UI.Drag.Msg -> App -> App
    , order : List String -> App -> Expectation

    -- The order after the held one is dragged past the last.
    , after : List String

    -- What its arrow does once the places of it and its neighbor are known.
    , arrow : String -> String -> Result Dom.Error ( Dom.Element, Dom.Element ) -> App -> App
    }


pointer : String -> Float -> ( String, Encode.Value )
pointer name place =
    ( name
    , Encode.object
        [ ( "isPrimary", Encode.bool True )
        , ( "button", Encode.int 0 )
        , ( "buttons", Encode.int 1 )
        , ( "pageX", Encode.float place )
        , ( "pageY", Encode.float place )
        ]
    )


rects : String -> List String -> UI.Drag.Msg
rects owner keys =
    UI.Drag.GotMeasured
        (Encode.object
            [ ( "owner", Encode.string ("drag:" ++ owner) )
            , ( "results"
              , keys
                    |> List.indexedMap
                        (\index key ->
                            ( "key", Encode.string key )
                                :: (List.map (Tuple.mapSecond Encode.float) [ ( "width", 90 ), ( "height", 90 ) ]
                                        ++ List.map (\side -> ( side, Encode.float (100 * toFloat index) )) [ "x", "y", "layoutX", "layoutY" ]
                                   )
                                |> Encode.object
                        )
                    |> Encode.list identity
              )
            ]
        )


dragging : Dragged -> Test
dragging { start, list, owner, keys, handle, measured, order, after, arrow } =
    let
        onHandle : ( String, Encode.Value ) -> App -> App
        onHandle event =
            App.simulate event (Query.findAll list >> Query.first >> Query.findAll [ class "drag-handle" ] >> Query.index handle)

        onOverlay : ( String, Encode.Value ) -> App -> App
        onOverlay event =
            App.simulate event (Query.findAll list >> Query.first >> Query.find [ class "drag-overlay" ])

        far : Float
        far =
            100 * toFloat (List.length keys)

        -- The held item and the one after it, and the order with the two swapped.
        pairs : List ( String, String )
        pairs =
            List.map2 Tuple.pair keys after |> List.filter (\( before, now ) -> before /= now) |> List.take 1

        swapped : List String
        swapped =
            List.map
                (\key ->
                    case pairs of
                        [ ( held, neighbor ) ] ->
                            if key == held then
                                neighbor

                            else if key == neighbor then
                                held

                            else
                                key

                        _ ->
                            key
                )
                keys

        arrowed : Result Dom.Error ( Dom.Element, Dom.Element ) -> App
        arrowed places =
            List.foldl (\( held, neighbor ) -> arrow held neighbor places) (start () |> App.simulate ( "click", Encode.null ) forward) pairs

        -- Each item has an arrow back and one forward.
        forward : Query.Single Main.Msg -> Query.Single Main.Msg
        forward =
            Query.findAll list >> Query.first >> Query.findAll [ class "reorder-btn" ] >> Query.index (2 * List.length (List.filter identity (List.map2 (==) keys after)) + 1)

        picked : App
        picked =
            start () |> onHandle (pointer "pointerdown" 50) |> onHandle (pointer "pointermove" far)
    in
    describe owner
        [ test "moves along with the pointer" <|
            \_ ->
                picked
                    |> Expect.all
                        [ App.sees [ class "drag-overlay" ]
                        , order keys
                        , measured (rects owner keys)
                            >> measured UI.Drag.ReadyToMeasureNew
                            >> measured (rects owner after)
                            >> Expect.all
                                [ order after
                                , onOverlay (pointer "pointerup" far) >> Expect.all [ App.lacks [ class "drag-overlay" ], order after ]
                                ]
                        ]
        , test "stays where it was when let go at once" <|
            \_ -> picked |> onOverlay (pointer "pointerup" far) |> measured (rects owner keys) |> order keys
        , test "moves one place by its arrow" <|
            \_ -> arrowed (Ok ( placed 0, placed 100 )) |> order swapped
        , test "also when nobody could say where things are" <|
            \_ -> arrowed (Err (Dom.NotFound "gone")) |> order swapped
        , test "is still just pressed when it hardly moved" <|
            \_ -> start () |> onHandle (pointer "pointerdown" 50) |> onHandle (pointer "pointermove" 53) |> App.lacks [ class "drag-overlay" ]
        ]


placed : Float -> Dom.Element
placed at =
    { scene = { width = 1000, height = 1000 }
    , viewport = { x = 0, y = 0, width = 1000, height = 1000 }
    , element = { x = at, y = at, width = 90, height = 90 }
    }


{-| The accounts of someone on both servers, Bluesky and Mastodon; the main server's own always come first.
-}
connected : App
connected =
    let
        ada : App.Setup
        ada =
            App.setup Ada
    in
    App.openWith { ada | stored = World.networks } "/about"
        |> App.page (Gen.Msg.About (Pages.About.fromShared Shared.NoOp))
        |> accounts AccountsPanel.ToggleAccountsPanel


accounts : AccountsPanel.Msg -> App -> App
accounts =
    Shared.AccountsPanelMsg >> App.shared


player : AudioPlayerPanel.Msg -> App -> App
player =
    Shared.AudioPlayerPanelMsg >> App.shared


myMedia : MyMediaPanel.Msg -> App -> App
myMedia =
    Shared.MyMediaPanelMsg >> App.shared


stars : StarredPanel.Msg -> App -> App
stars =
    Shared.StarredPanelMsg >> App.shared


reference : String -> Proto.Rellm.MediaReference
reference id =
    World.mediaReference (World.media id World.ada "audio/mpeg")


federation : FederationTab.Msg -> App -> App
federation =
    ServerInformationPage.FederationTabMsg >> Gen.Msg.About >> App.page


customTabs : CustomTabs.Msg -> App -> App
customTabs =
    ThemeTab.CustomTabsConfigurationMsg >> ServerInformationPage.ThemeTabMsg >> Gen.Msg.About >> App.page


federating : () -> App
federating () =
    let
        configuration : Proto.Rellm.ServerConfiguration
        configuration =
            ServerEditor.configured
    in
    ServerEditor.admin
        { configuration
            | federationInfo =
                Just
                    { defaultFederationInfo
                        | servers = List.map (\host -> { defaultFederatedServer | host = host }) [ "elm.test", "pine.test", "fir.test" ]
                        , mastodonServers = List.map (\domain -> { defaultMastodonServer | domain = domain }) [ "masto.test", "toot.test", "herd.test" ]
                    }
        }
        "federation"


tabbed : () -> App
tabbed () =
    let
        configuration : Proto.Rellm.ServerConfiguration
        configuration =
            ServerEditor.configured
    in
    ServerEditor.admin
        { configuration
            | customTabs = Just { defaultCustomNavigationTabSet | tabs = List.map (\name -> { defaultCustomNavigationTab | target = Just (Target.PostId name), icon = Just (Icon.EmojiIcon "🎸"), title = Just name, path = name }) [ "one", "two", "three" ] }
        }
        "theme"


{-| The order items are in on the page, told by an input or text each of them has.
-}
inOrder : List Selector -> (String -> Selector) -> List String -> App -> Expectation
inOrder items says names app =
    Expect.all
        (List.indexedMap (\index name -> App.onMain (Query.findAll items >> Query.index index >> Query.has [ says name ])) names)
        app


suite : Test
suite =
    describe "Dragging into another order"
        [ dragging
            { start = \_ -> connected
            , list = [ class "accounts-list" ]
            , owner = "accounts-list"
            , keys = [ "account:rellm.test|ada1", "account:oak.test|ada1", "bluesky:ada.sky.test", "mastodon-account:masto.test|ada" ]
            , handle = 2
            , measured = AccountsPanel.AccountDragMsg >> accounts
            , arrow = \held neighbor -> AccountsPanel.GotPreMoveAccountItemPositions held neighbor >> accounts
            , order = \keys -> App.state >> Result.map (.accounts >> AccountsPanel.combinedAccountItems >> List.map AccountsPanel.combinedAccountItemKey) >> Expect.equal (Ok keys)
            , after = [ "account:rellm.test|ada1", "bluesky:ada.sky.test", "mastodon-account:masto.test|ada", "account:oak.test|ada1" ]
            }
        , dragging
            { start = \_ -> connected
            , list = [ class "servers-strip" ]
            , owner = "servers-strip"
            , keys = [ "server:rellm.test", "server:oak.test", "mastodon:toot.test" ]
            , handle = 2
            , measured = AccountsPanel.ServerDragMsg >> accounts
            , arrow = \held neighbor -> AccountsPanel.GotPreMoveServerFeedItemPositions held neighbor >> accounts
            , order = \keys -> App.state >> Result.map (.accounts >> AccountsPanel.combinedServerFeedItems >> List.map AccountsPanel.combinedServerFeedItemKey >> List.take 3) >> Expect.equal (Ok keys)
            , after = [ "server:rellm.test", "mastodon:toot.test", "server:oak.test" ]
            }
        , dragging
            { start =
                \_ ->
                    App.quiet Guest
                        |> stars (StarredPanel.StarredPostsBroadcastReceived (Encode.list Encode.string [ "p1@rellm.test", "p2@rellm.test", "p3@rellm.test" ]))
                        |> stars StarredPanel.ToggleStarredPanel
            , list = [ class "starred-panel" ]
            , owner = "starred-panel"
            , keys = [ "p1@rellm.test", "p2@rellm.test", "p3@rellm.test" ]
            , handle = 0
            , measured = StarredPanel.DragMsg >> stars
            , arrow = \held neighbor -> StarredPanel.GotPreMoveStarPositions held neighbor 1 >> stars
            , order = \keys -> App.state >> Result.map (.panels >> .starredPanel >> .starOrder) >> Expect.equal (Ok keys)
            , after = [ "p2@rellm.test", "p3@rellm.test", "p1@rellm.test" ]
            }
        , dragging
            { start = \_ -> App.quiet Ada |> player (AudioPlayerPanel.Open (List.map reference [ "m1", "m2", "m3" ]) "m1" World.mainHost) |> player AudioPlayerPanel.ShowQueue
            , list = [ class "audio-player-queue" ]
            , owner = "audio-player-queue"
            , keys = [ "rellm.test/m1", "rellm.test/m2", "rellm.test/m3" ]
            , handle = 0
            , measured = AudioPlayerPanel.DragMsg >> player
            , arrow = \held neighbor -> AudioPlayerPanel.GotPreMovePositions held neighbor 1 >> player
            , order = \keys -> App.state >> Result.map (.panels >> .audioPlayerPanel >> .queue >> List.map (\item -> item.host ++ "/" ++ item.media.id)) >> Expect.equal (Ok keys)
            , after = [ "rellm.test/m2", "rellm.test/m3", "rellm.test/m1" ]
            }
        , dragging
            { start = \_ -> App.quiet Ada |> myMedia (MyMediaPanel.Open (Just (MyMediaPanel.MultiSelect { initialSelection = List.map reference [ "m1", "m2", "m3" ] })) World.mainHost)
            , list = [ class "my-media-panel" ]
            , owner = "my-media-selected"
            , keys = [ "m1", "m2", "m3" ]
            , handle = 0
            , measured = MyMediaPanel.SelectedMediaDragMsg >> myMedia
            , arrow = \held neighbor -> MyMediaPanel.GotPreMoveSelectedMediaPositions held neighbor 1 >> myMedia
            , order = \keys -> App.state >> Result.map (.panels >> .myMediaPanel >> .selectedMedia >> List.map .id) >> Expect.equal (Ok keys)
            , after = [ "m2", "m3", "m1" ]
            }
        , dragging
            { start = federating >> App.clickText "Edit Federation"
            , list = [ class "federated-servers-strip" ]
            , owner = "federated-servers"
            , keys = [ "elm.test", "pine.test", "fir.test" ]
            , handle = 0
            , measured = FederationTab.FederatedServerDragMsg >> federation
            , arrow = \held neighbor -> FederationTab.GotPreMoveFederatedServerPositions held neighbor 1 >> federation
            , order = inOrder [ class "federated-server-chip" ] Selector.text
            , after = [ "pine.test", "fir.test", "elm.test" ]
            }
        , dragging
            { start = federating >> App.clickText "Edit Mastodon Servers"
            , list = [ class "federated-servers-strip", Selector.containing [ class "drag-handle" ] ]
            , owner = "mastodon-servers"
            , keys = [ "masto.test", "toot.test", "herd.test" ]
            , handle = 0
            , measured = FederationTab.MastodonServerDragMsg >> federation
            , arrow = \held neighbor -> FederationTab.GotPreMoveMastodonServerPositions held neighbor 1 >> federation
            , order = inOrder [ class "mastodon-server-chip-edit" ] Selector.text
            , after = [ "toot.test", "herd.test", "masto.test" ]
            }
        , dragging
            { start = tabbed >> App.clickText "Edit Tabs"
            , list = [ class "server-details-custom-tabs-edit" ]
            , owner = "custom-tabs"
            , keys = [ "tab-0", "tab-1", "tab-2" ]
            , handle = 0
            , measured = CustomTabs.CustomTabDragMsg >> customTabs
            , arrow = \held neighbor -> CustomTabs.GotPreMoveCustomTabPositions held neighbor 1 >> customTabs
            , order =
                List.filterMap (\key -> List.filter (Tuple.first >> (==) key) [ ( "tab-0", "one" ), ( "tab-1", "two" ), ( "tab-2", "three" ) ] |> List.head |> Maybe.map Tuple.second)
                    >> inOrder [ class "custom-tab-path-input" ] (Attributes.value >> Selector.attribute)
            , after = [ "tab-1", "tab-2", "tab-0" ]
            }
        ]
