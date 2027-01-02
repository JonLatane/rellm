module ServerAppearanceTests exposing (suite)

{-| An admin on the server information page's About and Theme tabs: names, texts, logo, colors, navigation tabs and CSS.
-}

import Components.Pages.ServerInformationPage as ServerInformationPage exposing (Msg(..))
import Components.Pages.ServerInformationPage.ThemeTab as ThemeTab exposing (ServerColorField(..))
import Components.Pages.ServerInformationPage.ThemeTab.CustomCssConfiguration as CustomCss
import Components.Pages.ServerInformationPage.ThemeTab.CustomTabsConfiguration as CustomTabs
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Proto.Rellm exposing (CustomNavigationTab, GetUsersResponse, ServerConfiguration, ServerInfo, defaultCustomCSSConfiguration, defaultCustomHomePage, defaultCustomNavigationTab, defaultCustomNavigationTabSet, defaultGetUsersResponse, defaultServerColors, defaultServerInfo, defaultServerLogo)
import Proto.Rellm.CustomHomePage.Target as HomeTarget
import Proto.Rellm.CustomNavigationTab.Icon as Icon
import Proto.Rellm.CustomNavigationTab.Target as Target
import Proto.Rellm.NavigationTab exposing (NavigationTab(..))
import Proto.Rellm.NavigationTabStyle exposing (NavigationTabStyle(..))
import Shared
import Shared.MyMediaPanel as MyMediaPanel
import Support.App as App exposing (App)
import Support.ServerEditor as ServerEditor exposing (Reply, answer, configured, refusal)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "The server information page's appearance tabs"
        [ describe "About" aboutTests
        , describe "colors and logo" themeTests
        , describe "navigation tabs" navigationTests
        , describe "custom CSS" cssTests
        ]


send : ServerInformationPage.Msg -> App -> App
send =
    Gen.Msg.About >> App.page


{-| What picking a picture in My Media tells the page.
-}
pickImage : String -> App -> App
pickImage id =
    App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.MediaItemClicked id))


withInfo : (ServerInfo -> ServerInfo) -> ServerConfiguration
withInfo change =
    { configured | serverInfo = Just (change (Maybe.withDefault defaultServerInfo configured.serverInfo)) }


field : String -> String -> App -> Expectation
field class value =
    App.sees [ Selector.tag "input", Selector.class class, Selector.attribute (Attributes.value value) ]


count : List Selector.Selector -> Int -> App -> Expectation
count selectors expected app =
    App.look
        (\shown ->
            shown |> Query.findAll selectors |> Query.count (Expect.equal expected)
        )
        app



-- ABOUT


