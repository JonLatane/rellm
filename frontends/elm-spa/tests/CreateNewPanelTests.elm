module CreateNewPanelTests exposing (suite)

import Components.UserPicker as UserPicker
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Http
import Pages.About
import Proto.Rellm exposing (User)
import Proto.Rellm.Permission exposing (Permission(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.CreateNewPanel as CreateNewPanel exposing (CreatedItem(..), Mode(..), Msg(..))
import Shared.MarkdownPanel as MarkdownPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector exposing (Selector, class, tag)
import Time


panel : App.Area
panel =
    App.within [ class "create-new-panel" ]


send : CreateNewPanel.Msg -> App -> App
send msg =
    App.shared (Shared.CreateNewPanelMsg msg)


opened : Viewer -> App
opened viewer =
    App.quiet viewer |> send ToggleOpen


{-| As `viewer`, whose servers say `me` of them, with an account on Mastodon and on Bluesky when `connected`.
-}
openedAs : Viewer -> { me : User -> User, connected : Bool } -> App
openedAs viewer { me, connected } =
    let
        setup : App.Setup
        setup =
            App.setup viewer
    in
    App.openWith
        { setup
            | me = me
            , stored =
                if connected then
                    World.networks

                else
                    []
        }
        "/about"
        |> App.page (Gen.Msg.About (Pages.About.fromShared Shared.NoOp))
        |> send ToggleOpen


event : App
event =
    opened Ada |> panel.click [ class "create-new-panel-tab", Selector.containing [ Selector.text "New Event" ] ]


title : String -> App -> App
title text =
    panel.type_ text [ class "create-new-panel-title-input" ]


problem : String -> App -> Expectation
problem text =
    Expect.all [ panel.sees [ class "create-new-panel-error", Selector.containing [ Selector.text text ] ], canSave False ]


noProblem : App -> Expectation
noProblem =
    Expect.all [ panel.lacks [ class "create-new-panel-error" ], canSave True ]


canSave : Bool -> App -> Expectation
canSave can =
    panel.sees [ class "create-new-panel-save", Selector.disabled (not can) ]


chosen : String -> List Selector
chosen text =
    [ tag "option", Selector.selected True, Selector.containing [ Selector.text text ] ]


without : List Permission -> User -> User
without permissions user =
    { user | permissions = List.filter (\permission -> not (List.member permission permissions)) user.permissions }


suite : Test
suite =
    describe "The New Post panel"
        [ describe "a post" posts
        , describe "an event" events
        , describe "who it is posted as" posters
        , describe "what goes with it" extras
        , describe "a quote" quotes
        , describe "on Mastodon and Bluesky" networks
        ]


posts : List Test
posts =
    [ test "opens and closes with its button" <|
        \_ ->
            opened Ada
                |> Expect.all
                    [ panel.sees [ class "is-open" ]
                    , send ToggleOpen >> panel.sees [ class "is-closed" ]
                    , panel.clickText "Cancel" >> panel.sees [ class "is-closed" ]
                    ]
    , test "has a button only for someone who may post" <|
        \_ ->
            Expect.all
                [ \_ -> App.quiet Ada |> App.lacks [ class "create-new-button", class "hidden" ]
                , \_ -> App.quiet Guest |> App.sees [ class "create-new-button", class "hidden" ]
                ]
                ()
    , test "needs a title" <|
        \_ -> opened Ada |> Expect.all [ problem "A title is required.", title "  " >> problem "A title is required.", title "Hello" >> noProblem ]
    , test "keeps the draft while it is closed" <|
        \_ -> opened Ada |> title "Hello" |> send CloseClicked |> send ToggleOpen |> panel.sees [ Selector.attribute (Attributes.value "Hello") ]
    , test "is posted, and starts over" <|
        \_ ->
            opened Ada
                |> title "Hello"
                |> panel.clickText "Post"
                |> Expect.all
                    [ Expect.all [ panel.shows [ "Posting…" ], canSave False ]
                    , send (GotSaveResult (Ok ( Nothing, CreatedPost World.mainHost (World.post "new" World.ada "Hello") )))
                        >> Expect.all [ panel.sees [ class "is-closed" ], panel.lacks [ Selector.attribute (Attributes.value "Hello") ] ]
                    ]
    , test "keeps the draft when it couldn't be posted, and says why" <|
        \_ ->
            opened Ada
                |> title "Hello"
                |> panel.clickText "Post"
                |> send (GotSaveResult (Err (World.refused "title_too_long")))
                |> Expect.all [ panel.sees [ class "create-new-panel-error" ], panel.sees [ Selector.attribute (Attributes.value "Hello") ], canSave True ]
    , test "isn't sent without what it needs" <|
        \_ -> opened Ada |> send SaveClicked |> Expect.all [ problem "A title is required.", panel.hides [ "Posting…" ] ]
    , test "may be seen by as many as its author may publish to" <|
        \_ ->
            Expect.all
                (List.map
                    (\( missing, visibility ) _ -> openedAs Ada { me = without missing, connected = False } |> panel.sees (chosen visibility))
                    [ ( [], "Global Public" )
                    , ( [ PUBLISHPOSTSGLOBALLY ], "Server Public" )
                    , ( [ PUBLISHPOSTSGLOBALLY, PUBLISHPOSTSLOCALLY ], "Limited" )
                    ]
                )
                ()
    , test "or by fewer" <|
        \_ -> opened Ada |> panel.type_ "Private" [ class "create-new-panel-visibility-select" ] |> panel.sees (chosen "Private")
    ]


events : List Test
events =
    let
        starts : String -> App -> App
        starts =
            StartsAtChanged >> send

        ends : String -> App -> App
        ends =
            EndsAtChanged >> send

        times : List String -> App -> Expectation
        times values =
            Expect.all (List.map (\value -> panel.sees [ class "create-new-panel-date-input", Selector.attribute (Attributes.value value) ]) values)
    in
    [ test "needs a title, a start and an end" <|
        \_ ->
            event
                |> title "Picnic"
                |> Expect.all
                    [ problem "A start date/time is required."
                    , starts "2027-06-01T18:00" >> noProblem
                    , starts "2027-06-01T18:00" >> ends "" >> problem "An end date/time is required."
                    ]
    , test "starts in an hour, for an hour, when opened for an event" <|
        \_ ->
            event
                |> send ToggleOpen
                |> send ToggleOpen
                |> App.state
                |> Result.map (.panels >> .createNewPanel >> (\draft -> List.filterMap identity [ draft.startsAt, draft.endsAt ]) >> List.map (\time -> (Time.posixToMillis time - World.now) // 60000))
                |> Expect.equal (Ok [ 60, 120 ])
    , test "lasts an hour to begin with, and as long as it did when it is moved" <|
        \_ ->
            event
                |> starts "2027-06-01T18:00"
                |> Expect.all
                    [ times [ "2027-06-01T18:00", "2027-06-01T19:00" ]
                    , ends "2027-06-01T21:00" >> starts "2027-06-02T10:00" >> times [ "2027-06-02T10:00", "2027-06-02T13:00" ]
                    ]
    , test "can't end before it starts" <|
        \_ -> event |> starts "2027-06-01T18:00" |> ends "2027-06-01T12:00" |> times [ "2027-06-01T18:01" ]
    , test "is in the reader's time zone, or another" <|
        \_ ->
            event
                |> Expect.all
                    [ panel.sees (chosen "UTC")
                    , panel.type_ "America/New_York" [ class "create-new-panel-timezone-select" ] >> panel.sees (chosen "America/New_York")
                    ]
    , test "is created, and says so while it is" <|
        \_ ->
            event
                |> title "Picnic"
                |> starts "2027-06-01T18:00"
                |> panel.clickText "Create Event"
                |> Expect.all
                    [ panel.shows [ "Creating…" ]
                    , send (GotSaveResult (Ok ( Nothing, CreatedEvent World.mainHost (World.event "ev" World.ada "Picnic" [ 24 ]) ))) >> panel.sees [ class "is-closed" ]
                    ]
    , test "needs an account that may create them" <|
        \_ ->
            openedAs Ada { me = without [ CREATEEVENTS ], connected = False }
                |> send (ModeChanged EventMode)
                |> title "Picnic"
                |> starts "2027-06-01T18:00"
                |> problem "You're not signed in anywhere with permission to create events."
    ]


posters : List Test
posters =
    let
        oak : String
        oak =
            RellmAccounts.rellmAccountId (World.accountOf World.ada World.otherHost)

        switchOff : App -> App
        switchOff =
            App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleAccountEnabled oak))
    in
    [ test "are the accounts one is signed in with" <|
        \_ -> opened Ada |> panel.shows [ "Ada Example (ada) on rellm.test", "Ada Example (ada) on oak.test" ]
    , test "just one needs no choosing" <|
        \_ -> opened Ada |> switchOff |> Expect.all [ panel.shows [ "Posting as " ], panel.lacks [ class "create-new-panel-account-select" ] ]
    , test "another can be chosen" <|
        \_ -> opened Ada |> panel.type_ oak [ class "create-new-panel-account-select" ] |> panel.sees (chosen "Ada Example (ada) on oak.test")
    , test "one that has gone is never quietly replaced" <|
        \_ ->
            opened Ada
                |> title "Hello"
                |> panel.type_ oak [ class "create-new-panel-account-select" ]
                |> switchOff
                |> Expect.all [ problem "That account isn't available any more. Choose another under \"Posting as\".", panel.shows [ "Choose an account" ] ]
    , test "may be nobody" <|
        \_ -> openedAs Ada { me = without [ CREATEPOSTS ], connected = False } |> title "Hello" |> problem "You're not signed in anywhere with permission to create posts."
    ]


extras : List Test
extras =
    let
        tags : UserPicker.Msg -> App -> App
        tags =
            TagPickerMsg >> send

        found : List User -> UserPicker.Msg
        found users =
            UserPicker.GotUsers World.mainHost 1 (Ok ( Nothing, { users = users, hasNextPage = Nothing } ))
    in
    [ test "a link" <|
        \_ -> opened Ada |> panel.type_ "https://example.test" [ class "create-new-panel-link-input" ] |> panel.sees [ class "create-new-panel-link-input", Selector.attribute (Attributes.value "https://example.test") ]
    , test "text, written in the Markdown panel" <|
        \_ ->
            opened Ada
                |> panel.clickText "+ Add Content"
                |> (App.within [ class "markdown-panel" ]).type_ "Some **text**" [ tag "textarea" ]
                |> App.shared (Shared.MarkdownPanelMsg MarkdownPanel.SaveClicked)
                |> Expect.all
                    [ panel.shows [ "Edit Content" ]
                    , panel.sees [ class "create-new-panel-content-preview" ]
                    , panel.clickText "Edit Content" >> (App.within [ class "markdown-panel" ]).sees [ tag "textarea", Selector.attribute (Attributes.value "Some **text**") ]
                    ]
    , test "pictures, chosen from one's own" <|
        \_ ->
            opened Ada
                |> Expect.all
                    [ panel.clickText "+ Add Media" >> (App.within [ class "my-media-panel" ]).sees [ class "is-open" ]
                    , send (MediaSaved [ World.mediaReference (World.media "m1" World.ada "image/png") ])
                        >> Expect.all [ panel.shows [ "Edit Media" ], panel.sees [ tag "img" ] ]
                    ]
    , test "people, but never the author" <|
        \_ ->
            opened Ada
                |> panel.type_ "a" [ class "user-picker-search-input" ]
                |> tags (UserPicker.SearchDebounceElapsed 1)
                |> tags (found [ World.ada, World.mona ])
                |> Expect.all
                    [ panel.lacks [ class "user-picker-row", Selector.containing [ Selector.text "Ada Example" ] ]
                    , panel.click [ class "user-picker-row" ] >> panel.sees [ class "user-picker-chip", Selector.containing [ Selector.text "Mona Example" ] ]
                    ]
    , test "but not the people of another server" <|
        \_ ->
            opened Ada
                |> panel.type_ "a" [ class "user-picker-search-input" ]
                |> tags (UserPicker.SearchDebounceElapsed 1)
                |> tags (found [ World.mona ])
                |> panel.click [ class "user-picker-row" ]
                |> send (PostingAsSelected (RellmAccounts.rellmAccountId (World.accountOf World.ada World.otherHost)))
                |> Expect.all
                    [ panel.lacks [ class "user-picker-chip" ]
                    , panel.type_ "h" [ class "user-picker-search-input" ] >> panel.lacks [ class "user-picker-chip" ]
                    ]
    ]


quotes : List Test
quotes =
    let
        quoted : App
        quoted =
            App.quiet Ada |> send (OpenQuoting World.mainHost (World.post "p1" World.mona "Hi"))
    in
    [ test "shows the link and the post, in place of the link's field" <|
        \_ ->
            quoted
                |> Expect.all
                    [ panel.shows [ "Quoting", "https://rellm.test/post/p1", "Hi" ]
                    , panel.lacks [ class "create-new-panel-link-input" ]
                    ]
    , test "can be taken off" <|
        \_ -> quoted |> panel.click [ Selector.attribute (Attributes.title "Remove quoted post") ] |> Expect.all [ panel.hides [ "Quoting" ], panel.sees [ class "create-new-panel-link-input" ] ]
    , test "an event has none" <|
        \_ -> quoted |> send (ModeChanged EventMode) |> panel.hides [ "Quoting" ]
    ]


networks : List Test
networks =
    let
        connected : App
        connected =
            openedAs Ada { me = identity, connected = True }

        as_ : String -> App -> App
        as_ account =
            panel.type_ account [ class "create-new-panel-account-select" ]

        mastodon : String
        mastodon =
            "mastodon:masto.test/ada"

        bluesky : String
        bluesky =
            "bluesky:ada.sky.test"
    in
    [ test "can be chosen too, for posts alone" <|
        \_ ->
            connected
                |> Expect.all
                    [ panel.shows [ "ada on Mastodon (masto.test)", "ada.sky.test on Bluesky" ]
                    , send (ModeChanged EventMode) >> panel.hides [ "on Mastodon", "on Bluesky" ]
                    ]
    , test "the title is optional there, but something must be said" <|
        \_ ->
            connected
                |> as_ mastodon
                |> Expect.all
                    [ problem "Write something to post."
                    , send (ContentSaved "Just this.") >> noProblem
                    , panel.shows [ "Title (optional -- the first line of the post)", "Media can't be attached to Mastodon or Bluesky posts from here yet." ]
                    , panel.hides [ "Tag people" ]
                    ]
    , test "Mastodon has its own visibilities, Bluesky none" <|
        \_ ->
            connected
                |> Expect.all
                    [ as_ mastodon >> panel.type_ "Followers only" [ class "create-new-panel-visibility-select" ] >> panel.sees (chosen "Followers only")
                    , as_ bluesky >> panel.lacks [ class "create-new-panel-visibility-select" ]
                    ]
    , test "Bluesky takes 300 characters" <|
        \_ ->
            connected
                |> as_ bluesky
                |> Expect.all
                    [ title (String.repeat 300 "a") >> noProblem
                    , title (String.repeat 301 "a") >> problem "Bluesky posts are limited to 300 characters (this one is 301)."
                    ]
    , test "says where it went, until the next draft" <|
        \_ ->
            connected
                |> as_ mastodon
                |> title "Hello"
                |> panel.clickText "Post"
                |> send (GotFederatedSaveResult "Mastodon" (Ok ( Nothing, Just "https://masto.test/@ada/1" )))
                |> Expect.all
                    [ panel.shows [ "Posted to Mastodon.", "View post" ]
                    , panel.sees [ Selector.attribute (Attributes.href "https://masto.test/@ada/1") ]
                    , panel.sees [ class "is-open" ]
                    , panel.sees (chosen "ada on Mastodon (masto.test)")
                    , title "And" >> panel.hides [ "Posted to Mastodon." ]
                    ]
    , test "has no link to a post it wasn't told of" <|
        \_ -> connected |> send (GotFederatedSaveResult "Bluesky" (Ok ( Nothing, Nothing ))) |> Expect.all [ panel.shows [ "Posted to Bluesky." ], panel.hides [ "View post" ] ]
    , test "says why it couldn't be posted" <|
        \_ ->
            connected
                |> as_ bluesky
                |> title "Hello"
                |> panel.clickText "Post"
                |> send (GotFederatedSaveResult "Bluesky" (Err (Http.BadStatus 401)))
                |> Expect.all [ panel.shows [ "Your account was signed out. Reconnect it in the Accounts Panel." ], panel.sees [ Selector.attribute (Attributes.value "Hello") ] ]
    ]
