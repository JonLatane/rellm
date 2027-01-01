module PostPageTests exposing (suite)

{-| A post's page on a Rellm server: reading it, its author's and a moderator's editors, and its replies.
-}

import Components.Pages.PostPage as PostPage exposing (Msg(..))
import Components.PostReplies as PostReplies
import Components.TagEditor as TagEditor
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Pages.Post.PostId_ as PostRoute
import Proto.Rellm exposing (Post, defaultGetSyncDestinationsResponse, defaultSyncDestination, defaultSyncDestinationStatus, wrapPost)
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Shared
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.MyMediaPanel as MyMediaPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "A post's page"
        [ describe "reading it" readingTests
        , describe "its author's editors" authorTests
        , describe "its replies" replyTests
        ]


hello : (Post -> Post) -> Post
hello change =
    change (World.post "p1" World.ada "Hello")


send : PostPage.Msg -> App -> App
send =
    PostRoute.RellmPostMsg >> Gen.Msg.Post__PostId_ >> App.page


opened : Viewer -> Post -> App
opened viewer post =
    App.open viewer "/post/p1"
        |> send (GotPost (World.account viewer World.mainHost |> Maybe.map RellmAccounts.rellmAccountId) (Ok ( Nothing, World.postsResponse [ post ] )))


reply : String -> String -> Post
reply id text =
    let
        plain : Post
        plain =
            World.post id World.mona ""
    in
    { plain | title = Nothing, content = Just text, context = REPLY, replyToPostId = Just "p1" }


readingTests : List Test
readingTests =
    [ test "anyone reads it, and edits nothing" <|
        \_ ->
            opened Guest (hello identity)
                |> Expect.all
                    [ App.shows [ "Hello", "ada", "★ 2" ]
                    , App.reads "The text of Hello"
                    , App.hides [ "Edit Content", "Delete", "Moderate", "Reply" ]
                    ]
    , test "someone signed in can answer and quote it" <|
        \_ ->
            opened Ada (World.post "p1" World.mona "Hello")
                |> Expect.all [ App.shows [ "Reply" ], App.hides [ "Edit Content", "Delete" ], App.sees [ Selector.attribute (Attributes.title "Quote this post") ] ]
    , test "a post that can't be read says so" <|
        \_ -> App.open Guest "/post/p1" |> send (GotPost Nothing (Err (World.refused "post_not_found"))) |> App.shows [ "Couldn't load Post p1@rellm.test" ]
    , test "a post with a link shows where it goes" <|
        \_ -> opened Guest (hello (\post -> { post | link = Just "https://example.test/page" })) |> App.sees [ Selector.attribute (Attributes.href "https://example.test/page") ]
    , test "what it answers is above it" <|
        \_ ->
            opened Guest (reply "p1" "An answer")
                |> send (GotBreadcrumbAncestors (reply "p1" "An answer") (Ok ( Nothing, [ World.post "p0" World.ada "The question" ] )))
                |> App.sees [ Selector.text "The question" ]
    ]


