module Components.Mastodon.MastodonPostPage exposing (Model, Msg(..), fromShared, init, subscriptions, title, update, view)

{-| A single Mastodon post (status). No visibility/moderation/sync-destination affordances (none of that makes
sense for a post Rellm doesn't own), but with a connected Mastodon account the viewer can reply to it and to
any status in its thread, and edit/delete their own -- see `Components.FederatedThread.Actions`,
`Shared.Federation.Actions` and `Shared.MarkdownPanel`'s `NewFederatedReply`/`FederatedPostContent`. Shows its author,
content, a link back to the original, and its conversation (the posts it replies to above it, its own
reply tree below -- see `Shared.Federation.Mastodon.fetchThread` and `Components.FederatedThread`).

Split out of `Components.Pages.PostPage` (which now only ever handles real Rellm posts) into its own
dedicated page so `Pages.Post.PostId_` can route to this directly once
`Components.Posts.parseFederatedPostId` recognizes the id as Mastodon's -- see that module's own doc,
and `Components.Bluesky.BlueskyPostPage` for the AT Protocol counterpart.

-}

import Components.Authors as Authors
import Components.FederatedThread as FederatedThread
import Components.Markdown as Markdown
import Components.MediaRenderer as MediaRenderer
import Components.MultiMediaRenderer as MultiMediaRenderer
import Components.PostReplies as PostReplies
import Components.Posts as Posts
import Components.ShownStars as ShownStars
import Effect exposing (Effect)
import Html exposing (Html, a, button, div, p, span, text)
import Html.Attributes exposing (class, href, rel, target)
import Html.Events exposing (onClick)
import Http
import Proto.Rellm exposing (Post, unwrapPost)
import Shared
import Shared.AccountsPanel.RellmServers exposing (RellmServer)
import Shared.Federation.Common as Common exposing (Thread)
import Shared.Federation.Mastodon as Mastodon
import Process
import Shared.Federation.Actions as FederationActions
import Shared.MarkdownPanel as MarkdownPanel
import Shared.MediaViewerPanel as MediaViewerPanel
import Shared.StarredPanel as StarredPanel
import Task
import UI.Classes exposing (classes)


type alias Model =
    { instanceHost : String
    , statusId : String
    , postStatus : PostStatus

    -- Starts `False` on every fresh `init` (a new post visited never
    -- inherits a previous one's reveal) -- set `True` by `RevealSensitiveMediaClicked`.
    -- Meaningless (never consulted) unless `postStatus` is `PostLoaded _ True`, i.e. Mastodon
    -- actually flagged this status `sensitive` -- see `federatedPostView`'s own doc.
    , sensitiveMediaRevealed : Bool

    -- Fetched right after `postStatus`'s own post, best-effort -- stays `emptyThread` if that fails
    -- (the post itself is still worth showing without its conversation).
    , thread : Thread

    -- `thread.replies` as a static, collapsible `Components.PostReplies` tree.
    , replies : PostReplies.Model

    -- Why the last Delete failed (see `Shared.Federation.Actions.writeErrorText`) -- the confirmation dialog
    -- has closed by then, so without this a failure would be silent. Cleared by the next Delete.
    , deleteError : Maybe String
    }


{-| `PostLoaded post sensitive` -- `sensitive` is Mastodon's own `Status.sensitive` flag (see
`Mastodon.fetchStatus`'s own doc on why it travels alongside `Post` rather than folded into it):
`post.media` itself already carries this status' real media either way (`fetchStatus` always uses
`Mastodon.toPostIncludingSensitiveMedia`, unlike every feed/card context), so this is
`federatedPostView`'s only way to tell "flagged, gate it behind a click" apart from "never flagged,
show it straight away".
-}
type PostStatus
    = LoadingPost
    | PostLoaded Post Bool
    | PostFailed


type Msg
    = GotPost (Result Http.Error ( Post, Bool, Thread ))
    | MediaPlayClicked String
    | MediaImageClicked String
    | ThreadMediaClicked Post String
    | RevealSensitiveMediaClicked
    | StarredPanelMsg StarredPanel.Msg
    | RepliesMsg PostReplies.Msg
    | ReplyClicked Post
    | EditClicked Post
    | DeleteClicked Post
      -- Re-runs the fetch -- see `SharedMsg`.
    | Refetch
      -- Forwarded from `Pages.Post.PostId_` (see `fromShared`): a saved reply/edit or a confirmed delete
      -- means the thread on screen is stale.
    | SharedMsg Shared.Msg


{-| `instanceHost`/`statusId` come straight from `Components.Posts.parseFederatedPostId`'s
`MastodonPostId` -- see that type's own doc on how they're picked back apart from the route.
-}
init : Shared.Model -> String -> String -> ( Model, Effect Msg )
init shared instanceHost statusId =
    ( { instanceHost = instanceHost, statusId = statusId, postStatus = LoadingPost, sensitiveMediaRevealed = False, thread = Common.emptyThread, replies = PostReplies.initStatic ("mastodon:" ++ instanceHost) [], deleteError = Nothing }
    , fetchEffect shared instanceHost statusId
    )


{-| The fetch `init` and `Refetch` both run.
-}
fetchEffect : Shared.Model -> String -> String -> Effect Msg
fetchEffect shared instanceHost statusId =
    (case connectedAccessToken shared instanceHost of
        -- As the connected account, so its own followers-only/direct posts load (falling back to anonymous if it's
        -- rejected, as for the thread below).
        Just token ->
            Mastodon.fetchStatusWithQuotesAs (Just token) instanceHost statusId
                |> Task.onError (\_ -> Mastodon.fetchStatusWithQuotes instanceHost statusId)

        Nothing ->
            Mastodon.fetchStatusWithQuotes instanceHost statusId
    )
        |> Task.andThen
            (\( post, sensitive ) ->
                Mastodon.fetchThreadAs (connectedAccessToken shared instanceHost) instanceHost statusId
                    |> Task.onError (\_ -> Mastodon.fetchThread instanceHost statusId)
                    |> Task.onError (\_ -> Task.succeed Common.emptyThread)
                    |> Task.map (\thread -> ( post, sensitive, thread ))
            )
        |> Task.attempt GotPost
        |> Effect.fromCmd


{-| The token of a connected account on `instanceHost` itself, if any -- it sees what the public can't (its own
followers-only/direct replies), so the thread is fetched with it, falling back to anonymous if it's rejected.
-}
connectedAccessToken : Shared.Model -> String -> Maybe String
connectedAccessToken shared instanceHost =
    shared.accounts.mastodonAccounts
        |> List.filter (\a -> a.instanceHost == instanceHost && not a.needsReauth)
        |> List.head
        |> Maybe.map .accessToken


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map RepliesMsg (PostReplies.subscriptions model.replies)