aboutTests : List Test
aboutTests =
    let
        start : () -> App
        start () =
            App.open Admin "/about"

        people : GetUsersResponse
        people =
            { defaultGetUsersResponse | users = [ World.ada, World.admin ] }
    in
    [ test "names the server's admins, and nobody else" <|
        \_ ->
            start ()
                |> send (GotAdmins (Ok people))
                |> Expect.all [ App.shows [ "Boss Example" ], App.hides [ "Ada Example" ] ]
    , test "says when there are no admins, or they can't be read" <|
        \_ ->
            start ()
                |> Expect.all
                    [ send (GotAdmins (Ok defaultGetUsersResponse)) >> App.shows [ "No admins found." ]
                    , send (GotAdmins (Err (World.refused "not today"))) >> App.shows [ "Couldn't load admins." ]
                    ]
    , test "shows the version it runs" <|
        \_ ->
            start () |> send (GotVersion (Ok { version = "9.8.7" })) |> App.shows [ "9.8.7" ]
    , test "leaves the version out when it can't be read" <|
        \_ ->
            start () |> send (GotVersion (Err (World.refused "not today"))) |> App.hides [ "not today" ]
    , test "the name is edited in place" <|
        \_ ->
            start ()
                |> App.clickText "Rename"
                |> Expect.all
                    [ field "server-details-rename-input" "Rellm Test"
                    , App.typeNth 0 "New Name" [ Selector.class "server-details-rename-input" ] >> field "server-details-rename-input" "New Name"
                    , App.clickText "Cancel" >> App.shows [ "Rename" ]
                    , App.clickText "Save" >> App.shows [ "Saving" ]
                    ]
    , test "the short name is edited in place" <|
        \_ ->
            start ()
                |> App.clickText "Edit Short Name"
                |> App.typeNth 0 "RT" [ Selector.class "server-details-rename-input" ]
                |> Expect.all
                    [ field "server-details-rename-input" "RT"
                    , App.clickText "Cancel" >> App.shows [ "Edit Short Name" ]
                    , App.clickText "Save" >> App.shows [ "Saving" ]
                    ]
    , describe "texts open in the editor panel"
        (List.map
            (\( button, text ) ->
                test button <|
                    \_ -> start () |> App.clickText button |> App.sees [ Selector.class "markdown-panel", Selector.containing [ Selector.attribute (Attributes.value text) ] ]
            )
            [ ( "Edit Description", "All about rellm.test" ), ( "Edit Privacy Policy", "We sell nothing." ), ( "Edit Media Policy", "Your own work only." ) ]
        )
    , test "the other tabs slide in beside it, from the side they are on" <|
        \_ ->
            let
                pane : List Selector.Selector -> App -> Expectation
                pane classes_ =
                    App.sees (Selector.class "server-details-pane" :: classes_)
            in
            start ()
                |> App.clickText "Theme"
                |> Expect.all
                    [ App.shows [ "Primary Color" ]
                    , pane [ Selector.class "is-entering", Selector.class "from-right" ]
                    , pane [ Selector.class "is-leaving" ]
                    , send (TabTransitionFinished 1) >> App.lacks [ Selector.class "is-leaving" ]
                    , App.clickText "About" >> send (TabTransitionFinished 1) >> pane [ Selector.class "is-leaving", Selector.class "from-left" ]
                    ]
    , test "each has its own sections" <|
        \_ ->
            [ ( "Settings", "Search" ), ( "Federation", "Federated Servers" ), ( "Theme", "Server Image" ), ( "About", "Admins" ) ]
                |> List.map (\( button, heading ) -> \_ -> ServerEditor.admin configured "cdn" |> App.clickText button |> App.sees [ Selector.class "is-entering", Selector.containing [ Selector.tag "h3", Selector.containing [ Selector.text heading ] ] ])
                |> (\checks -> Expect.all checks ())
    , test "a visitor reads it and edits nothing" <|
        \_ ->
            App.open Guest "/about"
                |> Expect.all
                    [ App.shows [ "Rellm Test", "Privacy Policy" ]
                    , App.hides [ "Rename", "Edit Description", "Cluster", "Status" ]
                    ]
    ]



-- THEME


toTheme : ThemeTab.Msg -> ServerInformationPage.Msg
toTheme =
    ThemeTabMsg


theme : (Reply -> ThemeTab.Msg) -> Reply -> App -> App
theme toMsg =
    toMsg >> toTheme >> send


