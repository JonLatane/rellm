module Components.Bluesky.BlueskyPostPage exposing (Model, Msg(..), fromShared, init, subscriptions, title, update, view)

{-| A single Bluesky post. No visibility/moderation/sync-destination affordances (none of that makes sense for
a post Rellm doesn't own), but with a connected Bluesky account the viewer can reply to it and to any post in
its thread, and edit/delete their own -- see `Components.FederatedThread.Actions`, `Shared.Federation.Actions`
and `Shared.MarkdownPanel`'s `NewFederatedReply`/`FederatedPostContent`. Shows its author, content, a link
back to the original, and its conversation (the posts it replies to above it, its own reply tree
below -- see `Shared.Federation.Bluesky.fetchThread` and `Components.FederatedThread`).

Split out of `Components.Pages.PostPage` (which now only ever handles real Rellm posts) into its own
dedicated page so `Pages.Post.PostId_` can route to this directly once
`Components.Posts.parseFederatedPostId` recognizes the id as Bluesky's -- see that module's own doc,
and `Components.Mastodon.MastodonPostPage` for the ActivityPub counterpart.

-}

import Components.Authors as Authors
import Components.FederatedThread as FederatedThread
import Components.Markdown as Markdown
import Components.MediaRenderer as MediaRenderer
import Components.MultiMediaRenderer as MultiMediaRenderer
import Components.PostReplies as PostReplies
import Components.Posts as Posts
import Components.ShownStars as ShownStars
import Components.QuotedLink as QuotedLink
import Effect exposing (Effect)
import Html exposing (Html, a, button, div, p, span, text)
import Html.Attributes exposing (class, href, rel, target)
import Html.Events exposing (onClick)
import Http
import Proto.Rellm exposing (Post, unwrapPost)
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.BlueskyAccounts as BlueskyAccounts exposing (BlueskyAccount)
import Shared.AccountsPanel.RellmServers exposing (RellmServer)
import Shared.Federation.Bluesky as Bluesky
import Shared.Federation.Common as Common exposing (Thread)
import Process
import Shared.Federation.Actions as FederationActions
import Shared.MarkdownPanel as MarkdownPanel
import Shared.MediaViewerPanel as MediaViewerPanel
import Shared.StarredPanel as StarredPanel
import Task
import UI.Classes exposing (classes)


type alias Model =
    { uri : String
    , postStatus : PostStatus

    -- Starts `False` on every fresh `init` (a new post visited never
    -- inherits a previous one's reveal) -- set `True` by `RevealSensitiveMediaClicked`.
    -- Meaningless (never consulted) unless `postStatus` is `PostLoaded _ True`, i.e. AT Proto
    -- actually labeled this post -- see `federatedPostView`'s own doc.
    , sensitiveMediaRevealed : Bool

    -- Fetched right after the post itself, best-effort -- stays `emptyThread` if that fails.
    , thread : Thread

    -- `thread.replies` as a static, collapsible `Components.PostReplies` tree.
    , replies : PostReplies.Model

    -- Why the last Delete failed (see `Shared.Federation.Actions.writeErrorText`) -- the confirmation dialog
    -- has closed by then, so without this a failure would be silent. Cleared by the next Delete.
    , deleteError : Maybe String
    }


{-| `PostLoaded post sensitive` -- `sensitive` is `FeedPost.sensitive` itself (see
`Bluesky.fetchPost`'s own doc on why it travels alongside `Post` rather than folded into it):
`post.media` itself already carries this post's real media either way (`fetchPost` always uses
`Bluesky.toPostIncludingSensitiveMedia`, unlike every feed/card context), so this is
`federatedPostView`'s only way to tell "flagged, gate it behind a click" apart from "never flagged,
show it straight away".
-}
type PostStatus
    = LoadingPost
    | PostLoaded Post Bool
    | PostFailed


type Msg
    = GotPost ( String, String ) (Result Http.Error ( Maybe BlueskyAccount, ( Post, Bool ), Thread ))
    | MediaPlayClicked String
    | MediaImageClicked String
    | ThreadMediaClicked Post String
    | RevealSensitiveMediaClicked
    | StarredPanelMsg StarredPanel.Msg
    | RepliesMsg PostReplies.Msg
    | ReplyClicked Post
    | EditClicked Post
    | DeleteClicked Post
      -- Re-runs the fetch (after a short wait for AppView to index a write) -- see `SharedMsg`.
    | Refetch
      -- Forwarded from `Pages.Post.PostId_` (see `fromShared`): a saved reply/edit or a confirmed delete
      -- means the thread on screen is stale.
    | SharedMsg Shared.Msg


{-| `uri` comes straight from `Components.Posts.parseFederatedPostId`'s `BlueskyPostId` -- see that
type's own doc. Fetched using whichever connected Bluesky account comes first -- reading a public
post doesn't need to be _that_ account's own, any connected token works (see
`Shared.Federation.Bluesky.fetchPost`'s own doc) -- and falls back to anonymous reads from Bluesky's public AppView if none is connected. Goes through `BlueskyAccounts.performWithBlueskyAccount`
same as `Components.Pages.PostsPage.fetchFeedSource`'s own `BlueskyFeed` case, so a since-expired
access token gets one refresh-and-retry rather than failing outright -- see `update`'s own handling
of the rotated/reauth-needed account this can come back with.
-}
init : Shared.Model -> String -> ( Model, Effect Msg )
init shared uri =
    ( { uri = uri, postStatus = LoadingPost, sensitiveMediaRevealed = False, thread = Common.emptyThread, replies = PostReplies.initStatic "bluesky:" [], deleteError = Nothing }
    , fetchEffect shared uri
    )


{-| The fetch `init` and `Refetch` both run -- see `init`'s doc.
-}
fetchEffect : Shared.Model -> String -> Effect Msg
fetchEffect shared uri =
    let
        -- The handle and the refresh token this fetch starts with -- see
        -- `AccountsPanel.MarkBlueskyAccountNeedsReauth` on why the token is needed.
        actingAccount : ( String, String )
        actingAccount =
            AccountsPanel.activeBlueskyAccount shared.accounts
                |> Maybe.map (\a -> ( a.handle, a.refreshToken ))
                |> Maybe.withDefault ( "", "" )

        fetchTask : Task.Task Http.Error ( Maybe BlueskyAccount, ( Post, Bool ), Thread )
        fetchTask =
            case AccountsPanel.activeBlueskyAccount shared.accounts of
                Just account ->
                    -- The thread is fetched with the (possibly just-refreshed) token the post fetch
                    -- ended up with, strictly after it rather than alongside -- AT Proto refresh
                    -- tokens are single-use (see `BlueskyAccount`'s own doc), so two concurrent
                    -- `performWithBlueskyAccount` calls could race to rotate the same one.
                    BlueskyAccounts.performWithBlueskyAccount account (\accessToken -> Bluesky.fetchPostWithQuotes accessToken uri)
                        |> Task.andThen
                            (\( refreshedAccount, ( post, sensitive ) ) ->
                                Bluesky.fetchThread (BlueskyAccounts.authFor refreshedAccount) uri
                                    |> Task.onError (\_ -> Task.succeed Common.emptyThread)
                                    |> Task.map
                                        (\thread ->
                                            ( if refreshedAccount.accessToken == account.accessToken then
                                                Nothing

                                              else
                                                Just refreshedAccount
                                            , ( post, sensitive )
                                            , thread
                                            )
                                        )
                            )

                -- No connected account -- read anonymously from the browsed AppView (see
                -- `AccountsPanel.browsedBlueskyAuth`), nothing to refresh/persist.
                Nothing ->
                    Bluesky.fetchPostWithQuotes (AccountsPanel.browsedBlueskyAuth shared.accounts) uri
                        |> Task.andThen
                            (\( post, sensitive ) ->
                                Bluesky.fetchThread (AccountsPanel.browsedBlueskyAuth shared.accounts) uri
                                    |> Task.onError (\_ -> Task.succeed Common.emptyThread)
                                    |> Task.map (\thread -> ( Nothing, ( post, sensitive ), thread ))
                            )
    in
    fetchTask |> Task.attempt (GotPost actingAccount) |> Effect.fromCmd


{-| A successful fetch persists a rotated access/refresh token pair, if `performWithBlueskyAccount`
had to refresh one to get here (see that function's own doc on why the tokens it carries may have
silently rotated), via `Shared.AccountsPanel.BlueskyAccountRefreshed`; a final failure worth flagging
as `needsReauth` (see `BlueskyAccounts.isReauthError`) marks it the same way
`Components.Pages.PostsPage`'s own `fromBlueskyResult` does, so a revoked/expired account shows its
"Reconnect" affordance in the Accounts Panel rather than just failing silently every time this page
(or any other Bluesky-post link) is opened.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map RepliesMsg (PostReplies.subscriptions model.replies)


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
        |> List.map (Tuple.pair starHost)


updateInner : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
updateInner shared msg model =
    case msg of
        GotPost _ (Ok ( maybeRefreshedAccount, ( post, sensitive ), thread )) ->
            ( { model | postStatus = PostLoaded post sensitive, thread = thread, replies = PostReplies.initStatic "bluesky:" thread.replies }
            , maybeRefreshedAccount
                |> Maybe.map (AccountsPanel.BlueskyAccountRefreshed >> Shared.AccountsPanelMsg >> Effect.fromShared)
                |> Maybe.withDefault Effect.none
            )

        GotPost ( handle, refreshToken ) (Err err) ->
            ( { model | postStatus = PostFailed }
            , if BlueskyAccounts.isReauthError err && handle /= "" then
                Effect.fromShared (Shared.AccountsPanelMsg (AccountsPanel.MarkBlueskyAccountNeedsReauth handle refreshToken))

              else
                Effect.none
            )

        MediaPlayClicked mediaId ->
            ( model, Effect.fromShared (Shared.MediaRendererMsg (MediaRenderer.PlayClicked mediaId)) )

        MediaImageClicked mediaId ->
            case model.postStatus of
                PostLoaded post _ ->
                    ( model
                    , Effect.fromShared
                        (Shared.MediaViewerPanelMsg (MediaViewerPanel.Open post.media (Just post) mediaId "bluesky:"))
                    )

                _ ->
                    ( model, Effect.none )

        ThreadMediaClicked post mediaId ->
            ( model
            , Effect.fromShared (Shared.MediaViewerPanelMsg (MediaViewerPanel.Open post.media (Just post) mediaId "bluesky:"))
            )

        RevealSensitiveMediaClicked ->
            ( { model | sensitiveMediaRevealed = True }, Effect.none )

        RepliesMsg subMsg ->
            PostReplies.updateStatic subMsg model.replies
                |> Tuple.mapFirst (\replies -> { model | replies = replies })
                |> Tuple.mapSecond (Effect.map RepliesMsg)

        StarredPanelMsg subMsg ->
            ( model, Effect.fromShared (Shared.StarredPanelMsg subMsg) )

        ReplyClicked post ->
            ( model, Effect.fromShared (Shared.MarkdownPanelMsg (MarkdownPanel.Open (MarkdownPanel.NewFederatedReply post) starHost)) )

        EditClicked post ->
            ( model, Effect.fromShared (Shared.MarkdownPanelMsg (MarkdownPanel.Open (MarkdownPanel.FederatedPostContent post) starHost)) )

        DeleteClicked post ->
            ( { model | deleteError = Nothing }, Effect.fromShared (Shared.RequestDelete (Shared.ConfirmFederatedPostDelete post starHost)) )

        Refetch ->
            ( model, fetchEffect shared model.uri )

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


{-| `Refetch` after a moment -- AT Proto's AppView indexes a write a beat after the PDS accepts it.
-}
refetchSoon : Effect Msg
refetchSoon =
    Process.sleep 1500 |> Task.perform (\_ -> Refetch) |> Effect.fromCmd


{-| Lets `Pages.Post.PostId_` forward a `Shared.Msg` that didn't originate from this page into `update`'s
`SharedMsg` branch.
-}
fromShared : Shared.Msg -> Msg
fromShared =
    SharedMsg


{-| `host` for `StarredPanel`'s keying/lookups -- the same `"bluesky:"` tag
`federatedPostView`'s own `Authors.link` call and every Bluesky post card
use (see `Components.Posts.isFederatedHost`).
-}
starHost : String
starHost =
    "bluesky:"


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
                    StarredPanel.freshestPost starHost post shared.panels.starredPanel
            in
            div []
                [ FederatedThread.ancestorsView (threadConfig shared) model.thread
                , federatedPostView shared model.sensitiveMediaRevealed sensitive displayPost
                , case model.deleteError of
                    Just err ->
                        p [ class "post-error" ] [ text ("Couldn't delete: " ++ err) ]

                    Nothing ->
                        text ""
                , FederatedThread.postActionsView (threadConfig shared) displayPost
                , FederatedThread.repliesView (threadConfig shared) RepliesMsg model.replies
                ]


threadConfig : Shared.Model -> FederatedThread.Config Msg
threadConfig shared =
    { time = shared.time
    , viewingServerHost = shared.accounts.mainFrontendHost
    , postServerHost = starHost
    , mediaPlayState = shared.mediaRenderer
    , onMediaPlayClicked = MediaPlayClicked
    , onMediaClicked = ThreadMediaClicked
    , accounts = shared.accounts
    , starredPanel = shared.panels.starredPanel
    , onStarredPanelMsg = StarredPanelMsg
    , actions = { onReply = ReplyClicked, onEdit = EditClicked, onDelete = DeleteClicked }
    }


{-| No title, no URL row -- just the author (linking to their own `Components.Bluesky.BlueskyUserProfilePage`,
via `Authors.link`, same as any other federated post card does), the content, this post's own media
(rendered the same `MultiMediaRenderer.view` way `Components.Posts.postDetail` renders a real Rellm
post's, since `Shared.Federation.Bluesky.toPost` now populates `Post.media` the same way -- see its
own doc), and a "View original" link back to the real post on Bluesky. No real `RellmServer`/
`RellmAccount` are involved (a federated post's media is never Rellm-hosted -- see
`Components.MediaRenderer.authorizedUrl`'s own doc on how `MediaReference.url` bypasses both), so
`noServer` is a placeholder never actually dereferenced.

`sensitive && not sensitiveMediaRevealed` shows a "click to view" gate in place of the real media --
`post.media` already carries it either way (`Bluesky.fetchPost` always uses
`toPostIncludingSensitiveMedia`), unlike `Components.Posts.postCard`'s own hidden-placeholder gate
(this is the one page that's allowed to show it at all, once asked -- see that module's own doc on
why a feed/card context never gets this far). Once revealed (or never flagged to begin with), renders
exactly like any other post's media.

-}
federatedPostView : Shared.Model -> Bool -> Bool -> Post -> Html Msg
federatedPostView shared sensitiveMediaRevealed sensitive post =
    let
        -- A sensitive post's images, and an embed it has even when it has no images, wait for the reveal click.
        hasEmbed : Bool
        hasEmbed =
            QuotedLink.contentEmbed shared.userPreferences post
                |> Maybe.map (\_ -> True)
                |> Maybe.withDefault False

        gated : Bool
        gated =
            sensitive && not sensitiveMediaRevealed && (not (List.isEmpty post.media) || hasEmbed)
    in
    div []
        [ div [ class "post-detail" ]
            [ div [ class "federated-service-label" ] [ text "⇄ Bluesky" ]
            , div [ class "post-reply-meta" ] [ Authors.link "" starHost Nothing Nothing post.author ]
            , Markdown.view [ class "post-detail-content" ] (Maybe.withDefault "" post.content)
            , if gated then
                button
                    [ class "post-detail-sensitive-media-notice"
                    , onClick RevealSensitiveMediaClicked
                    ]
                    [ text "This post contains sensitive media. Click to view." ]

              else
                MultiMediaRenderer.viewNatural noServer Nothing shared.mediaRenderer MediaPlayClicked MediaImageClicked post.media

            , if gated then
                text ""

              else
                QuotedLink.embedFromContent shared.userPreferences post
            , case post.quotedPost of
                Just quoted ->
                    Posts.quotedPostCard shared.time shared.accounts.mainFrontendHost starHost Nothing Nothing shared.mediaRenderer MediaPlayClicked (Just ThreadMediaClicked) (unwrapPost quoted)

                Nothing ->
                    text ""

            -- Date and star at the bottom right, like a post card.
            , div [ classes [ "post-detail-meta", "federated-post-footer" ] ]
                [ StarredPanel.starredByView shared.accounts shared.panels.starredPanel starHost post |> Html.map StarredPanelMsg
                , span [ class "post-meta-right" ]
                    [ Posts.timestampsText shared.time post
                    , Posts.starButton starHost (StarredPanel.starsView shared.accounts shared.panels.starredPanel starHost post |> Posts.mapStarsView StarredPanelMsg)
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