{-| `Refetch` after a moment, so the instance has finished with the write.
-}
refetchSoon : Effect Msg
refetchSoon =
    Process.sleep 1000 |> Task.perform (\_ -> Refetch) |> Effect.fromCmd


{-| Lets `Pages.Post.PostId_` forward a `Shared.Msg` that didn't originate from this page into `update`'s
`SharedMsg` branch.
-}
fromShared : Shared.Msg -> Msg
fromShared =
    SharedMsg


update : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
update shared msg model =
    let
        ( newModel, effect ) =
            updateInner shared msg model
    in
    ( newModel, Effect.batch [ effect, ShownStars.effect shared (shownPosts newModel) ] )


{-| The post, what it answers and its replies, for `Components.ShownStars`.
-}
shownPosts : Model -> List ( String, Post )
shownPosts model =
    (case model.postStatus of
        PostLoaded post _ ->
            [ post ]

        _ ->
            []
    )
        ++ model.thread.ancestors
        ++ PostReplies.shownPosts model.replies
        |> List.map (Tuple.pair (starHost model.instanceHost))


updateInner : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
updateInner shared msg model =
    case msg of
        GotPost (Ok ( post, sensitive, thread )) ->
            ( { model | postStatus = PostLoaded post sensitive, thread = thread, replies = PostReplies.initStatic ("mastodon:" ++ model.instanceHost) thread.replies }, Effect.none )

        GotPost (Err _) ->
            ( { model | postStatus = PostFailed }, Effect.none )

        MediaPlayClicked mediaId ->
            ( model, Effect.fromShared (Shared.MediaRendererMsg (MediaRenderer.PlayClicked mediaId)) )

        MediaImageClicked mediaId ->
            case model.postStatus of
                PostLoaded post _ ->
                    ( model
                    , Effect.fromShared
                        (Shared.MediaViewerPanelMsg
                            (MediaViewerPanel.Open post.media (Just post) mediaId ("mastodon:" ++ model.instanceHost))
                        )
                    )

                _ ->
                    ( model, Effect.none )

        ThreadMediaClicked post mediaId ->
            ( model
            , Effect.fromShared
                (Shared.MediaViewerPanelMsg (MediaViewerPanel.Open post.media (Just post) mediaId (starHost model.instanceHost)))
            )

        RevealSensitiveMediaClicked ->
            ( { model | sensitiveMediaRevealed = True }, Effect.none )

        ReplyClicked post ->
            ( model, Effect.fromShared (Shared.MarkdownPanelMsg (MarkdownPanel.Open (MarkdownPanel.NewFederatedReply post) (starHost model.instanceHost))) )

        EditClicked post ->
            ( model, Effect.fromShared (Shared.MarkdownPanelMsg (MarkdownPanel.Open (MarkdownPanel.FederatedPostContent post) (starHost model.instanceHost))) )

        DeleteClicked post ->
            ( { model | deleteError = Nothing }, Effect.fromShared (Shared.RequestDelete (Shared.ConfirmFederatedPostDelete post (starHost model.instanceHost))) )

        Refetch ->
            ( model, fetchEffect shared model.instanceHost model.statusId )

        SharedMsg subMsg ->
            case subMsg of
                Shared.MarkdownPanelMsg (MarkdownPanel.GotFederatedSaveResult (Ok _)) ->
                    ( model, Effect.batch [ Effect.fromShared subMsg, refetchSoon ] )

                Shared.GotFederatedPostDeleteResult (Ok _) ->
                    ( { model | deleteError = Nothing }, Effect.batch [ Effect.fromShared subMsg, refetchSoon ] )

                Shared.GotFederatedPostDeleteResult (Err err) ->
                    ( { model | deleteError = Just (FederationActions.writeErrorText err) }, Effect.fromShared subMsg )

                _ ->
                    ( model, Effect.fromShared subMsg )

        RepliesMsg subMsg ->
            PostReplies.updateStatic subMsg model.replies
                |> Tuple.mapFirst (\replies -> { model | replies = replies })
                |> Tuple.mapSecond (Effect.map RepliesMsg)

        StarredPanelMsg subMsg ->
            ( model, Effect.fromShared (Shared.StarredPanelMsg subMsg) )


