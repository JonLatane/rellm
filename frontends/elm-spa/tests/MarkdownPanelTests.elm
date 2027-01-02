module MarkdownPanelTests exposing (suite)

import Components.UserPicker as UserPicker
import Expect exposing (Expectation)
import Html.Attributes as Attributes
import Http
import Json.Encode as Encode
import Proto.Rellm exposing (Author, Post, User, defaultServerInfo, defaultSubdomainSettings)
import Proto.Rellm.Permission exposing (Permission(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.MarkdownPanel as MarkdownPanel exposing (Msg(..), TargetType(..))
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (class, tag)


panel : App.Area
panel =
    App.within [ class "markdown-panel" ]


dialog : App.Area
dialog =
    App.within [ class "confirm-delete-modal" ]


send : MarkdownPanel.Msg -> App -> App
send msg =
    App.shared (Shared.MarkdownPanelMsg msg)


opened : Viewer -> TargetType -> App
opened viewer target =
    App.quiet viewer |> send (Open target World.mainHost)


{-| The panel in an app connected to Mastodon and Bluesky too, for something on `host`.
-}
onNetworks : Viewer -> String -> TargetType -> App
onNetworks viewer host target =
    let
        setup : App.Setup
        setup =
            App.setup viewer
    in
    App.openWith { setup | stored = World.networks } "/about"
        |> App.shared Shared.NoOp
        |> send (Open target host)


isOpen : App -> Expectation
isOpen =
    panel.sees [ class "is-open" ]


isClosed : App -> Expectation
isClosed =
    panel.sees [ class "is-closed" ]


holds : String -> App -> Expectation
holds content =
    panel.sees [ tag "textarea", Selector.attribute (Attributes.value content) ]


write : String -> App -> App
write content =
    panel.type_ content [ tag "textarea" ]


saveIs : Bool -> App -> Expectation
saveIs enabled =
    panel.sees [ class "markdown-panel-save", Selector.disabled (not enabled) ]


hello : Post
hello =
    let
        post : Post
        post =
            World.post "p1" World.ada "Hello"
    in
    { post | content = Just "How are you **all**?" }


monas : Post
monas =
    let
        post : Post
        post =
            World.post "p2" World.mona "Hi"
    in
    { post | content = Just "Hi" }


suite : Test
suite =
    describe "The Markdown panel"
        [ describe "who may write what" permitted
        , describe "writing" writing
        , describe "saving" saving
        , describe "a new message" messages
        , describe "on Mastodon and Bluesky" networks
        ]


serverOf : App -> Result String RellmServer
serverOf =
    App.state >> Result.andThen (.accounts >> .servers >> (\servers -> RellmServers.rellmServerForHost servers World.mainHost) >> Result.fromMaybe "No server")


{-| The editor for something of the server itself, described and with both policies.
-}
openedFor : Viewer -> Maybe String -> (RellmServer -> TargetType) -> App
openedFor viewer siteOwner target =
    let
        setup : App.Setup
        setup =
            App.setup viewer

        app : App
        app =
            App.openWith
                { setup
                    | configure =
                        \configuration ->
                            { configuration
                                | serverInfo = Just { defaultServerInfo | name = Just "Rellm Test", description = Just "A test.", privacyPolicy = Just "We keep nothing.", mediaPolicy = Just "Be nice." }
                                , subdomainSettings = siteOwner |> Maybe.map (\owner -> { defaultSubdomainSettings | subdomainOf = owner, sitePrivacyPolicy = Just "My site keeps nothing.", siteMediaPolicy = Just "My pictures only." })
                            }
                }
                "/about"
                |> App.shared Shared.NoOp
    in
    serverOf app |> Result.andThen (\server -> send (Open (target server) World.mainHost) app)


without : Permission -> User -> User
without permission user =
    { user | permissions = List.filter ((/=) permission) user.permissions }


permitted : List Test
permitted =
    List.map
        (\( name, app, ( content, problem ) ) ->
            test name <|
                \_ ->
                    app ()
                        |> Expect.all
                            [ holds content
                            , case problem of
                                Just text ->
                                    Expect.all [ panel.sees [ class "markdown-panel-error", Selector.containing [ Selector.text text ] ], saveIs False ]

                                Nothing ->
                                    Expect.all [ panel.lacks [ class "markdown-panel-error" ], saveIs True ]
                            ]
        )
        [ ( "one's own post", \_ -> opened Ada (PostContent hello), ( "How are you **all**?", Nothing ) )
        , ( "but nobody else's", \_ -> opened Ada (PostContent monas), ( "Hi", Just "You can only edit your own posts." ) )
        , ( "a reply starts empty", \_ -> opened Ada (NewReply hello), ( "", Nothing ) )
        , ( "and needs the permission to reply", \_ -> lacking REPLYTOPOSTS (NewReply hello), ( "", Just "You don't have permission to reply." ) )
        , ( "a new post carries on with its draft", \_ -> opened Ada (NewPostContent { content = "So far", accountId = Nothing }), ( "So far", Nothing ) )
        , ( "and needs the permission to post", \_ -> lacking CREATEPOSTS (NewPostContent { content = "So far", accountId = Nothing }), ( "So far", Just "You don't have permission to create posts." ) )
        , ( "one's own bio", \_ -> opened Ada (UserBio World.ada), ( "Hello from ada", Nothing ) )
        , ( "but nobody else's bio", \_ -> opened Ada (UserBio World.mona), ( "Hello from mona", Just "You can only edit your own bio." ) )
        , ( "unless one is an admin", \_ -> opened Admin (UserBio World.mona), ( "Hello from mona", Nothing ) )
        , ( "an admin: the server's description", \_ -> openedFor Admin Nothing ServerDescription, ( "A test.", Nothing ) )
        , ( "an admin: its privacy policy", \_ -> openedFor Admin Nothing ServerPrivacyPolicy, ( "We keep nothing.", Nothing ) )
        , ( "an admin: its media policy", \_ -> openedFor Admin Nothing ServerMediaPolicy, ( "Be nice.", Nothing ) )
        , ( "nobody else: the description", \_ -> openedFor Ada Nothing ServerDescription, ( "A test.", Just "You must be an admin to edit this." ) )
        , ( "nobody else: the privacy policy", \_ -> openedFor Ada Nothing ServerPrivacyPolicy, ( "We keep nothing.", Just "You must be an admin to edit this." ) )
        , ( "nobody else: the media policy", \_ -> openedFor Ada Nothing ServerMediaPolicy, ( "Be nice.", Just "You must be an admin to edit this." ) )
        , ( "a site's owner: its description", \_ -> openedFor Ada (Just "ada1") SubdomainDescription, ( "A test.", Nothing ) )
        , ( "a site's owner: its own privacy policy, not the server's", \_ -> openedFor Ada (Just "ada1") SubdomainPrivacyPolicy, ( "My site keeps nothing.", Nothing ) )
        , ( "a site's owner: its own media policy", \_ -> openedFor Ada (Just "ada1") SubdomainMediaPolicy, ( "My pictures only.", Nothing ) )
        , ( "not even an admin: another's site", \_ -> openedFor Admin (Just "ada1") SubdomainDescription, ( "A test.", Just "Only the site's owner can edit this." ) )
        , ( "nothing for a guest", \_ -> opened Guest (NewReply hello), ( "", Just "You're not signed in on that server." ) )
        , ( "nothing on a server that isn't here", \_ -> App.quiet Ada |> send (Open (NewReply hello) "elm.test"), ( "", Just "That server isn't connected." ) )
        ]


lacking : Permission -> TargetType -> App
lacking permission target =
    let
        setup : App.Setup
        setup =
            App.setup Ada
    in
    App.openWith { setup | me = without permission } "/about"
        |> App.shared Shared.NoOp
        |> send (Open target World.mainHost)


key : String -> Bool -> App -> App
key name withControl =
    App.simulate
        (Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ), ( "ctrlKey", Encode.bool withControl ), ( "metaKey", Encode.bool False ) ]))
        (Query.find [ class "markdown-panel" ])


