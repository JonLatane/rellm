module Components.Pages.PostsPage exposing
    ( FeedSource(..)
    , Model
    , Msg
    , exportButtonView
    , sortHeadingView
    , federatedAuthorsChanged
    , filterFeedPosts
    , fromShared
    , init
    , nextPageCursor
    , searchTextChanged
    , showSyncDestinationsChanged
    , subscriptions
    , update
    , view
    )

{-| The shared guts of a "recent posts" page: fetching recent posts from every
enabled server and rendering them with fade in/out animations, plus a
search box + POST/REPLY context chooser (see `searchRowView`) that switches
the fetch to `TEXT_SEARCH` (debounced 311ms after typing stops) and persists
`search_text`/`context` as URL query params -- reused by `Pages.Home_` (which
adds its own "Recent Posts" heading and passes `author = Nothing`) and
`Pages.UsernameOrCustomTab_.Posts`/`Pages.User.UserId_.Posts` (which pass the
already-resolved profile `User`, restricting the feed to that user's own
posts and adding this module's own "Posts | <name>" heading, via
`Components.Pages.UserProfilePage.nameHeader`), mirroring how
`Components.Pages.UserProfilePage` is reused by `Pages.UsernameOrCustomTab_` and
`Pages.User.UserId_` themselves.

The feed pages as the reader scrolls: each source keeps the cursor for its next page
(`ServerFeed.next`), `Components.Pages.PostsPage.Paging` picks which loaded posts are fit to show and which
window of them is rendered, and the `<scroll-sentinel>` after (and, once posts were dropped, before) the
list asks for more -- see `postsListView`, `BottomReached`/`TopReached` and `syncAnimationsWith`.
-}

import Animation
import Browser.Dom
import Browser.Navigation
import Components.FederatedAuthors as FederatedAuthors exposing (FederatedAuthor)
import Components.MediaRenderer as MediaRenderer
import Components.Pages.PostsPage.Paging as Paging
import Components.Posts as Posts
import Components.QuotedLink as QuotedLink
import Components.Users exposing (usernameHref)
import Components.Users.ProfileHeading as ProfileHeading
import Dict exposing (Dict)
import Effect exposing (Effect)
import Grpc
import Html exposing (Html, a, button, div, h2, h3, input, option, p, select, span, text)
import Html.Attributes exposing (attribute, class, href, id, placeholder, selected, style, target, title, type_, value)
import Html.Events exposing (on, onClick, onInput, preventDefaultOn)
import Html.Keyed
import Http
import Json.Decode as Decode
import Ports
import Process
import Proto.Rellm.NavigationTab exposing (NavigationTab(..))
import Proto.Rellm exposing (Post, SyncDestination, User)
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.DefaultPostsSort exposing (DefaultPostsSort(..))
import Set exposing (Set)
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.BlueskyAccounts as BlueskyAccounts exposing (BlueskyAccount)
import Shared.AccountsPanel.DebugTab as DebugTab
import Shared.AccountsPanel.MastodonAccounts as MastodonAccounts exposing (MastodonAccount)
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.Breadcrumbs as Breadcrumbs
import Shared.Conversions as Conversions
import Shared.Countabilibar as Countabilibar
import Shared.CreateNewPanel as CreateNewPanel
import Shared.Federation.Bluesky as Bluesky
import Shared.Federation.Common exposing (BlueskyAuth, anonymousSearchHost, blueskyAuthFor)
import Shared.Federation.Mastodon as Mastodon
import Shared.MediaViewerPanel as MediaViewerPanel
import Shared.PostsCache as PostsCache
import Shared.QuoteLinks as QuoteLinks
import Shared.StarredPanel as StarredPanel
import Shared.Time as SharedTime
import Shared.UserPreferences as UserPreferences
import Task
import Time
import UI.Classes exposing (classes, hostnameToCSSClass, openClosedClass)
import UI.CustomNav as CustomNav
import UI.Flip
import UI.Glyph as Glyph
import Url.Builder



-- MODEL


type alias Model =
    { postsByServer : Dict String ServerFeed

    -- The `requestId` the next fetch `refetchFeeds` starts will be tagged with -- see `ServerFeed.requestId`.
    -- Model-wide (not per feed) so a source dropped and later re-added can never reuse an id an old,
    -- still-in-flight response is carrying.
    , nextRequestId : Int
    , postAnimations : Dict String PostAnimation
    , author : Maybe ( String, User )

    -- Extra profiles (beyond `author`) whose posts are fetched and shown alongside it -- only ever
    -- non-empty on `Components.Pages.UserProfilePage`'s embedded copy, set via
    -- `FederatedAuthorsChanged`. See `Components.FederatedAuthors`.
    , federatedAuthors : List FederatedAuthor

    -- Set only by `Components.Mastodon.MastodonUserProfilePage`/`BlueskyUserProfilePage`'s own embedded
    -- copy, to a `MastodonAccountFeed`/`BlueskyAuthorFeed` naming the one profile being viewed --
    -- see `relevantFeedSources`'s own doc on why this can't just reuse `author` (which is typed to a
    -- real Rellm `Proto.Rellm.User`, and whose own author-scoping is deliberately Rellm-only, see
    -- `relevantServers`). `Nothing` for every other caller.
    , profileFeedSource : Maybe FeedSource

    -- `True` for embedded copies of this model (`Pages.Home_`,
    -- `Components.Pages.UserProfilePage`, passed via `init`'s own
    -- `embeddedPage` argument) -- gates `setBreadcrumbsRoot` off entirely
    -- (see its own doc): an embedding page already owns `Shared.Breadcrumbs`
    -- itself, so this copy asserting a root of its own on every `update`
    -- (including every animation tick, e.g. from `postAnimations`) would
    -- otherwise fight the real owner for it. Mirrors
    -- `Components.Pages.EventsPage.Model.embeddedPage` exactly.
    , embeddedPage : Bool
    , navKey : Browser.Navigation.Key
    , path : String
    , searchText : String
    , context : PostContext
    , searchGeneration : Int

    -- Which of `recentPostsTabsView`'s two tabs is active -- see `PostsTab`'s own doc.
    , tab : PostsTab

    -- Whether the feed is "Recent Posts" (newest first, the default) or "Recently Popular Posts" --
    -- see `PostsSort`'s own doc. Persisted in the URL (`sort=popular`) like `tab`/`searchText`.
    , sort : PostsSort

    -- The sort the main server's `post_settings.default_sort` says to show absent a choice (see
    -- `configuredDefaultSort`), or `SortRecent` on profile-scoped copies. `pushUrl` leaves
    -- `sort` out of the URL exactly when `sort == serverDefaultSort`, so a link carries `sort=recent`
    -- only where the server's default is something else. Refreshed by `adoptServerDefaultSort`, since
    -- the server's configuration may only arrive after `init` (reconnecting persisted servers).
    , serverDefaultSort : PostsSort

    -- Whether `sort` came from a `?sort=` query param or `SortChanged` rather than
    -- `serverDefaultSort`; only an unchosen `sort` follows `serverDefaultSort` when that changes.
    , sortChosen : Bool

    -- The cutoff actually sent as `Components.Posts.fetchPosts`' own
    -- `publishedOrCreatedBefore` whenever `tab == PostsBeforeDate` (ignored
    -- entirely on `RecentPosts` -- see `refetchServers`'s own `fetchEffect`).
    -- Seeded at `init` from (in priority order) a `?published_before=` query
    -- param, then `Shared.UserPreferences.postsBefore` (the last cutoff the
    -- user actually typed in, persisted by `PublishedBeforeDebounceElapsed`
    -- -- a query param never writes it back, see that field's own doc), and
    -- only falls back to `Nothing` (resolved to "now" once `GotNow` fires,
    -- see its own doc) when neither is available -- mirrors
    -- `Components.Pages.EventsPage.Model.endsAfter`'s own "don't fetch
    -- before a real cutoff exists" doc, just seeded once rather than kept
    -- live.
    , publishedBefore : Maybe Time.Posix

    -- Debounces `PublishedBeforeInputChanged` (500ms) -- mirrors
    -- `Components.Pages.EventsPage.Model.endsAfterInputGeneration` exactly,
    -- just for this page's own date input.
    , publishedBeforeInputGeneration : Int

    -- Whether `postCardView` shows each card's `Posts.postSyncDestinationsView`
    -- -- defaults to `False` (`init`), set via `ShowSyncDestinationsChanged`.
    -- `Components.Pages.UserProfilePage`'s embedded copy keeps this in sync
    -- with its own `eventSyncDestinationsExpanded` section toggle; no other
    -- caller ever sets it, so it stays `False` (and this line doesn't render)
    -- everywhere else. Mirrors `Components.Pages.EventsPage.Model.showSyncDestinations`
    -- exactly -- Posts have no equivalent of `EventsPage`'s own `showSyncSources`,
    -- since there's no "Post Sync Source" concept.
    , showSyncDestinations : Bool

    -- Threaded straight into `Posts.postCard`'s own `availableSyncDestinations`
    -- param (see that function's own doc) -- set once at `init` (unlike
    -- `showSyncDestinations`, this only ever needs to change when the whole
    -- page gets re-inited anyway, since it comes from a resolved `User`, not
    -- a live UI toggle). `Nothing` for every caller except
    -- `Components.Pages.UserProfilePage`, which passes `Just user.syncDestinations`
    -- -- see `init`'s own doc. Mirrors `Components.Pages.EventsPage.Model.availableSyncDestinations`.
    , availableSyncDestinations : Maybe (List SyncDestination)

    -- `Submitting`/`SubmitFailed` push status per `postId ++ "|" ++
    -- destinationId` (many posts on screen at once) -- drives the
    -- `isPushing`/`pushError` closures `postCardView` builds for
    -- `Posts.postCard`. Mirrors `Components.Pages.EventsPage.Model.pushStatuses`
    -- exactly.
    , pushStatuses : Dict String SubmitStatus

    -- Whether the "Export" button's RSS/Atom-subscription-link popover (see
    -- `exportButtonView`) is currently open -- mirrors
    -- `Components.Pages.EventsPage.Model.exportPopoverOpen` exactly, just for RSS/Atom links
    -- instead of one ICS link.
    , exportPopoverOpen : Bool

    -- Whether `cacheAlertView`'s popover is open.
    , cachePopoverOpen : Bool

    -- The servers/users `Shared.Countabilibar` had unchecked as of this page's last `update` (see
    -- `applyHidden`) -- always `Countabilibar.noneHidden` for a feed scoped to one profile, which hiding
    -- would only blank. `syncAnimations` (which has no `Shared.Model`) filters by it, and
    -- `relevantServers`/`fetchRellmPosts` leave a hidden server out entirely, resp. ask each server to
    -- leave its hidden users out.
    , hidden : Countabilibar.Hidden

    -- Which of the popover's two "Copy X Link" buttons (if either) most recently fired within
    -- the last 5s -- shows "Link Copied!" on that one specifically (unlike
    -- `Components.Pages.EventsPage.Model.copyLinkCopied`'s plain `Bool`, since there are two
    -- separate links/buttons here to disambiguate between). `copyLinkGeneration` mirrors that
    -- same debounce convention exactly -- see its own doc.
    , copyLinkCopied : Maybe ExportFeedKind
    , copyLinkGeneration : Int

    -- Which slice of the loaded posts is rendered -- see `Paging.Window`. Grows as the reader reaches
    -- the bottom (`BottomReached`), drops posts from the top once there are `Paging.maxRendered` and
    -- brings them back when the reader reaches the top again (`TopReached`). Reset to the first
    -- `Paging.revealStep` whenever the feed is replaced by a different one (`resetWindow`).
    , window : Paging.Window

    -- `True` from the moment posts are added until their enter animation has had time to finish
    -- (`RevealSettled`): the end-of-list sentinels ignore the reader still "being at the bottom" meanwhile,
    -- since the entering posts start collapsed and would otherwise read as an almost empty list that
    -- needs yet more posts. `revealGeneration` is `copyLinkGeneration`'s stale-timer guard, again.
    , revealing : Bool
    , revealGeneration : Int

    -- The current time as this page last learned it (`GotNow` at `init`, then every `Tick`) -- unlike
    -- `Shared.time.now`, which is only read once at startup. What cache ages (`staleCacheSince`) and expiry
    -- (`expireCached`) are measured against; `Nothing` until the first answer.
    , now : Maybe Time.Posix

    -- What `syncAnimations` last found at either end of the rendered posts, for `postsListView` (which
    -- shouldn't re-derive the whole ordered list on every animation frame) -- see `Edges`.
    , edges : Edges
    }


{-| Whether there is more of the feed beyond the rendered posts -- `above`: posts dropped from the top that
scrolling up brings back; `below`: loaded posts not yet rendered, or a source with pages (or a first
response) still to come. `total` is how many posts are loaded and fit to show -- along with the other two,
what `scrollTokens` changes with.
-}
type alias Edges =
    { above : Bool
    , below : Bool
    , total : Int
    }


{-| Which feed format a `CopyLinkClicked`/the popover's own link `<a>` refers to -- RSS
(`GET /rss.xml`) or Atom (`GET /atom.xml`, see `backend/src/web/rss_subscription.rs`/
`atom_subscription.rs`).
-}
type ExportFeedKind
    = Rss
    | Atom


{-| Mirrors `Components.Pages.EventsPage.SubmitStatus`/`Pages.Event.PostId_.SubmitStatus`
exactly -- see `Model.pushStatuses`.
-}
type SubmitStatus
    = Submitting
    | SubmitFailed String


type Msg
    = GotFeedPosts String Int FeedResult
    | Tick Time.Posix
    | Animate Animation.Msg
    | RemovePost String
    | SharedMsg Shared.Msg
    | SearchTextChanged String
    | SearchDebounceElapsed Int
    | ContextChanged String
    | ClearSearchClicked
      -- Switches `model.tab` -- a no-op if already active. Mirrors
      -- `Components.Pages.EventsPage.TabChanged` in spirit: no shared
      -- layout/animation to slide between, just a different fetch cutoff, so
      -- this just updates `model.tab`/refetches/persists the URL directly --
      -- except switching to `PostsBeforeDate` for the very first time (no
      -- `model.publishedBefore` yet) instead seeds one via `GotNow` first.
      -- See `recentPostsTabsView`.
    | TabChanged PostsTab
    | SortChanged PostsSort
      -- `Task.perform GotNow Time.now`'s result, fired only when
      -- `PostsBeforeDate` is selected with no `model.publishedBefore` yet
      -- (see `TabChanged`) -- seeds it with the current time (a sensible
      -- starting cutoff the user can then dial back) and fetches.
    | GotNow Time.Posix
      -- The `PostsBeforeDate` tab's `<input type="datetime-local">` firing --
      -- mirrors `Components.Pages.EventsPage.EndsAfterInputChanged` exactly,
      -- just against this page's own `publishedBefore`/`publishedBeforeInputGeneration`.
    | PublishedBeforeInputChanged String
      -- `PublishedBeforeInputChanged`'s debounce timer elapsing -- mirrors
      -- `Components.Pages.EventsPage.EndsAfterDebounceElapsed`'s own stale-
      -- generation guard, and (once settled) also persists
      -- `model.publishedBefore` as `Shared.UserPreferences.postsBefore`.
    | PublishedBeforeDebounceElapsed Int
      -- Sets `model.showSyncDestinations` -- driven by
      -- `Components.Pages.UserProfilePage`'s own "Sync Destinations"
      -- section-expanded toggle (see `Model.showSyncDestinations`'s own doc),
      -- not by anything in this page's own UI.
    | ShowSyncDestinationsChanged Bool
      -- Replaces `model.federatedAuthors` -- see `federatedAuthorsChanged`.
    | FederatedAuthorsChanged (List FederatedAuthor)
      -- The Push button on a card's `Posts.postCard`-rendered sync
      -- destination row (see `Model.availableSyncDestinations`'s own doc) --
      -- host/postId/syncDestinationId, keyed into `Model.pushStatuses` via
      -- `pushStatusKey`. Mirrors `Components.Pages.EventsPage.PushOccasionToDestination`
      -- exactly.
    | PushPostToDestination String String String
    | GotPushResult String String String (Result Grpc.Error ( Maybe AccountsPanel.Msg, Post ))
      -- Opens/closes the "Export" button's RSS/Atom-subscription-link popover (see
      -- `exportButtonView`) -- mirrors `Components.Pages.EventsPage.ExportClicked`/
      -- `ExportPopoverClosed` exactly.
    | ExportClicked
    | ExportPopoverClosed
      -- Opens/closes `cacheAlertView`'s popover.
    | CacheAlertClicked
    | CacheAlertClosed
      -- Copies `feedUrl kind`'s link to the clipboard via `Ports.copyToClipboard` and shows
      -- "Link Copied!" on that one button for 5s -- mirrors
      -- `Components.Pages.EventsPage.CopyLinkClicked`/`CopyLinkCopyTimeoutElapsed` exactly, just
      -- carrying which of the two links (`ExportFeedKind`) was copied.
    | CopyLinkClicked ExportFeedKind
    | CopyLinkCopyTimeoutElapsed Int
      -- The sentinel after the last rendered post scrolled into (or near) view -- show more, loading
      -- the next page of whichever sources have run dry. See `postsListView`.
    | BottomReached
      -- The sentinel before the first rendered post did, while posts above it were dropped -- bring
      -- them back.
    | TopReached
      -- The "Return to top" button, shown while posts are dropped from the top: brings them all back
      -- (trimming the same amount from the bottom) and scrolls to the top.
    | ReturnToTopClicked
    | RevealSettled Int


type ServerPosts
    = Loading
    | Loaded (List Post)
    | Failed


{-| `accountId` is the enabled account (if any) the posts were/are being
fetched with, so a later account enable/disable on the same server can be
detected as "the acting credential changed" and trigger a re-fetch.
-}
type alias ServerFeed =
    { status : ServerPosts
    , accountId : Maybe String

    -- The real server host the posts came from -- `postsByServer`'s own key is `feedSourceKey`,
    -- which for a `RellmFederatedAuthor` isn't just the host (two profiles can share one).
    , host : String

    -- The id of the fetch whose response this feed is waiting on (see `Model.nextRequestId`). A response
    -- carrying any other id is stale -- e.g. an older text search that finished after a newer one (or
    -- after the search was cleared) -- and is dropped by `GotFeedPosts` rather than overwriting the
    -- current results.
    , requestId : Int

    -- The `GetPostsRequest.excluded_author_user_ids` the fetch behind `status` was sent with -- a
    -- different set now (someone was hidden or unhidden in `Shared.Countabilibar`) means a refetch, same
    -- as a changed `accountId` does.
    , excludedAuthorIds : List String

    -- Whether a fetch is in flight -- including a refetch of an already-`Loaded` feed, whose `status`
    -- stays as it was meanwhile (see `refetchFeeds`). `Countabilibar` counts leave such a feed's host
    -- alone until it settles -- see `pendingHosts`.
    , refreshing : Bool

    -- The cursor that asks this source for the page after the posts in `status`: a Rellm server's
    -- next `page` number, a Mastodon `max_id`/`offset`, a Bluesky `cursor` -- each one's own business,
    -- see `fetchFeedSource`. `Nothing` once the source has nothing left (or while it has not answered).
    , next : Maybe String

    -- Whether the fetch in flight (`requestId`) is a later page to append to `status`'s posts
    -- (`loadMoreFeeds`) rather than a first page to replace them with (`refetchFeeds`).
    , loadingMore : Bool

    -- How many posts the source's first page held in this `context` -- what `PostAnimation.rank` is a
    -- fraction of. Fixed when the first page arrives, so ranks of posts already on screen don't shift
    -- when later pages are appended.
    , rankBase : Int

    -- When this source's first page arrived (what a cached feed's age is counted from, see
    -- `Shared.PostsCache`), and whether the posts are still the ones restored from that cache -- a refetch
    -- landing replaces them with fresh ones (`cacheAlertView`).
    , fetchedAt : Maybe Time.Posix
    , fromCache : Bool
    }


{-| One source `postsByServer` can hold a feed for -- a real Rellm server (federating in the usual
way, `RellmServer`), or a Mastodon instance/Bluesky account translated client-side (see
`Shared.Federation.Mastodon`/`Bluesky`). Unifies what used to be two entirely separate
fetch-and-store paths (`postsByServer`/`GotServerPosts`/`fetchNewServers`/`refetchServers` vs.
`federatedPosts`/`GotFederatedPosts`/`fetchFederatedPosts`) into one, since both are ultimately
"fetch some posts for a host key, store them under that key, let `syncAnimations` render them" --
they just reach different APIs, with different capabilities, to do it. See `feedSourceKey`/
`feedSourceAccountId`/`fetchFeedSource` for where the three cases actually diverge.
-}
type FeedSource
    = RellmServer RellmServer
    | RellmFederatedAuthor RellmServer String
    | MastodonInstance String
    | BlueskyFeed BlueskyAccount
    | BlueskyAppViewFeed String
    | MastodonAccountFeed { instanceHost : String, accountId : String, username : String }
    | BlueskyAuthorFeed { handle : String }


{-| `postsByServer`'s key for a given `FeedSource` -- a real server's own `frontendHost`, or a
synthetic `"mastodon:"`/`"bluesky:"`-prefixed key that can never collide with one, mirroring
`Shared.Federation.Mastodon`/`Bluesky`'s own `Post.id` namespacing for the same reason.
`MastodonAccountFeed`/`BlueskyAuthorFeed` deliberately reuse the exact same `"mastodon:" ++
instanceHost`/`"bluesky:" ++ handle` shapes `MastodonInstance`/`BlueskyFeed` already use (rather than
some third, profile-specific prefix): the key doubles as every card's own `postServerHost` (see
`postCardView`), and clicking through to one of these posts individually needs to build an href
`Components.Users.parseFederatedUserId`/`Components.Posts.parseFederatedPostId` can actually parse
back -- both only ever look at the `"mastodon:"`/`"bluesky:"` prefix itself, so reusing it here is
what makes that round-trip work, not an accident.
-}
feedSourceKey : FeedSource -> String
feedSourceKey source =
    case source of
        RellmServer server ->
            server.frontendHost

        RellmFederatedAuthor server userId ->
            server.frontendHost ++ "/user/" ++ userId

        MastodonInstance host ->
            "mastodon:" ++ host

        BlueskyFeed account ->
            "bluesky:" ++ account.handle

        BlueskyAppViewFeed host ->
            "bluesky:" ++ host

        MastodonAccountFeed ref ->
            "mastodon:" ++ ref.instanceHost

        BlueskyAuthorFeed ref ->
            "bluesky:" ++ ref.handle


