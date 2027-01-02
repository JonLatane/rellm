module Components.TagEditor exposing
    ( Model
    , Msg(..)
    , Outcome(..)
    , init
    , subscriptions
    , update
    , view
    )

{-| The "Edit Tags" editor shown inline on a post's or event's own page (`Components.Pages.PostPage`/`EventPage`):
a `Components.UserPicker` (single-server -- tags can only name users of the post's own server) pre-filled with the
users already tagged, plus Save/Cancel. Saving calls `SetPostTags` (an event is tagged through its own post, so its
ID is the post ID) with the complete set of users; the server decides which new tags still need the tagged user's
approval (see `Tag` in posts.proto), so the page just shows whatever `Post.tags` comes back.

A `REJECTED` tag is hidden from everyone but the tagged user, so it never shows up here to be removed -- and the
server keeps it (and keeps it hidden) however the post's author edits the list.

Owned by the page that opens it (`Maybe Model`: `Nothing` = closed); like `Components.UserPicker` it can't import
`Shared`, so a token refresh comes back as the `Maybe AccountsPanel.Msg` for the page to forward.

-}

import Components.UserPicker as UserPicker
import Grpc
import Html exposing (Html, button, div, p, text)
import Html.Attributes exposing (class, disabled, type_)
import Html.Events exposing (onClick)
import Proto.Rellm exposing (Post, defaultSetPostTagsRequest, unwrapTag)
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Rellm as Rellm
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers exposing (withAccessToken)
import Task


type alias Model =
    { host : String
    , postId : String
    , picker : UserPicker.Model
    , status : Status
    }


type Status
    = Idle
    | Saving
    | SaveFailed


type Msg
    = PickerMsg UserPicker.Msg
    | NoOp
    | SaveClicked
    | CancelClicked
    | GotSaved (Result Grpc.Error ( Maybe AccountsPanel.Msg, Post ))


{-| What the page should do after an `update`.
-}
type Outcome
    = Editing
    | Cancelled
      -- Saved: the post as the server now returns it (with its `tags`).
    | Saved Post


{-| Opens the editor on `post` (living on server `host`), pre-selecting everyone it already tags.
-}
init : String -> Post -> Model
init host post =
    { host = host
    , postId = post.id
    , picker =
        UserPicker.empty host
            |> UserPicker.withInputId "tag-editor-search-input"
            -- The post's author can't tag themself (they're already named on it).
            |> UserPicker.excluding (Maybe.map .userId post.author)
            |> UserPicker.withInitialSelection
                (post.tags
                    |> List.map unwrapTag
                    |> List.filter (\tag -> tag.moderation /= REJECTED)
                    |> List.filterMap .taggedUser
                )
    , status = Idle
    }


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map PickerMsg (UserPicker.subscriptions model.picker)


update : AccountsPanel.Model -> Msg -> Model -> ( Model, Cmd Msg, ( Maybe AccountsPanel.Msg, Outcome ) )
update accountsPanelModel msg model =
    case msg of
        PickerMsg subMsg ->
            let
                ( newPicker, cmd, ( maybeAccountsPanelMsg, justPicked ) ) =
                    UserPicker.update accountsPanelModel subMsg model.picker

                -- The search box was just cleared by a pick: put the cursor back so the next name can be typed.
                refocusCmd : Cmd Msg
                refocusCmd =
                    if justPicked then
                        UserPicker.focusSearchInput NoOp newPicker

                    else
                        Cmd.none
            in
            ( { model | picker = newPicker }
            , Cmd.batch [ Cmd.map PickerMsg cmd, refocusCmd ]
            , ( maybeAccountsPanelMsg, Editing )
            )

        NoOp ->
            ( model, Cmd.none, ( Nothing, Editing ) )

        SaveClicked ->
            ( { model | status = Saving }, saveCmd accountsPanelModel model, ( Nothing, Editing ) )

        CancelClicked ->
            ( model, Cmd.none, ( Nothing, Cancelled ) )

        GotSaved (Ok ( maybeAccountsPanelMsg, post )) ->
            ( { model | status = Idle }, Cmd.none, ( maybeAccountsPanelMsg, Saved post ) )

        GotSaved (Err _) ->
            ( { model | status = SaveFailed }, Cmd.none, ( Nothing, Editing ) )


saveCmd : AccountsPanel.Model -> Model -> Cmd Msg
saveCmd accountsPanelModel model =
    AccountsPanel.performWithAccountServer
        accountsPanelModel
        ( RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts model.host |> Maybe.map .userId, model.host )
        (\server token ->
            Grpc.new Rellm.setPostTags
                { defaultSetPostTagsRequest
                    | postId = model.postId
                    , taggedUserIds = UserPicker.selectedUsers model.picker |> List.map .id
                }
                |> Grpc.setHost (RellmServers.rellmServerUrl server)
                |> withAccessToken (Just token)
                |> Grpc.toTask
        )
        |> Task.attempt GotSaved


view : AccountsPanel.Model -> Model -> Html Msg
view accountsPanelModel model =
    div [ class "tag-editor" ]
        [ div [ class "tag-editor-heading" ] [ text "Tag people" ]
        , p [ class "tag-editor-note" ]
            [ text "A friend who allows it is tagged right away; anyone else is tagged once they approve." ]
        , Html.map PickerMsg (UserPicker.view accountsPanelModel model.picker)
        , case model.status of
            SaveFailed ->
                p [ class "tag-editor-error" ] [ text "Couldn't save the tags. Please try again." ]

            _ ->
                text ""
        , div [ class "tag-editor-buttons" ]
            [ button
                [ type_ "button"
                , class "tag-editor-save"
                , disabled (model.status == Saving)
                , onClick SaveClicked
                ]
                [ text
                    (if model.status == Saving then
                        "Saving…"

                     else
                        "Save Tags"
                    )
                ]
            , button
                [ type_ "button"
                , class "tag-editor-cancel"
                , disabled (model.status == Saving)
                , onClick CancelClicked
                ]
                [ text "Cancel" ]
            ]
        ]