writing : List Test
writing =
    [ test "says who is writing" <|
        \_ ->
            Expect.all
                [ \_ -> opened Ada (PostContent hello) |> panel.shows [ "Editing as ", "ada" ]
                , \_ -> opened Ada (NewReply hello) |> panel.shows [ "Posting as ", "ada" ]
                , \_ -> opened Ada (NewPostContent { content = "", accountId = Nothing }) |> panel.shows [ "Writing as ", "ada" ]
                ]
                ()
    , test "shows the text, what it will look like, or both" <|
        \_ ->
            let
                editor : List Selector.Selector
                editor =
                    [ tag "textarea" ]

                preview : List Selector.Selector
                preview =
                    [ class "markdown-panel-preview" ]
            in
            opened Ada (PostContent hello)
                |> Expect.all
                    [ Expect.all [ panel.sees editor, panel.sees preview ]
                    , panel.clickText "Text" >> Expect.all [ panel.sees editor, panel.lacks preview ]
                    , panel.clickText "Preview" >> Expect.all [ panel.lacks editor, panel.sees preview ]
                    ]
    , test "remembers which for the next time" <|
        \_ ->
            opened Ada (PostContent hello)
                |> panel.clickText "Preview"
                |> panel.clickText "Cancel"
                |> send (Open (NewReply hello) World.mainHost)
                |> panel.lacks [ tag "textarea" ]
    , test "starts from the post's own visibility, and can change it" <|
        \_ ->
            opened Ada (PostContent hello)
                |> Expect.all
                    [ panel.sees [ tag "option", Selector.selected True, Selector.containing [ Selector.text "Global Public" ] ]
                    , panel.type_ "Private" [ class "markdown-panel-visibility-select" ]
                        >> panel.sees [ tag "option", Selector.selected True, Selector.containing [ Selector.text "Private" ] ]
                    ]
    , test "closes at once when nothing was written" <|
        \_ -> opened Ada (PostContent hello) |> Expect.all [ isOpen, panel.clickText "Cancel" >> isClosed ]
    , test "asks before it throws away what was" <|
        \_ ->
            opened Ada (PostContent hello)
                |> write "Something else"
                |> panel.clickText "Cancel"
                |> Expect.all
                    [ dialog.sees [ class "is-open" ]
                    , holds "Something else"
                    , App.shared Shared.ConfirmDelete >> isClosed
                    ]
    , test "Escape is Cancel" <|
        \_ -> opened Ada (PostContent hello) |> key "Escape" False |> isClosed
    , test "Ctrl+S saves" <|
        \_ -> opened Ada (PostContent hello) |> key "s" True |> panel.shows [ "Saving…" ]
    , test "opens empty-handed after another edit" <|
        \_ ->
            opened Ada (PostContent hello)
                |> write "Something else"
                |> send CancelConfirmed
                |> send (Open (NewReply hello) World.mainHost)
                |> holds ""
    ]