{-| The acting credential a `FeedSource`'s feed is fetched with, if any -- a real server's enabled
account, or always `Nothing` for Mastodon/Bluesky, since neither is ever refetched on a credential
change the way a Rellm account is (browsing/reading Mastodon needs no sign-in at all; a Bluesky
account's token doesn't change without a full reconnect, which itself removes and re-adds the
account under a new key). `Nothing == Nothing` is exactly what makes `fetchNewFeeds` treat an
already-fetched federated source as unchanged forever -- except a _newly_ added instance/account
(not yet a key in `postsByServer` at all) now gets picked up live by the same `Poll`/`SharedMsg`
events real servers already use, rather than waiting for a fresh visit to this page the way the old,
separate `fetchFederatedPosts` (fired once, from `init`, only) did.
-}
feedSourceAccountId : Shared.Model -> FeedSource -> Maybe String
feedSourceAccountId shared source =
    case source of
        RellmServer server ->
            RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts server.frontendHost
                |> Maybe.map RellmAccounts.rellmAccountId

        RellmFederatedAuthor server _ ->
            RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts server.frontendHost
                |> Maybe.map RellmAccounts.rellmAccountId

        MastodonInstance _ ->
            Nothing

        BlueskyFeed _ ->
            Nothing

        BlueskyAppViewFeed _ ->
            Nothing

        MastodonAccountFeed _ ->
            Nothing

        BlueskyAuthorFeed _ ->
            Nothing


{-| One `FeedSource`'s fetch settling, normalized across the real-server (`Grpc.Error`/
`GetPostsResponse`) and Mastodon/Bluesky (`Http.Error`/plain `List Post`) shapes -- neither error
type's actual content is used anywhere once a fetch fails (see `GotFeedPosts`'s `FeedFailed`
branch), so there's nothing lost by discarding the distinction.
-}
type FeedResult
    = FeedLoaded (List Post) (Maybe String) (Maybe AccountsPanel.Msg)
    | FeedFailed (Maybe AccountsPanel.Msg)


{-| How many posts a real server answers one `GetPosts` page with (`PAGE_SIZE` in
`backend/src/rpcs/posts/get_posts.rs`). Only a server that predates `GetPostsResponse.has_next_page` makes this
matter: it can't say whether a page is the last one, so a page this long is taken to have a successor.
-}
rellmPageSize : Int
rellmPageSize =
    200


{-| `page` is the page this response answers (see `Posts.fetchPosts`); the cursor for the next one is the
following page number, unless the server says there is none (`has_next_page`) -- or, for a server that doesn't say,
this page came back short (the end).
-}
fromServerResult : Int -> Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Rellm.GetPostsResponse ) -> FeedResult
fromServerResult page result =
    case result of
        Ok ( maybeAccountsPanelMsg, response ) ->
            FeedLoaded response.posts (nextPageCursor page response) maybeAccountsPanelMsg

        Err _ ->
            FeedFailed Nothing


{-| The cursor of the page after `page` (see `fromServerResult`): the next page number as a string, or `Nothing` when this
was the last page. Believes the server's `has_next_page`; only a server that doesn't send it makes a full page the sign of
a next one.
-}
nextPageCursor : Int -> Proto.Rellm.GetPostsResponse -> Maybe String
nextPageCursor page response =
    if
        case response.hasNextPage of
            Just known ->
                known

            Nothing ->
                List.length response.posts >= rellmPageSize
    then
        Just (String.fromInt (page + 1))

    else
        Nothing


fromFederatedResult : Result Http.Error ( List Post, Maybe String ) -> FeedResult
fromFederatedResult result =
    case result of
        Ok ( posts, next ) ->
            FeedLoaded posts next Nothing

        Err _ ->
            FeedFailed Nothing


{-| `BlueskyFeed`'s own `FeedResult` conversion -- unlike `fromFederatedResult`, this needs `account`
(the credential the request was fired with) alongside the raw `Result`, since
`BlueskyAccounts.performWithBlueskyAccount` may have silently rotated its tokens (a successful
refresh-and-retry, see that function's own doc) or exhausted its retry entirely (a `needsReauth`-worthy
failure, see `BlueskyAccounts.isReauthError`) -- either way something needs to reach
`Shared.AccountsPanel`'s own persisted `blueskyAccounts`, which this page has no direct write access
to. Piggybacks on the same `Maybe AccountsPanel.Msg` channel `fromServerResult` already uses for a
Rellm server's own token refresh, so `GotFeedPosts`'s handling doesn't need a federated-specific case.
-}
fromBlueskyResult : BlueskyAccount -> Result Http.Error ( BlueskyAccount, ( List Post, Maybe String ) ) -> FeedResult
fromBlueskyResult account result =
    case result of
        Ok ( refreshedAccount, ( posts, next ) ) ->
            FeedLoaded posts
                next
                (if refreshedAccount.accessToken == account.accessToken then
                    Nothing

                 else
                    Just (AccountsPanel.BlueskyAccountRefreshed refreshedAccount)
                )

        Err err ->
            FeedFailed
                (if BlueskyAccounts.isReauthError err then
                    Just (AccountsPanel.MarkBlueskyAccountNeedsReauth account.handle account.refreshToken)

                 else
                    Nothing
                )


{-| `fromBlueskyResult` for a Mastodon account's authenticated fetch -- forwards a rotated token pair
(`MastodonAccountRefreshed`) or an exhausted refresh (`MarkMastodonAccountNeedsReauth`) to
`Shared.AccountsPanel`, which owns the persisted accounts.
-}
fromMastodonResult : MastodonAccount -> Result Http.Error ( MastodonAccount, ( List Post, Maybe String ) ) -> FeedResult
fromMastodonResult account result =
    case result of
        Ok ( refreshedAccount, ( posts, next ) ) ->
            FeedLoaded posts
                next
                (if refreshedAccount.accessToken == account.accessToken then
                    Nothing

                 else
                    Just (AccountsPanel.MastodonAccountRefreshed refreshedAccount)
                )

        Err err ->
            FeedFailed
                (if MastodonAccounts.isReauthError err then
                    Just (AccountsPanel.MarkMastodonAccountNeedsReauth account.instanceHost account.accessToken)

                 else
                    Nothing
                )


{-| A post's fade in/out state, keyed in `postAnimations` by `postAnimationKey`
so it survives independently of `postsByServer` -- see that dict's own doc
comment for why: a server being disabled (or re-fetched under a different
account) drops/replaces its posts in `postsByServer` immediately, but a
`removing` `flip` entry here keeps rendering its last-known `post`/`host`
until its fade-out finishes, instead of the post just vanishing. See
`UI.Flip` for what `flip` itself drives.
-}
type alias PostAnimation =
    { host : String
    , post : Post
    , flip : UI.Flip.State Msg

    -- Where `post` sat in its own source's response, as a fraction (0 = first, approaching 1 = last).
    -- Sources can be ranked rather than chronological (`SortPopular`: a real server's
    -- `RECENTLY_POPULAR_POSTS`, Mastodon's trends, Bluesky's What's Hot), and `postsByServer` is a
    -- `Dict`, so the order a response arrived in would otherwise be lost. A fraction (not the raw index)
    -- so sources of different lengths interleave fairly: every source's top post comes first, and so on
    -- -- see `postsListView`.
    , rank : Float
    }


{-| Which of `recentPostsTabsView`'s two tabs is active -- `RecentPosts` (the
default) is this page's original, unfiltered-by-time feed; `PostsBeforeDate`
filters by a fixed, user-picked `model.publishedBefore` cutoff, sent as
`GetPostsRequest.published_or_created_before` (see
`backend/src/rpcs/posts/get_posts.rs`) -- editable via its own
`<input type="datetime-local">`. Persisted to the URL as a `published_before`
query param (see `pushUrl`) -- its mere presence/absence on load is what
`init` uses to decide which tab to start on, mirroring
`Components.Pages.EventsPage.EventsTab`/`?ends_after=` exactly. Only ever
shown (via `recentPostsTabsView`) on the standalone, unfiltered Posts page
(`model.author == Nothing`, `not model.embeddedPage`) -- see that view's own
doc for why.
-}
type PostsTab
    = RecentPosts
    | PostsBeforeDate


{-| How the feed is ordered, chosen with `sortSelectView` (the "Recent Posts"/"Recently Popular Posts"
`<select>` that stands in for the old static "Recent Posts" heading, on the standalone page's first tab
and on `Pages.Home_`/`Components.Pages.UserProfilePage`'s embedded copies):

  - `SortRecent` (the default unless the server's `post_settings.default_sort` says otherwise, see
    `configuredDefaultSort`) -- newest first, from everyone: a real server's `ALL_ACCESSIBLE_POSTS`,
    Mastodon's local public timeline, the Bluesky network's latest posts (connected account or not).
  - `SortPopular` -- "what's popular lately": a real server's `RECENTLY_POPULAR_POSTS` (stars and
    responses, decayed by age -- see that listing type's doc comment), Mastodon's `trends/statuses`,
    Bluesky's "What's Hot" feed.
  - `SortFollowing` -- only what the signed-in accounts follow, newest first: a real server's
    `FOLLOWING_POSTS` (needs a Rellm account on that server), a connected Mastodon account's home timeline,
    a connected Bluesky account's home timeline. Anonymous sources (browsed Mastodon instances, Bluesky
    AppViews, servers with no account) contribute nothing. The option is only offered while signed in
    somewhere (`followingAvailable`), and only on the unscoped feed (`model.author == Nothing`); it also
    honors the "Posts Before" cutoff and falls back to everyone's posts while searching (`isFollowingListing`).

`SortPopular` only applies on the `RecentPosts` tab and while there's no search text, on every platform:

  - "Posts Before <date>" with no search text is newest-first before the date.
  - With search text (either tab) it's the most relevant matches -- on "Posts Before", only those posted
    before the date. A Mastodon instance's public timeline can't be searched anonymously, so Mastodon
    contributes nothing while searching.

Real servers take the cutoff natively (`published_or_created_before`), Mastodon via a snowflake `max_id`
(`Mastodon.maxIdBefore`), Bluesky's search via `until`, and a connected Bluesky account's home timeline by
filtering a larger page (it has no "before" parameter, so a cutoff far in the past shows little).
-}
type PostsSort
    = SortRecent
    | SortPopular
    | SortFollowing


