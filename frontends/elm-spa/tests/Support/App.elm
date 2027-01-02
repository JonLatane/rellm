module Support.App exposing
    ( App
    , Area
    , Setup
    , back
    , clickIn
    , clickNth
    , clickText
    , clickTitled
    , editor
    , fill
    , flip
    , goTo
    , hides
    , holds
    , lacks
    , look
    , onMain
    , open
    , openWith
    , page
    , quiet
    , reads
    , readsIn
    , sees
    , settingIsOn
    , setup
    , shared
    , shows
    , simulate
    , state
    , streamed
    , streamEvent
    , title
    , type_
    , typeNth
    , with
    , within
    )

{-| Runs the whole app (`Main`) in a test: open an address, click and type, hand it what the servers answer, and look at the page.
Nothing leaves the test -- no `Cmd` is run -- so an answer is the message the request would have been turned into.

Steps can be piped: a click on something that isn't there makes every later step, and the expectation at the end, fail with what
was wrong.

-}

import Base64
import Browser
import Dict
import Expect exposing (Expectation)
import Gen.Msg
import Html
import Html.Attributes as Attributes
import Json.Encode as Encode
import Main
import Pages.About
import Proto.Rellm exposing (InboxFrame, ServerConfiguration, User)
import Protobuf.Encode
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.InboxStreams as InboxStreams
import Support.FakeKey as FakeKey
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Time
import Url exposing (Url)


{-| The app as it now is, or what went wrong on the way. (A type of its own, not an alias: the compiler spells an alias of the
whole model out in every test that names it, which takes gigabytes.)
-}
type App
    = App (Result String Main.Model)


step : (Main.Model -> Result String Main.Model) -> App -> App
step next (App app) =
    App (Result.andThen next app)


{-| What a test may want different from `Support.World`: the main server's settings, and what the viewer's own server says of them.
-}
type alias Setup =
    { viewer : Viewer
    , configure : ServerConfiguration -> ServerConfiguration
    , me : User -> User
    , stored : List ( String, Encode.Value )
    }


setup : Viewer -> Setup
setup viewer =
    { viewer = viewer, configure = identity, me = identity, stored = [] }


{-| The app as `viewer` sees it at `path`, once both servers have answered.
-}
open : Viewer -> String -> App
open viewer =
    openWith (setup viewer)


openWith : Setup -> String -> App
openWith { viewer, configure, me, stored } path =
    let
        accountsPanel : AccountsPanel.Msg -> App -> App
        accountsPanel =
            Shared.AccountsPanelMsg >> shared

        connect : String -> App -> App
        connect host =
            accountsPanel
                (AccountsPanel.GotReconnectResult host
                    True
                    False
                    (Ok
                        ( World.connection host
                        , if host == World.mainHost then
                            configure (World.configuration host)

                          else
                            World.configuration host
                        )
                    )
                )

        -- What the server says of the account, asked as soon as it is reached.
        refresh : String -> App -> App
        refresh host =
            case ( World.account viewer host, viewerUser viewer ) of
                ( Just account, Just user ) ->
                    accountsPanel (AccountsPanel.GotPermissionsRefresh (RellmAccounts.rellmAccountId account) (Ok ( account, me user )))

                _ ->
                    identity
    in
    Main.init (World.flags viewer stored) (url path) FakeKey.key
        |> Tuple.first
        |> Ok
        |> App
        |> shared (Shared.GotNow (Time.millisToPosix World.now))
        |> shared (Shared.GotTimeZone "UTC" Time.utc)
        |> connect World.mainHost
        |> connect World.otherHost
        |> refresh World.mainHost
        |> refresh World.otherHost


viewerUser : Viewer -> Maybe User
viewerUser viewer =
    case viewer of
        Guest ->
            Nothing

        Ada ->
            Just World.ada

        Admin ->
            Just World.admin


url : String -> Url
url path =
    Url.fromString ("https://" ++ World.mainHost ++ path)
        |> Maybe.withDefault { protocol = Url.Https, host = World.mainHost, port_ = Nothing, path = path, query = Nothing, fragment = Nothing }


{-| Follows a link to `path` of this site.
-}
goTo : String -> App -> App
goTo path =
    update (Main.ClickedLink (Browser.Internal (url path))) >> update (Main.ChangedUrl (url path))


{-| The browser's back button, which leads to `path`.
-}
back : String -> App -> App
back path =
    update (Main.ChangedUrl (url path))


update : Main.Msg -> App -> App
update msg =
    step (Main.update msg >> Tuple.first >> Ok)


shared : Shared.Msg -> App -> App
shared msg =
    update (Main.Shared msg)


page : Gen.Msg.Msg -> App -> App
page msg =
    update (Main.Page msg)


{-| The About page, past its first message: that one names it in the breadcrumbs, which closes any open panel. Where the tests of
the panels start.
-}
quiet : Viewer -> App
quiet viewer =
    open viewer "/about" |> page (Gen.Msg.About (Pages.About.fromShared Shared.NoOp))