saving : List Test
saving =
    let
        sent : App
        sent =
            opened Ada (PostContent hello) |> write "All good" |> panel.clickText "Save"
    in
    [ test "can't be pressed twice" <|
        \_ -> sent |> Expect.all [ saveIs False, panel.shows [ "Saving…" ], panel.sees [ class "markdown-panel-cancel", Selector.disabled True ] ]
    , test "closes the panel" <|
        \_ -> sent |> send (GotSaveResult (Ok Nothing)) |> isClosed
    , test "keeps what was written when it fails, and says why" <|
        \_ ->
            sent
                |> send (GotSaveResult (Err (World.refused "content_too_long")))
                |> Expect.all [ isOpen, holds "All good", panel.sees [ class "markdown-panel-error" ], saveIs True ]
    , test "isn't tried for what may not be saved" <|
        \_ ->
            opened Ada (PostContent monas)
                |> send SaveClicked
                |> Expect.all [ panel.shows [ "You can only edit your own posts.", "Save" ], panel.hides [ "Saving…" ] ]
    ]


messages : List Test
messages =
    let
        picker : UserPicker.Msg -> App -> App
        picker =
            UserPickerMsg >> send

        people : List User -> UserPicker.Msg
        people users =
            UserPicker.GotUsers World.mainHost 1 (Ok ( Nothing, { users = users, hasNextPage = Nothing } ))

        found : List User -> App -> App
        found users =
            panel.type_ "mo" [ class "user-picker-search-input" ]
                >> picker (UserPicker.SearchDebounceElapsed 1)
                >> picker (people users)

        chip : String -> List Selector.Selector
        chip name =
            [ class "user-picker-chip", Selector.containing [ Selector.text name ] ]

        mona : Author
        mona =
            World.author World.mona

        toMona : App
        toMona =
            opened Ada (SendNewMessage [ mona ])
    in
    [ test "needs someone to go to, then something to say" <|
        \_ ->
            opened Ada (SendNewMessage [])
                |> Expect.all
                    [ Expect.all [ panel.shows [ "Choose at least one recipient." ], saveIs False ]
                    , found [ World.mona ] >> panel.click [ class "user-picker-row" ] >> panel.shows [ "Write a message." ]
                    , found [ World.mona ] >> panel.click [ class "user-picker-row" ] >> write "Hi!" >> Expect.all [ panel.lacks [ class "markdown-panel-error" ], saveIs True ]
                    ]
    , test "a reply already has its people" <|
        \_ -> toMona |> Expect.all [ panel.sees (chip "Mona Example"), panel.shows [ "Write a message." ] ]
    , test "who can be taken out again" <|
        \_ -> toMona |> panel.click [ class "user-picker-chip-remove" ] |> Expect.all [ panel.lacks (chip "Mona"), panel.shows [ "Choose at least one recipient." ] ]
    , test "looks for people as their name is typed" <|
        \_ ->
            opened Ada (SendNewMessage [])
                |> panel.type_ "mo" [ class "user-picker-search-input" ]
                |> picker (UserPicker.SearchDebounceElapsed 1)
                |> Expect.all
                    [ panel.shows [ "Loading…" ]
                    , picker (people [ World.mona ]) >> panel.sees [ class "user-picker-row", Selector.containing [ Selector.text "Mona Example" ] ]
                    , picker (people []) >> panel.shows [ "No people found." ]
                    , picker (UserPicker.GotUsers World.mainHost 1 (Err (World.refused "nope"))) >> panel.shows [ "Couldn't load people." ]
                    ]
    , test "ignores what an earlier search found" <|
        \_ ->
            opened Ada (SendNewMessage [])
                |> panel.type_ "mo" [ class "user-picker-search-input" ]
                |> panel.type_ "mona" [ class "user-picker-search-input" ]
                |> picker (people [ World.mona ])
                |> picker (UserPicker.SearchDebounceElapsed 1)
                |> Expect.all [ panel.lacks [ class "user-picker-row" ], panel.hides [ "Loading…" ] ]
    , test "starts a new search once someone is picked" <|
        \_ ->
            opened Ada (SendNewMessage [])
                |> found [ World.mona ]
                |> panel.click [ class "user-picker-row" ]
                |> Expect.all [ panel.lacks [ class "user-picker-row" ], panel.sees [ class "user-picker-search-input", Selector.attribute (Attributes.value "") ], panel.sees (chip "Mona Example") ]
    , test "picking someone again takes them out" <|
        \_ ->
            toMona
                |> found [ World.mona ]
                |> Expect.all
                    [ panel.sees [ class "user-picker-row", class "selected", Selector.containing [ Selector.text "✓" ] ]
                    , panel.click [ class "user-picker-row" ] >> panel.lacks (chip "Mona")
                    ]
    , test "the search can be cleared" <|
        \_ ->
            Expect.all
                [ panel.click [ class "field-clear-button" ] >> panel.lacks [ class "user-picker-row" ]
                , panel.type_ " " [ class "user-picker-search-input" ] >> panel.lacks [ class "user-picker-list" ]
                ]
                (opened Ada (SendNewMessage []) |> found [ World.mona ])
    , test "has a subject only when asked for" <|
        \_ ->
            toMona
                |> Expect.all
                    [ panel.lacks [ class "markdown-panel-subject-input" ]
                    , panel.click [ Selector.attribute (Attributes.title "Add a subject") ]
                        >> panel.type_ "Saturday" [ class "markdown-panel-subject-input" ]
                        >> Expect.all
                            [ panel.sees [ class "markdown-panel-subject-input", Selector.attribute (Attributes.value "Saturday") ]
                            , panel.click [ Selector.attribute (Attributes.title "Hide subject") ] >> panel.lacks [ class "markdown-panel-subject-input" ]
                            ]
                    ]
    , test "sent as another account goes to that server's people" <|
        \_ ->
            toMona
                |> Expect.all
                    [ panel.shows [ "ada on rellm.test", "ada on oak.test" ]
                    , panel.type_ (RellmAccounts.rellmAccountId (World.accountOf World.ada World.otherHost)) [ class "markdown-panel-account-select" ]
                        >> panel.shows [ "Choose at least one recipient." ]
                    , -- the same account again changes nothing
                      panel.type_ (RellmAccounts.rellmAccountId (World.accountOf World.ada World.mainHost)) [ class "markdown-panel-account-select" ]
                        >> panel.sees (chip "Mona Example")
                    ]
    , test "says who sends it when there is only one account" <|
        \_ ->
            toMona
                |> App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleAccountEnabled (RellmAccounts.rellmAccountId (World.accountOf World.ada World.otherHost))))
                |> panel.shows [ "Sending as ", "ada" ]
    , test "is sent, and closes" <|
        \_ ->
            toMona
                |> write "Hi!"
                |> panel.clickText "Send"
                |> Expect.all
                    [ panel.shows [ "Sending…" ]
                    , send (GotSendMessageResult (Ok ( Nothing, World.mainHost, World.message "m1" "g1" World.ada [ World.mona ] World.now "Hi!" ))) >> isClosed
                    , send (GotSendMessageResult (Err (World.refused "recipient_not_found"))) >> Expect.all [ isOpen, holds "Hi!", panel.sees [ class "markdown-panel-error" ] ]
                    ]
    , test "isn't sent without its parts" <|
        \_ -> toMona |> send SaveClicked |> Expect.all [ panel.shows [ "Write a message.", "Send" ], panel.hides [ "Sending…" ] ]
    ]