{-| `author`, if given, restricts the feed to that user's own posts (see
`Components.PostCard.fetchRecentPosts`) and adds a "Posts | <name>"
heading (see `view`) -- `Pages.Home_` passes `Nothing`,
`Pages.UsernameOrCustomTab_.Posts`/`Pages.User.UserId_.Posts` pass their
already-resolved profile `User` paired with the host it was resolved from
(`Components.Users.Resolver`'s own `targetHost`, resolved before ever calling
this, so this module never needs to fetch the `User` itself -- it only needs
the host alongside it to look up that server's `RellmServer`/signed-in
`Account` for `authorHeadingView`'s avatar).

`navKey`/`path`, from the calling page's own `Request`, are what let
`searchRowView`'s search box/context chooser and `recentPostsTabsView`'s date
input persist `search_text`/`context`/`published_before` as URL query params
(see `pushUrl`) without this module needing to know which page-specific
`Gen.Params.*` type that `Request` is actually parameterized over -- every
caller's `Request.key`/`Request.url.path` fit this regardless. `query`, that
same `Request`'s already-parsed `.query`, seeds `searchText`/`context`/`tab`/
`publishedBefore` back out of the URL on load, so a shared/reloaded link
reproduces the same search/cutoff.

`embeddedPage` is `True` only for `Pages.Home_`'s and
`Components.Pages.UserProfilePage`'s own embedded copies -- see
`Model.embeddedPage`'s own doc.

`availableSyncDestinations` seeds `Model.availableSyncDestinations` directly -- `Nothing` for
every caller except `Components.Pages.UserProfilePage`, which passes `Just user.syncDestinations`.
Mirrors `Components.Pages.EventsPage.init`'s own trailing param exactly.

`profileFeedSource` seeds `Model.profileFeedSource` directly -- `Nothing` for every caller except
`Components.Mastodon.MastodonUserProfilePage`/`BlueskyUserProfilePage`, which pass `Just` a
`MastodonAccountFeed`/`BlueskyAuthorFeed` naming the one profile being viewed. See that field's own
doc for why this couldn't just reuse `author` instead.

-}
init : Shared.Model -> Maybe ( String, User ) -> Browser.Navigation.Key -> String -> Dict String String -> Bool -> Maybe (List SyncDestination) -> Maybe FeedSource -> ( Model, Effect Msg )
init shared author navKey path query embeddedPage availableSyncDestinations profileFeedSource =
    let
        explicitSort : Maybe PostsSort
        explicitSort =
            Dict.get "sort" query |> Maybe.andThen postsSortFromParam

        initialDefaultSort : PostsSort
        initialDefaultSort =
            if usesServerDefaultSort author profileFeedSource then
                configuredDefaultSort shared

            else
                SortRecent

        ( tab, publishedBefore ) =
            case Dict.get "published_before" query |> Maybe.andThen Conversions.posixFromIsoUtcString of
                Just cutoff ->
                    ( PostsBeforeDate, Just cutoff )

                Nothing ->
                    ( RecentPosts, shared.userPreferences.postsBefore )

        unfetched : Model
        unfetched =
                { postsByServer = Dict.empty
                , nextRequestId = 0
                , postAnimations = Dict.empty
                , author = author
                , federatedAuthors = []
                , profileFeedSource = profileFeedSource
                , embeddedPage = embeddedPage
                , navKey = navKey
                , path = path
                , searchText = Dict.get "search_text" query |> Maybe.withDefault ""
                , context = Dict.get "context" query |> Maybe.andThen postContextFromParam |> Maybe.withDefault POST
                , searchGeneration = 0
                , tab = tab
                , sort = Maybe.withDefault initialDefaultSort explicitSort
                , serverDefaultSort = initialDefaultSort
                , sortChosen = explicitSort /= Nothing
                , publishedBefore = publishedBefore
                , publishedBeforeInputGeneration = 0
                , showSyncDestinations = False
                , availableSyncDestinations = availableSyncDestinations
                , pushStatuses = Dict.empty
                , exportPopoverOpen = False
                , cachePopoverOpen = False
                , hidden =
                    if author /= Nothing || profileFeedSource /= Nothing then
                        Countabilibar.noneHidden

                    else
                        Countabilibar.hidden shared.countabilibar
                , copyLinkCopied = Nothing
                , copyLinkGeneration = 0
                , window = Paging.initialWindow
                , revealing = False
                , revealGeneration = 0
                , now = Nothing
                , edges = { above = False, below = False, total = 0 }
                }

        -- Going back to this feed (see `Shared.PostsCache`): its posts and window come back as they were, without
        -- being fetched or animated in -- a source that is not up to date (another account is acting on its server
        -- now, say) is fetched again by `fetchNewFeeds` below like any other.
        restored : Maybe PostsCache.Snapshot
        restored =
            PostsCache.restorable path (settingsOf unfetched) shared.postsCache

        ( fetchedModel, fetchEffect ) =
            fetchNewFeeds shared (restored |> Maybe.map (\snapshot -> seedFromSnapshot snapshot unfetched) |> Maybe.withDefault unfetched)
    in
    -- Closes any open panel (Accounts, Starred, etc.) unconditionally on
    -- load -- `setBreadcrumbsRoot` below only does this as a side effect of
    -- actually changing `shared.breadcrumbs.root` (see `Shared.update`'s
    -- `SetRoot` branch), which is a no-op for two pages that share a root,
    -- e.g. landing here right after `/people` while both are still
    -- `FromServerHost mainFrontendHost`. Mirrors
    -- `Components.Pages.UserProfilePage.init`'s own unconditional close.
    --
    -- Also unconditionally kicks off `Task.perform GotNow Time.now` (even
    -- while `tab == RecentPosts`, and even when a `?published_before=` query
    -- param or `Shared.UserPreferences.postsBefore` already resolved one) so
    -- `model.publishedBefore` is seeded with the page's own load time before
    -- the user ever switches to `PostsBeforeDate` -- otherwise
    -- `recentPostsTabsView`'s date input would flash its `Time.millisToPosix
    -- 0` fallback (the Unix epoch, so 1969/1970 depending on the viewer's
    -- own time zone) for the brief window between that switch and `GotNow`
    -- resolving. `GotNow`'s own `model.publishedBefore == Nothing` guard is
    -- what makes this a no-op once a query-param/preference cutoff (or a
    -- still-in-flight earlier `GotNow`) has already claimed it.
    ( fetchedModel
    , Effect.batch
        [ fetchEffect
        , Effect.fromShared Shared.CloseAllPanels
        , setBreadcrumbsRoot shared fetchedModel
        , Task.perform GotNow Time.now |> Effect.fromCmd

        -- Whoever initialises first takes the chance to restore; a later `init` (a profile re-initialising its
        -- embedded feed) starts fresh.
        , if shared.postsCache.restoring then
            Effect.fromShared (Shared.PostsCacheMsg PostsCache.ConsumeRestore)

          else
            Effect.none

        -- The card that was clicked goes back to where it was on screen.
        , if restored /= Nothing then
            Ports.restoreListAnchor path |> Effect.fromCmd

          else
            Effect.none
        ]
    )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 30000 Tick
        , UI.Flip.subscription Animate (List.map .flip (Dict.values model.postAnimations))
        ]



-- UPDATE


{-| Lets `Main` forward a `Shared.Msg` that didn't originate from this page
(see `Main.notifyPageOfSharedMsg`) into `update`'s `SharedMsg` branch, without
exposing the `SharedMsg` constructor itself (and thus every other constructor
of this otherwise-opaque `Msg`) outside this module.
-}
fromShared : Shared.Msg -> Msg
fromShared =
    SharedMsg


{-| Lets a sibling page (`Pages.Home_`, keeping its embedded `EventsPage`'s search box in sync
with this module's own `model.searchText` behind the scenes -- see that module's own
`searchTextChanged` and `Pages.Home_.update`'s cross-sync) feed a search-text change in from
outside exactly as if the user had typed it into this module's own (on `Pages.Home_`, hidden --
see `view`'s `showSearchRow`) search box -- same `SearchTextChanged`/`SearchDebounceElapsed`
round-trip, same independent debounce timer, without exposing the `SearchTextChanged` constructor
itself (and thus every other constructor of this otherwise-opaque `Msg`) outside this module.
-}
searchTextChanged : String -> Msg
searchTextChanged =
    SearchTextChanged


{-| Lets `Components.Pages.UserProfilePage` keep this page's `showSyncDestinations` in sync with
its own "Sync Destinations" section-expanded toggle, the same way `searchTextChanged` lets
`Pages.Home_` feed in a search-text change -- without exposing the `ShowSyncDestinationsChanged`
constructor itself (and thus every other constructor of this otherwise-opaque `Msg`) outside this
module. Mirrors `Components.Pages.EventsPage.showSyncDestinationsChanged` exactly.
-}
showSyncDestinationsChanged : Bool -> Msg
showSyncDestinationsChanged =
    ShowSyncDestinationsChanged


{-| Replaces the extra profiles (beyond `author`) this feed also shows -- driven by
`Components.Pages.UserProfilePage`'s own federation toggle and its loaded `federatedProfiles`
(see `Components.FederatedAuthors`). Mirrors `showSyncDestinationsChanged`'s own reason for
existing: exposes this one message without exposing `Msg`'s constructors.
-}
federatedAuthorsChanged : List FederatedAuthor -> Msg
federatedAuthorsChanged =
    FederatedAuthorsChanged


update : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
update shared msg model =
    let
        ( hiddenModel, hiddenEffect ) =
            applyHidden shared model

        ( clockedModel, clockEffect ) =
            applyClock shared msg hiddenModel

        ( innerModel, effect ) =
            updateInner shared msg clockedModel

        ( newModel, revealEffect ) =
            trackReveal msg innerModel
    in
    ( newModel
    , Effect.batch
        [ hiddenEffect
        , clockEffect
        , effect
        , revealEffect
        , storeEffect msg newModel
        , holdScrollEffect msg model newModel
        , setBreadcrumbsRoot shared newModel
        , quoteRequestEffect shared newModel
        , countabilibarEffect shared msg newModel
        ]
    )


{-| Takes the time from the messages that carry it into `model.now`, and -- on the first, right after `init` --
gives up any restored feed older than `PostsCache.expiryMs` (the page only learns the time after it starts, so
that is the earliest it can tell): such posts are dropped, the window starts over and the sources are fetched
again, and the snapshot is forgotten.
-}
applyClock : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
applyClock shared msg model =
    case msg of
        Tick now ->
            ( { model | now = Just now }, Effect.none )

        GotNow now ->
            let
                stale : Dict String ServerFeed
                stale =
                    model.postsByServer
                        |> Dict.filter (\_ feed -> feed.fromCache && PostsCache.expired now feed.fetchedAt)

                clocked : Model
                clocked =
                    { model | now = Just now }
            in
            if Dict.isEmpty stale then
                ( clocked, Effect.none )

            else
                let
                    ( refetchedModel, refetchEffect ) =
                        fetchNewFeeds shared
                            ({ clocked | postsByServer = Dict.diff clocked.postsByServer stale }
                                |> resetWindow
                                |> syncAnimations
                            )
                in
                ( refetchedModel
                , Effect.batch [ refetchEffect, Effect.fromShared (Shared.PostsCacheMsg (PostsCache.Evict model.path)) ]
                )

        _ ->
            ( model, Effect.none )


{-| What `PostsCache` needs to know to tell whether a snapshot fits this feed as it starts.
-}
settingsOf : Model -> PostsCache.Settings
settingsOf model =
    { searchText = model.searchText
    , context = model.context
    , sort = postsSortParam model.sort
    , publishedBefore =
        if model.tab == PostsBeforeDate then
            Maybe.map Time.posixToMillis model.publishedBefore

        else
            Nothing
    }


{-| The feed as `Shared.PostsCache` keeps it: every source with posts loaded, and the window -- `Nothing` while there
are none.
-}
snapshotOf : Model -> Maybe PostsCache.Snapshot
snapshotOf model =
    let
        -- Only what is safe to bring back as finished -- see `PostsCache.isCacheable`.
        cacheable : Dict String ServerFeed
        cacheable =
            Dict.filter PostsCache.isCacheable model.postsByServer

        feeds : Dict String PostsCache.CachedFeed
        feeds =
            cacheable
                |> Dict.toList
                |> List.filterMap
                    (\( key, feed ) ->
                        case feed.status of
                            Loaded posts ->
                                Just
                                    ( key
                                    , { posts = posts
                                      , accountId = feed.accountId
                                      , host = feed.host
                                      , excludedAuthorIds = feed.excludedAuthorIds
                                      , next = feed.next
                                      , rankBase = feed.rankBase
                                      , fetchedAt = feed.fetchedAt
                                      }
                                    )

                            _ ->
                                Nothing
                    )
                |> Dict.fromList
    in
    if Dict.isEmpty feeds then
        Nothing

    else
        Just
            { feeds = feeds

            -- A window that starts at a post of a feed left out starts at the next one that stays.
            , window =
                PostsCache.keepWindowOn
                    (orderedEntries model |> List.map .key)
                    (orderedEntries { model | postsByServer = cacheable } |> List.map .key |> Set.fromList)
                    model.window
            , settings = settingsOf model
            }


{-| The inverse of `snapshotOf`: `model` showing what the snapshot did, with every post already at rest -- coming
back to a feed doesn't animate it in again.
-}
seedFromSnapshot : PostsCache.Snapshot -> Model -> Model
seedFromSnapshot snapshot model =
    let
        seeded : Model
        seeded =
            { model
                | postsByServer =
                    Dict.map
                        (\_ cached ->
                            { status = Loaded cached.posts
                            , accountId = cached.accountId
                            , host = cached.host
                            , requestId = -1
                            , excludedAuthorIds = cached.excludedAuthorIds
                            , refreshing = False
                            , next = cached.next
                            , loadingMore = False
                            , rankBase = cached.rankBase
                            , fetchedAt = cached.fetchedAt
                            , fromCache = True
                            }
                        )
                        snapshot.feeds
                , window = snapshot.window
            }
    in
    syncAnimationsWith (orderedEntries seeded |> List.map .key |> Set.fromList) seeded


{-| Saves the feed to `Shared.PostsCache` whenever what it shows (or how far it has loaded) has changed -- a
page arriving, or the reader reaching either end of the list -- not on every animation frame.
-}
storeEffect : Msg -> Model -> Effect Msg
storeEffect msg model =
    case msg of
        GotFeedPosts _ _ _ ->
            storeSnapshot model

        BottomReached ->
            storeSnapshot model

        TopReached ->
            storeSnapshot model

        ReturnToTopClicked ->
            storeSnapshot model

        _ ->
            Effect.none


storeSnapshot : Model -> Effect Msg
storeSnapshot model =
    snapshotOf model
        |> Maybe.map (\snapshot -> Effect.fromShared (Shared.PostsCacheMsg (PostsCache.Store model.path snapshot)))
        |> Maybe.withDefault Effect.none


{-| Keeps what the reader is looking at where it is when the rendered posts change _above_ it: dropping the
oldest ones from the top (reaching the bottom of a long feed) or bringing them back (reaching the top). The
browser doesn't compensate -- `main.css` turns its scroll anchoring off on purpose -- so the page would jump
by the height of everything added or removed. `Ports.anchorScroll` notes where a post on screen is now and
puts it back there once Elm has re-rendered; the posts that leave or arrive above are outside the viewport,
so they're swapped without an animation (`syncAnimationsWith`), and all the animating happens below.
-}
holdScrollEffect : Msg -> Model -> Model -> Effect Msg
holdScrollEffect msg before after =
    -- Not for "Return to top", which scrolls to the top itself (and animates the posts arriving there).
    if before.window.start /= after.window.start && msg /= ReturnToTopClicked then
        Ports.anchorScroll postsListId |> Effect.fromCmd

    else
        Effect.none


{-| The DOM id of the posts list -- what `Ports.anchorScroll` looks up.
-}
postsListId : String
postsListId =
    "posts-list"


{-| Starts (or restarts) the `revealing` timer whenever posts have just been added to the page, i.e. some
are about to animate in -- see `Model.revealing`. Not on `Animate` ticks (where nothing new arrives, but the
`entering` flag it just cleared is the very thing being looked for) or the timer itself.
-}
trackReveal : Msg -> Model -> ( Model, Effect Msg )
trackReveal msg model =
    case msg of
        Animate _ ->
            ( model, Effect.none )

        RevealSettled _ ->
            ( model, Effect.none )

        _ ->
            if model.postAnimations |> Dict.values |> List.any (\anim -> anim.flip.entering) then
                let
                    generation : Int
                    generation =
                        model.revealGeneration + 1
                in
                ( { model | revealing = True, revealGeneration = generation }
                , Process.sleep revealSettleMs
                    |> Task.perform (\_ -> RevealSettled generation)
                    |> Effect.fromCmd
                )

            else
                ( model, Effect.none )


{-| How long a post takes to animate in (`UI.Flip.flipDurationMs`), plus a margin -- when `revealing` ends.
-}
revealSettleMs : Float
revealSettleMs =
    UI.Flip.flipDurationMs + 100


{-| Whether this feed is of one particular profile (`UserProfilePage`'s embedded copy and its
Mastodon/Bluesky counterparts) rather than a listing across many authors -- there's nothing for
`Shared.Countabilibar` to hide or count there: the one profile is the whole point of the page.
-}
scopedToOneProfile : Model -> Bool
scopedToOneProfile model =
    model.author /= Nothing || model.profileFeedSource /= Nothing


{-| Brings `model.hidden` up to date with `Shared.Countabilibar`'s (checked on every `update`, so it
doesn't matter which message caused the change): hidden posts fade out right away (`syncAnimations`),
and what's fetched changes -- hidden servers stop being fetched, and servers with newly hidden/unhidden
users are refetched without/with them, which also fills the space they took up with other users' posts
(see `fetchNewFeeds`).
-}
applyHidden : Shared.Model -> Model -> ( Model, Effect Msg )
applyHidden shared model =
    let
        current : Countabilibar.Hidden
        current =
            if scopedToOneProfile model then
                Countabilibar.noneHidden

            else
                Countabilibar.hidden shared.countabilibar
    in
    if current == model.hidden then
        ( model, Effect.none )

    else
        fetchNewFeeds shared { model | hidden = current }
            |> Tuple.mapFirst syncAnimations


{-| Keeps `Shared.Countabilibar`'s counts in step with what this feed is showing -- see
`Countabilibar.syncMsg`. Only top-level posts are counted (not `REPLY` context), from Rellm servers
and Mastodon/Bluesky feeds alike (each feed's host is its `feedSourceKey`; a federated author's id is
`Author.user_id` as `toAuthor` builds it), never while the feed is scoped to one profile, and not at all
on an animation tick (nothing it changes is counted).
-}
countabilibarEffect : Shared.Model -> Msg -> Model -> Effect Msg
countabilibarEffect shared msg model =
    case msg of
        Animate _ ->
            Effect.none

        _ ->
            if scopedToOneProfile model then
                Effect.none

            else
                Countabilibar.syncMsg Countabilibar.PostsKind (pendingHosts model) (shownPosts model) shared.countabilibar
                    |> Maybe.map (Shared.CountabilibarSync >> Effect.fromShared)
                    |> Maybe.withDefault Effect.none


{-| Every server's (or Mastodon instance's/Bluesky feed's) posts on screen -- the author and id of each -- exactly what `syncAnimations`
shows: loaded, in this `context`, and not by anyone hidden. Posts without an author can't be counted.
-}
shownPosts : Model -> Dict String (List ( Proto.Rellm.Author, String ))
shownPosts model =
    if model.context /= POST then
        Dict.empty

    else
        Dict.foldl
            (\_ feed shown ->
                case feed.status of
                    Loaded posts ->
                        Dict.update feed.host
                                (\existing ->
                                    Just
                                        (Maybe.withDefault [] existing
                                            ++ List.filterMap
                                                (\post ->
                                                    if post.context == POST && not (isHiddenAuthor model feed.host post) then
                                                        Maybe.map (\author -> ( author, post.id )) post.author

                                                    else
                                                        Nothing
                                                )
                                                posts
                                        )
                                )
                                shown

                    _ ->
                        shown
            )
            Dict.empty
            model.postsByServer


{-| The hosts with a fetch still to land (or a feed with nothing loaded yet) -- not yet worth
reconciling counts against, see `Countabilibar.syncMsg`.
-}
pendingHosts : Model -> Set String
pendingHosts model =
    model.postsByServer
        |> Dict.values
        |> List.filter
            (\feed ->
                feed.refreshing
                    || (case feed.status of
                            Loading ->
                                True

                            _ ->
                                False
                       )
            )
        |> List.map .host
        |> Set.fromList


isHiddenAuthor : Model -> String -> Post -> Bool
isHiddenAuthor model host post =
    case post.author of
        Just author ->
            Countabilibar.isAuthorHidden model.hidden host author.userId

        Nothing ->
            False


{-| Asks `Shared.QuoteLinks` for the quoted post of every Rellm `POST` this page is showing that links to one
-- only the ones it hasn't seen (`QuoteLinks.unrequested`), so this is `Effect.none` on nearly every update.
-}
quoteRequestEffect : Shared.Model -> Model -> Effect Msg
quoteRequestEffect shared model =
    let
        pairs : List ( String, String )
        pairs =
            model.postsByServer
                |> Dict.values
                |> List.concatMap
                    (\feed ->
                        case feed.status of
                            Loaded posts ->
                                posts
                                    |> List.filterMap
                                        (\post ->
                                            if QuotedLink.targetOf feed.host post /= Nothing then
                                                Maybe.map (\link -> ( feed.host, link )) post.link

                                            else
                                                Nothing
                                        )

                            _ ->
                                []
                    )
    in
    case QuoteLinks.unrequested shared.quoteLinks pairs of
        [] ->
            Effect.none

        toRequest ->
            Effect.fromShared (Shared.QuoteLinksMsg (QuoteLinks.RequestLinks toRequest))


{-| How a quote's embed (`Components.QuotedLink`) talks back to the app.
-}
quoteConfig : Shared.Model -> QuotedLink.Config Msg
quoteConfig shared =
    { time = shared.time
    , accounts = QuotedLink.accountsInfo shared.accounts
    , quotes = shared.quoteLinks
    , mediaPlayState = shared.mediaRenderer
    , onMediaPlayClicked = \mediaId -> SharedMsg (Shared.MediaRendererMsg (MediaRenderer.PlayClicked mediaId))
    , userPreferences = shared.userPreferences
    , onAddServerClicked = \host -> SharedMsg (Shared.AccountsPanelMsg (AccountsPanel.RecommendedServerClicked host))
    , onEnableServerClicked = \host -> SharedMsg (Shared.AccountsPanelMsg (AccountsPanel.ToggleServerEnabled host))
    , noOp = SharedMsg Shared.NoOp
    }


{-| Applies `f` to `feed` only if `requestId` is the fetch it's currently waiting on (see
`ServerFeed.requestId`) -- a response from a superseded fetch changes nothing.
-}
ifCurrent : Int -> (ServerFeed -> ServerFeed) -> ServerFeed -> ServerFeed
ifCurrent requestId f feed =
    if feed.requestId == requestId then
        f feed

    else
        feed


updateInner : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
updateInner shared msg model =
    case msg of
        GotFeedPosts host requestId (FeedLoaded rawPosts next maybeAccountsPanelMsg) ->
            let
                accountEffect : Effect Msg
                accountEffect =
                    maybeAccountsPanelMsg
                        |> Maybe.map (Shared.AccountsPanelMsg >> Effect.fromShared)
                        |> Maybe.withDefault Effect.none
            in
            case Dict.get host model.postsByServer of
                Just feed ->
                    if feed.requestId /= requestId then
                        -- A response from a superseded fetch changes nothing (but a rotated token is
                        -- still worth keeping).
                        ( model, accountEffect )

                    else
                        let
                            -- A later page is appended to the posts already loaded (minus any it repeats --
                            -- the listing can shift between pages); a first page replaces them.
                            appending : Bool
                            appending =
                                feed.loadingMore

                            existing : List Post
                            existing =
                                case feed.status of
                                    Loaded loaded ->
                                        loaded

                                    _ ->
                                        []

                            knownIds : Set String
                            knownIds =
                                if appending then
                                    Set.fromList (List.map .id existing)

                                else
                                    Set.empty

                            newRawPosts : List Post
                            newRawPosts =
                                List.filter (\post -> not (Set.member post.id knownIds)) rawPosts

                            -- Posts already featured via a server's own custom nav tab (see
                            -- `customNavPostIds`) are dropped from that server's generic feed -- they've
                            -- already got their own dedicated tab/url (`UI.CustomNav`/
                            -- `Pages.UsernameOrCustomTab_`), so showing them here too would just be clutter.
                            -- `customNavPostIds host` only ever looks at `host`'s own `customTabs` -- a
                            -- `CustomNavigationTab.post_id` is always assumed to name a Post on that server (see
                            -- `UI.CustomNav.CustomTabTarget`'s own doc), so it'd be a coincidence, not a real
                            -- match, for some other federated server's (or Mastodon/Bluesky's) own post to share
                            -- that id; a synthetic Mastodon/Bluesky `host` simply has no `customTabs` at all, so
                            -- this is naturally a no-op filter for those. Skipped entirely when
                            -- `Shared.debugShowCustomNavPosts` is set, so DebugTab's "Show Posts linked to
                            -- Custom Tabs" toggle can surface them for inspection.
                            --
                            -- Likewise, unless DebugTab's "Show Mastodon/Bluesky posts with sensitive media" is
                            -- on, a federated post whose media `Shared.Federation.Mastodon.toPost`/
                            -- `Bluesky.toPost` stripped as sensitive (see `Posts.hasHiddenSensitiveMedia`) is
                            -- dropped here too -- shown, it carries its click-through content notice.
                            posts : List Post
                            posts =
                                filterFeedPosts
                                    { hiddenPostIds =
                                        if shared.accounts.debugTab.showCustomNavPosts then
                                            Set.empty

                                        else
                                            customNavPostIds shared (feedHost model host)
                                    , hideSensitiveMedia = not shared.accounts.debugTab.showSensitiveMediaPosts
                                    }
                                    newRawPosts

                            -- A page that held nothing new is the end of the source, however its cursor reads:
                            -- that is how a server that predates paging (it answers every page with the
                            -- first) stops being asked.
                            nextCursor : Maybe String
                            nextCursor =
                                if List.isEmpty newRawPosts then
                                    Nothing

                                else
                                    next

                            updatedFeed : ServerFeed
                            updatedFeed =
                                { feed
                                    | status =
                                        Loaded
                                            (if appending then
                                                existing ++ posts

                                             else
                                                posts
                                            )
                                    , refreshing = False
                                    , loadingMore = False
                                    , next = nextCursor
                                    , rankBase =
                                        if appending then
                                            feed.rankBase

                                        else
                                            max 1 (List.length (List.filter (\post -> post.context == model.context) posts))
                                    , fetchedAt =
                                        if appending then
                                            feed.fetchedAt

                                        else
                                            Just (Maybe.withDefault shared.time.now model.now)
                                    , fromCache = appending && feed.fromCache
                                }

                            landedModel : Model
                            landedModel =
                                { model | postsByServer = Dict.insert host updatedFeed model.postsByServer }
                                    |> syncAnimations

                            -- Nothing the page held can be shown (all filtered out, or all in the other `context`
                            -- -- a Mastodon/Bluesky page of only replies, say): such a source has no posts to hold
                            -- the list back at (`unfinishedFrontiers`) and nothing new on screen will make the
                            -- reader ask for its next page, so ask for it now.
                            ( finalModel, moreEffect ) =
                                if List.all (\post -> post.context /= model.context) posts && nextCursor /= Nothing then
                                    loadMoreFeeds shared landedModel [ host ]

                                else
                                    ( landedModel, Effect.none )
                        in
                        ( finalModel, Effect.batch [ accountEffect, moreEffect ] )

                Nothing ->
                    ( model, accountEffect )

        GotFeedPosts host requestId (FeedFailed maybeAccountsPanelMsg) ->
            let
                accountEffect : Effect Msg
                accountEffect =
                    maybeAccountsPanelMsg
                        |> Maybe.map (Shared.AccountsPanelMsg >> Effect.fromShared)
                        |> Maybe.withDefault Effect.none
            in
            ( { model
                | postsByServer =
                    Dict.update host
                        (Maybe.map
                            (ifCurrent requestId
                                (\feed ->
                                    if feed.loadingMore then
                                        -- A later page failing leaves what's loaded alone and stops asking
                                        -- this source for more (rather than asking again each time the
                                        -- reader is at the bottom).
                                        { feed | refreshing = False, loadingMore = False, next = Nothing }

                                    else
                                        { feed | status = Failed, refreshing = False }
                                )
                            )
                        )
                        model.postsByServer
              }
                |> syncAnimations
            , accountEffect
            )

        BottomReached ->
            if isBusy model then
                ( model, Effect.none )

            else
                let
                    remaining : Int
                    remaining =
                        Paging.remainingBelow (List.map .key (orderedEntries model)) model.window

                    -- Sources that are the reason the safe list ends where it does are asked for their
                    -- next page ahead of time, once fewer than a step's worth of posts will be left to show.
                    ( loadedModel, loadEffect ) =
                        if remaining - Paging.revealStep < Paging.revealStep then
                            loadMoreFeeds shared model (bindingFeedKeys model)

                        else
                            ( model, Effect.none )
                in
                -- Showing more is only worth it if there is more to show, or a page that will have some is on
                -- its way (`shown` then runs ahead of what's loaded until it lands). Otherwise (everything
                -- is shown and the sources are all busy or done) the next change -- a page landing -- moves the
                -- sentinels' token and asks again; growing `shown` now would just pile up unused wishes.
                if remaining > 0 || anyLoadingMore loadedModel then
                    ( syncAnimations { loadedModel | window = Paging.revealBelow loadedModel.window }, loadEffect )

                else
                    ( model, Effect.none )

        TopReached ->
            let
                keys : List String
                keys =
                    List.map .key (orderedEntries model)
            in
            if isBusy model || not (Paging.hasHiddenAbove keys model.window) then
                ( model, Effect.none )

            else
                let
                    revealedWindow : Paging.Window
                    revealedWindow =
                        Paging.revealAbove keys model.window

                    shownBefore : Set String
                    shownBefore =
                        Paging.visible identity model.window keys |> Set.fromList

                    -- The posts brought back above are off screen: they arrive in place, no animation, so
                    -- the page doesn't shift while they grow (see `holdScrollEffect`).
                    arriving : Set String
                    arriving =
                        Paging.visible identity revealedWindow keys
                            |> List.filter (\key -> not (Set.member key shownBefore))
                            |> Set.fromList
                in
                ( syncAnimationsWith arriving { model | window = revealedWindow }, Effect.none )

        ReturnToTopClicked ->
            let
                keys : List String
                keys =
                    List.map .key (orderedEntries model)
            in
            -- The posts brought back enter with the usual animation (the reader is at the top, watching);
            -- the ones trimmed from the bottom are off screen and leave at once.
            ( syncAnimations { model | window = Paging.returnToTop keys model.window }
            , Task.perform (\_ -> SharedMsg Shared.NoOp) (Browser.Dom.setViewport 0 0) |> Effect.fromCmd
            )

        RevealSettled generation ->
            if generation == model.revealGeneration then
                ( { model | revealing = False }, Effect.none )

            else
                ( model, Effect.none )

        Tick _ ->
            -- (The time itself was taken in by `applyClock`.)
            fetchNewFeeds shared model

        Animate animMsg ->
            let
                step : String -> PostAnimation -> ( Dict String PostAnimation, List (Cmd Msg) ) -> ( Dict String PostAnimation, List (Cmd Msg) )
                step key anim ( animations, accCmds ) =
                    let
                        ( newFlip, cmd ) =
                            UI.Flip.animate animMsg anim.flip
                    in
                    ( Dict.insert key { anim | flip = newFlip } animations, cmd :: accCmds )

                ( newAnimations, cmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.postAnimations
            in
            ( { model | postAnimations = newAnimations }, Effect.batch (List.map Effect.fromCmd cmds) )

        RemovePost key ->
            ( { model | postAnimations = Dict.remove key model.postAnimations }, Effect.none )

        SharedMsg subMsg ->
            let
                ( fetchedModel, fetchEffect ) =
                    case subMsg of
                        -- Toggling this doesn't change any server's acting account, so
                        -- `fetchNewFeeds`'s accountId-based skip (see its own doc) would treat
                        -- every source as already up to date and refetch nothing -- an
                        -- unconditional `refetchFeeds` (mirroring `applySearchChange`'s own
                        -- override) is needed instead to actually re-run `GotFeedPosts`'
                        -- `customNavPostIds` filter with the new toggle state.
                        Shared.AccountsPanelMsg (AccountsPanel.DebugTabMsg DebugTab.ToggleShowCustomNavPosts) ->
                            refetchFeeds shared model (List.map RellmServer (relevantServers shared model) ++ federatedAuthorSources shared model)

                        -- Same reasoning for the sensitive-media filter: it's applied as posts
                        -- arrive, so flipping it has to refetch to re-run `filterFeedPosts` (hiding
                        -- or bringing back the posts it drops, animated by `syncAnimations`).
                        Shared.AccountsPanelMsg (AccountsPanel.DebugTabMsg DebugTab.ToggleShowSensitiveMediaPosts) ->
                            refetchFeeds shared model (List.map RellmServer (relevantServers shared model) ++ federatedAuthorSources shared model)

                        -- A server's configuration (and so its `default_sort`) can arrive here, after
                        -- `init`, and the user can change their own "Default Posts Feed" preference --
                        -- if either moves an unchosen `sort`, every source needs refetching.
                        Shared.UserPreferencesMsg (UserPreferences.SetPostsSort _) ->
                            adoptDefaultSortAndFetch shared model

                        Shared.AccountsPanelMsg _ ->
                            adoptDefaultSortAndFetch shared model

                        -- The Delete button on a card's sync destination row
                        -- (`Shared.RequestDelete`/`Shared.ConfirmPostSyncDestinationDelete`, see
                        -- `postCardView`'s own `onDelete`) resolving -- mirrors
                        -- `Components.Pages.EventsPage`'s identical
                        -- `Shared.GotOccasionSyncDestinationDeleteResult` handling (re-scoped
                        -- refetch of just `host`'s server), since a successful un-sync changes
                        -- `post.syncDestinations` behind this already-fetched copy's back the same way.
                        Shared.GotPostSyncDestinationDeleteResult host (Ok _) ->
                            case RellmServers.rellmServerForHost shared.accounts.servers host of
                                Just server ->
                                    refetchFeeds shared
                                        model
                                        (RellmServer server
                                            :: (federatedAuthorSources shared model
                                                    |> List.filter (\source -> feedSourceHost source == host)
                                               )
                                        )

                                Nothing ->
                                    ( model, Effect.none )

                        Shared.CreateNewPanelMsg (CreateNewPanel.GotSaveResult (Ok ( _, createdItem ))) ->
                            applyCreatedItem shared createdItem model

                        _ ->
                            ( model, Effect.none )
            in
            ( fetchedModel, Effect.batch [ Effect.fromShared subMsg, fetchEffect ] )

        SearchTextChanged text ->
            let
                generation : Int
                generation =
                    model.searchGeneration + 1
            in
            ( { model | searchText = text, searchGeneration = generation }
            , Process.sleep 311
                |> Task.perform (\_ -> SearchDebounceElapsed generation)
                |> Effect.fromCmd
            )

        SearchDebounceElapsed generation ->
            if generation == model.searchGeneration then
                applySearchChange shared model

            else
                -- A later edit (or ClearSearchClicked/ContextChanged) already
                -- bumped searchGeneration past this timer's -- it's stale, ignore it.
                ( model, Effect.none )

        ContextChanged param ->
            case postContextFromParam param of
                Just newContext ->
                    applySearchChange shared { model | context = newContext, searchGeneration = model.searchGeneration + 1 }

                Nothing ->
                    ( model, Effect.none )

        ClearSearchClicked ->
            applySearchChange shared { model | searchText = "", searchGeneration = model.searchGeneration + 1 }

        TabChanged RecentPosts ->
            if model.tab == RecentPosts then
                ( model, Effect.none )

            else
                let
                    ( refetchedModel, refetchEffect ) =
                        refetchFeeds shared (resetWindow { model | tab = RecentPosts }) (tabSensitiveSources shared { model | tab = RecentPosts })
                in
                ( refetchedModel, Effect.batch [ refetchEffect, pushUrl refetchedModel ] )

        SortChanged sort ->
            if sort == model.sort && model.tab == RecentPosts then
                ( model, Effect.none )

            else
                -- Every source, not just the real servers `TabChanged` refetches: Mastodon and Bluesky
                -- feeds change with the sort too (trending/What's Hot vs. newest).
                let
                    newModel : Model
                    newModel =
                        resetWindow { model | sort = sort, sortChosen = True, tab = RecentPosts }

                    ( refetchedModel, refetchEffect ) =
                        refetchFeeds shared newModel (relevantFeedSources shared newModel)
                in
                ( refetchedModel, Effect.batch [ refetchEffect, pushUrl refetchedModel ] )

        TabChanged PostsBeforeDate ->
            if model.tab == PostsBeforeDate then
                ( model, Effect.none )

            else
                case model.publishedBefore of
                    Just _ ->
                        let
                            ( refetchedModel, refetchEffect ) =
                                refetchFeeds shared (resetWindow { model | tab = PostsBeforeDate }) (tabSensitiveSources shared { model | tab = PostsBeforeDate })
                        in
                        ( refetchedModel, Effect.batch [ refetchEffect, pushUrl refetchedModel ] )

                    Nothing ->
                        ( { model | tab = PostsBeforeDate }, Task.perform GotNow Time.now |> Effect.fromCmd )

        GotNow now ->
            case model.publishedBefore of
                Just _ ->
                    -- Already seeded (a `?published_before=` query param on
                    -- load, or an earlier `GotNow`) -- this one's redundant.
                    ( model, Effect.none )

                Nothing ->
                    let
                        newModel : Model
                        newModel =
                            { model | publishedBefore = Just now }
                    in
                    if newModel.tab == PostsBeforeDate then
                        let
                            ( refetchedModel, refetchEffect ) =
                                refetchFeeds shared (resetWindow newModel) (tabSensitiveSources shared newModel)
                        in
                        ( refetchedModel, Effect.batch [ refetchEffect, pushUrl refetchedModel ] )

                    else
                        -- `RecentPosts` doesn't use `publishedBefore` at all
                        -- (see `fetchFeedSource`'s own `cutoff`) -- just seed
                        -- it quietly so it's ready the moment the user does
                        -- switch tabs, no fetch/URL change needed yet.
                        ( newModel, Effect.none )

        PublishedBeforeInputChanged raw ->
            case SharedTime.posixFromDateTimeLocalInput shared.time.browserTimeZone.zone raw of
                Nothing ->
                    ( model, Effect.none )

                Just newPublishedBefore ->
                    let
                        generation : Int
                        generation =
                            model.publishedBeforeInputGeneration + 1
                    in
                    ( { model | tab = PostsBeforeDate, publishedBefore = Just newPublishedBefore, publishedBeforeInputGeneration = generation }
                    , Process.sleep 500
                        |> Task.perform (\_ -> PublishedBeforeDebounceElapsed generation)
                        |> Effect.fromCmd
                    )

        PublishedBeforeDebounceElapsed generation ->
            if generation == model.publishedBeforeInputGeneration then
                let
                    ( refetchedModel, refetchEffect ) =
                        refetchFeeds shared (resetWindow model) (tabSensitiveSources shared model)
                in
                ( refetchedModel
                , Effect.batch
                    [ refetchEffect
                    , pushUrl refetchedModel
                    , Effect.fromShared (Shared.UserPreferencesMsg (UserPreferences.SetPostsBefore model.publishedBefore))
                    ]
                )

            else
                -- A later edit already bumped `publishedBeforeInputGeneration`
                -- past this timer's -- it's stale, ignore it.
                ( model, Effect.none )

        ShowSyncDestinationsChanged showSyncDestinations ->
            ( { model | showSyncDestinations = showSyncDestinations }, Effect.none )

        FederatedAuthorsChanged authors ->
            if authors == model.federatedAuthors then
                ( model, Effect.none )

            else
                -- Fetches any newly-listed profile, drops any no-longer-listed one (see
                -- `refetchFeeds`' own pruning), and leaves already-`Loaded` ones alone.
                fetchNewFeeds shared { model | federatedAuthors = authors }

        PushPostToDestination host postId syncDestinationId ->
            let
                key : String
                key =
                    pushStatusKey postId syncDestinationId

                maybeAccountServer : ( Maybe String, String )
                maybeAccountServer =
                    ( RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts host |> Maybe.map .userId, host )
            in
            ( { model | pushStatuses = Dict.insert key Submitting model.pushStatuses }
            , Posts.syncPost shared.accounts maybeAccountServer postId syncDestinationId
                |> Task.attempt (GotPushResult host postId syncDestinationId)
                |> Effect.fromCmd
            )

        GotPushResult host postId syncDestinationId result ->
            let
                key : String
                key =
                    pushStatusKey postId syncDestinationId

                clearedModel : Model
                clearedModel =
                    { model | pushStatuses = Dict.remove key model.pushStatuses }
            in
            case result of
                Ok ( maybeAccountsPanelMsg, _ ) ->
                    let
                        ( refetchedModel, refetchEffect ) =
                            case RellmServers.rellmServerForHost shared.accounts.servers host of
                                Just server ->
                                    refetchFeeds shared clearedModel [ RellmServer server ]

                                Nothing ->
                                    ( clearedModel, Effect.none )
                    in
                    ( refetchedModel
                    , Effect.batch
                        [ refetchEffect
                        , maybeAccountsPanelMsg
                            |> Maybe.map (Shared.AccountsPanelMsg >> Effect.fromShared)
                            |> Maybe.withDefault Effect.none
                        ]
                    )

                Err err ->
                    ( { clearedModel | pushStatuses = Dict.insert key (SubmitFailed (AccountsPanel.grpcErrorToString err)) clearedModel.pushStatuses }
                    , Effect.none
                    )

        ExportClicked ->
            ( { model | exportPopoverOpen = not model.exportPopoverOpen }, Effect.none )

        ExportPopoverClosed ->
            ( { model | exportPopoverOpen = False }, Effect.none )

        CacheAlertClicked ->
            ( { model | cachePopoverOpen = not model.cachePopoverOpen }, Effect.none )

        CacheAlertClosed ->
            ( { model | cachePopoverOpen = False }, Effect.none )

        CopyLinkClicked kind ->
            let
                generation : Int
                generation =
                    model.copyLinkGeneration + 1
            in
            ( { model | copyLinkCopied = Just kind, copyLinkGeneration = generation }
            , Effect.batch
                [ Ports.copyToClipboard (feedUrl shared model kind) |> Effect.fromCmd
                , Process.sleep 5000
                    |> Task.perform (\_ -> CopyLinkCopyTimeoutElapsed generation)
                    |> Effect.fromCmd
                ]
            )

        CopyLinkCopyTimeoutElapsed generation ->
            if generation == model.copyLinkGeneration then
                ( { model | copyLinkCopied = Nothing }, Effect.none )

            else
                -- A later `CopyLinkClicked` already bumped `copyLinkGeneration` past this
                -- timer's -- it's stale, ignore it.
                ( model, Effect.none )


{-| The real server host behind a `postsByServer` key (see `feedSourceKey`) -- the key itself
for anything not yet (or no longer) in the dict.
-}
feedHost : Model -> String -> String
feedHost model key =
    Dict.get key model.postsByServer |> Maybe.map .host |> Maybe.withDefault key


pushStatusKey : String -> String -> String
pushStatusKey postId syncDestinationId =
    postId ++ "|" ++ syncDestinationId


{-| The servers this page should ever fetch from: every enabled server (but those hidden in
`Shared.Countabilibar`) for an unfiltered feed (`model.author == Nothing`, e.g. `Pages.Home_`), or, once
`author` restricts the feed to one user, _only_ that user's own resolved
host -- looked up via `RellmServers.rellmServerForHost` (not `enabledServers`),
since a user profile can be resolved, and its posts fetched anonymously,
from a known server the viewer hasn't toggled "enabled" (or isn't signed
into at all) -- see `Components.Users.Resolver.fetchTask`, which resolves
`author` itself the same way. Without this restriction, both plain listing
and (especially) `TEXT_SEARCH` would fan out to every other enabled server
too, e.g. showing `jon@oakcitysocial.com`'s posts on `jon@jonline.io`'s
own posts page.
-}
relevantServers : Shared.Model -> Model -> List RellmServer
relevantServers shared model =
    case model.author of
        Just ( host, _ ) ->
            RellmServers.rellmServerForHost shared.accounts.servers host
                |> Maybe.map List.singleton
                |> Maybe.withDefault []

        Nothing ->
            AccountsPanel.enabledServers shared.accounts
                |> List.filter (\server -> not (Countabilibar.isHostHidden model.hidden server.frontendHost))
                -- Every caller (context/date refetches included), not just `relevantFeedSources`:
                -- a signed-out server would answer "Following" with `UNAUTHENTICATED`.
                |> List.filter (followingServerAllowed shared model)


{-| What `GotFeedPosts` leaves out of a freshly fetched feed: any Post whose id is in `hiddenPostIds` (the
posts a server's custom nav already features -- see `customNavPostIds`), and, when `hideSensitiveMedia` is on
(the default; DebugTab's "Show Mastodon/Bluesky posts with sensitive media" turns it off), any post whose
media was stripped as sensitive (`Posts.hasHiddenSensitiveMedia` -- only ever true for Mastodon/Bluesky posts).
With it off, such a post is kept and shows its "This post contains sensitive media. Click to view." notice,
which links through to the one page that actually shows its media.
-}
filterFeedPosts :
    { hiddenPostIds : Set String, hideSensitiveMedia : Bool }
    -> List Post
    -> List Post
filterFeedPosts { hiddenPostIds, hideSensitiveMedia } =
    List.filter
        (\post ->
            not (Set.member post.id hiddenPostIds)
                && not (hideSensitiveMedia && Posts.hasHiddenSensitiveMedia post)
        )


{-| Every Post id `frontendHost`'s own `ServerConfiguration.customTabs` points a `TargetPost` tab
at, plus its `home` override's own Post id if it's using one, and every one of its `pinnedPostIds`
(`UI.CustomNav.homeConfig`) -- what `GotFeedPosts` excludes from `frontendHost`'s own feed (see
its own doc), so a Post already featured via its own custom nav tab/url (or as the custom Home page,
or pinned to its top) doesn't also clutter the generic listing. Applies to every known server, not
just `mainFrontendHost` -- each federated server's custom nav tabs only ever point at that same
server's own posts (see `UI.CustomNav.CustomTabTarget`'s own doc), so this is looked up
per-`frontendHost` rather than once for `mainFrontendHost`.
-}
customNavPostIds : Shared.Model -> String -> Set String
customNavPostIds shared frontendHost =
    let
        maybeCustomTabs : Maybe Proto.Rellm.CustomNavigationTabSet
        maybeCustomTabs =
            RellmServers.rellmServerForHost shared.accounts.servers frontendHost
                |> Maybe.andThen (\server -> (RellmServers.configurationOf server).customTabs)

        tabPostIds : List String
        tabPostIds =
            maybeCustomTabs
                |> Maybe.map (\customTabs -> CustomNav.effectiveTabs (Just customTabs))
                |> Maybe.withDefault []
                |> List.filterMap
                    (\tab ->
                        case tab.target of
                            CustomNav.TargetPost postId ->
                                Just postId

                            _ ->
                                Nothing
                    )

        home : CustomNav.HomePageConfig
        home =
            CustomNav.homeConfig maybeCustomTabs

        homePostIds : List String
        homePostIds =
            case home.target of
                CustomNav.TargetPost postId ->
                    postId :: home.pinnedPostIds

                _ ->
                    home.pinnedPostIds
    in
    homePostIds ++ tabPostIds |> Set.fromList


{-| Every `FeedSource` this page should ever fetch from -- `relevantServers`' real Rellm servers
(unconditionally), plus every Mastodon instance being browsed/connected, every enabled Bluesky account
(`BlueskyFeed`) and every enabled browsed Bluesky AppView (`BlueskyAppViewFeed`, anonymous), but only while the feed isn't scoped to one particular author (`model.author == Nothing`),
since neither Mastodon nor Bluesky supports the author-scoping a real `GetPosts` request does
(`fetchFeedSource` doesn't even attempt to send that for a `MastodonInstance`/`BlueskyFeed`), so
showing them on someone's profile page would be misleading -- they'd read as that person's own posts.

Deliberately _not_ also gated on `model.embeddedPage`: that's `True` for both
`Components.Pages.UserProfilePage`'s embedded copy (already excluded above, since it's author-scoped)
and `Pages.Home_`'s "Recent Posts" widget (`model.author == Nothing`, exactly like the standalone
Posts page) -- Home's embedded copy has just as much claim to showing federated content as the
standalone page does, so there's nothing about `embeddedPage` alone that should exclude it. Text
search/`PostsBeforeDate` aren't a factor either way, on Home or the standalone page: a federated fetch
is never re-triggered by `applySearchChange`/`TabChanged` (see `refetchFeeds`'s own doc), so an
already-fetched federated post simply keeps showing, unfiltered by whatever search text is active --
an accepted first-pass limitation on the standalone page already, not a new one introduced here.

`model.profileFeedSource`, when set, overrides everything above outright -- `Components.Mastodon.MastodonUserProfilePage`/
`BlueskyUserProfilePage` embed this module purely to show one specific federated profile's own posts
(a `MastodonAccountFeed`/`BlueskyAuthorFeed`, see `Model.profileFeedSource`'s own doc), which has no
Rellm server of its own to resolve via `relevantServers` at all -- unlike `model.author`'s Rellm-only
author-scoping, there's exactly one source to ever fetch here, not "every relevant server plus zero
federated ones."

-}
relevantFeedSources : Shared.Model -> Model -> List FeedSource
relevantFeedSources shared model =
    case model.profileFeedSource of
        Just source ->
            [ source ]

        Nothing ->
            List.map RellmServer (relevantServers shared model)
                ++ federatedAuthorSources shared model
                ++ (if model.author /= Nothing then
                        []

                    else if isFollowingListing shared model then
                        -- Only signed-in accounts have anyone they follow: a connected Mastodon account's
                        -- home timeline (fetched through its `MastodonInstance`, see `fetchFeedSource`) and
                        -- a connected Bluesky account's home timeline. Never an anonymous AppView or browsed
                        -- instance.
                        ([ List.map MastodonInstance (followingMastodonHosts shared)
                         , List.map BlueskyFeed (List.filter .enabled shared.accounts.blueskyAccounts)
                         ]
                            |> List.concat
                            |> List.filter (\source -> not (Countabilibar.isHostHidden model.hidden (feedSourceKey source)))
                        )

                    else
                        -- A Mastodon instance's public timeline can't be searched anonymously, so while
                        -- there's search text it has nothing matching to contribute -- showing its
                        -- unfiltered posts under a search would break "every result matches".
                        -- Hidden in `Shared.Countabilibar` (by the same key the feed is counted under) means
                        -- not fetched at all, like a hidden Rellm server (see `relevantServers`).
                        ([ List.map MastodonInstance
                            (if String.isEmpty (String.trim model.searchText) then
                                mastodonHostsToFetch shared

                             else
                                []
                            )
                         , List.map BlueskyFeed (List.filter .enabled shared.accounts.blueskyAccounts)
                         , List.map (.host >> BlueskyAppViewFeed) (List.filter .enabled shared.accounts.blueskyAppViews)
                         ]
                            |> List.concat
                            |> List.filter (\source -> not (Countabilibar.isHostHidden model.hidden (feedSourceKey source)))
                        )
                   )


{-| One `RellmFederatedAuthor` per `model.federatedAuthors` entry whose server is known, minus the
page's own `author` itself (a profile can list itself, or be listed back by another one). Always
empty without an `author` -- there's no one to federate.
-}
federatedAuthorSources : Shared.Model -> Model -> List FeedSource
federatedAuthorSources shared model =
    case model.author of
        Just ( authorHost, author ) ->
            model.federatedAuthors
                |> List.filter (\a -> not (a.host == authorHost && a.userId == author.id))
                |> List.filterMap
                    (\a ->
                        RellmServers.rellmServerForHost shared.accounts.servers a.host
                            |> Maybe.map (\server -> RellmFederatedAuthor server a.userId)
                    )

        Nothing ->
            []


{-| The real server host a `FeedSource` posts come from (its `feedSourceKey` for Mastodon/Bluesky,
whose synthetic keys are already what cards treat as their host).
-}
feedSourceHost : FeedSource -> String
feedSourceHost source =
    case source of
        RellmServer server ->
            server.frontendHost

        RellmFederatedAuthor server _ ->
            server.frontendHost

        _ ->
            feedSourceKey source


{-| Every Mastodon instance host worth fetching -- both accounts connected via OAuth
(`mastodonAccounts`, which have no enable/disable flag of their own -- see that field's own doc) and
instances just being browsed anonymously and currently enabled (`browsedMastodonInstances`, see
`BrowsedMastodonInstance`'s own doc on what disabling one does here) -- deduplicated,
since `Mastodon.fetchPosts` hits the exact same unauthenticated public-timeline endpoint either way
(see that function's own doc: it never actually uses a `MastodonAccount`'s `accessToken`) -- there's
nothing a connected account's fetch gets that a browsed one doesn't, so fetching the same host twice
would just be a wasted request.
-}
mastodonHostsToFetch : Shared.Model -> List String
mastodonHostsToFetch shared =
    (List.map .instanceHost shared.accounts.mastodonAccounts
        ++ (shared.accounts.browsedMastodonInstances |> List.filter .enabled |> List.map .host)
    )
        |> Set.fromList
        |> Set.toList


{-| The "Posts Before <date>" cutoff every source's fetch should honor -- `Just` only on that tab.
-}
beforeCutoff : Model -> Maybe Time.Posix
beforeCutoff model =
    if model.tab == PostsBeforeDate then
        model.publishedBefore

    else
        Nothing


{-| The users `source`'s server should leave out of its response --
`Shared.Countabilibar`'s hidden ones on that server. Hiding one makes room for the others' posts in the
response (it holds a fixed number of posts), which filtering them out of what's already loaded
couldn't. Always none for any other kind of source.
-}
feedSourceExcludedAuthorIds : Model -> FeedSource -> List String
feedSourceExcludedAuthorIds model source =
    case source of
        RellmServer server ->
            Countabilibar.hiddenAuthorIds model.hidden server.frontendHost

        _ ->
            []


{-| One real `GetPosts` fetch of `server`, scoped to `authorId` (the page's own `author`, or one `RellmFederatedAuthor`'s profile) and settling as `source`'s own `GotFeedPosts`. `cursor` is the page number to ask for (`fromServerResult` hands out the next one), `Nothing` for the first. -}
fetchRellmPosts : Shared.Model -> Model -> Int -> Maybe String -> FeedSource -> RellmServer -> Maybe String -> Effect Msg
fetchRellmPosts shared model requestId cursor source server authorId =
    let
        cutoff : Maybe Time.Posix
        cutoff =
            beforeCutoff model

        page : Int
        page =
            cursor |> Maybe.andThen String.toInt |> Maybe.withDefault 0
    in
    Posts.fetchPosts
        shared.accounts
        ( RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts server.frontendHost |> Maybe.map .userId
        , server.frontendHost
        )
        authorId
        (feedSourceExcludedAuthorIds model source)
        model.searchText
        model.context
        (feedOrder shared model)
        cutoff
        page
        |> Task.attempt (fromServerResult page >> GotFeedPosts (feedSourceKey source) requestId)
        |> Effect.fromCmd


{-| Actually fires one `FeedSource`'s fetch -- a real `GetPosts` RPC (author-scoped, search/context/
cutoff-aware) for a `RellmServer`, or an unauthenticated/self-authenticated plain `Task.attempt`
against Mastodon's/Bluesky's own REST API for the other two, translated via
`Shared.Federation.Mastodon.fetchPosts`/`Shared.Federation.Bluesky.fetchPosts`. `BlueskyFeed` is the
one partial exception: a non-blank `model.searchText` switches it to `Bluesky.searchPosts` instead
(Bluesky's own real, network-wide search endpoint) -- the closest either federated source gets to a
real `GetPosts` request's own `TEXTSEARCH` mode. `MastodonInstance` has no search equivalent wired up
at all, so its fetch ignores `model.searchText` entirely. Every case funnels its result through the
same `GotFeedPosts` `Msg` regardless -- see `fromServerResult`/`fromFederatedResult`.

`cursor` is `Nothing` for a source's first page, or what the previous page's `FeedLoaded` handed out
(`ServerFeed.next`) for a later one -- what each source's cursor means is its own: see `fromServerResult`,
`Mastodon.fetchPosts` and `Bluesky.feedPageDecoder`.
-}
fetchFeedSource : Shared.Model -> Model -> Int -> Maybe String -> FeedSource -> Effect Msg
fetchFeedSource shared model requestId cursor source =
    case source of
        RellmServer server ->
            fetchRellmPosts shared model requestId cursor source server (model.author |> Maybe.map (Tuple.second >> .id))

        RellmFederatedAuthor server userId ->
            fetchRellmPosts shared model requestId cursor source server (Just userId)

        MastodonInstance host ->
            case ( isFollowingListing shared model, mastodonAccountForHost shared host ) of
                ( True, Just account ) ->
                    -- Through `performWithMastodonAccount` so a revoked/expired token is refreshed (or the
                    -- account flagged for reconnect) rather than failing the feed until a reload.
                    MastodonAccounts.performWithMastodonAccount account
                        (\token -> Mastodon.fetchHomeTimeline host token (beforeCutoff model) cursor)
                        |> Task.attempt (fromMastodonResult account >> GotFeedPosts (feedSourceKey source) requestId)
                        |> Effect.fromCmd

                _ ->
                    (if isPopularListing model then
                        Mastodon.fetchTrendingPosts host cursor

                     else
                        Mastodon.fetchPosts host (beforeCutoff model) cursor
                    )
                        |> Task.attempt (fromFederatedResult >> GotFeedPosts (feedSourceKey source) requestId)
                        |> Effect.fromCmd

        BlueskyFeed account ->
            let
                trimmedSearch : String
                trimmedSearch =
                    String.trim model.searchText

                request : BlueskyAuth -> Task.Task Http.Error ( List Post, Maybe String )
                request auth =
                    if not (String.isEmpty trimmedSearch) then
                        Bluesky.searchPosts Bluesky.SearchTop (beforeCutoff model) auth trimmedSearch cursor

                    else if isPopularListing model then
                        Bluesky.fetchWhatsHot auth cursor

                    else if isFollowingListing shared model then
                        Bluesky.fetchPosts (beforeCutoff model) auth cursor

                    else
                        -- Like a real server's `ALL_ACCESSIBLE_POSTS`: everyone's newest posts, not just
                        -- the account's follows (that's "Following", above).
                        Bluesky.fetchLatestPosts (beforeCutoff model) auth cursor
            in
            BlueskyAccounts.performWithBlueskyAccount account request
                |> Task.attempt (fromBlueskyResult account >> GotFeedPosts (feedSourceKey source) requestId)
                |> Effect.fromCmd

        BlueskyAppViewFeed host ->
            -- Anonymous: straight from the AppView, no account, nothing to refresh/persist. A blank
            -- `model.searchText` shows the newest posts on the network (`Bluesky.fetchLatestPosts`);
            -- otherwise it's a network-wide post search. Either way it's `searchPosts`, which the
            -- public AppView only answers on its `api.bsky.app` front door (see `anonymousSearchHost`).
            (if not (String.isEmpty (String.trim model.searchText)) then
                Bluesky.searchPosts Bluesky.SearchTop (beforeCutoff model) (blueskyAuthFor (anonymousSearchHost host)) (String.trim model.searchText) cursor

             else if isPopularListing model then
                Bluesky.fetchWhatsHot (blueskyAuthFor host) cursor

             else
                Bluesky.fetchLatestPosts (beforeCutoff model) (blueskyAuthFor (anonymousSearchHost host)) cursor
            )
                |> Task.attempt (fromFederatedResult >> GotFeedPosts (feedSourceKey source) requestId)
                |> Effect.fromCmd

        MastodonAccountFeed ref ->
            Mastodon.fetchAccountStatuses ref.instanceHost ref.accountId cursor
                |> Task.attempt (fromFederatedResult >> GotFeedPosts (feedSourceKey source) requestId)
                |> Effect.fromCmd

        BlueskyAuthorFeed ref ->
            case AccountsPanel.activeBlueskyAccount shared.accounts of
                Just viewerAccount ->
                    BlueskyAccounts.performWithBlueskyAccount viewerAccount (\accessToken -> Bluesky.fetchAuthorFeed accessToken ref.handle cursor)
                        |> Task.attempt (fromBlueskyResult viewerAccount >> GotFeedPosts (feedSourceKey source) requestId)
                        |> Effect.fromCmd

                Nothing ->
                    -- No connected Bluesky account: an author's public posts read fine anonymously
                    -- (from whichever AppView is browsed, else Bluesky's public one) -- nothing to
                    -- refresh/persist.
                    Bluesky.fetchAuthorFeed (AccountsPanel.browsedBlueskyAuth shared.accounts) ref.handle cursor
                        |> Task.attempt (fromFederatedResult >> GotFeedPosts (feedSourceKey source) requestId)
                        |> Effect.fromCmd


{-| Fetches `sourcesToFetch` using the current `model.searchText`/`model.context` (for a `RellmServer`,
full author-scoped/search/context/cutoff support; for a `BlueskyFeed`, just `model.searchText`, see
`fetchFeedSource`'s own doc; meaningless to a `MastodonInstance`, which has no search of its own),
and drops any already-fetched source that's no longer `relevantFeedSources` -- shared by
`fetchNewFeeds` (which only passes the sources that actually need it, see its own doc comment) and
`applySearchChange` (which always passes every relevant server _and_ Bluesky account, since a changed
search must re-fetch everything regardless of whether that source's acting account also happens to
have changed -- `MastodonInstance` sources are deliberately never included there, since they have no
server-side search at all, so re-fetching one on every keystroke would just be a wasted,
unfiltered-anyway request).

A source already `Loaded` under the _same_ acting account (see `feedSourceAccountId`) keeps showing
its last-known posts (`status` left untouched) while the re-fetch is in flight, rather than being
reset to `Loading` first -- `Loading` isn't rendered as its own state anywhere in this module, so the
only thing resetting it did was drop that source out of `syncAnimations`' `currentPosts`, which reads
as every one of its posts fading out and back in a moment later, even though `applySearchChange`'s
response usually still contains most of the same posts. See
`Components.Pages.EventsPage.refetchServers`'s own doc for where this was first diagnosed (a periodic
full-list flicker there) and ported from. A genuinely new source, or a `RellmServer` whose acting
account just changed (sign-in/out), still resets to `Loading` -- its previous posts (fetched under a
different or no account) are stale/invalid, not just "not yet refreshed," so they should disappear
rather than linger.

A no-op (nothing touched, no fetch fired) while `model.tab == PostsBeforeDate` and
`model.publishedBefore` is still `Nothing` -- mirrors `Components.Pages.EventsPage.refetchServers`'s
own guard on `model.endsAfter`: fetching with no real cutoff yet in hand would ask for `RecentPosts`'
full feed for the brief instant before `GotNow` resolves one, rather than just waiting.

-}
refetchFeeds : Shared.Model -> Model -> List FeedSource -> ( Model, Effect Msg )
refetchFeeds shared model sourcesToFetch =
    if model.tab == PostsBeforeDate && model.publishedBefore == Nothing then
        ( model, Effect.none )

    else
        let
            keptKeys : List String
            keptKeys =
                relevantFeedSources shared model |> List.map feedSourceKey

            prunedPostsByServer : Dict String ServerFeed
            prunedPostsByServer =
                Dict.filter (\host _ -> List.member host keptKeys) model.postsByServer

            -- Each source gets the next `requestId`, so only its newest fetch's response lands (see
            -- `ServerFeed.requestId`) -- e.g. typing "tom" then "tom p" quickly can't let a slow "tom"
            -- response replace the "tom p" results, nor a slow search replace the feed after clearing it.
            markSource : FeedSource -> ( Dict String ServerFeed, List ( Int, FeedSource ) ) -> ( Dict String ServerFeed, List ( Int, FeedSource ) )
            markSource source ( dict, started ) =
                let
                    key : String
                    key =
                        feedSourceKey source

                    accountId : Maybe String
                    accountId =
                        feedSourceAccountId shared source

                    feedIfSameAccount : Maybe ServerFeed
                    feedIfSameAccount =
                        Dict.get key dict
                            |> Maybe.andThen
                                (\feed ->
                                    if feed.accountId == accountId then
                                        Just feed

                                    else
                                        Nothing
                                )

                    requestId : Int
                    requestId =
                        model.nextRequestId + List.length started
                in
                -- A kept feed keeps its cursor too (it only matters once the refetch's own first page has
                -- replaced the posts, which sets it afresh), and the new fetch is always a first page.
                ( Dict.insert key
                    { status = feedIfSameAccount |> Maybe.map .status |> Maybe.withDefault Loading
                    , accountId = accountId
                    , host = feedSourceHost source
                    , requestId = requestId
                    , excludedAuthorIds = feedSourceExcludedAuthorIds model source
                    , refreshing = True
                    , next = feedIfSameAccount |> Maybe.andThen .next
                    , loadingMore = False
                    , rankBase = feedIfSameAccount |> Maybe.map .rankBase |> Maybe.withDefault 1
                    , fetchedAt = feedIfSameAccount |> Maybe.andThen .fetchedAt
                    , fromCache = feedIfSameAccount |> Maybe.map .fromCache |> Maybe.withDefault False
                    }
                    dict
                , started ++ [ ( requestId, source ) ]
                )

            ( markedPostsByServer, startedFetches ) =
                List.foldl markSource ( prunedPostsByServer, [] ) sourcesToFetch
        in
        ( { model
            | postsByServer = markedPostsByServer
            , nextRequestId = model.nextRequestId + List.length startedFetches
          }
        , Effect.batch (List.map (\( requestId, source ) -> fetchFeedSource shared model requestId Nothing source) startedFetches)
        )
            |> Tuple.mapFirst syncAnimations


{-| Asks the sources named by `keys` (`postsByServer` keys) for the page after what they have loaded, to be
appended to it when it lands (`GotFeedPosts`). A source that is out of pages, or already has a fetch in
flight, is skipped.
-}
loadMoreFeeds : Shared.Model -> Model -> List String -> ( Model, Effect Msg )
loadMoreFeeds shared model keys =
    let
        sources : List FeedSource
        sources =
            relevantFeedSources shared model
                |> List.filter (\source -> List.member (feedSourceKey source) keys)

        start : FeedSource -> ( Model, List (Effect Msg) ) -> ( Model, List (Effect Msg) )
        start source ( current, effects ) =
            case Dict.get (feedSourceKey source) current.postsByServer of
                Just feed ->
                    case feed.next of
                        Just cursor ->
                            if feed.loadingMore || feed.refreshing then
                                ( current, effects )

                            else
                                let
                                    requestId : Int
                                    requestId =
                                        current.nextRequestId
                                in
                                ( { current
                                    | nextRequestId = requestId + 1
                                    , postsByServer =
                                        Dict.insert (feedSourceKey source)
                                            { feed | requestId = requestId, loadingMore = True, refreshing = True }
                                            current.postsByServer
                                  }
                                , fetchFeedSource shared current requestId (Just cursor) source :: effects
                                )

                        Nothing ->
                            ( current, effects )

                Nothing ->
                    ( current, effects )

        ( newModel, fetches ) =
            List.foldl start ( model, [] ) sources
    in
    ( newModel, Effect.batch fetches )


{-| Drops posts for sources that are no longer relevant (so disabling a server, or removing a
browsed Mastodon instance/connected Bluesky account, hides its posts entirely), and re-fetches a
`RellmServer` whose acting account (the first enabled account signed into it, or anonymous) has
changed since the last fetch -- covering both disabling an account (falls back to anonymous) and
enabling a different one. A `MastodonInstance`/`BlueskyFeed` never has an "acting account" that can
change this way (see `feedSourceAccountId`), so this only ever re-fetches one of those the first time
it shows up as a key that isn't in `model.postsByServer` yet -- i.e. once, right after it's
added/connected, live while this page is already open, rather than waiting for a fresh visit.
Already-fetched-with-the-same-account sources are cheap to skip, so this is safe to call as often as
it likes.

This is event-driven -- any `AccountsPanel` message passing through `update`'s `SharedMsg` branch
triggers a call, since that covers server/account add/remove/enable/toggle and Mastodon/Bluesky
connect/browse/disconnect alike, including reconnecting persisted servers on app startup
(`Main.notifyPageOfSharedMsg` forwards those top-level `Shared` messages into whichever page is
active). `subscriptions`' poll is just a distrustful fallback in case some future state change
doesn't route through `SharedMsg`, so it can be slow.

-}
fetchNewFeeds : Shared.Model -> Model -> ( Model, Effect Msg )
fetchNewFeeds shared model =
    let
        sourcesToFetch : List FeedSource
        sourcesToFetch =
            relevantFeedSources shared model
                |> List.filter
                    (\source ->
                        case Dict.get (feedSourceKey source) model.postsByServer of
                            Nothing ->
                                True

                            Just feed ->
                                feed.accountId /= feedSourceAccountId shared source || feed.excludedAuthorIds /= feedSourceExcludedAuthorIds model source
                    )
    in
    refetchFeeds shared model sourcesToFetch


{-| Re-fetches every relevant server, plus every enabled Bluesky account (unconditionally -- unlike
`fetchNewFeeds`, a changed search has to override every already-Loaded feed, not just sources whose
acting account changed) and persists the new `search_text`/`context` to the URL -- the single path
`SearchDebounceElapsed`, `ContextChanged`, and `ClearSearchClicked` all funnel through. Bluesky --
both connected accounts and browsed AppViews -- is included here (unlike `MastodonInstance`, which has
no search of its own -- see `refetchFeeds`'s own doc) since `fetchFeedSource` actually does something
different with a changed `model.searchText` for them (`Bluesky.searchPosts` instead of `Bluesky.fetchPosts`/
`fetchLatestPosts`), gated the same way
`relevantFeedSources` gates it off entirely: only while `model.author == Nothing`, since a Bluesky
network-wide search has no way to scope itself to one profile's own posts the way a real `GetPosts`
request can.
-}
applySearchChange : Shared.Model -> Model -> ( Model, Effect Msg )
applySearchChange shared model =
    let
        sourcesToRefetch : List FeedSource
        sourcesToRefetch =
            List.map RellmServer (relevantServers shared model)
                ++ federatedAuthorSources shared model
                ++ federatedSimpleSources shared model

        ( refetchedModel, refetchEffect ) =
            refetchFeeds shared (resetWindow model) sourcesToRefetch
    in
    ( refetchedModel, Effect.batch [ refetchEffect, pushUrl refetchedModel ] )


{-| Reacts to `Shared.CreateNewPanel`'s own `GotSaveResult` succeeding --
splices a freshly-created `CreateNewPanel.CreatedPost` straight into this
page's already-fetched `postsByServer` (so the poster sees their own new post
immediately, no round-trip needed) rather than waiting on the next `Poll`/
account-change refetch to surface it. Ignored entirely unless it's actually
relevant to what's currently on screen: a `CreatedEvent` (irrelevant here --
`EventsPage` handles that half), a host that isn't one of `relevantServers`
(e.g. some other federated server this feed doesn't show), or a search/tab
state a brand-new post wouldn't belong in anyway (`model.tab ==
PostsBeforeDate`, an explicit past cutoff a just-created "now" post has no
business appearing under, or `model.context == REPLY`, since this panel only
ever creates top-level posts) are all left untouched.

While there's active search text, a locally-spliced-in post wouldn't actually
match the search server-side, so this instead falls back to
`applySearchChange`'s own full re-fetch -- the one case here that's a genuine
refresh rather than a purely local update.

-}
applyCreatedItem : Shared.Model -> CreateNewPanel.CreatedItem -> Model -> ( Model, Effect Msg )
applyCreatedItem shared createdItem model =
    case createdItem of
        CreateNewPanel.CreatedEvent _ _ ->
            ( model, Effect.none )

        CreateNewPanel.CreatedPost host post ->
            if model.tab == RecentPosts && model.context == POST && List.member host (List.map .frontendHost (relevantServers shared model)) then
                if String.isEmpty (String.trim model.searchText) then
                    ( { model
                        | postsByServer =
                            Dict.update host (Maybe.map (\feed -> { feed | status = prependPost post feed.status })) model.postsByServer
                      }
                        |> syncAnimations
                    , Effect.none
                    )

                else
                    applySearchChange shared model

            else
                ( model, Effect.none )


prependPost : Post -> ServerPosts -> ServerPosts
prependPost post status =
    case status of
        Loaded posts ->
            Loaded (post :: posts)

        _ ->
            status


{-| Keeps `Shared.Breadcrumbs` pointed at this feed's own root: `FromServerHost
mainFrontendHost` for an unfiltered feed (`model.author == Nothing`, e.g.
`Pages.Posts`), or `FromUser` the already-resolved author once one's known
(`Pages.UsernameOrCustomTab_.Posts`/`Pages.User.UserId_.Posts`, which only ever call
`init` once their own `Resolver` has actually loaded the `User` -- see
`Pages.UsernameOrCustomTab_.Posts.update`) -- mirrors
`Components.Pages.UserProfilePage.setBreadcrumbsHost`, reissued after every
`update`, a no-op once already in sync via the same equality check.

Always `Effect.none` for an embedded copy (`model.embeddedPage`, e.g.
`Pages.Home_`'s or `Components.Pages.UserProfilePage`'s own) -- the embedding
page already owns `Shared.Breadcrumbs` itself, so this copy asserting a root
of its own on every `update` (including every animation tick, e.g. from
`postAnimations`) would otherwise fight the real owner for it, flickering
between the two roots whenever this page's `update` fires more often than the
embedding page's own (previously the actual cause of a breadcrumb flicker
during `Components.Pages.UserProfilePage`'s `EventsPage` animations).

-}
setBreadcrumbsRoot : Shared.Model -> Model -> Effect Msg
setBreadcrumbsRoot shared model =
    if model.embeddedPage then
        Effect.none

    else
        let
            ( root, host ) =
                case model.author of
                    Just ( authorHost, user ) ->
                        ( Breadcrumbs.FromUser user, authorHost )

                    Nothing ->
                        ( Breadcrumbs.FromServerHost shared.accounts.mainFrontendHost, shared.accounts.mainFrontendHost )
        in
        if shared.breadcrumbs.root == Just root then
            Effect.none

        else
            Effect.fromShared (Shared.BreadcrumbsMsg (Breadcrumbs.SetRoot root host []))


{-| Persists `model.searchText`/`model.context`/`model.tab`'s own
`publishedBefore` cutoff to the URL as `search_text`/`context`/
`published_before` query params, via `replaceUrl` (not the navigation
function `pushUrl` -- editing the search box/date input shouldn't spam
browser history with one entry per debounce fire). Each omitted entirely
while at its default (blank search, `POST` context, `RecentPosts` tab), so
the common case keeps a clean URL. Query-string-only navigation like this
doesn't re-trigger this page's `init` -- see `Main.elm`'s `ChangedUrl`
handler, which only does that when `url.path` itself changes. Built as one
combined list (rather than each concern pushing its own `replaceUrl`
independently) because `Browser.Navigation.replaceUrl`/`Url.Builder.toQuery`
replace the _whole_ query string -- independent single-param pushes would
each silently wipe out whatever the others had just set. Mirrors
`Components.Pages.EventsPage.pushUrl`/`queryParams`.
-}
pushUrl : Model -> Effect Msg
pushUrl model =
    let
        searchTextParam : List Url.Builder.QueryParameter
        searchTextParam =
            if String.isEmpty (String.trim model.searchText) then
                []

            else
                [ Url.Builder.string "search_text" model.searchText ]

        contextParam : List Url.Builder.QueryParameter
        contextParam =
            if model.context == POST then
                []

            else
                [ Url.Builder.string "context" (postContextParam model.context) ]

        sortParam : List Url.Builder.QueryParameter
        sortParam =
            if model.sort /= model.serverDefaultSort then
                [ Url.Builder.string "sort" (postsSortParam model.sort) ]

            else
                []

        publishedBeforeParam : List Url.Builder.QueryParameter
        publishedBeforeParam =
            case ( model.tab, model.publishedBefore ) of
                ( PostsBeforeDate, Just cutoff ) ->
                    [ Url.Builder.string "published_before" (Conversions.isoUtcString cutoff) ]

                _ ->
                    []
    in
    Browser.Navigation.replaceUrl model.navKey (model.path ++ Url.Builder.toQuery (searchTextParam ++ contextParam ++ sortParam ++ publishedBeforeParam))
        |> Effect.fromCmd


{-| The sort the Posts page starts on absent a choice: the user's own "Default Posts Feed" preference
(`Shared.UserPreferences.postsSort`), else the main server's `post_settings.default_sort`
(`RellmServers.serverDefaultPostsSort`), `SortRecent` while that server or its configuration isn't known yet.
-}
configuredDefaultSort : Shared.Model -> PostsSort
configuredDefaultSort shared =
    case
        shared.userPreferences.postsSort
            |> Maybe.withDefault (RellmServers.serverDefaultPostsSort shared.accounts.servers shared.accounts.mainFrontendHost)
    of
        DEFAULTPOSTSSORTPOPULAR ->
            SortPopular

        DEFAULTPOSTSSORTFOLLOWING ->
            SortFollowing

        _ ->
            SortRecent


{-| Only an unscoped feed -- the standalone Posts page and the home page's embedded copy, both with a
`sortSelectView` -- follows the server's `default_sort`; the profile pages' copies (`Components.Pages.UserProfilePage`
and the Mastodon/Bluesky profiles, which always have an `author` or `profileFeedSource`) stay on `SortRecent`
unless the URL says otherwise.
-}
usesServerDefaultSort : Maybe ( String, User ) -> Maybe FeedSource -> Bool
usesServerDefaultSort author profileFeedSource =
    author == Nothing && profileFeedSource == Nothing


{-| `fetchNewFeeds`, after `adoptServerDefaultSort` -- a refetch of every source instead when that moved `sort`,
and a rewrite of the URL's `sort` whenever the default itself moved.
-}
adoptDefaultSortAndFetch : Shared.Model -> Model -> ( Model, Effect Msg )
adoptDefaultSortAndFetch shared model =
    let
        adoptedModel : Model
        adoptedModel =
            adoptServerDefaultSort shared model
    in
    if adoptedModel.sort /= model.sort || adoptedModel.serverDefaultSort /= model.serverDefaultSort then
        -- `pushUrl` leaves `sort` out exactly when it matches the default, so a changed default
        -- re-derives the URL (keeping a chosen sort explicit if it now differs).
        let
            ( refetchedModel, refetchEffect ) =
                if adoptedModel.sort /= model.sort then
                    refetchFeeds shared (resetWindow adoptedModel) (relevantFeedSources shared adoptedModel)

                else
                    fetchNewFeeds shared adoptedModel
        in
        ( refetchedModel, Effect.batch [ refetchEffect, pushUrl refetchedModel ] )

    else
        fetchNewFeeds shared adoptedModel


{-| Re-reads `configuredDefaultSort` into `serverDefaultSort`, carrying an unchosen `sort` along with it.
-}
adoptServerDefaultSort : Shared.Model -> Model -> Model
adoptServerDefaultSort shared model =
    if usesServerDefaultSort model.author model.profileFeedSource then
        let
            defaultSort : PostsSort
            defaultSort =
                configuredDefaultSort shared
        in
        { model
            | serverDefaultSort = defaultSort
            , sort =
                if model.sortChosen then
                    model.sort

                else
                    defaultSort
        }

    else
        model


{-| `recent`/`popular` as sent via `sort`'s URL query param and `sortSelectView`'s `<select>`
`value`/`onInput`; `postsSortFromParam` reads it back case-insensitively.
-}
postsSortParam : PostsSort -> String
postsSortParam sort =
    case sort of
        SortRecent ->
            "recent"

        SortPopular ->
            "popular"

        SortFollowing ->
            "following"


postsSortFromParam : String -> Maybe PostsSort
postsSortFromParam param =
    case String.toLower param of
        "recent" ->
            Just SortRecent

        "popular" ->
            Just SortPopular

        "following" ->
            Just SortFollowing

        _ ->
            Nothing


{-| `post`/`reply` as sent via `search_text`/`context`'s URL query param and
`searchRowView`'s `<select>` `value`/`onInput` -- lowercase since it's the
URL-facing form; `postContextFromParam` reads it back case-insensitively, so
`?context=REPLY`/`?context=Reply`/etc. (e.g. a hand-edited or older link)
still work.
-}
postContextParam : PostContext -> String
postContextParam context =
    case context of
        REPLY ->
            "reply"

        _ ->
            "post"


{-| Case-insensitive inverse of `postContextParam`. Any other `PostContext`
(there are more, but only `POST`/`REPLY` are offered in the chooser -- see
`searchRowView`) round-trips back to `Nothing`/is left alone.
-}
postContextFromParam : String -> Maybe PostContext
postContextFromParam param =
    case String.toUpper param of
        "POST" ->
            Just POST

        "REPLY" ->
            Just REPLY

        _ ->
            Nothing


{-| Title-cased display label for `searchRowView`'s context chooser --
`postContextParam`/`postContextFromParam` handle the URL/`<select>` `value`
round-trip separately, since those are deliberately not title-cased.
-}
postContextLabel : PostContext -> String
postContextLabel context =
    case context of
        REPLY ->
            "Replies"

        _ ->
            "Posts"



-- ANIMATION


{-| Identifies a post independently of which server/account fetched it, for
`postAnimations` -- `postHref`'s `id@host` convention is reused here purely as
a unique dict key, not as a route.
-}
postAnimationKey : String -> Post -> String
postAnimationKey host post =
    host ++ "@" ++ post.id


{-| Reconciles `postAnimations` with the posts currently `Loaded` in `postsByServer` (real servers
and Mastodon/Bluesky feeds alike, now that both live in the same dict -- see `FeedSource`'s own doc):
starts a fade-in for newly-seen posts, a fade-out for posts that dropped out (rather than deleting
them outright), and un-interrupts a still-fading-out post that reappeared. Safe/cheap to call after
every `postsByServer` change, so `update` just calls it unconditionally wherever it might have
changed. `RemovePost` is what actually drops a gone post's animation entry once its fade-out
finishes. See `UI.Flip.syncAnimations` for the shared reconciliation logic this hands its own
`PostAnimation` shape to (mirrored by `Components.Pages.UsersPage.syncAnimations`).

Every `Loaded` list is filtered by `model.context` here regardless of source -- a no-op for a real
server's response (already scoped/filtered server-side to this exact request), but load-bearing for
a Mastodon/Bluesky feed, which has no notion of `model.context` at all: it's just whatever mix of
POST/REPLY the account's own feed happened to contain, so this is the one place that still has to
filter it by hand.

-}
syncAnimations : Model -> Model
syncAnimations =
    syncAnimationsWith Set.empty


{-| `syncAnimations`, with the posts in `atRest` (keys, see `postAnimationKey`) added without an enter
animation -- the ones brought back above the viewport by `TopReached`. Also what keeps `model.window` and
`model.edges` current: it renders the slice of `orderedEntries` that `model.window` covers, after
`Paging.normalize` has dropped any surplus from the top.

A post that is still loaded but no longer rendered -- scrolled out of the window, or not yet safe to show --
leaves at once rather than fading out like one that is really gone (a disabled server, a hidden user):
it's off screen anyway, and a collapse animation up there would move everything below it.
-}
syncAnimationsWith : Set String -> Model -> Model
syncAnimationsWith atRest model =
    let
        ordered : List FeedEntry
        ordered =
            orderedEntries model

        keys : List String
        keys =
            List.map .key ordered

        window : Paging.Window
        window =
            Paging.normalize keys model.window

        shown : List FeedEntry
        shown =
            Paging.visible .key window ordered

        currentPosts : Dict String { host : String, post : Post, rank : Float, atRest : Bool }
        currentPosts =
            shown
                |> List.map (\entry -> ( entry.key, { host = entry.host, post = entry.post, rank = entry.rank, atRest = Set.member entry.key atRest } ))
                |> Dict.fromList

        loaded : Set String
        loaded =
            loadedEntryKeys model
    in
    { model
        | window = window
        , edges =
            { above = Paging.hasHiddenAbove keys window
            , below = Paging.hasMoreBelow keys window || sourcesHaveMore model
            , total = List.length keys
            }
        , postAnimations =
            UI.Flip.syncAnimations
                RemovePost
                (\data ->
                    { host = data.host
                    , post = data.post
                    , flip =
                        if data.atRest then
                            UI.Flip.restingState

                        else
                            UI.Flip.enter
                    , rank = data.rank
                    }
                )
                (\data anim -> { anim | host = data.host, post = data.post, rank = data.rank })
                currentPosts
                (Dict.filter
                    (\key anim -> anim.flip.removing || not (Set.member key loaded) || Dict.member key currentPosts)
                    model.postAnimations
                )
    }


{-| A post on its way to the screen: `Paging.Entry`'s ordering fields, plus the post and the host it came
from.
-}
type alias FeedEntry =
    Paging.Entry { host : String, post : Post }


{-| How `orderedEntries` orders the feed: by `rank` when the response order is the point (the popular sort and
text searches), else newest first -- exactly `postsListView`'s sort.
-}
pagingOrder : Model -> Paging.Order
pagingOrder model =
    if not (String.isEmpty (String.trim model.searchText)) || isPopularListing model then
        Paging.ByRank

    else
        Paging.ByRecency


{-| One source's loaded posts in this `context`, not by anyone hidden -- what it contributes to the list --
with the `rank` of each: its place in the source's first page as a fraction (see `ServerFeed.rankBase`).
-}
feedEntries : Model -> ServerFeed -> List FeedEntry
feedEntries model feed =
    case feed.status of
        Loaded posts ->
            posts
                |> List.filter (\post -> post.context == model.context && not (isHiddenAuthor model feed.host post))
                |> List.indexedMap
                    (\index post ->
                        { key = postAnimationKey feed.host post
                        , host = feed.host
                        , post = post
                        , rank = toFloat index / toFloat (max 1 feed.rankBase)
                        , millis = Time.posixToMillis (Posts.postTimestamp post)
                        }
                    )

        _ ->
            []


{-| Every loaded post, in display order, that is fit to show: those no source with pages still to load could
yet owe a post ahead of (`Paging.safeEntries`). `model.window` renders a slice of this.
-}
orderedEntries : Model -> List FeedEntry
orderedEntries model =
    let
        order : Paging.Order
        order =
            pagingOrder model

        perFeed : List ( ServerFeed, List FeedEntry )
        perFeed =
            model.postsByServer |> Dict.values |> List.map (\feed -> ( feed, feedEntries model feed ))
    in
    perFeed
        |> List.concatMap Tuple.second
        |> List.map (\entry -> ( entry.key, entry ))
        |> Dict.fromList
        |> Dict.values
        |> Paging.sortEntries order
        |> Paging.safeEntries order (unfinishedFrontiers model |> List.map Tuple.second)


{-| The frontier (see `Paging.Frontier`) of every source that has more pages to give, by its
`postsByServer` key.
-}
unfinishedFrontiers : Model -> List ( String, Paging.Frontier )
unfinishedFrontiers model =
    model.postsByServer
        |> Dict.toList
        |> List.filterMap
            (\( key, feed ) ->
                if feed.next == Nothing then
                    Nothing

                else
                    Paging.frontierOf (feedEntries model feed) |> Maybe.map (Tuple.pair key)
            )


{-| The sources whose next page is what's needed to show more: those holding the list back
(`Paging.isBinding`). A source with more pages but further along than that isn't worth asking yet.
-}
bindingFeedKeys : Model -> List String
bindingFeedKeys model =
    let
        frontiers : List ( String, Paging.Frontier )
        frontiers =
            unfinishedFrontiers model
    in
    frontiers
        |> List.filter (\( _, frontier ) -> Paging.isBinding (pagingOrder model) (List.map Tuple.second frontiers) frontier)
        |> List.map Tuple.first


{-| Every post loaded and in this `context` (hidden or not yet safe to show or not) -- the ones `syncAnimationsWith`
removes at once, when they stop being rendered, rather than fading them out.
-}
loadedEntryKeys : Model -> Set String
loadedEntryKeys model =
    model.postsByServer
        |> Dict.values
        |> List.concatMap (feedEntries model)
        |> List.map .key
        |> Set.fromList


{-| Whether any source still has something to deliver: more pages, or a response that hasn't arrived yet.
-}
sourcesHaveMore : Model -> Bool
sourcesHaveMore model =
    model.postsByServer
        |> Dict.values
        |> List.any
            (\feed ->
                feed.next
                    /= Nothing
                    || feed.refreshing
                    || (case feed.status of
                            Loading ->
                                True

                            _ ->
                                False
                       )
            )


anyLoadingMore : Model -> Bool
anyLoadingMore model =
    model.postsByServer |> Dict.values |> List.any .loadingMore


{-| Whether reaching either end of the list should do nothing yet: posts are still animating in (see
`Model.revealing`) or a next page is on its way.
-}
isBusy : Model -> Bool
isBusy model =
    model.revealing || anyLoadingMore model


{-| The window back at the first posts -- for when the feed is being replaced by a different one (a new
search, sort or date).
-}
resetWindow : Model -> Model
resetWindow model =
    { model | window = Paging.initialWindow }



-- VIEW


{-| `showSearchRow` hides `searchRowView` (the search box + POST/REPLY context chooser together,
including its own trailing `exportButtonView`) when `False` -- used by `Pages.Home_`, which shows
its own `EventsPage`'s search box instead and keeps this module's `model.searchText` in sync with
it behind the scenes (see `Pages.Home_.update`'s cross-sync) rather than showing two redundant
boxes. Every other caller passes `True`, preserving the previous always-shown behavior.

A "Subscribe" link is exactly as useful without the search row as with it, though -- both
`Pages.Home_`'s embedded feed and `Components.Pages.UserProfilePage`'s own embedded posts list
(where `model.author` is already set, so `feedUrl` comes out `user_id`-scoped for free) still
want one. Since `showSearchRow = False` callers already render their own static heading
(`Pages.Home_.heading`/`Components.Pages.UserProfilePage.postsHeading`, both external to this
module -- see `recentPostsTabsView`'s own doc), `exportButtonView` is exposed for them to place
directly beside their own heading rather than this module inserting an otherwise-empty row of
its own for just that one button.

`showAuthorHeading` hides `authorHeadingView` (the "Posts | <name>" heading) when `False`
-- used by `Components.Pages.UserProfilePage`, which embeds this module a level below its own
already-shown username/avatar header (see `profileDetail`), so a second copy of the same name
would be redundant. Every other caller passes `True`, preserving the previous always-shown
(whenever `model.author` is `Just`) behavior.

-}
view : Shared.Model -> Bool -> Bool -> Model -> Html Msg
view shared showSearchRow showAuthorHeading model =
    div []
        [ recentPostsTabsView shared model
        , if showAuthorHeading then
            authorHeadingView shared model

          else
            text ""
        , if showSearchRow then
            searchRowView shared model

          else
            text ""
        , postsListView shared model
        ]


{-| The "Recent Posts"/"Recent Replies" heading's replacement on the
standalone, unfiltered Posts page (`model.author == Nothing`, `not
model.embeddedPage` -- `text ""` otherwise, so every other caller of `view`
is unaffected): two tabs (mirrors
`Components.Pages.EventsPage.tabsView`'s own look/structure), `RecentPosts`
(a plain pill button, carrying the same "Recent Posts"/"Recent Replies" label
`Pages.Posts`' own heading used to) and `PostsBeforeDate` (a `div` rather than
a `button`, since it nests a real `<input type="datetime-local">` and nesting
interactive content inside a `<button>` is invalid HTML) -- clicking either
(including anywhere in the second tab, to open the date input's native
picker, since the click still bubbles up to the wrapping `div`) or actually
changing the date both switch to it, per `TabChanged`'s own doc. Absent
entirely for `Pages.Home_`'s embedded copy (still gets its own static
"Recent Posts"/"Recent Replies" heading, see `Pages.Home_.heading`) and for
any author-scoped copy (`Pages.UsernameOrCustomTab_.Posts`/`Pages.User.UserId_.Posts`/
`Components.Pages.UserProfilePage`, which show `authorHeadingView` instead).
-}
recentPostsTabsView : Shared.Model -> Model -> Html Msg
recentPostsTabsView shared model =
    if model.author /= Nothing || model.embeddedPage then
        text ""

    else
        -- `cacheAlertView` sits beside the scrolling tab strip rather than in it: that strip clips anything
        -- hanging out of it (`overflow-x: auto`), which would cut off the alert's popover.
        div [ class "posts-tabs-row" ]
            [ cacheAlertView shared model
            , div [ class "filter-tabs-bar" ]
                [ -- A `div`, not a `button`, for the same reason as the date tab below: it nests a real
                  -- interactive control (the sort `<select>`).
                  div
                    [ classes
                        ("filter-tab"
                            :: "filter-tab-primary"
                            :: (if model.tab == RecentPosts then
                                    [ "background-color-primary" ]

                                else
                                    []
                               )
                        )
                    , onClick (TabChanged RecentPosts)
                    ]
                    [ sortSelectView shared model ]
                , div
                    [ classes
                        ("filter-tab"
                            :: (if model.tab == PostsBeforeDate then
                                    [ "background-color-primary" ]

                                else
                                    []
                               )
                        )
                    , onClick (TabChanged PostsBeforeDate)
                    ]
                    [ text (postsBeforeLabel model.context ++ " ")
                    , input
                        [ type_ "datetime-local"
                        , class "filter-tab-date-input"
                        , value
                            (SharedTime.formatDateTimeLocalInput
                                shared.time.browserTimeZone.zone
                                (Maybe.withDefault (Time.millisToPosix 0) model.publishedBefore)
                            )
                        , onInput PublishedBeforeInputChanged
                        ]
                        []
                    ]
                ]
            ]


{-| The "Recent Posts"/"Recently Popular Posts" `<select>` (or "Replies", matching `model.context`) --
`PostsSort`'s own chooser. It replaces what used to be a static "Recent Posts" heading: it is the first
tab on the standalone page (`recentPostsTabsView`), and `Pages.Home_`/`Components.Pages.UserProfilePage`
put it in their embedded heading's place. Styled (`.posts-sort-select`) to read as the heading/tab
label it replaces rather than as a form control.
-}
sortSelectView : Shared.Model -> Model -> Html Msg
sortSelectView shared model =
    let
        displayed : PostsSort
        displayed =
            displayedSort shared model

        sortOption : PostsSort -> Html Msg
        sortOption sort =
            option [ value (postsSortParam sort), selected (displayed == sort) ] [ text (sortLabel model.context sort) ]
    in
    select
        [ class "posts-sort-select"
        , value (postsSortParam displayed)
        , onInput (postsSortFromParam >> Maybe.withDefault SortRecent >> SortChanged)
        , title "Choose how posts are ordered"
        ]
        (sortOption SortRecent
            :: sortOption SortPopular
            :: (if followingOptionAvailable shared model then
                    [ sortOption SortFollowing ]

                else
                    []
               )
        )


{-| `sortSelectView`'s option labels: "Recent Posts"/"Recently Popular Posts", or "Replies" for the
`REPLY` context.
-}
sortLabel : PostContext -> PostsSort -> String
sortLabel context sort =
    case ( context, sort ) of
        ( REPLY, SortRecent ) ->
            "Recent Replies"

        ( REPLY, SortPopular ) ->
            "Recently Popular Replies"

        ( REPLY, SortFollowing ) ->
            "Following Replies"

        ( _, SortRecent ) ->
            "Recent Posts"

        ( _, SortPopular ) ->
            "Recently Popular Posts"

        ( _, SortFollowing ) ->
            "Following Posts"


{-| "Posts Before"/"Replies Before", matching `context` -- `recentPostsTabsView`'s
own `PostsBeforeDate` tab label, immediately followed by its `<input
type="datetime-local">`.
-}
postsBeforeLabel : PostContext -> String
postsBeforeLabel context =
    case context of
        REPLY ->
            "Replies Before"

        _ ->
            "Posts Before"


{-| Search box (debounced, see `SearchTextChanged`/`SearchDebounceElapsed`)
plus a POST/REPLY context chooser, side by side in the generic
`.filter-controls-row`/`.filter-search-field`/`.filter-controls-trailing`
(`ui/filter_bar.css`) -- only those two contexts are offered for now
(`Proto.Rellm.PostContext` has others, e.g. `EVENT`, that don't apply to a
plain posts feed). The clear ("╳") button, styled like `UI.elm`'s
`fieldClearButton`/`.field-clear-button` (can't reuse that directly -- it's
hardcoded to `Shared.Msg`/`AccountsPanel.Msg`, not this module's own `Msg`),
only appears once there's search text to clear.
-}
searchRowView : Shared.Model -> Model -> Html Msg
searchRowView shared model =
    div [ class "filter-controls-row" ]
        [ div [ class "filter-search-field" ]
            [ input
                [ type_ "text"
                , class "filter-search-input"
                , placeholder <|
                    case model.context of
                        REPLY ->
                            "Search replies..."

                        _ ->
                            "Search posts..."
                , value model.searchText
                , onInput SearchTextChanged
                , onEscape ClearSearchClicked
                ]
                []
            , if String.isEmpty model.searchText then
                text ""

              else
                button
                    [ type_ "button"
                    , class "field-clear-button"
                    , onClick ClearSearchClicked
                    , title "Clear search"
                    ]
                    [ text "╳" ]
            ]
        , div [ class "filter-controls-trailing" ]
            [ select [ class "posts-search-context", onInput ContextChanged ]
                (List.map
                    (\context ->
                        option
                            [ value (postContextParam context)
                            , selected (model.context == context)
                            ]
                            [ text (postContextLabel context) ]
                    )
                    [ POST, REPLY ]
                )
            , exportButtonView shared model
            ]
        ]


{-| `kind`'s own subscription path (see `backend/src/web/rss_subscription.rs`/
`atom_subscription.rs`) -- `feedUrl`'s own query-string-appending half.
-}
feedKindPath : ExportFeedKind -> String
feedKindPath kind =
    case kind of
        Rss ->
            "/rss.xml"

        Atom ->
            "/atom.xml"


feedKindLabel : ExportFeedKind -> String
feedKindLabel kind =
    case kind of
        Rss ->
            "RSS"

        Atom ->
            "Atom"


{-| The backend's `kind`-formatted feed endpoint (`GET /rss.xml`/`GET /atom.xml`,
`?user_id={id}` once `model.author` scopes this listing to one user) -- mirrors
`Components.Pages.EventsPage.icsUrl` exactly, just parameterized over which of the two formats,
and serving Posts instead of Events.
-}
feedUrl : Shared.Model -> Model -> ExportFeedKind -> String
feedUrl shared model kind =
    case model.author of
        Just ( host, user ) ->
            "https://" ++ host ++ feedKindPath kind ++ Url.Builder.toQuery [ Url.Builder.string "user_id" user.id ]

        Nothing ->
            "https://" ++ shared.accounts.mainFrontendHost ++ feedKindPath kind


{-| The "Export" icon button -- sits at the end of `searchRowView`'s `.filter-controls-trailing`
when that's shown (`showSearchRow = True`), or is placed directly by an embedding caller
(`Pages.Home_`/`Components.Pages.UserProfilePage`, see `view`'s own doc) beside their own static
heading when it's not. Exposed from this module for exactly that second case. Mirrors
`Components.Pages.EventsPage.exportButtonView` almost exactly (same
`popover-anchor`/`popover-toggle`/`popover`/`popover-backdrop` structure from `ui/popover.css`),
just offering both RSS and Atom links/copy buttons side by side instead of one ICS link, since a
Posts feed can be subscribed to as either format (see `logic::sync_sources::feed_sync`'s own
"either syncs the same way" symmetry on the _pulling-in_ side -- this is the _serving-out_ side).
-}
exportButtonView : Shared.Model -> Model -> Html Msg
exportButtonView shared model =
    if model.embeddedPage then
        div [ class "embedded-export-group" ]
            [ fullscreenButtonView shared model, exportButtonOnlyView shared model ]

    else
        exportButtonOnlyView shared model


{-| A circular "⛶" link just left of an embedded copy's export button, to the full Posts page --
`/{username}/posts` for an author-scoped copy, else the main server's own Posts tab (`/posts`, or
whatever path `customTabs` gives it, see `CustomNav.tabHref`). A non-empty `model.searchText` rides
along as `?search_text=` (the same param `init` reads back), so the full page opens already
filtered.
-}
fullscreenButtonView : Shared.Model -> Model -> Html msg
fullscreenButtonView shared model =
    a
        [ classes [ "filter-icon-button", "fullscreen-button" ]
        , href
            ((case model.author of
                Just ( host, author ) ->
                    usernameHref shared.accounts.mainFrontendHost host author.username ++ "/posts"

                Nothing ->
                    CustomNav.tabHref shared POSTSTAB
             )
                ++ (if String.isEmpty (String.trim model.searchText) then
                        ""

                    else
                        Url.Builder.toQuery [ Url.Builder.string "search_text" model.searchText ]
                   )
            )
        , title "Open full Posts page"
        ]
        [ text "⛶" ]


exportButtonOnlyView : Shared.Model -> Model -> Html Msg
exportButtonOnlyView shared model =
    div [ classes [ "posts-export", "popover-anchor" ] ]
        [ button
            [ classes [ "filter-icon-button", "popover-toggle", "background-color-nav", openClosedClass model.exportPopoverOpen ]
            , onClick ExportClicked
            , title "Export posts (RSS/Atom)"
            , type_ "button"
            ]
            [ text "⤓" ]
        , div [ classes [ "popover-backdrop", openClosedClass model.exportPopoverOpen ], onClick ExportPopoverClosed ] []
        , div [ classes [ "posts-export-popover", "popover", openClosedClass model.exportPopoverOpen ] ]
            [ h3 [ class "posts-export-popover-heading" ]
                [ text "Subscribe to Posts" ]
            , p [] [ text "Works with Feedly, Inoreader, NetNewsWire, and most feed readers." ]
            , div [ class "posts-export-popover-links" ]
                (List.map
                    (\kind ->
                        span []
                            [ text (feedKindLabel kind ++ ": ")
                            , a
                                [ href (feedUrl shared model kind)
                                , target "_blank"
                                , class "posts-export-popover-link"
                                ]
                                [ text (feedUrl shared model kind) ]
                            ]
                    )
                    [ Rss, Atom ]
                )
            , div [ class "posts-export-popover-copy-row" ]
                (List.map
                    (\kind ->
                        button
                            [ classes [ "posts-export-popover-copy", "background-color-primary" ]
                            , onClick (CopyLinkClicked kind)
                            , type_ "button"
                            ]
                            [ span [ class "posts-export-popover-copy-icon" ] [ text "⎘" ]
                            , span [ class "posts-export-popover-copy-label" ]
                                [ text
                                    (if model.copyLinkCopied == Just kind then
                                        "Copied!"

                                     else
                                        "Copy " ++ feedKindLabel kind ++ " Link"
                                    )
                                ]
                            ]
                    )
                    [ Rss, Atom ]
                )
            ]
        ]


{-| Fires `msg` (and suppresses the key's default effect) when Escape is
pressed in a text input -- mirrors `UI.elm`'s `onEnter`, just for a different
key; defined locally rather than imported from there since `UI` is the
higher-level module that itself ends up depending on pages like this one.
-}
onEscape : msg -> Html.Attribute msg
onEscape msg =
    preventDefaultOn "keydown"
        (Decode.field "key" Decode.string
            |> Decode.andThen
                (\key ->
                    if key == "Escape" then
                        Decode.succeed ( msg, True )

                    else
                        Decode.fail "Not the Escape key"
                )
        )


{-| "Posts"/"Replies" (matching `context` -- the same POST/REPLY chooser
`searchRowView` renders just below this) alone once there's an `author` to
filter by (even before that `User` -- already resolved by the caller, see
`init` -- has actually rendered), upgraded to "Posts | <name>" via
`Components.Users.ProfileHeading.nameHeader` (with that author's avatar, via
its resolved-host `RellmServer`/signed-in `Account`, if that host is
still a known server -- falling back to `ProfileHeading.usernameHeading`,
avatar-less, if not) -- absent entirely for `Pages.Home_`'s unfiltered feed
(`author == Nothing`), which supplies its own "Recent Posts"/"Recent Replies"
heading instead (see `Pages.Home_.heading`).
-}
authorHeadingView : Shared.Model -> Model -> Html Msg
authorHeadingView shared model =
    case model.author of
        Nothing ->
            text ""

        Just ( host, author ) ->
            let
                profileUrl : String
                profileUrl =
                    usernameHref shared.accounts.mainFrontendHost host author.username

                headingText : String
                headingText =
                    case model.context of
                        REPLY ->
                            "Replies"

                        _ ->
                            "Posts"
            in
            div [ class "posts-page-heading" ]
                [ -- Pages scoped to one author have no tabs or sort selector to hold it, so it leads this row.
                  cacheAlertView shared model
                , h2 [] [ text headingText ]
                , a [ href profileUrl, class <| hostnameToCSSClass host ]
                    [ case RellmServers.rellmServerForHost shared.accounts.servers host of
                        Just server ->
                            ProfileHeading.nameHeader server (RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts host) author

                        Nothing ->
                            ProfileHeading.usernameHeading author
                    ]
                ]


{-| The sources a switch between the `RecentPosts` and `PostsBeforeDate` tabs (or a change to the date) has to
refetch: every real server (the date is its cutoff) and every Mastodon/Bluesky source
(`federatedSimpleSources` -- they honor the same cutoff, and flip between trending/What's Hot and newest
with the tab, see `isPopularListing`).
-}
tabSensitiveSources : Shared.Model -> Model -> List FeedSource
tabSensitiveSources shared model =
    List.map RellmServer (relevantServers shared model) ++ federatedSimpleSources shared model


{-| The Mastodon-instance/Bluesky-account/Bluesky-AppView sources among `relevantFeedSources` -- the ones
translated client-side with no author scoping, as opposed to real servers (and their federated authors).
-}
federatedSimpleSources : Shared.Model -> Model -> List FeedSource
federatedSimpleSources shared model =
    relevantFeedSources shared model
        |> List.filter
            (\source ->
                case source of
                    MastodonInstance _ ->
                        True

                    BlueskyFeed _ ->
                        True

                    BlueskyAppViewFeed _ ->
                        True

                    _ ->
                        False
            )


{-| Whether "Following" has anyone to show -- signed in somewhere: an enabled Rellm account, a connected
Mastodon account, or an enabled Bluesky account. The sort option is hidden otherwise
(`followingOptionAvailable`), since every anonymous source would come back empty.
-}
followingAvailable : Shared.Model -> Bool
followingAvailable shared =
    List.any .enabled shared.accounts.accounts
        || not (List.isEmpty (followingMastodonHosts shared))
        || List.any .enabled shared.accounts.blueskyAccounts


{-| Whether `sortSelectView` offers "Following": signed in somewhere (`followingAvailable`) and looking at
the unscoped feed -- a user's profile (`model.author`/`profileFeedSource`) is already one account's posts.
-}
followingOptionAvailable : Shared.Model -> Model -> Bool
followingOptionAvailable shared model =
    model.author == Nothing && model.profileFeedSource == Nothing && followingAvailable shared


{-| Whether the feed is currently showing "Following" (see `PostsSort`): chosen, still available (signing
out of everything falls back to Recent Posts), and no search text (a search is network-wide, like every
other sort).
-}
isFollowingListing : Shared.Model -> Model -> Bool
isFollowingListing shared model =
    model.sort
        == SortFollowing
        && followingOptionAvailable shared model
        && String.isEmpty (String.trim model.searchText)


{-| `model.sort` as `sortSelectView` shows it -- `SortFollowing` reads as `SortRecent` while it's unavailable.
-}
displayedSort : Shared.Model -> Model -> PostsSort
displayedSort shared model =
    if model.sort == SortFollowing && not (followingOptionAvailable shared model) then
        SortRecent

    else
        model.sort


{-| What `Posts.fetchPosts` should order a real server's listing by.
-}
feedOrder : Shared.Model -> Model -> Posts.FeedOrder
feedOrder shared model =
    if isFollowingListing shared model then
        Posts.FromFollowing

    else if isPopularListing model then
        Posts.MostPopular

    else
        Posts.NewestFirst


{-| While showing "Following", a Rellm server only contributes if the viewer is signed in to it.
-}
followingServerAllowed : Shared.Model -> Model -> RellmServer -> Bool
followingServerAllowed shared model server =
    not (isFollowingListing shared model)
        || (RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts server.frontendHost /= Nothing)


{-| The Mastodon instances with a connected account that can still make requests (not `needsReauth`),
once each -- what "Following" reads the home timeline of.
-}
followingMastodonHosts : Shared.Model -> List String
followingMastodonHosts shared =
    shared.accounts.mastodonAccounts
        |> List.filter (\account -> not account.needsReauth)
        |> List.map .instanceHost
        |> Set.fromList
        |> Set.toList


mastodonAccountForHost : Shared.Model -> String -> Maybe MastodonAccount
mastodonAccountForHost shared host =
    shared.accounts.mastodonAccounts
        |> List.filter (\account -> account.instanceHost == host && not account.needsReauth)
        |> List.head


{-| Whether the feed is currently showing "Recently Popular Posts" (see `PostsSort`) -- the sort is
chosen, and it's the `RecentPosts` tab (the "Posts Before <date>" tab is chronological).
-}
isPopularListing : Model -> Bool
isPopularListing model =
    model.sort == SortPopular && model.tab == RecentPosts


{-| `model.postAnimations`, in display order:

  - **Most recent first** (`Posts.postTimestamp`'s "published\_at || created\_at") by default, including on
    the "Posts Before <date>" tab -- on every platform.
  - **By `rank`** -- each post's position within its own source's response -- when the response order is
    the point: the "Recently Popular Posts" sort (`isPopularListing`), and any text search (a real server's
    `TEXT_SEARCH` is relevance-ranked, see `backend/src/rpcs/posts/get_posts.rs`'s `get_search_posts`, and
    Bluesky's `searchPosts` is asked for `sort=top`). Sorting those by recency would throw the ranking
    away. Sources interleave (every source's top result, then every source's second, ...), with recency
    only breaking ties. On "Posts Before" a search is still relevance-ranked, restricted to what was
    posted before the date.
-}
postsListView : Shared.Model -> Model -> Html Msg
postsListView shared model =
    let
        postsWord : String
        postsWord =
            case model.context of
                REPLY ->
                    "replies"

                _ ->
                    "posts"
    in
    if Dict.isEmpty model.postsByServer then
        p [ class "posts-empty" ] [ text <| "Connect to a server to see recent " ++ postsWord ++ "." ]

    else
        let
            sortedAnimations : List ( String, PostAnimation )
            sortedAnimations =
                model.postAnimations
                    |> Dict.toList
                    |> (if not (String.isEmpty (String.trim model.searchText)) || isPopularListing model then
                            List.sortBy (\( _, anim ) -> ( anim.rank, -(Time.posixToMillis (Posts.postTimestamp anim.post)) ))

                        else
                            List.sortBy (\( _, anim ) -> -(Time.posixToMillis (Posts.postTimestamp anim.post)))
                       )
        in
        if List.isEmpty sortedAnimations then
            p [ class "posts-empty" ] [ text <| "No " ++ postsWord ++ " yet." ]

        else
            div []
                [ if model.edges.above then
                    div [ class "posts-return-top" ]
                        [ scrollSentinel (scrollToken model) TopReached
                        , button [ class "posts-return-top-button", onClick ReturnToTopClicked ] [ text "↑ Return to top" ]
                        ]

                  else
                    text ""
                , Html.Keyed.node "div"
                    [ id postsListId, class "posts-list flip-animated-column", attribute "data-cache-key" model.path ]
                    (List.map (postAnimationView shared model.federatedAuthors model.showSyncDestinations model.availableSyncDestinations model.pushStatuses) sortedAnimations)
                , postsListFooter model postsWord
                ]


{-| When the posts shown were fetched, if they were restored from `Shared.PostsCache` and are now more than five
minutes old -- the oldest cached source still showing; `Nothing` otherwise, when there is nothing to warn about.
-}
staleCacheSince : Shared.Model -> Model -> Maybe Time.Posix
staleCacheSince shared model =
    model.postsByServer
        |> Dict.values
        |> List.filter .fromCache
        |> List.filterMap (.fetchedAt >> Maybe.map Time.posixToMillis)
        |> List.minimum
        |> Maybe.andThen
            (\fetched ->
                PostsCache.ageLabel (Time.posixToMillis (Maybe.withDefault shared.time.now model.now) - fetched)
                    |> Maybe.map (\_ -> Time.millisToPosix fetched)
            )


{-| A "⚠" icon button, sized like the export button and in the same row as the sort selector/tabs (to the left of
them), that opens a popover (down and to the right) saying the posts shown are cached and when they were loaded
-- only while they are, and more than five minutes old (`staleCacheSince`); nothing otherwise. It lives in the
heading row, not above the list, so it appearing never pushes the posts down.
-}
cacheAlertView : Shared.Model -> Model -> Html Msg
cacheAlertView shared model =
    case staleCacheSince shared model of
        Just fetchedAt ->
            div [ classes [ "posts-cache-alert", "popover-anchor" ] ]
                [ button
                    [ classes [ "filter-icon-button", "popover-toggle", "background-color-nav", openClosedClass model.cachePopoverOpen ]
                    , onClick CacheAlertClicked
                    , title "These posts are cached and may be old"
                    , type_ "button"
                    ]
                    [ text (Glyph.textPresentation "⚠") ]
                , div [ classes [ "popover-backdrop", openClosedClass model.cachePopoverOpen ], onClick CacheAlertClosed ] []
                , div [ classes [ "posts-cache-alert-popover", "popover", openClosedClass model.cachePopoverOpen ] ]
                    [ p []
                        [ text
                            ("These posts are cached and may be old. They were loaded at "
                                ++ SharedTime.formatDateTime shared.time.browserTimeZone fetchedAt
                                ++ "."
                            )
                        ]
                    ]
                ]

        Nothing ->
            text ""


{-| The sort selector as a heading -- with `cacheAlertView` to its left -- for `Pages.Home_`/
`Components.Pages.UserProfilePage`'s embedded heading row (the standalone page's tabs bar places the alert itself,
see `recentPostsTabsView`).
-}
sortHeadingView : Shared.Model -> Model -> Html Msg
sortHeadingView shared model =
    div [ class "posts-heading-with-alert" ]
        [ cacheAlertView shared model
        , h3 [] [ sortSelectView shared model ]
        ]


{-| What follows the last rendered post: while there's more to come, the sentinel that asks for it
(`BottomReached`) and a note while a page is loading; at the very end, "No more posts."
-}
postsListFooter : Model -> String -> Html Msg
postsListFooter model postsWord =
    if model.edges.below then
        div [ class "posts-list-footer" ]
            [ scrollSentinel (scrollToken model) BottomReached
            , if anyLoadingMore model then
                p [ class "posts-loading-more" ] [ text <| "Loading more " ++ postsWord ++ "…" ]

              else
                text ""
            ]

    else
        p [ class "posts-end" ] [ text <| "No more " ++ postsWord ++ "." ]


{-| An empty element (the `scroll-sentinel` custom element, see `public/index.html`) that fires
`sentinelvisible` whenever it is within view of the viewport -- once it appears, and again whenever its
`data-token` changes while it still is (the observer is restarted), which is how the reader sitting at the end
of a list too short to scroll still gets more of it.
-}
scrollSentinel : String -> Msg -> Html Msg
scrollSentinel token msg =
    Html.node "scroll-sentinel"
        [ attribute "data-token" token
        , on "sentinelvisible" (Decode.succeed msg)
        ]
        []


{-| Changes when something the sentinels should react to again does: posts were added or removed, a page is
loading, or the posts that just arrived have finished animating in (`Model.revealing`).
-}
scrollToken : Model -> String
scrollToken model =
    String.join "-"
        [ String.fromInt model.window.shown
        , String.fromInt model.edges.total
        , if isBusy model then
            "busy"

          else
            "idle"
        ]


{-| Wraps `Posts.postCard` in a fading/scaling/collapsing animated `<div>`
(see `syncAnimations`) -- the `.flip-collapsed` class (present while
`entering` or `removing`) is what makes `flip.css`'s `.flip-animated-item`
rules grow/shrink this wrapper's own height, which is what makes the _other_
posts slide smoothly into the space this one leaves/needs, on top of its own
fade -- see that rule's doc comment for how. The inner `div` is purely a clip
layer (`.flip-animated-item > *` in `flip.css`, invisible/borderless) so the
inter-post spacing it holds as `padding-bottom` can shrink away smoothly
along with everything else, rather than showing up inside `.post-card`'s own
border; it also carries `pointer-events: none` while `removing` so a
fading-out card (e.g. from a just-disabled server) can't be clicked/starred
while it's on its way out.
-}
postAnimationView : Shared.Model -> List FederatedAuthor -> Bool -> Maybe (List SyncDestination) -> Dict String SubmitStatus -> ( String, PostAnimation ) -> ( String, Html Msg )
postAnimationView shared federatedAuthors showSyncDestinations availableSyncDestinations pushStatuses ( key, anim ) =
    let
        pointerEventsAttr : List (Html.Attribute Msg)
        pointerEventsAttr =
            if anim.flip.removing then
                [ style "pointer-events" "none" ]

            else
                []
    in
    ( key
    , div (attribute "data-post-key" key :: UI.Flip.itemAttributes UI.Flip.Vertical anim.flip False)
        [ div pointerEventsAttr
            [ postCardView shared showSyncDestinations availableSyncDestinations pushStatuses ( anim.host, anim.post )
                |> FederatedAuthors.withWarningOverlay
                    (FederatedAuthors.isUnverified federatedAuthors anim.host (anim.post.author |> Maybe.map .userId))
            ]
        ]
    )


postCardView : Shared.Model -> Bool -> Maybe (List SyncDestination) -> Dict String SubmitStatus -> ( String, Post ) -> Html Msg
postCardView shared showSyncDestinations availableSyncDestinations pushStatuses ( host, post ) =
    let
        displayPost : Post
        displayPost =
            StarredPanel.freshestPost host post shared.panels.starredPanel

        starred : Bool
        starred =
            StarredPanel.isStarred host displayPost shared.panels.starredPanel

        onStarClicked : Maybe Msg
        onStarClicked =
            StarredPanel.toggleStarMsg shared.accounts host displayPost
                |> Maybe.map (Shared.StarredPanelMsg >> SharedMsg)

        maybeServer : Maybe RellmServer
        maybeServer =
            RellmServers.rellmServerForHost shared.accounts.servers host

        maybeAccount : Maybe RellmAccount
        maybeAccount =
            RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts host

        onMediaClicked : String -> Msg
        onMediaClicked mediaId =
            SharedMsg (Shared.MediaViewerPanelMsg (MediaViewerPanel.Open displayPost.media (Just displayPost) mediaId host))

        onMediaPlayClicked : String -> Msg
        onMediaPlayClicked mediaId =
            SharedMsg (Shared.MediaRendererMsg (MediaRenderer.PlayClicked mediaId))

        isPushing : String -> Bool
        isPushing destinationId =
            Dict.get (pushStatusKey displayPost.id destinationId) pushStatuses == Just Submitting

        pushError : String -> Maybe String
        pushError destinationId =
            case Dict.get (pushStatusKey displayPost.id destinationId) pushStatuses of
                Just (SubmitFailed err) ->
                    Just err

                _ ->
                    Nothing

        onPush : String -> Msg
        onPush destinationId =
            PushPostToDestination host displayPost.id destinationId

        onDelete : String -> String -> Msg
        onDelete destinationId destinationLabel =
            SharedMsg (Shared.RequestDelete (Shared.ConfirmPostSyncDestinationDelete displayPost destinationId destinationLabel host))
    in
    Posts.postCard
        shared.time
        shared.accounts.mainFrontendHost
        host
        maybeServer
        maybeAccount
        onMediaClicked
        shared.mediaRenderer
        onMediaPlayClicked
        False
        False
        starred
        onStarClicked
        showSyncDestinations
        availableSyncDestinations
        isPushing
        pushError
        onPush
        onDelete
        (QuotedLink.view (quoteConfig shared) host displayPost)
        displayPost