themeTests : List Test
themeTests =
    let
        colored : ServerConfiguration
        colored =
            withInfo (\info -> { info | colors = Just { defaultServerColors | primary = Just 0xFF112233, navigation = Just 0xFF445566 }, logo = Just { defaultServerLogo | squareMediaId = Just "logo-1" } })

        start : () -> App
        start () =
            ServerEditor.admin colored "theme"
    in
    [ test "shows the server's colors" <|
        \_ -> start () |> App.shows [ "#112233", "#445566", "Calculated Accent Color", "Primary Contrast Color" ]
    , test "the primary color is picked, cancelled, refused and saved" <|
        \_ ->
            start ()
                |> App.clickNth 1 "Edit"
                |> App.typeNth 0 "#abcdef" [ Selector.attribute (Attributes.type_ "color") ]
                |> Expect.all
                    [ App.shows [ "#abcdef" ]
                    , App.clickText "Cancel" >> Expect.all [ App.shows [ "#112233" ], App.hides [ "#abcdef" ] ]
                    , App.clickText "Save"
                        >> Expect.all
                            [ theme (ThemeTab.GotColorSaveResult PrimaryColor) refusal >> App.shows [ "not today" ]
                            , theme (ThemeTab.GotColorSaveResult PrimaryColor) (answer (withInfo (\info -> { info | colors = Just { defaultServerColors | primary = Just 0xFFABCDEF } }))) >> App.shows [ "#abcdef" ]
                            ]
                    ]
    , test "the navigation color has an editor of its own" <|
        \_ ->
            start ()
                |> send (toTheme (ThemeTab.ColorEditClicked NavigationColor))
                |> send (toTheme (ThemeTab.ColorChanged NavigationColor "#fedcba"))
                |> Expect.all
                    [ App.shows [ "#112233", "#fedcba" ]
                    , App.clickText "Save" >> theme (ThemeTab.GotColorSaveResult NavigationColor) refusal >> App.shows [ "not today" ]
                    ]
    , test "the two colors are swapped, or cleared" <|
        \_ ->
            start ()
                |> Expect.all
                    [ App.clickText "Swap" >> theme ThemeTab.GotSwapColorsResult refusal >> App.shows [ "not today" ]
                    , App.clickText "Swap" >> theme ThemeTab.GotSwapColorsResult (answer (withInfo (\info -> { info | colors = Just { defaultServerColors | primary = Just 0xFF445566, navigation = Just 0xFF112233 } }))) >> App.shows [ "#112233", "#445566" ]
                    , send (toTheme ThemeTab.ClearColorsClicked) >> theme ThemeTab.GotSwapColorsResult (answer configured) >> App.hides [ "#112233" ]
                    ]
    , test "the logo is chosen from My Media, removed, and saved" <|
        \_ ->
            start ()
                |> App.clickNth 0 "Edit"
                |> Expect.all
                    [ App.shows [ "Choose Image", "Remove", "Save" ]
                    , App.clickText "Choose Image" >> pickImage "logo-2" >> sourceContains "logo-2"
                    , App.clickText "Remove" >> sourceLacks "logo-1"
                    , App.clickText "Cancel" >> sourceContains "logo-1"
                    , App.clickText "Save"
                        >> Expect.all
                            [ theme ThemeTab.GotLogoSaveResult refusal >> App.shows [ "not today" ]
                            , theme ThemeTab.GotLogoSaveResult (answer configured) >> App.shows [ "No server image set." ]
                            ]
                    ]
    , test "the color breakdown folds" <|
        \_ ->
            start () |> send (toTheme ThemeTab.ColorMetaExpandedToggled) |> App.sees [ Selector.class "is-closed", Selector.containing [ Selector.text "Primary Contrast Color" ] ]
    , test "the Countabilibar is switched off for everyone" <|
        \_ ->
            start ()
                |> send (toTheme (ThemeTab.CountabilibarEnabledToggled False))
                |> Expect.all
                    [ theme ThemeTab.GotCountabilibarSaveResult refusal >> App.shows [ "not today" ]
                    , theme ThemeTab.GotCountabilibarSaveResult (answer (withInfo (\info -> { info | disableCountabilibar = Just True }))) >> App.settingIsOn "Enable Countabilibar" >> Expect.equal (Ok False)
                    ]
    ]


imageFrom : String -> List Selector.Selector
imageFrom id =
    [ Selector.class "server-details-logo-image", Selector.attribute (Attributes.src ("https://rellm.test/media/" ++ id)) ]


sourceContains : String -> App -> Expectation
sourceContains id =
    App.sees (imageFrom id)


sourceLacks : String -> App -> Expectation
sourceLacks id =
    App.lacks (imageFrom id)



-- NAVIGATION TABS