authorTests : List Test
authorTests =
    let
        mine : () -> App
        mine () =
            opened Ada (hello identity)

        chosen : String -> App -> Expect.Expectation
        chosen name =
            App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text name ] ]
    in
    [ App.editor
        { start = mine
        , edit = App.clickText "Edit Visibility" >> send (VisibilityChanged "Limited")
        , editing = chosen "Limited"
        , refuse = send (GotVisibilitySaveResult (Err (World.refused "not today")))
        , accept = send (GotVisibilitySaveResult (Ok ( Nothing, hello (\post -> { post | visibility = LIMITED }) )))
        , accepted = App.shows [ "· Limited" ]
        }
        "who may see it"
    , App.editor
        { start = \_ -> opened Admin (hello identity)
        , edit = App.clickText "Moderate" >> send (ModerationChanged "Rejected")
        , editing = chosen "Rejected"
        , refuse = send (GotModerationSaveResult (Err (World.refused "not today")))
        , accept = send (GotModerationSaveResult (Ok ( Nothing, hello (\post -> { post | moderation = REJECTED }) )))
        , accepted = App.shows [ "· Rejected" ]
        }
        "a moderator's decision"
    , test "its text opens in the editor panel" <|
        \_ -> mine () |> App.clickText "Edit Content" |> App.sees [ Selector.class "markdown-panel", Selector.containing [ Selector.attribute (Attributes.value "The text of Hello") ] ]
    , test "pictures come from My Media" <|
        \_ ->
            mine ()
                |> App.clickText "Edit Media"
                |> App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.SaveMediaClicked [ World.mediaReference (World.media "m1" World.ada "image/png") ]))
                |> send (GotMediaUpdateResult (Ok ( Nothing, hello (\post -> { post | media = [ World.mediaReference (World.media "m1" World.ada "image/png") ] }) )))
                |> App.sees [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.alt "File m1") ] ]
    , test "several pictures can be laid out otherwise" <|
        \_ ->
            opened Ada (hello (\post -> { post | media = List.map (\id -> World.mediaReference (World.media id World.ada "image/png")) [ "m1", "m2" ] }))
                |> App.sees [ Selector.tag "main", Selector.containing [ Selector.tag "select" ] ]
    , test "people are tagged in place" <|
        \_ -> mine () |> App.clickText "Edit Tags" |> Expect.all [ App.shows [ "Save", "Cancel" ], App.clickText "Cancel" >> App.shows [ "Edit Tags" ] ]
    , test "tags that can't be saved say so" <|
        \_ ->
            mine ()
                |> App.clickText "Edit Tags"
                |> send (TagEditorMsg (TagEditor.GotSaved (Err (World.refused "not today"))))
                |> App.shows [ "Couldn't save the tags. Please try again." ]
    , test "deleting it asks first" <|
        \_ -> mine () |> App.clickText "Delete" |> App.sees [ Selector.text "Delete Post?" ]
    , test "where it is posted elsewhere, and where it could be" <|
        \_ ->
            opened Ada (hello (\post -> { post | syncDestinations = [ { defaultSyncDestinationStatus | syncDestinationId = "sync-1", destinationUrl = Just "https://elsewhere.test/1", syncedAt = Just (World.timestamp 0) } ] }))
                |> send (GotSyncDestinationsResult (Ok ( Nothing, { defaultGetSyncDestinationsResponse | destinations = [ { defaultSyncDestination | id = "sync-1" }, { defaultSyncDestination | id = "sync-2" } ] } )))
                |> send (PushSyncDestinationClicked "sync-2")
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.href "https://elsewhere.test/1") ]
                    , send (GotSyncDestinationPushResult "sync-2" (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                    ]
    ]


replyTests : List Test
replyTests =
    let
        answered : () -> App
        answered () =
            opened Guest
                (hello
                    (\post ->
                        let
                            first : Post
                            first =
                                reply "r1" "First"
                        in
                        { post | replyCount = 2, responseCount = 3, replies = List.map wrapPost [ { first | replyCount = 1, responseCount = 1 }, reply "r2" "Second" ] }
                    )
                )

        replies : PostReplies.Msg -> App -> App
        replies =
            PostRepliesMsg >> send
    in
    [ test "are below it" <|
        \_ -> answered () |> Expect.all [ App.shows [ "Replies", "mona" ], App.reads "First", App.reads "Second" ]
    , test "one's own replies are loaded on request" <|
        \_ ->
            answered ()
                |> App.clickText "Load"
                |> Expect.all
                    [ replies (PostReplies.GotReplies "r1" (Ok ( Nothing, World.postsResponse [ reply "r3" "Nested" ] ))) >> App.reads "Nested"
                    , replies (PostReplies.GotReplies "r1" (Err (World.refused "not today"))) >> App.sees [ Selector.containing [ Selector.text "Load" ] ]
                    ]
    , test "a collapsed one hides its replies" <|
        \_ ->
            answered ()
                |> replies (PostReplies.GotReplies "r1" (Ok ( Nothing, World.postsResponse [ reply "r3" "Nested" ] )))
                |> Expect.all
                    [ App.shows [ "▼ 💬" ]
                    , App.clickText "▼ 💬" >> App.hides [ "▼ 💬" ]
                    ]
    ]