{-| `host` for `StarredPanel`'s keying/lookups -- the same `"mastodon:" ++
instanceHost` tag `federatedPostView`'s own `Authors.link` call and every
Mastodon post card use (see `Components.Posts.isFederatedHost`).
-}
starHost : String -> String
starHost instanceHost =
    "mastodon:" ++ instanceHost


view : Shared.Model -> Model -> Html Msg
view shared model =
    case model.postStatus of
        LoadingPost ->
            p [ class "post-loading" ] [ text "Loading…" ]

        PostFailed ->
            p [ class "post-error" ] [ text "Couldn't load this post. Maybe it was deleted, or maybe it's private." ]

        PostLoaded post sensitive ->
            let
                -- Reflects this session's own star/unstar clicks immediately
                -- -- see `StarredPanel.freshestPost`'s own doc.
                displayPost : Post
                displayPost =
                    StarredPanel.freshestPost (starHost model.instanceHost) post shared.panels.starredPanel
            in
            div []
                [ FederatedThread.ancestorsView (threadConfig shared model.instanceHost) model.thread
                , federatedPostView shared model.instanceHost model.sensitiveMediaRevealed sensitive displayPost
                , case model.deleteError of
                    Just err ->
                        p [ class "post-error" ] [ text ("Couldn't delete: " ++ err) ]

                    Nothing ->
                        text ""
                , FederatedThread.postActionsView (threadConfig shared model.instanceHost) displayPost
                , FederatedThread.repliesView (threadConfig shared model.instanceHost) RepliesMsg model.replies
                ]


threadConfig : Shared.Model -> String -> FederatedThread.Config Msg
threadConfig shared instanceHost =
    { time = shared.time
    , viewingServerHost = shared.accounts.mainFrontendHost
    , postServerHost = starHost instanceHost
    , mediaPlayState = shared.mediaRenderer
    , onMediaPlayClicked = MediaPlayClicked
    , onMediaClicked = ThreadMediaClicked
    , accounts = shared.accounts
    , starredPanel = shared.panels.starredPanel
    , onStarredPanelMsg = StarredPanelMsg
    , actions = { onReply = ReplyClicked, onEdit = EditClicked, onDelete = DeleteClicked }
    }


{-| No title, no URL row -- just the author (linking to their own `Components.Mastodon.MastodonUserProfilePage`,
via `Authors.link`, same as any other federated post card does), the content, this post's own media
(rendered the same `MultiMediaRenderer.view` way `Components.Posts.postDetail` renders a real Rellm
post's, since `Shared.Federation.Mastodon.toPost` now populates `Post.media` the same way -- see its
own doc), and a "View original" link back to the real post on Mastodon. No real `RellmServer`/
`RellmAccount` are involved (a federated post's media is never Rellm-hosted -- see
`Components.MediaRenderer.authorizedUrl`'s own doc on how `MediaReference.url` bypasses both), so
`noServer` is a placeholder never actually dereferenced.

`sensitive && not sensitiveMediaRevealed` shows a "click to view" gate in place of the real media --
`post.media` already carries it either way (`Mastodon.fetchStatus` always uses
`toPostIncludingSensitiveMedia`), unlike `Components.Posts.postCard`'s own hidden-placeholder gate
(this is the one page that's allowed to show it at all, once asked -- see that module's own doc on
why a feed/card context never gets this far). Once revealed (or never flagged to begin with), renders
exactly like any other post's media.

-}
federatedPostView : Shared.Model -> String -> Bool -> Bool -> Post -> Html Msg
federatedPostView shared instanceHost sensitiveMediaRevealed sensitive post =
    let
        host : String
        host =
            starHost instanceHost
    in
    div []
        [ div [ class "post-detail" ]
            [ div [ class "federated-service-label" ] [ text "⇄ Mastodon" ]
            , div [ class "post-reply-meta" ] [ Authors.link "" host Nothing Nothing post.author ]
            , Markdown.view [ class "post-detail-content" ] (Maybe.withDefault "" post.content)
            , if sensitive && not sensitiveMediaRevealed && not (List.isEmpty post.media) then
                button
                    [ class "post-detail-sensitive-media-notice"
                    , onClick RevealSensitiveMediaClicked
                    ]
                    [ text "This post contains sensitive media. Click to view." ]

              else
                MultiMediaRenderer.view post.postMediaLayout noServer Nothing shared.mediaRenderer MediaPlayClicked MediaImageClicked post.media

            , case post.quotedPost of
                Just quoted ->
                    Posts.quotedPostCard shared.time shared.accounts.mainFrontendHost host Nothing Nothing shared.mediaRenderer MediaPlayClicked (Just ThreadMediaClicked) (unwrapPost quoted)

                Nothing ->
                    text ""

            -- Date and star at the bottom right, like a post card.
            , div [ classes [ "post-detail-meta", "federated-post-footer" ] ]
                [ StarredPanel.starredByView shared.accounts shared.panels.starredPanel host post |> Html.map StarredPanelMsg
                , span [ class "post-meta-right" ]
                    [ Posts.timestampsText shared.time post
                    , Posts.starButton host (StarredPanel.starsView shared.accounts shared.panels.starredPanel host post |> Posts.mapStarsView StarredPanelMsg)
                    ]
                ]
            ]

        -- Outside the card, above the replies.
        , case post.link of
            Just link ->
                a
                    [ class "federated-original-link"
                    , href link
                    , target "_blank"
                    , rel "noopener noreferrer"
                    ]
                    [ text ("View original: " ++ Posts.stripLinkScheme link) ]

            Nothing ->
                text ""
        ]


{-| A placeholder `RellmServer` for `federatedPostView`'s `MultiMediaRenderer.view` call -- never
actually dereferenced, since `post.media` here is always `.url`-only, externally-hosted media (see
`federatedPostView`'s own doc).
-}
noServer : RellmServer
noServer =
    { frontendHost = "", enabled = False, connected = Nothing, sortOrder = 0 }


{-| Just the subtitle -- the loaded post's own title, or "Post" before it's loaded -- for the
calling page's own `UI.pageTitle`. Mirrors `Components.Pages.PostPage.titleFor`.
-}
title : Model -> String
title model =
    case model.postStatus of
        PostLoaded post _ ->
            Posts.postTitleText post

        _ ->
            "Post"