navigationTests : List Test
navigationTests =
    let
        tab : CustomNavigationTab
        tab =
            defaultCustomNavigationTab

        tabbed : ServerConfiguration
        tabbed =
            { configured
                | customTabs =
                    Just
                        { defaultCustomNavigationTabSet
                            | home = Just { defaultCustomHomePage | target = Just (HomeTarget.Tab HOMETAB), pinnedPostIds = [ "pin-1" ], showEventsStrip = True }
                            , tabs =
                                [ { tab | target = Just (Target.Tab EVENTSTAB), icon = Just (Icon.EmojiIcon "🎸"), title = Just "Gigs", path = "gigs" }
                                , { tab | target = Just (Target.PostId "post-1"), icon = Just (Icon.IconMediaId "icon-1"), title = Just "Rules", path = "rules" }
                                ]
                        }
            }

        editing : () -> App
        editing () =
            ServerEditor.admin tabbed "theme" |> App.clickText "Edit Tabs"

        tabs : CustomTabs.Msg -> App -> App
        tabs =
            ThemeTab.CustomTabsConfigurationMsg >> toTheme >> send

        rows : Int -> App -> Expectation
        rows =
            count [ Selector.class "custom-tab-path-input" ]
    in
    [ test "shows the server's own tabs" <|
        \_ -> ServerEditor.admin tabbed "theme" |> App.shows [ "Gigs", "🎸", "Rules" ]
    , test "the editor starts with them" <|
        \_ ->
            editing ()
                |> Expect.all [ rows 2, field "custom-tab-title-input" "Gigs", field "custom-tab-path-input" "gigs", field "custom-tab-emoji-input" "🎸", field "custom-tab-post-id-input" "post-1", field "custom-tab-pinned-post-ids-input" "pin-1" ]
    , test "tabs are added and removed" <|
        \_ ->
            editing ()
                |> Expect.all
                    [ App.clickText "Add Tab" >> rows 3
                    , App.clickTitled "Remove tab" >> tabs (CustomTabs.CustomTabRemoved "tab-0") >> rows 1
                    ]
    , test "each part of a tab is edited" <|
        \_ ->
            editing ()
                |> Expect.all
                    [ App.typeNth 0 "Shows" [ Selector.class "custom-tab-title-input" ] >> field "custom-tab-title-input" "Shows"
                    , App.typeNth 0 "shows" [ Selector.class "custom-tab-path-input" ] >> field "custom-tab-path-input" "shows"
                    , App.typeNth 0 "🎤" [ Selector.class "custom-tab-emoji-input" ] >> field "custom-tab-emoji-input" "🎤"
                    , App.typeNth 0 "post-2" [ Selector.class "custom-tab-post-id-input" ] >> field "custom-tab-post-id-input" "post-2"
                    , App.typeNth 0 "pin-1, pin-2" [ Selector.class "custom-tab-pinned-post-ids-input" ] >> field "custom-tab-pinned-post-ids-input" "pin-1, pin-2"
                    ]
    , test "an icon is an emoji or a picture" <|
        \_ ->
            editing ()
                |> Expect.all
                    [ count [ Selector.class "custom-tab-emoji-input" ] 1
                    , App.clickText "Use Emoji" >> count [ Selector.class "custom-tab-emoji-input" ] 2
                    , App.clickText "Image…" >> pickImage "icon-2" >> count [ Selector.class "custom-tab-emoji-input" ] 0
                    ]
    , test "what a tab opens is chosen" <|
        \_ ->
            editing ()
                |> Expect.all
                    [ tabs (CustomTabs.CustomTabTargetKindChanged "tab-0" "Custom Post") >> count [ Selector.class "custom-tab-post-id-input" ] 2
                    , tabs (CustomTabs.CustomTabTargetKindChanged "tab-1" "People Page") >> count [ Selector.class "custom-tab-post-id-input" ] 0
                    ]
    , test "the home page can be a post of the admin's choice" <|
        \_ ->
            editing ()
                |> tabs (CustomTabs.CustomTabHomeTargetKindChanged "Custom Post")
                |> tabs (CustomTabs.CustomTabHomePostIdChanged "welcome")
                |> field "custom-tab-post-id-input" "welcome"
    , test "tabs are moved" <|
        \_ ->
            editing ()
                |> tabs (CustomTabs.GotPreMoveCustomTabPositions "tab-0" "tab-1" 1 (Ok ( World.element 0, World.element 40 )))
                |> Expect.all
                    [ rows 2
                    , firstPath "rules"
                    ]
    , test "Cancel leaves them as they were" <|
        \_ ->
            editing () |> App.clickText "Cancel" |> App.shows [ "Edit Tabs", "Gigs" ]
    , test "a refused save stays open, an accepted one shows the new tabs" <|
        \_ ->
            editing ()
                |> App.clickText "Save"
                |> Expect.all
                    [ App.shows [ "Saving" ]
                    , tabs (CustomTabs.GotCustomTabsSaveResult refusal) >> App.shows [ "not today" ]
                    , tabs (CustomTabs.GotCustomTabsSaveResult (answer configured)) >> Expect.all [ App.hides [ "Gigs" ], App.shows [ "Edit Tabs", "Market" ] ]
                    ]
    , test "the tabs' style changes once the server has saved it" <|
        \_ ->
            ServerEditor.admin tabbed "theme"
                |> App.fill "Tab Style" "Icon Only"
                |> Expect.all
                    [ tabs (CustomTabs.GotTabStyleSaveResult refusal) >> styled "Icon + Text (Below)"
                    , tabs (CustomTabs.GotTabStyleSaveResult (answer { configured | customTabs = Just { defaultCustomNavigationTabSet | tabStyle = NAVIGATIONTABICONONLY } })) >> styled "Icon Only"
                    ]
    ]