{-| What the account's inbox stream says next; `frame` is a snapshot or a change.
-}
streamed : RellmAccount -> InboxFrame -> App -> App
streamed account frame =
    streamEvent account
        [ ( "type", Encode.string "frame" )
        , ( "data", Encode.string (Proto.Rellm.encodeInboxFrame frame |> Protobuf.Encode.encode |> Base64.fromBytes |> Maybe.withDefault "") )
        ]


{-| Something happened to the account's inbox stream, as the page's script reports it.
-}
streamEvent : RellmAccount -> List ( String, Encode.Value ) -> App -> App
streamEvent account fields =
    step
        (\model ->
            let
                key : String
                key =
                    RellmAccounts.rellmAccountId account
            in
            case Dict.get key model.shared.inboxStreams.streams of
                Just { generation } ->
                    Main.update
                        (Main.Shared
                            (Shared.InboxStreamsMsg
                                (InboxStreams.GotStreamEvent
                                    (Encode.object (( "key", Encode.string key ) :: ( "generation", Encode.int generation ) :: fields))
                                )
                            )
                        )
                        model
                        |> Tuple.first
                        |> Ok

                Nothing ->
                    Err ("There is no inbox stream for " ++ key)
        )


{-| Everything on screen.
-}
html : Main.Model -> Query.Single Main.Msg
html model =
    Query.fromHtml (Html.div [] (Main.view model).body)


title : App -> Result String String
title (App app) =
    Result.map (Main.view >> .title) app


{-| The shared state, for what no page shows.
-}
state : App -> Result String Shared.Model
state (App app) =
    Result.map .shared app


{-| Goes on with something found in the app (`serverOf` of it, say), or fails with why it isn't there.
-}
with : (App -> Result String found) -> (found -> App -> App) -> App -> App
with find next app =
    case find app of
        Ok found ->
            next found app

        Err problem ->
            step (\_ -> Err problem) app


{-| Clicks the first element that matches inside the first one that matches `container`.
-}
clickIn : List Selector -> List Selector -> App -> App
clickIn container selectors =
    simulate Event.click (Query.findAll container >> Query.first >> Query.findAll selectors >> Query.first)


{-| Clicks the page's first button with this text.
-}
clickText : String -> App -> App
clickText =
    clickNth 0


{-| Clicks the page's button with this text that so many others come before.
-}
clickNth : Int -> String -> App -> App
clickNth index text =
    simulate Event.click (Query.find [ Selector.tag "main" ] >> Query.findAll [ Selector.tag "button", Selector.containing [ Selector.text text ] ] >> Query.index index)


{-| Clicks the page's button that says this only as its tooltip or label.
-}
clickTitled : String -> App -> App
clickTitled text =
    simulate Event.click (Query.find [ Selector.tag "main" ] >> Query.findAll [ Selector.tag "button", Selector.attribute (Attributes.title text) ] >> Query.first)


{-| Types into the one field that matches.
-}
type_ : String -> List Selector -> App -> App
type_ text selectors =
    simulate (Event.input text) (Query.find selectors)


{-| Types into the page's field that so many other matching ones come before.
-}
typeNth : Int -> String -> List Selector -> App -> App
typeNth index text selectors =
    simulate (Event.input text) (Query.find [ Selector.tag "main" ] >> Query.findAll selectors >> Query.index index)


{-| Types `text` into the settings row with this label (its text field, text area or select).
-}
fill : String -> String -> App -> App
fill label text app =
    let
        into : List ( List Selector, String ) -> App
        into places =
            case places of
                [] ->
                    step (\_ -> Err ("Nothing to type into for " ++ label)) app

                ( row, tag ) :: others ->
                    case simulate (Event.input text) (settingsRow row tag >> Query.find [ Selector.tag tag ]) app of
                        App (Ok filled) ->
                            App (Ok filled)

                        App (Err _) ->
                            into others
    in
    into (List.concatMap (\tag -> List.map (\row -> ( row, tag )) (rowsLabelled label)) [ "input", "textarea", "select" ])


{-| Flips the switch of the settings row with this label.
-}
flip : String -> App -> App
flip label =
    simulate Event.click (settingsRow (featureRow label) "input" >> Query.find [ Selector.tag "input" ])


{-| The text field of the settings row with this label holds `text`.
-}
holds : String -> String -> App -> Expectation
holds label text =
    let
        inOneOf : List (List Selector) -> Query.Single Main.Msg -> Expectation
        inOneOf rows main_ =
            case rows of
                [] ->
                    Expect.fail (label ++ " does not hold " ++ text)

                row :: others ->
                    if Query.has (row ++ [ Selector.containing [ Selector.attribute (Attributes.value text) ] ]) main_ == Expect.pass then
                        Expect.pass

                    else
                        inOneOf others main_
    in
    onMain (inOneOf (rowsLabelled label))


{-| The first such row of the page with such a field.
-}
settingsRow : List Selector -> String -> Query.Single Main.Msg -> Query.Single Main.Msg
settingsRow row tag =
    Query.find [ Selector.tag "main" ]
        >> Query.findAll (row ++ [ Selector.containing [ Selector.tag tag ] ])
        >> Query.first