networks : List Test
networks =
    let
        by : String -> Post
        by username =
            World.post "123" { mona | username = username } "Hi"

        mona : User
        mona =
            World.mona
    in
    [ test "a Mastodon reply names whom it answers" <|
        \_ -> onNetworks Guest "mastodon:masto.test" (NewFederatedReply (by "kai@toot.test")) |> Expect.all [ holds "@kai@toot.test ", panel.shows [ "Posting as ", "ada" ], saveIs True ]
    , test "and has Mastodon's own visibilities" <|
        \_ ->
            onNetworks Guest "mastodon:masto.test" (NewFederatedReply (by "kai@toot.test"))
                |> Expect.all
                    [ panel.shows [ "Public", "Unlisted", "Followers only", "Mentioned only" ]
                    , panel.type_ "Unlisted" [ class "markdown-panel-visibility-select" ]
                        >> panel.sees [ tag "option", Selector.selected True, Selector.containing [ Selector.text "Unlisted" ] ]
                    ]
    , test "a Bluesky reply has neither" <|
        \_ ->
            onNetworks Guest "bluesky:" (NewFederatedReply (by "kai.sky.test"))
                |> Expect.all [ holds "", panel.shows [ "Posting as ", "ada.sky.test" ], panel.lacks [ class "markdown-panel-visibility-select" ] ]
    , test "needs an account there" <|
        \_ -> App.quiet Ada |> send (Open (NewFederatedReply (by "kai@toot.test")) "mastodon:masto.test") |> Expect.all [ panel.shows [ "Connect a Mastodon or Bluesky account in the Accounts Panel to reply." ], saveIs False ]
    , test "only one's own post can be edited" <|
        \_ -> onNetworks Guest "mastodon:masto.test" (FederatedPostContent (by "kai@masto.test")) |> Expect.all [ panel.shows [ "You can only edit your own posts." ], saveIs False ]
    , test "and not before its text is there" <|
        \_ ->
            onNetworks Guest "mastodon:masto.test" (FederatedPostContent (by "ada@masto.test"))
                |> Expect.all
                    [ saveIs False
                    , send SaveClicked >> panel.hides [ "Saving…" ]
                    , send (GotEditSource 1 (Ok ( Nothing, "Hi, plainly" ))) >> Expect.all [ holds "Hi, plainly", saveIs True ]
                    , send (GotEditSource 1 (Err Http.NetworkError)) >> Expect.all [ panel.shows [ "Couldn't load this post's text from Mastodon, so it can't be edited right now. Cancel and try again." ], saveIs False ]
                    , -- from an earlier opening
                      send (GotEditSource 0 (Ok ( Nothing, "Something older" ))) >> Expect.all [ panel.lacks [ Selector.attribute (Attributes.value "Something older") ], saveIs False ]
                    ]
    , test "the post of another network can be written here for the New Post panel" <|
        \_ ->
            Expect.all
                [ \_ -> onNetworks Guest "mastodon:masto.test" (NewPostContent { content = "Draft", accountId = Just "mastodon:masto.test/ada" }) |> Expect.all [ holds "Draft", panel.shows [ "Writing as ", "ada" ], saveIs True ]
                , \_ -> App.quiet Ada |> send (Open (NewPostContent { content = "Draft", accountId = Nothing }) "mastodon:masto.test") |> panel.shows [ "That account isn't connected." ]
                ]
                ()
    , test "is saved, and closes" <|
        \_ ->
            onNetworks Guest "bluesky:" (NewFederatedReply (by "kai.sky.test"))
                |> write "Hello Kai"
                |> panel.clickText "Save"
                |> Expect.all [ panel.shows [ "Saving…" ], send (GotFederatedSaveResult (Ok Nothing)) >> isClosed ]
    , describe "says why it wasn't saved"
        (List.map
            (\( error, text ) ->
                test text <|
                    \_ ->
                        onNetworks Guest "bluesky:" (NewFederatedReply (by "kai.sky.test"))
                            |> write "Hello Kai"
                            |> panel.clickText "Save"
                            |> send (GotFederatedSaveResult (Err error))
                            |> Expect.all [ panel.shows [ text ], holds "Hello Kai" ]
            )
            [ ( Http.BadStatus 403, "Not allowed." )
            , ( Http.BadStatus 401, "Your account was signed out. Reconnect it in the Accounts Panel." )
            , ( Http.BadStatus 500, "The server rejected that (error 500)." )
            , ( Http.NetworkError, "Couldn't reach the server." )
            , ( Http.Timeout, "The server took too long to respond." )
            , ( Http.BadUrl "x", "Bad address." )
            , ( Http.BadBody "bluesky-edit-closed", "Bluesky only allows one edit, within five minutes of posting." )
            , ( Http.BadBody "bluesky-replies-limited", "The author has limited who can reply to this post." )
            ]
        )
    ]