styled : String -> App -> Expectation
styled name =
    App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text name ] ]


firstPath : String -> App -> Expectation
firstPath path app =
    App.look
        (\shown ->
            shown |> Query.findAll [ Selector.class "custom-tab-path-input" ] |> Query.first |> Query.has [ Selector.attribute (Attributes.value path) ]
        )
        app



-- CUSTOM CSS


cssTests : List Test
cssTests =
    let
        css : CustomCss.Msg -> App -> App
        css =
            ThemeTab.CustomCssConfigurationMsg >> toTheme >> send

        loaded : () -> App
        loaded () =
            ServerEditor.admin configured "theme"
                |> css (CustomCss.GotCustomCss (Ok { defaultCustomCSSConfiguration | customCss = Just "body { color: red }", mediaIds = [ "m1" ] }))

        editing : () -> App
        editing () =
            loaded () |> css CustomCss.EditClicked

        area : String -> App -> Expectation
        area text =
            App.sees [ Selector.class "custom-css-textarea", Selector.attribute (Attributes.value text) ]
    in
    [ test "says it is loading, or couldn't be" <|
        \_ ->
            ServerEditor.admin configured "theme"
                |> Expect.all
                    [ App.shows [ "Loading…" ]
                    , css (CustomCss.GotCustomCss (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                    ]
    , test "the stylesheet is edited" <|
        \_ ->
            editing ()
                |> Expect.all
                    [ area "body { color: red }"
                    , App.typeNth 0 "body { color: blue }" [ Selector.class "custom-css-textarea" ] >> area "body { color: blue }"
                    , App.clickText "Cancel" >> App.lacks [ Selector.class "custom-css-textarea" ]
                    , App.clickText "Save"
                        >> Expect.all
                            [ App.shows [ "Saving" ]
                            , css (CustomCss.GotSaveResult (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                            , css (CustomCss.GotSaveResult (Ok ( Nothing, defaultCustomCSSConfiguration ))) >> App.lacks [ Selector.class "custom-css-textarea" ]
                            ]
                    ]
    , test "its pictures come from My Media" <|
        \_ ->
            editing ()
                |> Expect.all
                    [ App.shows [ "--custom-media-1" ]
                    , App.clickTitled "Remove this media" >> App.shows [ "Choose Media" ]
                    , App.clickText "Change Media"
                        >> App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.SaveMediaClicked (List.map (\id -> World.mediaReference (World.media id World.admin "image/png")) [ "m2", "m3", "m4" ])))
                        >> App.shows [ "--custom-media-3" ]
                    ]
    , test "only one theme can be forced" <|
        \_ ->
            editing ()
                |> App.flip "Force light theme"
                |> App.flip "Force dark theme"
                |> Expect.all
                    [ App.settingIsOn "Force light theme" >> Expect.equal (Ok False)
                    , App.settingIsOn "Force dark theme" >> Expect.equal (Ok True)
                    ]
    , test "a template is added to the stylesheet, and the next one replaces it" <|
        \_ ->
            editing ()
                |> App.typeNth 0 "" [ Selector.class "custom-css-textarea" ]
                |> App.typeNth 0 "Blueprint" [ Selector.class "custom-css-template-select" ]
                |> Expect.all
                    [ App.lacks [ Selector.class "custom-css-textarea", Selector.attribute (Attributes.value "") ]
                    , App.clickTitled "Next style (same number of images)" >> App.sees [ Selector.class "custom-css-textarea" ]
                    ]
    , test "a draft can be previewed" <|
        \_ ->
            editing () |> App.clickText "Preview" |> App.state |> Result.map (.accounts >> .customCssPreview >> (/=) Nothing) |> Expect.equal (Ok True)
    ]