{-| The kinds of row a labelled field can be in.
-}
rowsLabelled : String -> List (List Selector)
rowsLabelled label =
    [ featureRow label
    , [ Selector.class "server-details-color-row", Selector.containing [ Selector.class "server-details-color-label", Selector.exactText label ] ]
    ]


featureRow : String -> List Selector
featureRow label =
    [ Selector.class "server-details-feature-settings-row"
    , Selector.containing [ Selector.class "server-details-feature-settings-label", Selector.exactText label ]
    ]


simulate : ( String, Encode.Value ) -> (Query.Single Main.Msg -> Query.Single Main.Msg) -> App -> App
simulate event find =
    step
        (\model ->
            html model
                |> find
                |> Event.simulate event
                |> Event.toResult
                |> Result.map (\msg -> Main.update msg model |> Tuple.first)
        )


sees : List Selector -> App -> Expectation
sees selectors =
    look (Query.has selectors)


lacks : List Selector -> App -> Expectation
lacks selectors =
    look (Query.hasNot selectors)


{-| A query of your own over everything on screen.
-}
look : (Query.Single Main.Msg -> Expectation) -> App -> Expectation
look expectation (App app) =
    case app of
        Ok model ->
            expectation (html model)

        Err problem ->
            Expect.fail problem


{-| What a test can do with one part of the page that isn't the page itself: a panel, a dialog, the navigation.
-}
type alias Area =
    { shows : List String -> App -> Expectation
    , hides : List String -> App -> Expectation
    , sees : List Selector -> App -> Expectation
    , lacks : List Selector -> App -> Expectation
    , clickText : String -> App -> App
    , click : List Selector -> App -> App
    , type_ : String -> List Selector -> App -> App
    , change : Encode.Value -> List Selector -> App -> App
    }


within : List Selector -> Area
within container =
    let
        found : Query.Single Main.Msg -> Query.Single Main.Msg
        found =
            Query.findAll container >> Query.first

        expect : (Query.Single Main.Msg -> Expectation) -> App -> Expectation
        expect expectation =
            look (found >> expectation)

        texts : (List Selector -> Query.Single Main.Msg -> Expectation) -> List String -> App -> Expectation
        texts expectation wanted =
            expect (Expect.all (List.map (\text -> expectation [ Selector.text text ]) wanted))

        act : ( String, Encode.Value ) -> List Selector -> App -> App
        act event selectors =
            simulate event (found >> Query.findAll selectors >> Query.first)
    in
    { shows = texts Query.has
    , hides = texts Query.hasNot
    , sees = Query.has >> expect
    , lacks = Query.hasNot >> expect
    , clickText = \text -> act Event.click [ Selector.tag "button", Selector.containing [ Selector.text text ] ]
    , click = act Event.click
    , type_ = \text -> act (Event.input text)
    , change = \value -> act (Event.custom "change" (Encode.object [ ( "target", value ) ]))
    }


{-| Every one of these texts is on the page itself (its `main`, without the panels around it).
-}
shows : List String -> App -> Expectation
shows =
    onPage Query.has


{-| None of these texts is on the page itself.
-}
hides : List String -> App -> Expectation
hides =
    onPage Query.hasNot


onPage : (List Selector -> Query.Single Main.Msg -> Expectation) -> List String -> App -> Expectation
onPage expectation texts =
    onMain (Expect.all (List.map (\text -> expectation [ Selector.text text ]) texts))


onMain : (Query.Single Main.Msg -> Expectation) -> App -> Expectation
onMain expectation =
    look (Query.find [ Selector.tag "main" ] >> expectation)


{-| Whether the switch of the settings row with this label is on.
-}
settingIsOn : String -> App -> Result String Bool
settingIsOn label (App app) =
    Result.map
        (\model ->
            (html model |> settingsRow (featureRow label) "input" |> Query.has [ Selector.checked True ]) == Expect.pass
        )
        app


{-| A Markdown text is on the page (an element of its own draws it, so it isn't text in the page).
-}
reads : String -> App -> Expectation
reads =
    readsIn [ Selector.tag "main" ]


readsIn : List Selector -> String -> App -> Expectation
readsIn container markdown =
    sees (container ++ [ Selector.containing [ Selector.attribute (Attributes.property "content" (Encode.string markdown)) ] ])


{-| The life of a small editor on a page: what it shows once opened (and typed in), that Cancel puts it away, that a save
refused with "not today" says so, and what the page shows after one that is accepted.
-}
editor :
    { start : () -> App
    , edit : App -> App
    , editing : App -> Expectation
    , refuse : App -> App
    , accept : App -> App
    , accepted : App -> Expectation
    }
    -> String
    -> Test
editor config name =
    test name <|
        \_ ->
            config.start ()
                |> config.edit
                |> Expect.all
                    [ config.editing
                    , clickText "Cancel" >> lacks [ Selector.tag "main", Selector.containing [ Selector.tag "button", Selector.containing [ Selector.text "Cancel" ] ] ]
                    , clickText "Save"
                        >> Expect.all
                            [ config.refuse >> shows [ "not today" ]
                            , config.accept >> config.accepted
                            ]
                    ]
