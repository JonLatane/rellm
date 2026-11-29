module TagsTests exposing (suite)

{-| User tags in the UI: how `Components.Authors.tagged` shows the people tagged in a post (approved ones plainly,
pending/declined ones marked), and which of a post's tags `Components.TagEditor` pre-selects when it opens -- a
declined tag is hidden from everyone but its tagged user, so it must never show up as a chip to "remove".
-}

import Components.Authors as Authors
import Components.TagEditor as TagEditor
import Components.UserPicker as UserPicker
import Shared.CreateNewPanel as CreateNewPanel
import Expect
import Html exposing (div)
import Proto.Rellm exposing (Post, Tag, defaultAuthor, defaultPost, defaultTag, unwrapTag, wrapTag)
import Proto.Rellm.Moderation exposing (Moderation(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


tag : String -> Moderation -> Tag
tag name moderation =
    { defaultTag
        | postId = "post1"
        , taggedUser = Just { defaultAuthor | userId = "id-" ++ name, username = Just name }
        , moderation = moderation
    }


rendered : List Tag -> Query.Single msg
rendered tags =
    div [] (Authors.tagged "" "rellm.org" "rellm.org" Nothing Nothing (List.map wrapTag tags))
        |> Query.fromHtml


init : CreateNewPanel.Model
init =
    CreateNewPanel.init


suite : Test
suite =
    describe "user tags"
        [ describe "Authors.tagged"
            [ test "renders nothing when nobody is tagged" <|
                \_ ->
                    Authors.tagged "" "rellm.org" "rellm.org" Nothing Nothing []
                        |> Expect.equal []
            , test "lists approved tags after a \"with\"" <|
                \_ ->
                    rendered [ tag "alice" APPROVED, tag "bob" APPROVED ]
                        |> Expect.all
                            [ Query.has [ Selector.text "with" ]
                            , Query.has [ Selector.text "alice" ]
                            , Query.has [ Selector.text "bob" ]
                            , Query.hasNot [ Selector.text "pending" ]
                            ]
            , test "marks a tag awaiting approval" <|
                \_ ->
                    rendered [ tag "alice" PENDING ]
                        |> Query.has [ Selector.text "(pending)" ]
            , test "marks a declined tag" <|
                \_ ->
                    rendered [ tag "alice" REJECTED ]
                        |> Query.has [ Selector.text "(declined)" ]
            ]
        , describe "TagEditor.init"
            [ test "pre-selects approved and pending tags, never declined ones" <|
                \_ ->
                    let
                        post : Post
                        post =
                            { defaultPost
                                | id = "post1"
                                , tags =
                                    List.map wrapTag
                                        [ tag "alice" APPROVED, tag "bob" PENDING, tag "carol" REJECTED ]
                            }
                    in
                    TagEditor.init "rellm.org" post
                        |> (\editor -> UserPicker.selectedUsers editor.picker |> List.map .id |> List.sort)
                        |> Expect.equal [ "id-alice", "id-bob" ]
            ]
        , describe "tagging oneself"
            [ test "the editor never keeps the post's author selected" <|
                \_ ->
                    let
                        post : Post
                        post =
                            { defaultPost
                                | id = "post1"
                                , author = Just { defaultAuthor | userId = "id-alice", username = Just "alice" }
                                , tags = List.map wrapTag [ tag "alice" PENDING, tag "bob" PENDING ]
                            }
                    in
                    TagEditor.init "rellm.org" post
                        |> (\editor -> UserPicker.selectedUsers editor.picker |> List.map .id)
                        |> Expect.equal [ "id-bob" ]
            , test "a picker drops an excluded user from its selection" <|
                \_ ->
                    UserPicker.empty "rellm.org"
                        |> UserPicker.withInitialSelection [ { defaultAuthor | userId = "a" }, { defaultAuthor | userId = "b" } ]
                        |> UserPicker.excluding (Just "a")
                        |> UserPicker.selectedUsers
                        |> List.map .id
                        |> Expect.equal [ "b" ]
            ]
        , describe "CreateNewPanel.selectedTags"
            [ test "never sends the account being posted as, even if it was picked before switching accounts" <|
                \_ ->
                    let
                        panel : CreateNewPanel.Model
                        panel =
                            { init
                                | tagPicker =
                                    UserPicker.empty "rellm.org"
                                        |> UserPicker.withInitialSelection [ { defaultAuthor | userId = "a" }, { defaultAuthor | userId = "b" } ]
                            }
                    in
                    CreateNewPanel.selectedTags "rellm.org" "a" panel
                        |> List.filterMap (\t -> (unwrapTag t).taggedUser |> Maybe.map .userId)
                        |> Expect.equal [ "b" ]
            , test "sends nothing picked on another server" <|
                \_ ->
                    { init | tagPicker = UserPicker.empty "other.example" |> UserPicker.withInitialSelection [ { defaultAuthor | userId = "b" } ] }
                        |> CreateNewPanel.selectedTags "rellm.org" "a"
                        |> Expect.equal []
            ]
        ]
