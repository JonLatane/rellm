module Shared.StarredPanel exposing (Mark(..), MarkReply(..), Model, Msg(..), Place(..), StarredTab(..), ViewChange(..), browserStarCount, freshestPost, hasAnyStars, hasPendingFetches, init, knownLike, markedMedia, mergeMarked, noteLikeChange, postsShownMsg, pushFailureText, rawKey, refreshHosts, refreshServerStars, serverHostOf, serverStarsLoading, serverTabCount, serverTabHasMore, starredByView, starsView, subscriptions, update, view, withStarCountChange, withStarCountDelta)

{-| The viewer's stars and saves, on every network, and the Starred panel that lists them.

A _star_ is public and counted -- a Rellm star, a Mastodon favourite and a Bluesky like are all just a star here. A _save_ is
private: a Rellm save, a Mastodon bookmark, a Bluesky saved post. Each new one goes to exactly one place (`markTarget`): the
viewer's account on the post's own server or network; else their first switched-on Rellm account, whose server keeps it under the
post's federated ID (`Shared.Federation.PostId`, the `*FederatedPost` RPCs); else, for a star, this browser: `starredPostIds`,
persisted to localStorage (see `Ports.persistStarredPosts`) keyed by `postId@frontendHost` (see `starKey`), plus an anonymous
`StarPost` for a Rellm post. Taking a mark off takes it off everywhere it is (`markedPlaces`). `isStarred`/`isSaved` are true if
any of those places has it.

`starsView` is what every page hands its cards. The count in it is the post's own plus what every _other_ switched-on Rellm server
says about the post (`otherServers`, from `GetFederatedStars`), so it moves as servers are switched on and off. For that, a page
reports what it shows with `postsShownMsg`.

Changes show at once and are put back if the server refuses. The answer is cached here, and `freshestPost` lets pages read
it back out for immediate feedback. They can't just pattern-match the reply out of a `Shared.Msg` they see in their own `update` --
`Main.elm` fires the gRPC call's `Cmd` from `Shared.update` directly, so its
eventual reply lands back in `Main.elm`'s top-level `Shared` branch, never
passing back through a page's own `update` the way the initiating click did.

Media items of Rellm servers are starred and saved here as well, in the shape of posts (`Shared.Federation.MediaId`): everything below that
says "post" means either, except where it asks `MediaId.isMedia`. Two rules differ. A media item needs an account to star it, and says
nothing of its own stars, so its own server is asked for them like every other (`otherServers`).

The panel has a tab for this browser's stars, one ("Server") for the accounts' own lists of stars, a section per account
(`serverStars`), and one for their saves.

This module also owns fetching+rendering the actual starred `Post`s for the
nav's Starred panel (`view`) -- `posts` is a cache of that fetched data,
separate from `starredPostIds` itself so a re-star/unstar doesn't need a
round-trip to redisplay a post we already have in hand (see `ToggleStar`).

-}

import Animation
import Browser.Dom as Dom
import Components.Authors as Authors
import Components.Events as Events
import Components.MediaRenderer as MediaRenderer
import Components.MultiMediaRenderer as MultiMediaRenderer
import Components.Posts as Posts
import Components.ServerDependentView as ServerDependentView
import Dict exposing (Dict)
import Grpc
import Html exposing (Html, button, div, img, span, text)
import Html.Attributes exposing (alt, attribute, class, id, src, style, title)
import Html.Events exposing (onClick)
import Html.Keyed
import Http
import Json.Decode as Decode
import Json.Encode as Encode
import Ports
import Process
import Proto.Google.Protobuf exposing (Timestamp, defaultTimestamp)
import Proto.Rellm exposing (Author, Event, FederatedPostRequest, FederatedPostStars, GetEventsResponse, GetFederatedStarsRequest, GetFederatedStarsResponse, GetPostsResponse, MarkedMedia, MarkedPost, MediaReference, MediaStarRequest, MediaStars, Occasion, Post, defaultGetMediaRequest, defaultGetPostsResponse, defaultPost)
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.Rellm as Rellm
import Proto.Rellm.Visibility as Visibility
import Set exposing (Set)
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.BlueskyAccounts as BlueskyAccounts
import Shared.AccountsPanel.MastodonAccounts as MastodonAccounts
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.Federation.Actions exposing (ServerAccount(..), rotatedBluesky, rotatedMastodon, serverAccountFor)
import Shared.Federation.Bluesky as Bluesky
import Shared.Federation.Common exposing (maxServerStars)
import Shared.Federation.Mastodon as Mastodon
import Shared.Federation.MediaId as MediaId
import Shared.Federation.PostId as PostId
import Shared.MediaViewerPanel as MediaViewerPanel
import Shared.Conversions exposing (int64FromInt, int64ToInt, timestampToPosix)
import Shared.Time as SharedTime
import Task
import Time
import UI.Classes exposing (classes, escapeCSSClass, hostnameToCSSClass, openClosedClass)
import UI.Drag
import UI.Flip


type alias Model =
    { starredPostIds : Set String

    -- Same keys as `starredPostIds`, but ordered -- newest-star-first until
    -- the user drags that order around with `MoveStarUpClicked`/
    -- `MoveStarDownClicked` -- `starredPostIds` is a `Set` (unordered) so it
    -- can't drive display order itself. Kept in lockstep with
    -- `starredPostIds` by every mutation below.
    , starOrder : List String
    , showStarredPanel : Bool
    , posts : Dict String PostFetchStatus

    -- The owning `Event`/`Occasion` for every starred post whose own
    -- `Post` (in `posts`, above) turned out to be an `Occasion`'s --
    -- see `EventFetchStatus`'s own doc and `kickOffEventFetches`.
    , events : Dict String EventFetchStatus

    -- In-flight/settling FLIP slide animations for starred posts just
    -- reordered via `MoveStarUpClicked`/`MoveStarDownClicked` (see
    -- `UI.Flip.MoveState`), keyed the same as `starOrder`/`posts`. An entry
    -- with no key here (the common case) just renders at rest.
    , moveAnimations : Dict String (UI.Flip.MoveState Msg)

    -- Each starred post's enter/leave `UI.Flip.State`, keyed the same as
    -- `starOrder`/`posts` -- `update`'s very last step (see
    -- `syncItemAnimations`) is always `UI.Flip.syncEnter identity
    -- model.starOrder`, which inserts a fresh `UI.Flip.enter` for any key
    -- that doesn't have an entry yet, so a newly-starred post animates in
    -- with no need to hunt down every "this added a star" code path by hand.
    -- A post mid fade-out after being unstarred (see `ToggleStar`) stays in
    -- `starredPostIds`/`starOrder` -- and its entry here keeps `removing =
    -- True` -- until its fade actually finishes (`FinishUnstar`), so it keeps
    -- rendering (fading/collapsing) in the panel instead of just vanishing.
    -- `init` seeds this with a plain `UI.Flip.restingState` (not `enter`) for
    -- every persisted star, so reloading the app doesn't replay their
    -- entrances.
    , starAnimations : Dict String (UI.Flip.State Msg)

    -- Which half (if any) of `OrganizeStarred`'s FLIP measure-reorder-measure
    -- round trip is in flight -- see `GroupMeasurementPhase`'s own doc.
    , groupMeasurementPhase : GroupMeasurementPhase

    -- The connected Mastodon/Bluesky accounts' own server-side stars, keyed by the same
    -- `"mastodon:" ++ instanceHost`/`"bluesky:"` host string a federated post's star key uses.
    -- See `ServerStars`.
    , serverStars : Dict String ServerStars
    , activeTab : StarredTab

    -- Server-tab account sections (by host) the user has collapsed -- see `ViewChange`.
    , collapsedServerGroups : Set String

    -- Bumped by every finished server-side star push; only the `RefetchServerStars` carrying the
    -- latest value actually refetches (a trailing-edge debounce -- see `GotServerStarPushed`).
    , serverRefetchCounter : Int

    -- Posts just starred from Rellm, by server-side host, that a refetched list may not have caught
    -- up with yet (Bluesky's AppView indexes a new like with a delay, so `getActorLikes` right after
    -- the push can omit it). `GotServerStars` keeps them in the list until a fetch includes them;
    -- unstarring drops them.
    , pendingServerStars : Dict String PendingStars

    -- How many refetches of each host's already-loaded server-side list are in flight
    -- (`RefetchServerStars`) -- a count, not a flag, so an older response finishing can't end the
    -- loading state while a newer fetch is still running. See `serverStarsLoading`.
    , serverRefreshing : Dict String Int

    -- Why the last favourite/like push failed -- shown in the panel until `ClearServerStarError` with the
    -- same `token` (or its dismiss button). The text is kept once hidden so it doesn't blank while the
    -- banner fades out. See `ServerStarFailed`.
    , serverStarError : { token : Int, text : String, visible : Bool }

    -- The `at://` URI of the like record each Bluesky post got when *this session* liked it, per account
    -- (see `knownLike`) -- a like record belongs to the account that made it. Bluesky's AppView lags behind a write, so right after a like the post's own `viewer.like`
    -- is still empty; without this, starring then quickly unstarring finds no like to delete and silently
    -- leaves it on Bluesky. See `Bluesky.setLike`.
    , likeRecords : Dict String String

    -- Per-post collapse animation for a collapsed Server-tab section -- in place, so the posts
    -- fade/shrink away through `UI.Flip`'s own item collapse. Kept apart from `starAnimations`
    -- (enter/unstar-fade), which stays authoritative while an unstar fade is running -- see
    -- `effectiveFlipState`.
    , collapseAnimations : Dict String (UI.Flip.State Msg)

    -- Drag-to-reorder by the ▲/▼ arrows (Browser tab only) -- see `UI.Drag`.
    , drag : UI.Drag.State

    -- Set for the length of a tab switch's simultaneous leave/enter -- see `TabTransition`.
    , transition : Maybe TabTransition

    -- What every switched-on Rellm server says about posts that live elsewhere, by server -- see `OtherServer`.
    , otherServers : Dict String OtherServer

    -- The federated IDs (`Shared.Federation.PostId`) of every post a page has shown: what `otherServers` is asked about.
    , shownPosts : Dict String ()
    , otherServersScheduled : Bool

    -- Rellm servers from before accounts could star and save: nothing more is asked of them until the page is loaded again.
    , unsupportedServers : Set String

    -- The posts whose "who starred this" list is open, by federated ID, and each server's part of it.
    , starredBy : Dict String (Dict String StarredByServer)

    -- How many answers each star or save (`markingKey`) still waits for. Another tap on it does nothing until then: a server could
    -- otherwise take in the two changes the wrong way around.
    , marking : Dict String Int
    }


{-| A switched-on Rellm server's stars on the posts that _don't_ live on it, as its `account` (a user ID; `""` for nobody) sees them.
`asked` is every post it was asked about, so that none is asked about twice; the whole entry goes when the account changes or the
server is switched off, which is what takes its stars out of the counts.
-}
type alias OtherServer =
    { account : String
    , asked : Set String
    , stars : Dict String OtherServerStars
    }


type alias OtherServerStars =
    { count : Int, starred : Bool, saved : Bool }


{-| The people on one server who starred a post, as far as they have been read by `account` (`starsAccount`), who may not see all of them.
-}
type alias StarredByServer =
    { account : String, people : List Author, pages : Int, more : Bool, loading : Bool, failed : Bool }


{-| Why a request came to nothing. `unsupported`: the server doesn't know the call.
-}
type alias Failure =
    { unsupported : Bool, text : String, accountsPanelMsg : Maybe AccountsPanel.Msg }


{-| Where a mark is kept. A new one goes to exactly one place (`markTarget`); taking one off takes it off everywhere it is.
-}
type Place
    = OnThisDevice
      -- The post's own Rellm server.
    | OnItsServer RellmAccount
      -- Another Rellm server, by federated ID.
    | OnOtherServer RellmAccount
      -- Mastodon or Bluesky, where the post lives.
    | OnItsNetwork ServerAccount


type alias MarkChange =
    { mark : Mark, on : Bool, host : String, post : Post, place : Place }


type MarkReply
    = PostReply Post
    | StarsReply FederatedPostStars
    | NothingToReply


{-| A tab switch while it's mid-flight: the outgoing tab's own items collapse in place at the same
moment the incoming tab's items expand, rather than one after the other. `activeTab` already names
the _new_ tab, but the one keyed list keeps rendering in `order` (below) until things settle, because
any DOM move cancels a CSS transition on the moved node (see `UI.Flip.remove`). So the incoming items
(hidden, so no visible change) are first pre-placed where they'll end up -- a DOM reorder that may
well shuffle nodes (Elm's keyed diff is free to move the old ones rather than the new ones) -- and
only a frame later, once that's done, do the outgoing items start collapsing and the incoming ones
expanding (`enterStarted`), with no DOM move left to cancel anything. Only afterwards does the final
reorder run -- the usual measure/reorder/measure slide for the posts both tabs share.

`from` is the old tab (outgoing items keep its row styling while collapsing); `leaving`/`entering` are
`itemKey`s; `order` is every key that stays mounted-and-visible during the transition, in render order.
-}
type alias TabTransition =
    { from : StarredTab
    , leaving : Set String
    , entering : List String
    , order : List String
    , enterStarted : Bool
    }


type StarredTab
    = BrowserTab
    | ServerTab
    | SavedTab


{-| What can be put on a post: a public, counted star, or a private save.
-}
type Mark
    = Star
    | Save


{-| Changes made from Rellm that the service's own list may not reflect yet, and the `serverAccountKey` of
the account that made them -- another account's fetch never picks them up. Bluesky's AppView lags behind
a like *and* an unlike, so a refetch right after either returns the old list: `posts` are likes it may not
list yet (kept in the list until it does), `removed` are unlikes it may still list (kept out of the list
until it stops). See `Model.pendingServerStars`.
-}
type alias PendingStars =
    { account : String
    , posts : List Listed
    , removed : List Listed
    }


{-| A post on an account's list: where it is read from, its ID on every Rellm server (`Shared.Federation.PostId`), and the post -- just
its `id` while not `loaded`, since a Rellm server only names the posts that live elsewhere.
-}
type alias Listed =
    { host : String
    , id : String
    , post : Post
    , loaded : Bool
    }


listedFrom : String -> Post -> Listed
listedFrom host post =
    { host = canonicalHost host, id = PostId.forPost host post, post = post, loaded = True }


listedKey : Listed -> String
listedKey listed =
    starKey listed.host listed.post


{-| Records that `post` was just starred (`starring`) or unstarred as `accountKey` -- on `host`'s list,
replacing any earlier opposite note about the same post.
-}
notePending : Bool -> String -> String -> Listed -> Dict String PendingStars -> Dict String PendingStars
notePending starring host accountKey post =
    Dict.update (canonicalHost host)
        (\existing ->
            let
                current : PendingStars
                current =
                    case existing of
                        Just pending ->
                            if pending.account == accountKey then
                                pending

                            else
                                { account = accountKey, posts = [], removed = [] }

                        Nothing ->
                            { account = accountKey, posts = [], removed = [] }

                without : List Listed -> List Listed
                without =
                    List.filter (not << samePost post)
            in
            Just
                (if starring then
                    { current | posts = post :: without current.posts, removed = without current.removed }

                 else
                    { current | posts = without current.posts, removed = post :: without current.removed }
                )
        )


{-| A push of `post` (`starring` or not) failed, so the change it would have noted never happened.
-}
dropPending : Bool -> String -> Listed -> Dict String PendingStars -> Dict String PendingStars
dropPending starring host post =
    Dict.update (canonicalHost host) <|
        Maybe.map (\pending ->
            let
                without : List Listed -> List Listed
                without =
                    List.filter (not << samePost post)
            in
            if starring then
                { pending | posts = without pending.posts }

            else
                { pending | removed = without pending.removed }
        )


{-| `account` identifies whichever connected account `status` was fetched for (see
`serverAccountKey`) -- a fetch for an account that's since been switched away from is discarded
rather than shown under the new one.
-}
type alias ServerStars =
    { account : String
    , status : ServerStarsStatus

    -- The service has more than the (capped, see `Shared.Federation.Common.maxServerStars`) page(s) loaded here.
    -- Neither Bluesky nor Mastodon can say how many there are in all, so this is all that's known.
    , more : Bool

    -- The media `mergeMarked` leaves out of a Rellm account's list, as there are unread posts to come before it. Only My Media, which
    -- lists media alone, shows these.
    , olderMedia : List Listed
    }


{-| What a fetch of an account's list found: see `ServerStars` for the same fields.
-}
type alias ListRead =
    { posts : List Listed, more : Bool, olderMedia : List Listed }


type ServerStarsStatus
    = ServerStarsFetching
    | ServerStarsLoaded (List Listed)
    | ServerStarsFailed


type Msg
      -- Stars the post read from this host, or takes its star off everywhere it is -- see `toggleMark`.
    = ToggleStar String Post
    | ToggleSave String Post
    | MarkAnswered String Msg
    | GotMarkReply MarkChange (Result Failure ( Maybe AccountsPanel.Msg, MarkReply ))
      -- A page is showing these posts (each with the host it was read from): their stars on the other switched-on Rellm servers
      -- have to be asked for. See `postsShownMsg`.
    | PostsShown (List ( String, Post ))
      -- `PostsShown`'s trailing edge, so that posts arriving one by one are asked about together.
    | FetchOtherServers
    | GotOtherServerStars String String (List String) (Result Failure ( Maybe AccountsPanel.Msg, GetFederatedStarsResponse ))
      -- "Who starred this": opens or closes the list, one server's next page, and its answer (post, server, page).
    | ToggleStarredBy String Post
    | MoreStarredBy String String
    | GotStarredBy String String String Int (Result Failure ( Maybe AccountsPanel.Msg, GetFederatedStarsResponse ))
      -- `GotStarredPost`'s counterpart for re-fetching a starred Mastodon/
      -- Bluesky post (see `fetchFederatedGroup`) -- carries a plain `Post`
      -- (dropping the `Bool` "sensitive" flag `Mastodon.fetchStatus`/
      -- `Bluesky.fetchPost` also return, which only matters for gating
      -- media on the dedicated post-detail pages, not this panel's card)
      -- rather than `GotStarredPost`'s Jonline-specific `GetPostsResponse`.
    | GotStarredFederatedPost String (Result Http.Error Post)
      -- A connected account's server-side star list arriving -- `host`, then `serverAccountKey`
      -- of the account it was fetched for. The `Maybe AccountsPanel.Msg` is a rotated-token
      -- persist, forwarded the same way `GotStarredPost`'s is.
    | GotServerStars String String (Result Failure ( Maybe AccountsPanel.Msg, ListRead ))
      -- A favourite/like push succeeding -- only carries a token-persist to forward (a failed one is
      -- `ServerStarFailed`; the local browser star stands regardless).
    | GotServerStarPushed (Maybe AccountsPanel.Msg)
      -- A Bluesky like/unlike that really changed something: the post id and what changed -- remembers the new
      -- like's URI (or forgets it once deleted), then carries on exactly like `GotServerStarPushed`.
    | GotLikeChange String String Bluesky.LikeChange (Maybe AccountsPanel.Msg)
      -- A push that failed: the post's own host (what its cached copy is filed under), the server host the
      -- star was filed under, whether it was a star (not an unstar), how much the toggle changed the post's
      -- cached star count (0 at a floor of zero -- the exact amount to take back), the post, a human-readable
      -- reason, and a reauth flag to forward. Rolls the optimistic Server-tab entry and star count back, shows
      -- the reason and refetches the real list.
    | ServerStarFailed String String Bool Int Post String (Maybe AccountsPanel.Msg)
    | ClearServerStarError Int
      -- The trailing edge of `GotServerStarPushed`'s debounce -- carries the counter value it was
      -- scheduled under.
    | RefetchServerStars Int
    | SetStarredTab StarredTab
    | ToggleServerGroupCollapsed String
    | ToggleStarredPanel
    | CloseStarredPanel
    | EnableServerClicked String
      -- Unstars or unsaves a post whose own fetch (`PostFetchStatus`) already permanently failed, by its `starKey`.
    | RemoveFailedPost Mark String
      -- Reorders `starOrder` so starred Events and Posts are grouped
      -- together -- see `groupStarredOrder`. Only ever dispatched when both
      -- are present in the list (`starredPanelHasBothGroups`). Kicks off the
      -- "measure old positions" half of the FLIP round trip -- see
      -- `GroupMeasurementPhase`.
    | OrganizeStarred
      -- `Ports.elementsMeasured` firing -- which half of `OrganizeStarred`'s
      -- FLIP round trip this is (if any) is read off `model.groupMeasurementPhase`,
      -- not this `Msg`'s own (untargeted, port-delivered) payload.
    | GotMeasuredGroupRects Decode.Value
      -- One deliberate `requestAnimationFrame` wait between the reorder
      -- actually landing in the model and firing the *second*
      -- `UI.Flip.measureElementsCmd` -- see that function's own doc for why.
    | ReadyToMeasureNewGroupPositions
    | TabLeaveFinished ViewChange
      -- One frame after a tab switch starts (the incoming items having been moved into place,
      -- collapsed): the outgoing items collapse and the incoming ones expand, together -- see
      -- `TabTransition`.
    | EnterTabItems ViewChange
    | GotStarredPost String (Result Grpc.Error ( Maybe AccountsPanel.Msg, GetPostsResponse ))
      -- `kickOffEventFetches`'s batched `GetEvents` reply for one server's
      -- worth of `OCCASION`-context starred posts -- `host`/the
      -- requested post ids are carried on the `Msg` itself (rather than
      -- looked up from `Model`) since a request that comes back empty still
      -- needs to mark every one of them `EventFetchFailed` (see this
      -- branch's own handling).
    | GotStarredEvents String (List String) (Result Grpc.Error ( Maybe AccountsPanel.Msg, GetEventsResponse ))
    | PollStarredPosts
    | MoveStarUpClicked String
    | MoveStarDownClicked String
    | DragMsg UI.Drag.Msg
    | GotPreMoveStarPositions String String Int (Result Dom.Error ( Dom.Element, Dom.Element ))
    | AnimateMove Animation.Msg
    | MoveSettled String
    | FinishUnstar String
    | FinishUnsave String
    | AnimateItemFlip Animation.Msg
    | MediaClicked String Post String
      -- A starred post/occasion's video preview play button tapped -- see `Components.MediaRenderer`'s
      -- own "Click-to-play video previews" doc. Same forwarding convention as `MediaClicked`
      -- above (this module doesn't own the actual click-to-play state, `Shared.Model.mediaRenderer`
      -- does) -- `sendUpdate` no-ops it, `update` surfaces it via the 3rd escape-hatch slot below.
    | MediaRendererMsg MediaRenderer.Msg
    | StarredPostsBroadcastReceived Decode.Value
    | PostUpdated String Post
      -- Unreachable placeholder passed as `Events.eventCard`'s/`Posts.postCard`'s
      -- `onPush`/`onDelete` -- this panel always passes `Nothing` for
      -- `availableSyncDestinations` (see `starredPostView`'s own `eventCard`/
      -- `postCard` calls), so no Push/Delete button ever renders to actually
      -- produce this.
    | NoOp


{-| The fetch state of one starred post, keyed by its `starKey` -- see
`kickOffFetches`. `ServerUnavailable` (its server isn't currently connected)
is kept distinct from `Failed` (the fetch itself came back an error, e.g. the
post is private and we're not signed in) so polling only keeps retrying the
former -- a server reconnecting is worth another try; a request that already
failed against a reachable server generally won't succeed just by asking
again.
-}
type PostFetchStatus
    = FetchingPost
    | PostFetchLoaded String Post
    | PostFetchFailed
    | ServerUnavailable


{-| The fetch state of one starred post's owning `Event`/`Occasion` --
only ever populated for a starred post whose `PostFetchStatus` is
`PostFetchLoaded` with `context == OCCASION` (see `kickOffEventFetches`),
keyed the same (`starKey`/`rawKey`) as `posts` itself. A plain `POST`/`REPLY`
starred post never gets an entry here at all -- `starredPostView` only reads
this dict once it already knows (from `posts`) that the entry needs it.
-}
type EventFetchStatus
    = FetchingEvent
    | EventFetchLoaded Event Occasion
    | EventFetchFailed


{-| A change to which items the one unified list shows -- applied between `OrganizeStarred`-style
measure-before/measure-after FLIP steps, so every post that's still shown slides to its new place.
-}
type ViewChange
    = SwitchTab StarredTab


{-| Which half of `OrganizeStarred`'s FLIP measurement round-trip (if any)
`GotMeasuredGroupRects` is currently waiting on -- a port's incoming `Sub` is
a single, untargeted `Msg`, so there's nothing to pattern match on except
state carried in the `Model`, same reasoning as
`Components.Pages.EventsPage.MeasurementPhase` (which this mirrors).
`AwaitingOldGroupRects` carries the reorder to apply once those rects are in
hand (`AwaitingOldViewRects`, the tab switch/collapse to apply); `AwaitingNewGroupRects` carries the old rects to diff the eventual new
ones against.
-}
type GroupMeasurementPhase
    = NotMeasuringGroup
    | AwaitingOldGroupRects (List String)
      -- A tab switch: the old positions of every post staying visible are in
      -- flight; the change is applied once they arrive (see `beginViewChange`).
    | AwaitingOldViewRects ViewChange
      -- A tab switch whose outgoing items are fading/collapsing in place (they can't also be
      -- reordered in the same patch -- see `UI.Flip.remove`); once that's had time to run,
      -- `TabLeaveFinished` carries on with the measure round trip.
    | AwaitingTabLeave ViewChange
    | AwaitingNewGroupRects (Dict String UI.Flip.Rect)


{-| `flags` is the raw, persisted `List String` (see `Ports.persistStarredPosts`)
handed down from `Shared.init`, un-decoded -- same convention as
`AccountsPanel.init`'s `flags` argument.
-}
init : Decode.Value -> Model
init flags =
    let
        persistedOrder : List String
        persistedOrder =
            Decode.decodeValue (Decode.list Decode.string) flags
                |> Result.withDefault []
                |> List.map canonicalKey
                |> List.foldl
                    (\key acc ->
                        if List.member key acc then
                            acc

                        else
                            acc ++ [ key ]
                    )
                    []
    in
    { starredPostIds = Set.fromList persistedOrder
    , starOrder = persistedOrder
    , showStarredPanel = False
    , posts = Dict.empty
    , events = Dict.empty
    , moveAnimations = Dict.empty

    -- Seeded with a *resting* (not `enter`) state for every persisted star,
    -- so `syncItemAnimations` -- which would otherwise treat any key with no
    -- entry as "just appeared" -- doesn't replay every star's entrance on
    -- every reload.
    , starAnimations = persistedOrder |> List.map (\key -> ( key, UI.Flip.restingState )) |> Dict.fromList
    , groupMeasurementPhase = NotMeasuringGroup
    , serverStars = Dict.empty
    , activeTab = BrowserTab
    , collapsedServerGroups = Set.empty
    , serverRefetchCounter = 0
    , pendingServerStars = Dict.empty
    , serverRefreshing = Dict.empty
    , serverStarError = { token = 0, text = "", visible = False }
    , likeRecords = Dict.empty
    , collapseAnimations = Dict.empty
    , drag = UI.Drag.init
    , transition = Nothing
    , otherServers = Dict.empty
    , shownPosts = Dict.empty
    , otherServersScheduled = False
    , unsupportedServers = Set.empty
    , starredBy = Dict.empty
    , marking = Dict.empty
    }


{-| Just the starred posts' reorder-slide animations (see `moveAnimations`)
-- only while the panel's actually open, same reasoning as `Shared.subscriptions`'
own poll for this module.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ if model.showStarredPanel then
            UI.Flip.moveSubscription AnimateMove (Dict.values model.moveAnimations)

          else
            Sub.none

        -- `OrganizeStarred`'s own FLIP round trip (see `GroupMeasurementPhase`)
        -- -- like `AnimateMove` above, only dispatchable from the open panel
        -- (`OrganizeStarred`'s button only renders there), so gated the same
        -- way.
        , if model.showStarredPanel then
            Ports.elementsMeasured GotMeasuredGroupRects

          else
            Sub.none

        -- Unlike the reorder-only `AnimateMove` above, this can't be gated on
        -- the panel being open outright -- `ToggleStar`/`ToggleFederatedStar`
        -- only skip starting a fade in the first place while the panel's
        -- closed (see `finishUnstar`'s own doc); an unstar fade already in
        -- flight when the panel gets closed mid-animation (`CloseStarredPanel`/
        -- `ToggleStarredPanel` don't cancel one) still needs this to keep
        -- ticking so its own `FinishUnstar` ever actually fires.
        , if model.showStarredPanel then
            Sub.map DragMsg (UI.Drag.subscriptions model.drag)

          else
            Sub.none
        , UI.Flip.subscription AnimateItemFlip (Dict.values model.starAnimations ++ Dict.values model.collapseAnimations)
        , Ports.starredPostsUpdated StarredPostsBroadcastReceived
        ]


{-| `update` also needs `AccountsPanel.Model` (to resolve starred posts' hosts
to actual connected `Server`s/signed-in `Account`s -- see `kickOffFetches`)
and can itself surface an `AccountsPanel.Msg` it needs forwarded on its behalf
-- either an `AccessTokenResponseReceived` (from fetching a starred post
whose access token needed renewing first -- see
`Shared.AccountsPanel.performWithOptionalAccountServer`, which already
builds it), or a disabled server's owner re-enabling it
(`EnableServerClicked`), forwarded as `AccountsPanel.ToggleServerEnabled` --
for `Shared.update` to actually dispatch. This module can't dispatch either
itself without importing `Shared` (a cycle, since `Shared` imports this
module).

Same reasoning covers the trailing `Maybe MediaViewerPanel.Msg` (paired with
the `Maybe AccountsPanel.Msg` above -- Elm tuples top out at three items, so
the two forwards share the last slot rather than this being a 4-tuple):
`MediaClicked` (a starred post's media tapped, see `starredPostView`) doesn't
change this module's own `Model` at all (see `sendUpdate`'s no-op branch for
it) -- it just needs `Shared.update` to open `Shared.MediaViewerPanel` on its
behalf, same forwarding convention as the `AccountsPanel.Msg` case, just
computed directly from `msg` here rather than from `sendUpdate`'s result,
since there's no `Model` state involved.

-}
update : AccountsPanel.Model -> Msg -> Model -> ( Model, Cmd Msg, ( Maybe AccountsPanel.Msg, Maybe MediaViewerPanel.Msg, Maybe MediaRenderer.Msg ) )
update accountsPanelModel msg model =
    let
        ( newModel, cmd, maybeAccountsPanelMsg ) =
            sendUpdate accountsPanelModel msg model

        maybeMediaViewerPanelMsg : Maybe MediaViewerPanel.Msg
        maybeMediaViewerPanelMsg =
            case msg of
                MediaClicked host post mediaId ->
                    Just (MediaViewerPanel.Open post.media (Just post) mediaId host)

                _ ->
                    Nothing

        maybeMediaRendererMsg : Maybe MediaRenderer.Msg
        maybeMediaRendererMsg =
            case msg of
                MediaRendererMsg subMsg ->
                    Just subMsg

                _ ->
                    Nothing
    in
    ( syncItemAnimations newModel, cmd, ( maybeAccountsPanelMsg, maybeMediaViewerPanelMsg, maybeMediaRendererMsg ) )


sendUpdate : AccountsPanel.Model -> Msg -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
sendUpdate accountsPanelModel msg model =
    case msg of
        ToggleStar host post ->
            toggleMark accountsPanelModel Star host post model

        ToggleSave host post ->
            toggleMark accountsPanelModel Save host post model

        MarkAnswered key answer ->
            sendUpdate accountsPanelModel answer { model | marking = finishRefresh key model.marking }

        GotMarkReply change (Ok ( maybeAccountsPanelMsg, reply )) ->
            if isStillIts accountsPanelModel change.place then
                ( applyMarkReply change reply model, persistIfChanged model (applyMarkReply change reply model), maybeAccountsPanelMsg )

            else
                ( model, Cmd.none, maybeAccountsPanelMsg )

        GotMarkReply change (Err failure) ->
            if not (isStillIts accountsPanelModel change.place) then
                ( model, Cmd.none, failure.accountsPanelMsg )

            else
                let
                    reverted : Model
                    reverted =
                        revertMark change model
                in
                if failure.unsupported && change.on then
                    -- That server is from before accounts could star or save: ask the next best place instead (the device, for a star).
                    let
                        lacking : Model
                        lacking =
                            { reverted | unsupportedServers = Set.insert (placeHost change.place) reverted.unsupportedServers }

                        ( retried, cmd, maybeAccountsPanelMsg ) =
                            if markTarget accountsPanelModel change.mark change.host change.post.id lacking == Nothing then
                                showError "Couldn't do that: your server is too old to keep stars and saves." lacking

                            else
                                toggleMark accountsPanelModel change.mark change.host change.post lacking
                    in
                    ( retried, Cmd.batch [ persistIfChanged model retried, cmd ], maybeAccountsPanelMsg )

                else
                    let
                        ( shown, cmd, _ ) =
                            showError ("Couldn't " ++ markVerb change ++ ": " ++ failure.text) reverted
                    in
                    ( shown, Cmd.batch [ persistIfChanged model shown, cmd ], failure.accountsPanelMsg )

        PostsShown posts ->
            ( { model | shownPosts = List.foldl (\( host, post ) -> Dict.insert (PostId.forPost host post) ()) model.shownPosts posts }, Cmd.none, Nothing )
                |> scheduleOtherServers

        FetchOtherServers ->
            let
                ( fetching, cmd ) =
                    fetchOtherServers accountsPanelModel { model | otherServersScheduled = False }
            in
            ( fetching, cmd, Nothing )

        GotOtherServerStars host account ids (Ok ( maybeAccountsPanelMsg, response )) ->
            ( updateOtherServer host
                account
                (\server ->
                    let
                        answered : Dict String OtherServerStars
                        answered =
                            response.stars |> List.map (\stars -> ( stars.postId, otherServerStars stars )) |> Dict.fromList

                        keep : String -> Dict String OtherServerStars -> Dict String OtherServerStars
                        keep id stars =
                            Dict.get id answered |> Maybe.map (\found -> Dict.insert id found stars) |> Maybe.withDefault stars
                    in
                    { server | stars = List.foldl keep server.stars ids }
                )
                model
            , Cmd.none
            , maybeAccountsPanelMsg
            )

        GotOtherServerStars host account ids (Err failure) ->
            ( if failure.unsupported then
                { model | unsupportedServers = Set.insert host model.unsupportedServers, otherServers = Dict.remove host model.otherServers }

              else
                -- Asked again with the next posts shown.
                updateOtherServer host account (\server -> { server | asked = List.foldl Set.remove server.asked ids }) model
            , Cmd.none
            , failure.accountsPanelMsg
            )

        ToggleStarredBy host post ->
            let
                id : String
                id =
                    PostId.forPost host post
            in
            if Dict.member id model.starredBy then
                ( { model | starredBy = Dict.remove id model.starredBy }, Cmd.none, Nothing )

            else
                let
                    ( fetching, cmd ) =
                        fetchMissingStarredBy accountsPanelModel { model | starredBy = Dict.insert id Dict.empty model.starredBy }
                in
                ( fetching, cmd, Nothing )

        MoreStarredBy id host ->
            case Dict.get id model.starredBy |> Maybe.andThen (Dict.get host) of
                Just page ->
                    ( { model | starredBy = Dict.update id (Maybe.map (Dict.insert host { page | loading = True, failed = False })) model.starredBy }
                    , fetchStarredBy accountsPanelModel id host page
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        GotStarredBy id host account page result ->
            let
                -- (An answer to whoever was signed in before says who _they_ may see.)
                add : StarredByServer -> StarredByServer
                add server =
                    if server.account == account then
                        added server

                    else
                        server

                added : StarredByServer -> StarredByServer
                added server =
                    case result of
                        Ok ( _, response ) ->
                            if server.pages == page then
                                { server | people = server.people ++ List.filterMap .user response.starredBy, pages = page + 1, more = response.hasNextPage, loading = False, failed = False }

                            else
                                server

                        Err _ ->
                            { server | loading = False, failed = True }
            in
            ( { model | starredBy = Dict.update id (Maybe.map (Dict.update host (Maybe.map add))) model.starredBy }
            , Cmd.none
            , result |> Result.toMaybe |> Maybe.andThen Tuple.first
            )

        GotServerStars host account (Ok ( maybeAccountsPanelMsg, { posts, more, olderMedia } )) ->
            ( if Dict.get host model.serverStars |> Maybe.map .account |> (==) (Just account) then
                let
                    -- Only the changes made as the account this list was fetched for.
                    pending : PendingStars
                    pending =
                        case Dict.get host model.pendingServerStars of
                            Just p ->
                                if p.account == account then
                                    p

                                else
                                    { account = account, posts = [], removed = [] }

                            Nothing ->
                                { account = account, posts = [], removed = [] }

                    isIn : List Listed -> Listed -> Bool
                    isIn list listed =
                        List.any (samePost listed) list

                    -- Everything the server listed, also what only My Media shows for now.
                    everything : List Listed
                    everything =
                        posts ++ olderMedia

                    -- Likes the service's list doesn't show yet stay (at the top) until it does...
                    notYetListed : List Listed
                    notYetListed =
                        List.filter (not << isIn everything) pending.posts

                    -- ...and unlikes it still shows stay out until it stops.
                    stillListed : List Listed
                    stillListed =
                        List.filter (isIn everything) pending.removed

                    shown : List Listed
                    shown =
                        List.filter (not << isIn stillListed) posts
                in
                { model
                    | serverStars = Dict.insert host { account = account, status = ServerStarsLoaded (notYetListed ++ shown), more = more, olderMedia = List.filter (not << isIn stillListed) olderMedia } model.serverStars
                    , pendingServerStars = Dict.insert host { account = account, posts = notYetListed, removed = stillListed } model.pendingServerStars
                    , serverRefreshing = finishRefresh host model.serverRefreshing
                }

              else
                { model | serverRefreshing = finishRefresh host model.serverRefreshing }
            , Cmd.none
            , maybeAccountsPanelMsg
            )

        GotServerStars host account (Err failure) ->
            ( if Dict.get host model.serverStars |> Maybe.map .account |> (==) (Just account) then
                if failure.unsupported then
                    { model
                        | serverStars = Dict.remove host model.serverStars
                        , unsupportedServers = Set.insert (Tuple.second (parseListKey host)) model.unsupportedServers
                        , serverRefreshing = finishRefresh host model.serverRefreshing
                    }

                else
                    { model
                        | serverStars = Dict.insert host { account = account, status = ServerStarsFailed, more = False, olderMedia = [] } model.serverStars
                        , serverRefreshing = finishRefresh host model.serverRefreshing
                    }

              else
                { model | serverRefreshing = finishRefresh host model.serverRefreshing }
            , Cmd.none
            , failure.accountsPanelMsg
            )

        GotLikeChange accountKey postId change maybeAccountsPanelMsg ->
            sendUpdate accountsPanelModel
                (GotServerStarPushed maybeAccountsPanelMsg)
                (noteLikeChange accountKey postId change model)

        GotServerStarPushed maybeAccountsPanelMsg ->
            -- Trailing-edge debounce: a quick run of stars/unstars only refetches once, after the
            -- last one's push finishes and 800ms pass with no further one.
            let
                counter : Int
                counter =
                    model.serverRefetchCounter + 1
            in
            ( { model | serverRefetchCounter = counter }
            , Process.sleep 800 |> Task.perform (\_ -> RefetchServerStars counter)
            , maybeAccountsPanelMsg
            )

        ServerStarFailed postHost serverHost starring countChange post reason maybeAccountsPanelMsg ->
            let
                counter : Int
                counter =
                    model.serverRefetchCounter + 1

                -- A failed star never reached the service: take its optimistic entry back out. A failed unstar
                -- didn't happen either, so stop holding the post out of the list (the refetch below brings it
                -- back).
                rolledBack : Model
                rolledBack =
                    { model
                        | posts =
                            -- ...and its star count goes back too (`ToggleFederatedStar` bumped it).
                            Dict.update (starKey postHost post)
                                (Maybe.map
                                    (\status ->
                                        case status of
                                            PostFetchLoaded loadedHost cached ->
                                                PostFetchLoaded loadedHost (withStarCountDelta (negate countChange) cached)

                                            other ->
                                                other
                                    )
                                )
                                model.posts
                        , serverStars =
                            if starring then
                                updateList (listKey Star serverHost) False (listedFrom postHost post) model.serverStars

                            else
                                model.serverStars
                        , pendingServerStars = dropPending starring serverHost (listedFrom postHost post) model.pendingServerStars
                    }
            in
            ( { rolledBack | serverRefetchCounter = counter, serverStarError = { token = counter, text = reason, visible = True } }
            , Cmd.batch
                [ Process.sleep 800 |> Task.perform (\_ -> RefetchServerStars counter)
                , Process.sleep 8000 |> Task.perform (\_ -> ClearServerStarError counter)
                ]
            , maybeAccountsPanelMsg
            )

        ClearServerStarError token ->
            ( if model.serverStarError.token == token then
                { model | serverStarError = (\e -> { e | visible = False }) model.serverStarError }

              else
                model
            , Cmd.none
            , Nothing
            )

        RefetchServerStars counter ->
            if counter /= model.serverRefetchCounter then
                ( model, Cmd.none, Nothing )

            else
                -- Refetches in place (no clearing -- the lists keep showing meanwhile) so the
                -- panel reflects what the services actually have.
                let
                    -- Only Mastodon and Bluesky, which don't answer a star with what they now have.
                    sources : List ( String, ListSource )
                    sources =
                        listSources accountsPanelModel model
                            |> List.filter (\( key, _ ) -> parseListKey key |> Tuple.mapSecond Posts.isFederatedHost |> (==) ( Star, True ))
                in
                ( { model | serverRefreshing = List.foldl (\( host, _ ) -> Dict.update host (\n -> Just (Maybe.withDefault 0 n + 1))) model.serverRefreshing sources }
                , Cmd.batch (List.map (\( key, source ) -> fetchList accountsPanelModel key source) sources)
                , Nothing
                )

        ToggleServerGroupCollapsed host ->
            let
                collapsing : Bool
                collapsing =
                    not (Set.member host model.collapsedServerGroups)

                groupKeys : List String
                groupKeys =
                    markGroups (Tuple.first (parseListKey host)) model
                        |> List.filter (\( key, _ ) -> key == host)
                        |> List.concatMap (\( _, posts ) -> List.map (listedKey >> collapseKey groupTab) posts)

                groupTab : StarredTab
                groupTab =
                    if Tuple.first (parseListKey host) == Save then
                        SavedTab

                    else
                        ServerTab

                -- Animated in place: the posts keep their spot in the list (collapsed ones aren't
                -- reordered), which is what lets `UI.Flip`'s CSS collapse transition run -- see
                -- `UI.Flip.remove`'s doc.
                step : String -> Dict String (UI.Flip.State Msg) -> Dict String (UI.Flip.State Msg)
                step key animations =
                    let
                        current : UI.Flip.State Msg
                        current =
                            Dict.get key animations |> Maybe.withDefault UI.Flip.restingState
                    in
                    Dict.insert key
                        (if collapsing then
                            UI.Flip.remove NoOp current

                         else
                            UI.Flip.reappear current
                        )
                        animations
            in
            ( { model
                | collapsedServerGroups =
                    if collapsing then
                        Set.insert host model.collapsedServerGroups

                    else
                        Set.remove host model.collapsedServerGroups
                , collapseAnimations = List.foldl step model.collapseAnimations groupKeys
              }
            , Cmd.none
            , Nothing
            )

        SetStarredTab tab ->
            if tab == model.activeTab || model.groupMeasurementPhase /= NotMeasuringGroup then
                ( model, Cmd.none, Nothing )

            else
                beginViewChange (SwitchTab tab) model

        EnterTabItems change ->
            case ( model.groupMeasurementPhase == AwaitingTabLeave change, model.transition ) of
                ( True, Just transition ) ->
                    let
                        collapsed : String -> Bool
                        collapsed key =
                            Dict.get (collapseKey (effectiveTab model) key) model.collapseAnimations |> Maybe.map .removing |> Maybe.withDefault False
                    in
                    ( { model
                        | transition = Just { transition | enterStarted = True }
                        , starAnimations =
                            transition.entering
                                |> List.foldl
                                    (\key acc ->
                                        if collapsed key then
                                            -- Its section's collapse state takes over (a leftover
                                            -- "removing" own state would pin it collapsed forever).
                                            Dict.remove key acc

                                        else
                                            Dict.insert key UI.Flip.enter acc
                                    )
                                    (collapseKeys (Set.toList transition.leaving) model.starAnimations)
                      }
                    , Cmd.none
                    , Nothing
                    )

                _ ->
                    ( model, Cmd.none, Nothing )

        TabLeaveFinished change ->
            if model.groupMeasurementPhase == AwaitingTabLeave change then
                ( { model | groupMeasurementPhase = AwaitingOldViewRects change }
                , UI.Flip.measureElementsCmd measureOwner starEntryDomId (sharedPostKeys change model)
                , Nothing
                )

            else
                ( model, Cmd.none, Nothing )

        GotStarredFederatedPost key (Ok post) ->
            let
                newStatus : PostFetchStatus
                newStatus =
                    case parseStarKey key of
                        Just ( _, host ) ->
                            PostFetchLoaded host post

                        Nothing ->
                            PostFetchFailed
            in
            ( { model | posts = Dict.insert key newStatus model.posts }, Cmd.none, Nothing )

        GotStarredFederatedPost key (Err _) ->
            ( { model | posts = Dict.insert key PostFetchFailed model.posts }, Cmd.none, Nothing )

        FinishUnstar key ->
            let
                ( finishedModel, cmd ) =
                    finishUnstar key model
            in
            ( finishedModel, cmd, Nothing )

        FinishUnsave key ->
            ( finishUnsave key model, Cmd.none, Nothing )

        AnimateItemFlip animMsg ->
            let
                step : String -> UI.Flip.State Msg -> ( Dict String (UI.Flip.State Msg), List (Cmd Msg) ) -> ( Dict String (UI.Flip.State Msg), List (Cmd Msg) )
                step key state ( states, accCmds ) =
                    let
                        ( newState, cmd ) =
                            UI.Flip.animate animMsg state
                    in
                    ( Dict.insert key newState states, cmd :: accCmds )

                ( newStarAnimations, cmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.starAnimations

                ( newCollapseAnimations, collapseCmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.collapseAnimations
            in
            ( { model | starAnimations = newStarAnimations, collapseAnimations = newCollapseAnimations }
            , Cmd.batch (cmds ++ collapseCmds)
            , Nothing
            )

        ToggleStarredPanel ->
            let
                toggledModel : Model
                toggledModel =
                    { model | showStarredPanel = not model.showStarredPanel }
            in
            if toggledModel.showStarredPanel then
                let
                    -- Opening the panel is the one place a previously-failed server-side fetch
                    -- gets another try (see `kickOffServerFetches`).
                    retryableModel : Model
                    retryableModel =
                        { toggledModel | serverStars = Dict.filter (\_ stars -> stars.status /= ServerStarsFailed) toggledModel.serverStars }

                    ( fetchedModel, cmd ) =
                        kickOffFetches accountsPanelModel retryableModel
                in
                ( fetchedModel, cmd, Nothing )
                    |> noteOwnPostsShown

            else
                ( toggledModel, Cmd.none, Nothing )

        -- Unlike `ToggleStarredPanel`, always closes rather than
        -- flipping -- dispatched by the Home link (`UI.navLink`) on every
        -- click, so navigating Home also dismisses this panel if it happened
        -- to be open, same as `AccountsPanel.CloseAccountsPanel`'s `i`-button.
        CloseStarredPanel ->
            ( { model | showStarredPanel = False }, Cmd.none, Nothing )

        EnableServerClicked host ->
            -- Just forwards to `AccountsPanel.ToggleServerEnabled` -- once
            -- `Shared.update` dispatches it and the server's `enabled` flips
            -- back on, `refreshHosts` re-fetches this post the same as any
            -- other reconnect (see `Shared.starredPostsRefreshHosts`).
            ( model, Cmd.none, Just (AccountsPanel.ToggleServerEnabled host) )

        RemoveFailedPost mark key ->
            -- A post with just its ID is enough: that is all taking a mark off needs.
            case parseStarKey key of
                Just ( postId, host ) ->
                    toggleMark accountsPanelModel mark host { defaultPost | id = postId } model

                Nothing ->
                    ( model, Cmd.none, Nothing )

        OrganizeStarred ->
            ( { model | groupMeasurementPhase = AwaitingOldGroupRects (groupStarredOrder model) }
            , UI.Flip.measureElementsCmd measureOwner starEntryDomId model.starOrder
            , Nothing
            )

        GotMeasuredGroupRects value ->
            -- `Ports.elementsMeasured` is shared with other components that measure things; one
            -- of theirs landing between this FLIP's two measurements would otherwise be mistaken
            -- for the "after" half (animating nothing), so only results tagged `measureOwner` count.
            case UI.Flip.measuredResults measureOwner value of
                Nothing ->
                    ( model, Cmd.none, Nothing )

                Just results ->
                    case Decode.decodeValue UI.Flip.rectsDecoder results of
                        Err _ ->
                            let
                                ( newModel, cmd ) =
                                    applyGroupMeasurementFailure model
                            in
                            ( newModel, cmd, Nothing )

                        Ok rects ->
                            case model.groupMeasurementPhase of
                                NotMeasuringGroup ->
                                    -- A stray/late result with nothing pending (e.g.
                                    -- from some other `UI.Flip.measureElementsCmd`
                                    -- caller elsewhere in the app, since
                                    -- `Ports.elementsMeasured` is a single shared
                                    -- port) -- ignore.
                                    ( model, Cmd.none, Nothing )

                                AwaitingTabLeave _ ->
                                    -- Still fading the outgoing items; not our measurement.
                                    ( model, Cmd.none, Nothing )

                                AwaitingOldViewRects change ->
                                    let
                                        changedModel : Model
                                        changedModel =
                                            applyViewChange change { model | transition = Nothing }
                                                |> enterNewlyShownItems model
                                    in
                                    ( { changedModel | groupMeasurementPhase = AwaitingNewGroupRects rects }
                                    , Task.attempt (\_ -> ReadyToMeasureNewGroupPositions) Dom.getViewport
                                    , Nothing
                                    )

                                AwaitingOldGroupRects newOrder ->
                                    let
                                        newModel : Model
                                        newModel =
                                            { model | starOrder = newOrder, groupMeasurementPhase = AwaitingNewGroupRects rects }
                                    in
                                    ( newModel
                                    , Cmd.batch
                                        [ persistCmd newOrder
                                        , Task.attempt (\_ -> ReadyToMeasureNewGroupPositions) Dom.getViewport
                                        ]
                                    , Nothing
                                    )

                                AwaitingNewGroupRects oldRects ->
                                    let
                                        startMoveFor : String -> UI.Flip.Rect -> Dict String (UI.Flip.MoveState Msg) -> Dict String (UI.Flip.MoveState Msg)
                                        startMoveFor key oldRect anims =
                                            case Dict.get key rects of
                                                Just newRect ->
                                                    Dict.insert key
                                                        (UI.Flip.startMove (MoveSettled key)
                                                            ( oldRect.x - newRect.x, oldRect.y - newRect.y )
                                                            (Dict.get key anims |> Maybe.withDefault UI.Flip.atRest)
                                                        )
                                                        anims

                                                Nothing ->
                                                    anims
                                    in
                                    ( { model
                                        | moveAnimations = Dict.foldl startMoveFor model.moveAnimations oldRects
                                        , groupMeasurementPhase = NotMeasuringGroup
                                      }
                                    , Cmd.none
                                    , Nothing
                                    )

        ReadyToMeasureNewGroupPositions ->
            case model.groupMeasurementPhase of
                AwaitingNewGroupRects oldRects ->
                    ( model, UI.Flip.measureElementsCmd measureOwner starEntryDomId (Dict.keys oldRects), Nothing )

                _ ->
                    -- Nothing pending anymore -- ignore.
                    ( model, Cmd.none, Nothing )

        PollStarredPosts ->
            let
                ( fetchedModel, cmd ) =
                    kickOffFetches accountsPanelModel model
            in
            ( fetchedModel, cmd, Nothing )
                |> noteOwnPostsShown

        GotStarredPost key (Ok ( maybeAccountsPanelMsg, response )) ->
            let
                newStatus : PostFetchStatus
                newStatus =
                    case ( parseStarKey key, List.head response.posts ) of
                        ( Just ( _, host ), Just post ) ->
                            PostFetchLoaded host post

                        _ ->
                            PostFetchFailed

                ( eventModel, eventCmd ) =
                    kickOffEventFetches accountsPanelModel { model | posts = Dict.insert key newStatus model.posts }
            in
            ( eventModel, eventCmd, maybeAccountsPanelMsg )

        GotStarredPost key (Err _) ->
            ( { model | posts = Dict.insert key PostFetchFailed model.posts }, Cmd.none, Nothing )

        GotStarredEvents host postIds (Ok ( maybeAccountsPanelMsg, response )) ->
            let
                loadedByPostId : Dict String ( Event, Occasion )
                loadedByPostId =
                    Events.occasionPairs response
                        |> List.filterMap
                            (\( event, occasion ) ->
                                occasion.post |> Maybe.map (\occasionPost -> ( occasionPost.id, ( event, occasion ) ))
                            )
                        |> Dict.fromList

                newEvents : Dict String EventFetchStatus
                newEvents =
                    List.foldl
                        (\postId events ->
                            case Dict.get postId loadedByPostId of
                                Just ( event, occasion ) ->
                                    Dict.insert (rawKey postId host) (EventFetchLoaded event occasion) events

                                Nothing ->
                                    Dict.insert (rawKey postId host) EventFetchFailed events
                        )
                        model.events
                        postIds
            in
            ( { model | events = newEvents }, Cmd.none, maybeAccountsPanelMsg )

        GotStarredEvents host postIds (Err _) ->
            ( { model
                | events = List.foldl (\postId -> Dict.insert (rawKey postId host) EventFetchFailed) model.events postIds
              }
            , Cmd.none
            , Nothing
            )

        MoveStarUpClicked key ->
            ( model, UI.Flip.beginReorder identity starEntryDomId GotPreMoveStarPositions -1 key model.starOrder, Nothing )

        MoveStarDownClicked key ->
            ( model, UI.Flip.beginReorder identity starEntryDomId GotPreMoveStarPositions 1 key model.starOrder, Nothing )

        GotPreMoveStarPositions key _ offset (Err _) ->
            -- Couldn't measure -- e.g. an entry not actually mounted -- fall
            -- back to reordering without a slide animation, same end state
            -- either way.
            let
                newOrder : List String
                newOrder =
                    UI.Flip.moveListItemBy identity offset key model.starOrder
            in
            ( { model | starOrder = newOrder }, persistCmd newOrder, Nothing )

        GotPreMoveStarPositions key neighborKey offset (Ok ( entryEl, neighborEl )) ->
            -- Both `key` and `neighborKey` are adjacent, so their post-swap
            -- positions are derivable from this one (pre-swap) measurement --
            -- see `UI.Flip.applyReorder`/`swapDeltas`. Computing it this way
            -- (rather than reordering first, then measuring again after the
            -- next render) means the pinned "Invert" transform is set in the
            -- very same update as the reorder, so there's no frame where the
            -- reordered list renders at rest before the animation kicks in.
            let
                newOrder : List String
                newOrder =
                    UI.Flip.moveListItemBy identity offset key model.starOrder

                newModel : Model
                newModel =
                    { model | starOrder = newOrder }
            in
            ( { newModel
                | moveAnimations =
                    UI.Flip.applyReorder UI.Flip.Vertical MoveSettled key neighborKey entryEl neighborEl newModel.moveAnimations
              }
            , persistCmd newOrder
            , Nothing
            )

        DragMsg dragMsg ->
            let
                ( newDrag, dragCmd, outputs ) =
                    UI.Drag.update (dragConfig model) dragMsg model.drag

                applyOutput : UI.Drag.Output -> ( Model, List (Cmd Msg) ) -> ( Model, List (Cmd Msg) )
                applyOutput output ( current, cmds ) =
                    case output of
                        UI.Drag.Reordered newOrder ->
                            ( { current | starOrder = newOrder }, persistCmd newOrder :: cmds )

                        UI.Drag.Slide slides ->
                            ( { current | moveAnimations = UI.Drag.applySlides MoveSettled slides current.moveAnimations }, cmds )

                ( newModel, persistCmds ) =
                    List.foldl applyOutput ( { model | drag = newDrag }, [] ) outputs
            in
            ( newModel, Cmd.batch (Cmd.map DragMsg dragCmd :: persistCmds), Nothing )

        AnimateMove animMsg ->
            let
                step : String -> UI.Flip.MoveState Msg -> ( Dict String (UI.Flip.MoveState Msg), List (Cmd Msg) ) -> ( Dict String (UI.Flip.MoveState Msg), List (Cmd Msg) )
                step key state ( states, cmds ) =
                    let
                        ( newState, cmd ) =
                            UI.Flip.moveAnimate animMsg state
                    in
                    ( Dict.insert key newState states, cmd :: cmds )

                ( newMoveAnimations, moveCmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.moveAnimations
            in
            ( { model | moveAnimations = newMoveAnimations }
            , Cmd.batch moveCmds
            , Nothing
            )

        MoveSettled key ->
            ( { model | moveAnimations = Dict.update key (Maybe.map (\state -> { state | moving = False })) model.moveAnimations }
            , Cmd.none
            , Nothing
            )

        MediaClicked _ _ _ ->
            -- Handled by `update`, above -- see its own doc comment. Doesn't
            -- touch this module's `Model`, so nothing to do here.
            ( model, Cmd.none, Nothing )

        MediaRendererMsg _ ->
            -- Handled by `update`, above -- see its own doc comment. The actual click-to-play
            -- state lives in `Shared.Model.mediaRenderer`, not here.
            ( model, Cmd.none, Nothing )

        -- A page that owns `post` fully saved a new copy of it (see
        -- `freshestPost`'s doc) -- only overwrites an existing cache entry,
        -- never creates one, since a `Post` that was never starred/fetched
        -- into this panel has no stale copy here to correct in the first
        -- place.
        PostUpdated frontendHost post ->
            let
                key : String
                key =
                    starKey frontendHost post
            in
            ( { model | posts = Dict.update key (Maybe.map (\_ -> PostFetchLoaded frontendHost post)) model.posts }
            , Cmd.none
            , Nothing
            )

        NoOp ->
            ( model, Cmd.none, Nothing )

        StarredPostsBroadcastReceived value ->
            case Decode.decodeValue (Decode.list Decode.string) value of
                Err _ ->
                    ( model, Cmd.none, Nothing )

                Ok newOrder ->
                    let
                        -- What only this device had, and no longer has.
                        dropped : Set String
                        dropped =
                            Set.diff (Set.diff model.starredPostIds (Set.fromList newOrder))
                                (Dict.values model.serverStars |> List.concatMap (listedPosts >> List.map listedKey) |> Set.fromList)

                        stillStarred : String -> a -> Bool
                        stillStarred key _ =
                            not (Set.member key dropped)

                        ( fetchedModel, cmd ) =
                            kickOffFetches accountsPanelModel
                                { model
                                    | starredPostIds = Set.fromList newOrder
                                    , starOrder = newOrder

                                    -- Drops any cached fetch/animation state for a post no
                                    -- longer starred (removed in the broadcasting tab) -- this
                                    -- tab never ran its own fade-out (`FinishUnstar`) for it, so
                                    -- nothing else would otherwise clear these.
                                    , posts = Dict.filter stillStarred model.posts
                                    , starAnimations = Dict.filter stillStarred model.starAnimations
                                    , moveAnimations = Dict.filter stillStarred model.moveAnimations
                                }
                    in
                    ( fetchedModel, cmd, Nothing )


{-| Inserts a fresh `UI.Flip.enter` into `starAnimations` for any starred
post that doesn't have an entry yet -- see that field's own doc, and
`UI.Flip.syncEnter`. Run unconditionally after every message (see `update`),
same reasoning as `AccountsPanel.syncItemAnimations` -- except while the
panel's closed, when a newly-starred post seeds straight to `restingState`
instead (same as `init` does for every persisted star): there's nothing to
animate for a panel nobody can currently see (`opacity: 0`, still fully
mounted -- see `view`'s own doc), so `UI.Flip.enter`'s fade-in would just run
invisibly in the background for however long its spring takes to settle,
and -- unlike `finishUnstar`'s equivalent skip for unstarring -- there isn't
even a later message this would need to arrive before doing something
functionally different; it'd be pure waste. Opening the panel later then
shows every star made while it was closed already at rest, exactly like a
reload would.
-}
syncItemAnimations : Model -> Model
syncItemAnimations model =
    let
        keys : List String
        keys =
            allItemKeys model
    in
    { model
        | starAnimations =
            if model.showStarredPanel then
                UI.Flip.syncEnter identity keys model.starAnimations

            else
                List.foldl
                    (\key acc ->
                        if Dict.member key acc then
                            acc

                        else
                            Dict.insert key UI.Flip.restingState acc
                    )
                    model.starAnimations
                    keys
    }


{-| Fetches every starred post that isn't already loaded, in flight, or
permanently failed (see `PostFetchStatus`) -- grouped by host first, so each
server's connected `Server`/signed-in `Account` (from `AccountsPanel.Model`,
see `Shared.RellmAccounts.enabledRellmAccountForServer`) is only looked up once per
server rather than once per post, and posts on a server we're not signed into
are still fetched anonymously (same as `Pages.Home_`/`Pages.Post.PostId_`),
just without any `LIMITED`/`PRIVATE` visibility they'd need an account for.
-}
kickOffFetches : AccountsPanel.Model -> Model -> ( Model, Cmd Msg )
kickOffFetches accountsPanelModel model =
    let
        pending : List ( String, String )
        pending =
            wantedKeys model
                |> List.filterMap parseStarKey
                |> List.filter (\( postId, host ) -> needsFetch model.posts (rawKey postId host))

        ( newPosts, cmds ) =
            pending
                |> groupByHost
                |> List.foldl (fetchGroup accountsPanelModel) ( model.posts, [] )

        ( eventModel, eventCmd ) =
            kickOffEventFetches accountsPanelModel { model | posts = newPosts }

        ( serverModel, serverCmd ) =
            refreshServerStars accountsPanelModel eventModel
    in
    ( serverModel, Cmd.batch (serverCmd :: eventCmd :: cmds) )


{-| The keys of every post to show that has to be fetched for itself: the ones starred on this device, and the ones an account's list
only names (a Rellm server keeps no copy of other servers' posts).
-}
wantedKeys : Model -> List String
wantedKeys model =
    let
        onlyNamed : List String
        onlyNamed =
            Dict.values model.serverStars |> List.concatMap everyListed |> List.filter (not << .loaded) |> List.map listedKey
    in
    Set.toList (Set.union model.starredPostIds (Set.fromList onlyNamed))


{-| Every date of an event this panel has the post of -- fetched, or part of an account's list.
-}
loadedOccasions : Model -> List ( String, Post )
loadedOccasions model =
    let
        fetched : List ( String, Post )
        fetched =
            Dict.values model.posts
                |> List.filterMap
                    (\status ->
                        case status of
                            PostFetchLoaded host post ->
                                Just ( host, post )

                            _ ->
                                Nothing
                    )

        inLists : List ( String, Post )
        inLists =
            Dict.values model.serverStars |> List.concatMap listedPosts |> List.filter .loaded |> List.map (\listed -> ( listed.host, listed.post ))
    in
    (fetched ++ inLists)
        |> List.filter (\( _, post ) -> post.context == OCCASION)
        |> List.map (\( host, post ) -> ( starKey host post, ( host, post ) ))
        |> Dict.fromList
        |> Dict.values


{-| Fetches the owning `Event`/`Occasion` (see `EventFetchStatus`'s own
doc) for every starred post already `PostFetchLoaded` with `context ==
OCCASION` that doesn't have one yet -- always run right after `posts`
changes (`kickOffFetches`, `GotStarredPost`), same "grouped by host, one
request per server" batching `kickOffFetches` uses for the posts themselves
(see `fetchEventGroup`), via `Components.Events.fetchEventsByOccasionPostIds`'
own `occasion_post_ids` batch RPC. Doesn't need `fetchGroup`'s own
`ServerDependentView.availableServer` check -- a post already loaded from
`host` proves that server is currently reachable.
-}
kickOffEventFetches : AccountsPanel.Model -> Model -> ( Model, Cmd Msg )
kickOffEventFetches accountsPanelModel model =
    let
        pending : List ( String, String )
        pending =
            loadedOccasions model
                |> List.filter (\( host, post ) -> needsEventFetch model.events (starKey host post))
                |> List.map (\( host, post ) -> ( post.id, host ))

        ( newEvents, cmds ) =
            pending
                |> groupByHost
                |> List.foldl (fetchEventGroup accountsPanelModel) ( model.events, [] )
    in
    ( { model | events = newEvents }, Cmd.batch cmds )


{-| Clears any cached fetched Posts/Events (see `posts`/`events`) on `hosts`
and kicks off fresh fetches for whichever of those are still starred -- for
`Shared.update` to call when the signed-in account for a server changes
(comparing `RellmAccounts.enabledRellmAccountForServer` before/after an
`AccountsPanelMsg`), since a starred post's visibility -- and its cached
`freshestPost` snapshot -- can depend on which account fetched it. A no-op if
`hosts` is empty, the common case for most `AccountsPanel.Msg`s.
-}
refreshHosts : AccountsPanel.Model -> List String -> Model -> ( Model, Cmd Msg )
refreshHosts accountsPanelModel hosts model =
    if List.isEmpty hosts then
        ( model, Cmd.none )

    else
        let
            hostSet : Set String
            hostSet =
                Set.fromList hosts

            notOnRefreshedHost : String -> Bool
            notOnRefreshedHost key =
                case parseStarKey key of
                    Just ( _, host ) ->
                        not (Set.member host hostSet)

                    Nothing ->
                        True

            clearedPosts : Dict String PostFetchStatus
            clearedPosts =
                Dict.filter (\key _ -> notOnRefreshedHost key) model.posts

            clearedEvents : Dict String EventFetchStatus
            clearedEvents =
                Dict.filter (\key _ -> notOnRefreshedHost key) model.events
        in
        kickOffFetches accountsPanelModel { model | posts = clearedPosts, events = clearedEvents }


{-| `GotMeasuredGroupRects`'s fallback for a payload that failed to decode
(should never actually happen -- `Ports.measureElements`'s JS side always
sends a well-formed array -- but mirrors
`Components.Pages.EventsPage.applyMeasurementFailure`'s "give up silently"
convention regardless): still applies a pending reorder if
`model.groupMeasurementPhase` had one in flight, just with no slide
animation, rather than leaving the click seemingly do nothing.
-}
applyGroupMeasurementFailure : Model -> ( Model, Cmd Msg )
applyGroupMeasurementFailure model =
    case model.groupMeasurementPhase of
        NotMeasuringGroup ->
            ( model, Cmd.none )

        AwaitingOldGroupRects newOrder ->
            let
                newModel : Model
                newModel =
                    { model | starOrder = newOrder, groupMeasurementPhase = NotMeasuringGroup }
            in
            ( newModel, persistCmd newOrder )

        AwaitingOldViewRects change ->
            let
                changedModel : Model
                changedModel =
                    applyViewChange change model
            in
            ( { changedModel | groupMeasurementPhase = NotMeasuringGroup, transition = Nothing }, Cmd.none )

        AwaitingTabLeave change ->
            ( { model | groupMeasurementPhase = NotMeasuringGroup, transition = Nothing } |> applyViewChange change, Cmd.none )

        AwaitingNewGroupRects _ ->
            ( { model | groupMeasurementPhase = NotMeasuringGroup }, Cmd.none )


{-| The Browser tab's list as `UI.Drag` sees it: one free-for-all column of every starred post.
-}
dragConfig : Model -> UI.Drag.Config
dragConfig model =
    { axis = UI.Flip.Vertical
    , owner = "starred-panel"
    , domId = starEntryDomId
    , keys = model.starOrder
    , groupOf = \_ -> ""
    }


persistCmd : List String -> Cmd Msg
persistCmd starOrder =
    Ports.persistStarredPosts (Encode.list Encode.string starOrder)


{-| The actual `starredPostIds`/`starOrder` removal `FinishUnstar` applies
once a fade-out finishes -- factored out so `ToggleStar`/`ToggleFederatedStar`
can also call it directly, synchronously, when the Starred panel is closed:
`starAnimations` only exists to animate this panel's own (always-mounted,
just `opacity: 0`-and-`pointer-events: none` while closed -- see `view`'s own
doc) rendering, so unstarring while it's closed has nothing to fade out for
-- registering one anyway would just tick `AnimateItemFlip` in the background
for however long the spring takes to settle, entirely unseen, before
`FinishUnstar` eventually arrived to do exactly this. Going straight there
instead is the same end state, immediately, with no wasted animation.
-}
finishUnstar : String -> Model -> ( Model, Cmd Msg )
finishUnstar key model =
    let
        newStarredPostIds : Set String
        newStarredPostIds =
            Set.remove key model.starredPostIds

        newStarOrder : List String
        newStarOrder =
            List.filter ((/=) key) model.starOrder
    in
    ( { model
        | starredPostIds = newStarredPostIds
        , starOrder = newStarOrder
        , starAnimations = Dict.remove key model.starAnimations
        , collapseAnimations = Dict.remove key model.collapseAnimations

        -- A post unstarred from either tab leaves both (see `toggleMark`).
        , serverStars = withoutKey Star key model.serverStars
      }
    , persistCmd newStarOrder
    )


{-| `finishUnstar` for the Saved tab.
-}
finishUnsave : String -> Model -> Model
finishUnsave key model =
    { model
        | starAnimations = Dict.remove key model.starAnimations
        , collapseAnimations = Dict.remove (collapseKey SavedTab key) model.collapseAnimations
        , serverStars = withoutKey Save key model.serverStars
    }


withoutKey : Mark -> String -> Dict String ServerStars -> Dict String ServerStars
withoutKey mark key =
    filterLists mark (\listed -> listedKey listed /= key)


filterLists : Mark -> (Listed -> Bool) -> Dict String ServerStars -> Dict String ServerStars
filterLists mark keep =
    Dict.map
        (\list stars ->
            case ( stars.status, Tuple.first (parseListKey list) == mark ) of
                ( ServerStarsLoaded posts, True ) ->
                    { stars | status = ServerStarsLoaded (List.filter keep posts), olderMedia = List.filter keep stars.olderMedia }

                _ ->
                    stars
        )


{-| `ServerDependentView.availableServer` -- not the raw
`RellmServers.rellmServerForHost` -- so a starred post whose server is known but
disabled (see `Shared.AccountsPanel`'s `Server.enabled`) is treated the same
as one whose server was never connected at all: marked `ServerUnavailable`
below rather than fetched, matching the panel's own `starredPostView`, which
shows the same "server isn't reachable" message either way.
-}
fetchGroup :
    AccountsPanel.Model
    -> ( String, List String )
    -> ( Dict String PostFetchStatus, List (Cmd Msg) )
    -> ( Dict String PostFetchStatus, List (Cmd Msg) )
fetchGroup accountsPanelModel ( host, postIds ) ( posts, cmds ) =
    if Posts.isFederatedHost host then
        fetchFederatedGroup accountsPanelModel ( host, postIds ) ( posts, cmds )

    else
        case ServerDependentView.availableServer accountsPanelModel.servers host of
            Nothing ->
                ( List.foldl (\postId -> Dict.insert (rawKey postId host) ServerUnavailable) posts postIds
                , cmds
                )

            Just _ ->
                let
                    maybeAccountServer : AccountsPanel.MaybeAccountServer
                    maybeAccountServer =
                        ( RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host |> Maybe.map .userId, host )

                    fetchCmds : List (Cmd Msg)
                    fetchCmds =
                        List.map
                            (\postId ->
                                (if MediaId.isMedia postId then
                                    fetchMediaItem accountsPanelModel maybeAccountServer (MediaId.mediaIdOn host postId)

                                 else
                                    Posts.fetchPost accountsPanelModel maybeAccountServer postId
                                )
                                    |> Task.attempt (GotStarredPost (rawKey postId host))
                            )
                            postIds
                in
                ( List.foldl (\postId -> Dict.insert (rawKey postId host) FetchingPost) posts postIds
                , cmds ++ fetchCmds
                )


{-| A media item an account's list only named, as the post it is here.
-}
fetchMediaItem : AccountsPanel.Model -> AccountsPanel.MaybeAccountServer -> String -> Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, GetPostsResponse )
fetchMediaItem accountsPanelModel maybeAccountServer mediaId =
    AccountsPanel.performWithOptionalAccountServer accountsPanelModel
        maybeAccountServer
        (\server token ->
            sendAs server token (Grpc.new Rellm.getMedia { defaultGetMediaRequest | mediaId = Just mediaId })
                |> Task.map (\response -> { defaultGetPostsResponse | posts = List.map MediaId.asPost response.media })
        )


{-| `fetchGroup`'s branch for a Mastodon/Bluesky `host` -- there's no
"connected server" to check (`ServerDependentView.availableServer` is
Jonline-only), so this just fetches directly: `Mastodon.fetchStatus` for a
`"mastodon:"` host (no auth needed), or `Bluesky.fetchPost` for a `"bluesky:"` host, as the active
connected Bluesky account (`AccountsPanel.activeBlueskyAccount` -- same "any connected token works"
reasoning as `Components.Bluesky.BlueskyPostPage.init`: reading a public post doesn't need to be that
account's own) or, with none, anonymously from an AppView (`AccountsPanel.browsedBlueskyAuth`).
-}
fetchFederatedGroup :
    AccountsPanel.Model
    -> ( String, List String )
    -> ( Dict String PostFetchStatus, List (Cmd Msg) )
    -> ( Dict String PostFetchStatus, List (Cmd Msg) )
fetchFederatedGroup accountsPanelModel ( host, postIds ) ( posts, cmds ) =
    if String.startsWith "mastodon:" host then
        let
            instanceHost : String
            instanceHost =
                String.dropLeft 9 host

            fetchCmds : List (Cmd Msg)
            fetchCmds =
                List.map
                    (\postId ->
                        Mastodon.fetchStatus instanceHost postId
                            |> Task.map Tuple.first
                            |> Task.attempt (GotStarredFederatedPost (rawKey postId host))
                    )
                    postIds
        in
        ( List.foldl (\postId -> Dict.insert (rawKey postId host) FetchingPost) posts postIds
        , cmds ++ fetchCmds
        )

    else
        case AccountsPanel.activeBlueskyAccount accountsPanelModel of
            Just account ->
                let
                    fetchCmds : List (Cmd Msg)
                    fetchCmds =
                        List.map
                            (\postId ->
                                BlueskyAccounts.performWithBlueskyAccount account (\accessToken -> Bluesky.fetchPost accessToken postId)
                                    |> Task.map (Tuple.second >> Tuple.first)
                                    |> Task.attempt (GotStarredFederatedPost (rawKey postId host))
                            )
                            postIds
                in
                ( List.foldl (\postId -> Dict.insert (rawKey postId host) FetchingPost) posts postIds
                , cmds ++ fetchCmds
                )

            -- No connected account -- public posts still read fine anonymously, from the browsed
            -- AppView (see `AccountsPanel.browsedBlueskyAuth`).
            Nothing ->
                ( List.foldl (\postId -> Dict.insert (rawKey postId host) FetchingPost) posts postIds
                , cmds
                    ++ List.map
                        (\postId ->
                            Bluesky.fetchPost (AccountsPanel.browsedBlueskyAuth accountsPanelModel) postId
                                |> Task.map Tuple.first
                                |> Task.attempt (GotStarredFederatedPost (rawKey postId host))
                        )
                        postIds
                )


{-| `fetchGroup`'s counterpart for `kickOffEventFetches` -- one batched
`GetEvents` request per server (`Components.Events.fetchEventsByOccasionPostIds`)
covering every `postIds` entry needing one, rather than `fetchGroup`'s own
one-`GetPosts`-per-post. No `ServerDependentView.availableServer` check here
(unlike `fetchGroup`) -- see `kickOffEventFetches`'s own doc for why a
starred post already `PostFetchLoaded` from `host` already proves that
server's reachable.
-}
fetchEventGroup :
    AccountsPanel.Model
    -> ( String, List String )
    -> ( Dict String EventFetchStatus, List (Cmd Msg) )
    -> ( Dict String EventFetchStatus, List (Cmd Msg) )
fetchEventGroup accountsPanelModel ( host, postIds ) ( events, cmds ) =
    let
        maybeAccountServer : AccountsPanel.MaybeAccountServer
        maybeAccountServer =
            ( RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host |> Maybe.map .userId, host )

        fetchCmd : Cmd Msg
        fetchCmd =
            Events.fetchEventsByOccasionPostIds accountsPanelModel maybeAccountServer postIds
                |> Task.attempt (GotStarredEvents host postIds)
    in
    ( List.foldl (\postId -> Dict.insert (rawKey postId host) FetchingEvent) events postIds
    , fetchCmd :: cmds
    )



-- STARRING AND SAVING


{-| Stars or saves `post` if none of the viewer's accounts (nor this device) has, else takes the star or save off everywhere it is.
Everything shows at once and is put back if the server refuses (`revertMark`).
-}
toggleMark : AccountsPanel.Model -> Mark -> String -> Post -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
toggleMark accountsPanelModel mark host post model =
    if Dict.member (markingKey mark host post) model.marking then
        ( model, Cmd.none, Nothing )

    else
        sendMark accountsPanelModel mark host post model


{-| One mark of one item, in `Model.marking`.
-}
markingKey : Mark -> String -> Post -> String
markingKey mark host post =
    listKey mark (starKey host post)


sendMark : AccountsPanel.Model -> Mark -> String -> Post -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
sendMark accountsPanelModel mark host post model =
    let
        key : String
        key =
            markingKey mark host post

        marked : Bool
        marked =
            case mark of
                Star ->
                    isStarred host post model

                Save ->
                    isSaved host post model

        freshest : Post
        freshest =
            freshestPost host post model

        places : List Place
        places =
            if marked then
                markedPlaces accountsPanelModel mark host freshest model

            else
                markTarget accountsPanelModel mark host post.id model |> Maybe.map List.singleton |> Maybe.withDefault []

        changes : List MarkChange
        changes =
            List.map (\place -> { mark = mark, on = not marked, host = host, post = freshest, place = place }) places

        ( cmds, countChange ) =
            markCmds accountsPanelModel changes model

        -- The cached copy shows the change right away (`freshestPost`), and saves the panel a fetch.
        cached : Model
        cached =
            { model | posts = Dict.insert (starKey host post) (PostFetchLoaded (canonicalHost host) (withStarCountDelta countChange freshest)) model.posts }

        applied : Model
        applied =
            List.foldl applyMark cached changes

        ( finished, finishCmd ) =
            if marked then
                leaveLists mark host freshest applied

            else
                ( applied, Cmd.none )

        waiting : Dict String Int
        waiting =
            if List.isEmpty cmds then
                finished.marking

            else
                Dict.insert key (List.length cmds) finished.marking
    in
    ( { finished | marking = waiting }
    , Cmd.batch (finishCmd :: persistIfChanged model finished :: List.map (Cmd.map (MarkAnswered key)) cmds)
    , Nothing
    )


{-| Where a new star or save goes: _one_ place, so that nobody's star counts twice.

1.  The account on the post's own server or network, if there is one.
2.  Else the first switched-on Rellm account, whose server keeps it under the post's federated ID.
3.  Else a star is this device's (and an unauthenticated one on the post's own Rellm server); a save needs an account, and so does
    anything on media.

-}
markTarget : AccountsPanel.Model -> Mark -> String -> String -> Model -> Maybe Place
markTarget accountsPanelModel mark host id model =
    let
        accounts : List RellmAccount
        accounts =
            usableRellmAccounts accountsPanelModel model

        own : Maybe Place
        own =
            case serverAccountFor accountsPanelModel host of
                Just account ->
                    Just (OnItsNetwork account)

                Nothing ->
                    accounts
                        |> List.filter (\account -> account.server == host)
                        |> List.head
                        |> Maybe.map
                            (if MediaId.isMedia id then
                                OnOtherServer

                             else
                                OnItsServer
                            )
    in
    case ( own, accounts, mark ) of
        ( Just place, _, _ ) ->
            Just place

        ( Nothing, account :: _, _ ) ->
            Just (OnOtherServer account)

        ( Nothing, [], Star ) ->
            if MediaId.isMedia id then
                Nothing

            else
                Just OnThisDevice

        ( Nothing, [], Save ) ->
            Nothing


{-| Everywhere `post` is starred or saved, as far as this app can tell.
-}
markedPlaces : AccountsPanel.Model -> Mark -> String -> Post -> Model -> List Place
markedPlaces accountsPanelModel mark host post model =
    let
        id : String
        id =
            PostId.forPost host post

        lists : List String
        lists =
            listsWith mark host post model |> List.map (parseListKey >> Tuple.second)

        onDevice : List Place
        onDevice =
            if mark == Star && Set.member (starKey host post) model.starredPostIds then
                [ OnThisDevice ]

            else
                []

        onNetwork : List Place
        onNetwork =
            case serverAccountFor accountsPanelModel host of
                Just account ->
                    if List.member (serverHostOf account) lists || List.isEmpty lists && List.any (\( key, stars ) -> key == listKey mark (serverHostOf account) && stars.more) (listsOf mark model) then
                        [ OnItsNetwork account ]

                    else
                        []

                Nothing ->
                    []

        onServer : RellmAccount -> Maybe Place
        onServer account =
            if account.server == host && not (MediaId.isMedia id) then
                if hasOwnMark mark post || List.member host lists then
                    Just (OnItsServer account)

                else
                    Nothing

            else if
                List.member account.server lists
                    || (Dict.get account.server model.otherServers |> Maybe.andThen (.stars >> Dict.get id) |> Maybe.map (markedHere mark) |> Maybe.withDefault False)
            then
                Just (OnOtherServer account)

            else
                Nothing
    in
    onDevice ++ onNetwork ++ List.filterMap onServer (usableRellmAccounts accountsPanelModel model)


{-| The signed-in, switched-on accounts on reachable Rellm servers that can star and save, in the Accounts panel's order.
-}
usableRellmAccounts : AccountsPanel.Model -> Model -> List RellmAccount
usableRellmAccounts accountsPanelModel model =
    accountsPanelModel.accounts
        |> List.filter (\account -> account.enabled && List.member account.server (reachableServers accountsPanelModel model))
        |> List.sortBy .sortOrder


reachableServers : AccountsPanel.Model -> Model -> List String
reachableServers accountsPanelModel model =
    accountsPanelModel.servers
        |> List.filter (\server -> server.enabled && server.connected /= Nothing && not (Set.member server.frontendHost model.unsupportedServers))
        |> List.map .frontendHost


placeHost : Place -> String
placeHost place =
    case place of
        OnThisDevice ->
            ""

        OnItsServer account ->
            account.server

        OnOtherServer account ->
            account.server

        OnItsNetwork account ->
            serverHostOf account


{-| Shows a change that was just asked for. Taking something off the _lists_ is `leaveLists`' job, since that fades.
-}
applyMark : MarkChange -> Model -> Model
applyMark change model =
    let
        listed : Listed
        listed =
            listedFrom change.host change.post

        key : String
        key =
            listKey change.mark (placeHost change.place)

        onList : Model -> Model
        onList m =
            let
                shown : Model
                shown =
                    if change.on then
                        { m | serverStars = updateList key True listed m.serverStars }

                    else
                        m

                -- Bluesky's list lags behind a like (and an unlike), and a list still being read may have been answered before this
                -- change: either way what was just done is remembered until the list shows it.
                mayLag : ServerStars -> Bool
                mayLag stars =
                    (key == "bluesky:")
                        || Dict.member key m.pendingServerStars
                        || (case stars.status of
                                ServerStarsLoaded _ ->
                                    False

                                _ ->
                                    True
                           )
            in
            case Dict.get key m.serverStars of
                Just stars ->
                    if mayLag stars then
                        { shown | pendingServerStars = notePending change.on key stars.account listed shown.pendingServerStars }

                    else
                        shown

                Nothing ->
                    shown
    in
    case change.place of
        OnThisDevice ->
            if change.on then
                let
                    deviceKey : String
                    deviceKey =
                        starKey change.host change.post
                in
                if Set.member deviceKey model.starredPostIds then
                    model

                else
                    { model | starredPostIds = Set.insert deviceKey model.starredPostIds, starOrder = deviceKey :: model.starOrder }

            else
                model

        OnItsServer _ ->
            onList { model | posts = Dict.update (starKey change.host change.post) (Maybe.map (mapLoaded (withOwnMark change.mark change.on))) model.posts }

        OnOtherServer account ->
            onList
                (updateOtherServer account.server
                    account.userId
                    (\server -> { server | stars = Dict.update listed.id (Maybe.withDefault { count = 0, starred = False, saved = False } >> withMarkHere change.mark change.on >> Just) server.stars })
                    model
                )

        OnItsNetwork _ ->
            onList model


{-| Takes `post` off this device's stars and every account's list of this kind: with a fade if the panel is showing it, at once
otherwise (there is nothing to see).
-}
leaveLists : Mark -> String -> Post -> Model -> ( Model, Cmd Msg )
leaveLists mark host post model =
    let
        key : String
        key =
            starKey host post

        listed : Listed
        listed =
            listedFrom host post

        -- The same post under another instance's ID is another row, which just goes.
        withoutCopies : Model
        withoutCopies =
            { model | serverStars = filterLists mark (\other -> listedKey other == key || not (samePost listed other)) model.serverStars }

        showing : Bool
        showing =
            model.showStarredPanel
                && ((effectiveTab model == SavedTab) == (mark == Save))
                && List.member (PostRowItem key) (tabItems (effectiveTab model) model)
    in
    if showing then
        let
            finishMsg : Msg
            finishMsg =
                case mark of
                    Star ->
                        FinishUnstar key

                    Save ->
                        FinishUnsave key
        in
        ( { withoutCopies
            | starAnimations =
                Dict.insert key
                    (UI.Flip.remove finishMsg (Dict.get key model.starAnimations |> Maybe.withDefault UI.Flip.restingState))
                    model.starAnimations
          }
        , Cmd.none
        )

    else
        case mark of
            Star ->
                finishUnstar key withoutCopies

            Save ->
                ( finishUnsave key withoutCopies, Cmd.none )


{-| Puts a change back that a server refused. (A Mastodon/Bluesky _star_ has its own way back, `ServerStarFailed`.)
-}
revertMark : MarkChange -> Model -> Model
revertMark change model =
    let
        key : String
        key =
            starKey change.host change.post

        list : String
        list =
            listKey change.mark (placeHost change.place)

        forgotten : Model -> Model
        forgotten m =
            { m | pendingServerStars = dropPending False list listed (dropPending True list listed m.pendingServerStars) }

        listed : Listed
        listed =
            listedFrom change.host change.post
    in
    if change.on then
        case change.place of
            OnThisDevice ->
                { model | starredPostIds = Set.remove key model.starredPostIds, starOrder = List.filter ((/=) key) model.starOrder }

            _ ->
                let
                    undone : Model
                    undone =
                        applyMark { change | on = False } model |> forgotten
                in
                { undone | serverStars = updateList list False listed undone.serverStars }

    else
        let
            redone : Model
            redone =
                applyMark { change | on = True } model |> forgotten
        in
        if Dict.get key model.starAnimations |> Maybe.map .removing |> Maybe.withDefault False then
            -- It is fading out.
            { redone | starAnimations = Dict.update key (Maybe.map UI.Flip.reappear) redone.starAnimations }

        else
            redone


{-| Whether the account a change was made as is still the one its server is used as. If not, the answer says nothing about the marks of
whoever is there now (whose copy of the post has been read again since).
-}
isStillIts : AccountsPanel.Model -> Place -> Bool
isStillIts accountsPanelModel place =
    case place of
        OnItsServer account ->
            List.any (\current -> current.enabled && current.server == account.server && current.userId == account.userId) accountsPanelModel.accounts

        _ ->
            True


{-| What the server answered is the truth, over what `applyMark` guessed.
-}
applyMarkReply : MarkChange -> MarkReply -> Model -> Model
applyMarkReply change reply model =
    let
        key : String
        key =
            starKey change.host change.post

        cache : Post -> Model -> Model
        cache post m =
            { m | posts = Dict.insert key (PostFetchLoaded (canonicalHost change.host) post) m.posts }
    in
    case ( reply, change.place ) of
        ( PostReply post, OnThisDevice ) ->
            -- Asked as nobody, so it says nothing about the viewer's own marks.
            let
                before : Post
                before =
                    freshestPost change.host change.post model
            in
            if before.visibility /= Visibility.GLOBALPUBLIC then
                -- Nobody may see this post, so the answer has no counts at all: what the reader's account was told stands, less this star.
                cache { before | unauthenticatedStarCount = int64FromInt (max 0 (int64ToInt before.unauthenticatedStarCount + stepOf change.on)) } model

            else
                cache { post | currentUserStarredAt = before.currentUserStarredAt, currentUserSavedAt = before.currentUserSavedAt } model

        ( PostReply post, OnItsServer account ) ->
            if change.on && change.mark == Star && post.currentUserStarredAt == Nothing then
                -- A server from before accounts could star: it counted an unauthenticated one, which only this device can remember.
                let
                    lacking : Model
                    lacking =
                        cache post { model | unsupportedServers = Set.insert account.server model.unsupportedServers }
                in
                applyMark { change | place = OnThisDevice }
                    { lacking | serverStars = updateList (listKey Star account.server) False (listedFrom change.host post) lacking.serverStars }

            else
                cache post model

        ( StarsReply stars, OnOtherServer account ) ->
            updateOtherServer account.server
                account.userId
                (\server -> { server | stars = Dict.insert (PostId.forPost change.host change.post) (otherServerStars stars) server.stars })
                model

        _ ->
            model


{-| The requests for `changes`, and how much they move the star count Mastodon or Bluesky reported (their answers don't say).
-}
markCmds : AccountsPanel.Model -> List MarkChange -> Model -> ( List (Cmd Msg), Int )
markCmds accountsPanelModel changes model =
    let
        onDevice : Maybe MarkChange
        onDevice =
            changes |> List.filter (\change -> change.place == OnThisDevice) |> List.head

        cmdFor : MarkChange -> ( Maybe (Cmd Msg), Int )
        cmdFor change =
            case change.place of
                OnThisDevice ->
                    ( if Posts.isFederatedHost change.host || hasOwnServerChange then
                        Nothing

                      else
                        Just (attempt change (markOnItsServer accountsPanelModel change Nothing |> Task.map (Tuple.mapSecond PostReply)))
                    , 0
                    )

                OnItsServer account ->
                    let
                        asAccount : Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, MarkReply )
                        asAccount =
                            markOnItsServer accountsPanelModel change (Just account) |> Task.map (Tuple.mapSecond PostReply)
                    in
                    ( (case onDevice of
                        -- One after the other, so that this answer is the last word on the counts.
                        Just deviceChange ->
                            markOnItsServer accountsPanelModel deviceChange Nothing
                                |> Task.map (\_ -> ())
                                |> Task.onError (\_ -> Task.succeed ())
                                |> Task.andThen (\_ -> asAccount)

                        Nothing ->
                            asAccount
                      )
                        |> attempt change
                        |> Just
                    , 0
                    )

                OnOtherServer account ->
                    ( Just (attempt change (markOnOtherServer accountsPanelModel change account |> Task.map (Tuple.mapSecond StarsReply))), 0 )

                OnItsNetwork account ->
                    case change.mark of
                        Star ->
                            let
                                countChange : Int
                                countChange =
                                    -- The amount really applied (a count at zero can't go lower), so that a failure takes back exactly that.
                                    Posts.postStarCount (withStarCountChange change.on change.post) - Posts.postStarCount change.post
                            in
                            ( Just (pushServerStar change.host account change.on countChange (knownLike (serverAccountKey account) change.post.id model) change.post), countChange )

                        Save ->
                            ( Just (pushNetworkSave change account), 0 )

        hasOwnServerChange : Bool
        hasOwnServerChange =
            List.any
                (\change ->
                    case change.place of
                        OnItsServer _ ->
                            True

                        _ ->
                            False
                )
                changes

        pairs : List ( Maybe (Cmd Msg), Int )
        pairs =
            List.map cmdFor changes
    in
    ( List.filterMap Tuple.first pairs, List.map Tuple.second pairs |> List.sum )


attempt : MarkChange -> Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, MarkReply ) -> Cmd Msg
attempt change =
    Task.attempt (Result.mapError grpcFailure >> GotMarkReply change)


{-| `StarPost`/`UnstarPost`/`SavePost`/`UnsavePost` on the post's own server, as `maybeAccount` (nobody: an unauthenticated star).
-}
markOnItsServer : AccountsPanel.Model -> MarkChange -> Maybe RellmAccount -> Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, Post )
markOnItsServer accountsPanelModel change maybeAccount =
    let
        rpc : Grpc.Rpc Post Post
        rpc =
            case ( change.mark, change.on ) of
                ( Star, True ) ->
                    Rellm.starPost

                ( Star, False ) ->
                    Rellm.unstarPost

                ( Save, True ) ->
                    Rellm.savePost

                ( Save, False ) ->
                    Rellm.unsavePost
    in
    AccountsPanel.performWithOptionalAccountServer accountsPanelModel
        ( Maybe.map .userId maybeAccount, change.host )
        (\server token ->
            Grpc.new rpc change.post
                |> Grpc.setHost (RellmServers.rellmServerUrl server)
                |> RellmServers.withAccessToken token
                |> Grpc.toTask
        )


{-| `StarFederatedPost` and the like, or `StarMedia` and the like for a media item (of `account`'s own server too), whose answer is put in the
same words.
-}
markOnOtherServer : AccountsPanel.Model -> MarkChange -> RellmAccount -> Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, FederatedPostStars )
markOnOtherServer accountsPanelModel change account =
    let
        id : String
        id =
            PostId.forPost change.host change.post
    in
    AccountsPanel.performWithOptionalAccountServer accountsPanelModel
        ( Just account.userId, account.server )
        (\server token ->
            let
                send : Grpc.RpcRequest request response -> Task.Task Grpc.Error response
                send request =
                    request
                        |> Grpc.setHost (RellmServers.rellmServerUrl server)
                        |> RellmServers.withAccessToken token
                        |> Grpc.toTask
            in
            if MediaId.isMedia id then
                send (Grpc.new (mediaMarkRpc change.mark change.on) { mediaId = MediaId.mediaIdOn account.server id })
                    |> Task.map (fromMediaStars account.server)

            else
                send (Grpc.new (federatedMarkRpc change.mark change.on) { postId = id })
        )


mediaMarkRpc : Mark -> Bool -> Grpc.Rpc MediaStarRequest MediaStars
mediaMarkRpc mark on =
    case ( mark, on ) of
        ( Star, True ) ->
            Rellm.starMedia

        ( Star, False ) ->
            Rellm.unstarMedia

        ( Save, True ) ->
            Rellm.saveMedia

        ( Save, False ) ->
            Rellm.unsaveMedia


{-| What `server` says about a media item, as it would say it about a post.
-}
fromMediaStars : String -> MediaStars -> FederatedPostStars
fromMediaStars server stars =
    { postId = MediaId.named server stars.mediaId
    , starCount = stars.starCount
    , unauthenticatedStarCount = int64FromInt 0
    , currentUserStarredAt = stars.currentUserStarredAt
    , currentUserSavedAt = stars.currentUserSavedAt
    }


federatedMarkRpc : Mark -> Bool -> Grpc.Rpc FederatedPostRequest FederatedPostStars
federatedMarkRpc mark on =
    case ( mark, on ) of
        ( Star, True ) ->
            Rellm.starFederatedPost

        ( Star, False ) ->
            Rellm.unstarFederatedPost

        ( Save, True ) ->
            Rellm.saveFederatedPost

        ( Save, False ) ->
            Rellm.unsaveFederatedPost


{-| Puts the post among the account's Mastodon bookmarks or Bluesky saved posts, or takes it out.
-}
pushNetworkSave : MarkChange -> ServerAccount -> Cmd Msg
pushNetworkSave change account =
    case account of
        MastodonServerAccount a ->
            MastodonAccounts.performWithMastodonAccount a
                (\token -> statusIdOn a change.host change.post token |> Task.andThen (Mastodon.setBookmark change.on a.instanceHost token))
                |> Task.map (\( refreshed, () ) -> ( rotatedMastodon a refreshed, NothingToReply ))
                |> Task.mapError
                    (\err ->
                        { unsupported = False
                        , text =
                            if err == Http.BadStatus 403 then
                                "Mastodon needs your permission for bookmarks. Reconnect @" ++ a.username ++ "@" ++ a.instanceHost ++ " in the Accounts panel."

                            else
                                pushFailureReason err
                        , accountsPanelMsg =
                            if MastodonAccounts.isReauthError err then
                                Just (AccountsPanel.MarkMastodonAccountNeedsReauth a.instanceHost a.accessToken)

                            else
                                Nothing
                        }
                    )
                |> Task.attempt (GotMarkReply change)

        BlueskyServerAccount a ->
            BlueskyAccounts.performWithBlueskyAccount a (\auth -> Bluesky.setBookmark change.on auth change.post.id)
                |> Task.map (\( refreshed, () ) -> ( rotatedBluesky a refreshed, NothingToReply ))
                |> Task.mapError httpFailure
                |> Task.attempt (GotMarkReply change)


grpcFailure : Grpc.Error -> Failure
grpcFailure err =
    { unsupported =
        case err of
            Grpc.BadStatus { status } ->
                status == Grpc.Unimplemented

            _ ->
                False
    , text = AccountsPanel.grpcErrorToString err
    , accountsPanelMsg = Nothing
    }


httpFailure : Http.Error -> Failure
httpFailure err =
    { unsupported = False, text = pushFailureReason err, accountsPanelMsg = Nothing }


markVerb : MarkChange -> String
markVerb change =
    case ( change.mark, change.on ) of
        ( Star, True ) ->
            "star"

        ( Star, False ) ->
            "unstar"

        ( Save, True ) ->
            "save"

        ( Save, False ) ->
            "unsave"


{-| Shows why something failed, in the panel, for 8 seconds.
-}
showError : String -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
showError message model =
    let
        token : Int
        token =
            model.serverRefetchCounter + 1
    in
    ( { model | serverRefetchCounter = token, serverStarError = { token = token, text = message, visible = True } }
    , Process.sleep 8000 |> Task.perform (\_ -> ClearServerStarError token)
    , Nothing
    )


persistIfChanged : Model -> Model -> Cmd Msg
persistIfChanged before after =
    if before.starOrder == after.starOrder then
        Cmd.none

    else
        persistCmd after.starOrder


mapLoaded : (Post -> Post) -> PostFetchStatus -> PostFetchStatus
mapLoaded change status =
    case status of
        PostFetchLoaded host post ->
            PostFetchLoaded host (change post)

        _ ->
            status


{-| `post` as its own server will say it is once the viewer's star or save is on it (or off). The time is a placeholder until it does:
nothing shows it.
-}
withOwnMark : Mark -> Bool -> Post -> Post
withOwnMark mark on post =
    let
        at : Maybe Timestamp
        at =
            if on then
                Just defaultTimestamp

            else
                Nothing
    in
    case mark of
        Star ->
            if (post.currentUserStarredAt /= Nothing) == on then
                post

            else
                { post
                    | currentUserStarredAt = at
                    , authenticatedStarCount = int64FromInt (max 0 (int64ToInt post.authenticatedStarCount + stepOf on))
                }

        Save ->
            { post | currentUserSavedAt = at }


withMarkHere : Mark -> Bool -> OtherServerStars -> OtherServerStars
withMarkHere mark on stars =
    case mark of
        Star ->
            if stars.starred == on then
                stars

            else
                { stars | starred = on, count = max 0 (stars.count + stepOf on) }

        Save ->
            { stars | saved = on }


stepOf : Bool -> Int
stepOf on =
    if on then
        1

    else
        -1



-- OTHER SERVERS' STARS


{-| What a page sends whenever it shows posts, so that the other switched-on servers' stars on them are asked for (see
`starsView`): every one it is showing, each with the host it was read from. `Nothing` when all of them are known already, so a page
can call this after every update.
-}
postsShownMsg : List ( String, Post ) -> Model -> Maybe Msg
postsShownMsg posts model =
    case List.filter (\( host, post ) -> not (String.isEmpty post.id) && not (Dict.member (PostId.forPost host post) model.shownPosts)) posts of
        [] ->
            Nothing

        new ->
            Just (PostsShown new)


{-| The panel's own posts are shown posts too.
-}
noteOwnPostsShown : ( Model, Cmd Msg, Maybe AccountsPanel.Msg ) -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
noteOwnPostsShown ( model, cmd, accountsPanelMsg ) =
    let
        fetched : List ( String, Post )
        fetched =
            Dict.values model.posts
                |> List.filterMap
                    (\status ->
                        case status of
                            PostFetchLoaded host post ->
                                Just ( host, post )

                            _ ->
                                Nothing
                    )

        inLists : List ( String, Post )
        inLists =
            Dict.values model.serverStars |> List.concatMap everyListed |> List.map (\listed -> ( listed.host, listed.post ))
    in
    case postsShownMsg (fetched ++ inLists) model of
        Just (PostsShown posts) ->
            ( { model | shownPosts = List.foldl (\( host, post ) -> Dict.insert (PostId.forPost host post) ()) model.shownPosts posts }, cmd, accountsPanelMsg )
                |> scheduleOtherServers

        _ ->
            ( model, cmd, accountsPanelMsg )


scheduleOtherServers : ( Model, Cmd Msg, Maybe AccountsPanel.Msg ) -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
scheduleOtherServers ( model, cmd, accountsPanelMsg ) =
    if model.otherServersScheduled then
        ( model, cmd, accountsPanelMsg )

    else
        ( { model | otherServersScheduled = True }
        , Cmd.batch [ cmd, Process.sleep 150 |> Task.perform (\_ -> FetchOtherServers) ]
        , accountsPanelMsg
        )


{-| Asks every reachable server for its stars on each shown post it hasn't been asked about -- except its own, which carry them (its own media doesn't).
At most 200 posts to a request (a server refuses more than 500).
-}
fetchOtherServers : AccountsPanel.Model -> Model -> ( Model, Cmd Msg )
fetchOtherServers accountsPanelModel model =
    let
        current : Model
        current =
            keepCurrentServers accountsPanelModel model

        step : String -> OtherServer -> ( Dict String OtherServer, List (Cmd Msg) ) -> ( Dict String OtherServer, List (Cmd Msg) )
        step host server ( servers, cmds ) =
            let
                missing : List String
                missing =
                    Dict.keys current.shownPosts
                        |> List.filter (\id -> (MediaId.isMedia id || PostId.isOnOtherServer host id) && not (Set.member id server.asked))
            in
            ( Dict.insert host { server | asked = List.foldl Set.insert server.asked missing } servers
            , List.map (askOtherServer accountsPanelModel host server.account) (chunksOf 200 missing) ++ cmds
            )

        ( asked, fetches ) =
            Dict.foldl step ( Dict.empty, [] ) current.otherServers
    in
    ( { current | otherServers = asked }, Cmd.batch fetches )


askOtherServer : AccountsPanel.Model -> String -> String -> List String -> Cmd Msg
askOtherServer accountsPanelModel host account ids =
    getFederatedStars accountsPanelModel host { postIds = ids, page = 0 }
        |> Task.attempt (Result.mapError grpcFailure >> GotOtherServerStars host account ids)


{-| `GetFederatedStars` for the posts among the request's IDs and `GetMediaStars` for the media items, answered as one.
-}
getFederatedStars : AccountsPanel.Model -> String -> GetFederatedStarsRequest -> Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, GetFederatedStarsResponse )
getFederatedStars accountsPanelModel host request =
    AccountsPanel.performWithOptionalAccountServer accountsPanelModel
        ( RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host |> Maybe.map .userId, host )
        (\server token ->
            let
                send : Grpc.RpcRequest rpcRequest response -> Task.Task Grpc.Error response
                send rpcRequest =
                    rpcRequest
                        |> Grpc.setHost (RellmServers.rellmServerUrl server)
                        |> RellmServers.withAccessToken token
                        |> Grpc.toTask

                ( mediaIds, postIds ) =
                    List.partition MediaId.isMedia request.postIds

                forPosts : Task.Task Grpc.Error GetFederatedStarsResponse
                forPosts =
                    if List.isEmpty postIds then
                        Task.succeed { stars = [], starredBy = [], hasNextPage = False }

                    else
                        send (Grpc.new Rellm.getFederatedStars { request | postIds = postIds })

                forMedia : Task.Task Grpc.Error GetFederatedStarsResponse
                forMedia =
                    if List.isEmpty mediaIds then
                        Task.succeed { stars = [], starredBy = [], hasNextPage = False }

                    else
                        send (Grpc.new Rellm.getMediaStars { mediaIds = List.map (MediaId.mediaIdOn host) mediaIds, page = request.page })
                            |> Task.map (\response -> { stars = List.map (fromMediaStars host) response.stars, starredBy = response.starredBy, hasNextPage = response.hasNextPage })
            in
            -- Only a request for a single ID is told who starred it, so only one of the two can say so.
            Task.map2 (\posts media -> { stars = posts.stars ++ media.stars, starredBy = posts.starredBy ++ media.starredBy, hasNextPage = posts.hasNextPage || media.hasNextPage }) forPosts forMedia
        )


{-| Who `host` is asked about stars as: a user ID, `""` for nobody.
-}
starsAccount : AccountsPanel.Model -> String -> String
starsAccount accountsPanelModel host =
    RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host |> Maybe.map .userId |> Maybe.withDefault ""


{-| Drops what servers that were switched off said, and what was said to another account; adds newly switched-on ones, with nothing
asked of them yet.
-}
keepCurrentServers : AccountsPanel.Model -> Model -> Model
keepCurrentServers accountsPanelModel model =
    let
        entry : String -> ( String, OtherServer )
        entry host =
            let
                account : String
                account =
                    starsAccount accountsPanelModel host

                blank : OtherServer
                blank =
                    { account = account, asked = Set.empty, stars = Dict.empty }
            in
            ( host
            , case Dict.get host model.otherServers of
                Just server ->
                    if server.account == account then
                        server

                    else
                        blank

                Nothing ->
                    blank
            )
    in
    { model | otherServers = reachableServers accountsPanelModel model |> List.map entry |> Dict.fromList }


updateOtherServer : String -> String -> (OtherServer -> OtherServer) -> Model -> Model
updateOtherServer host account change model =
    { model
        | otherServers =
            Dict.update host
                (Maybe.map
                    (\server ->
                        if server.account == account then
                            change server

                        else
                            server
                    )
                )
                model.otherServers
    }


otherServerStars : FederatedPostStars -> OtherServerStars
otherServerStars stars =
    { count = int64ToInt stars.starCount + int64ToInt stars.unauthenticatedStarCount
    , starred = stars.currentUserStarredAt /= Nothing
    , saved = stars.currentUserSavedAt /= Nothing
    }


chunksOf : Int -> List a -> List (List a)
chunksOf size list =
    if List.isEmpty list then
        []

    else
        List.take size list :: chunksOf size (List.drop size list)



-- WHO STARRED A POST


{-| Reads the first page of every open list from each reachable server that hasn't been asked for it.
-}
fetchMissingStarredBy : AccountsPanel.Model -> Model -> ( Model, Cmd Msg )
fetchMissingStarredBy accountsPanelModel model =
    let
        servers : List String
        servers =
            reachableServers accountsPanelModel model

        step : String -> Dict String StarredByServer -> ( Dict String (Dict String StarredByServer), List (Cmd Msg) ) -> ( Dict String (Dict String StarredByServer), List (Cmd Msg) )
        step id lists ( all, cmds ) =
            let
                missing : List String
                missing =
                    List.filter (\host -> not (Dict.member host lists)) servers
            in
            ( Dict.insert id (List.foldl (\host -> Dict.insert host (unread host)) lists missing) all
            , List.map (\host -> fetchStarredBy accountsPanelModel id host (unread host)) missing ++ cmds
            )

        unread : String -> StarredByServer
        unread host =
            { account = starsAccount accountsPanelModel host, people = [], pages = 0, more = False, loading = True, failed = False }

        ( starredBy, fetches ) =
            Dict.foldl step ( Dict.empty, [] ) model.starredBy
    in
    ( { model | starredBy = starredBy }, Cmd.batch fetches )


fetchStarredBy : AccountsPanel.Model -> String -> String -> StarredByServer -> Cmd Msg
fetchStarredBy accountsPanelModel id host { account, pages } =
    getFederatedStars accountsPanelModel host { postIds = [ id ], page = pages }
        |> Task.attempt (Result.mapError grpcFailure >> GotStarredBy id host account pages)


{-| "Starred by…" on a post's own page: the people on each switched-on Rellm server who starred it, as far as the viewer may see
their profiles. Nothing at all while no account has starred it.
-}
starredByView : AccountsPanel.Model -> Model -> String -> Post -> Html Msg
starredByView accountsPanelModel model host post =
    let
        id : String
        id =
            PostId.forPost host post

        accountStars : Int
        accountStars =
            int64ToInt (freshestPost host post model).authenticatedStarCount + otherServersStarCount host post model

        open : Maybe (Dict String StarredByServer)
        open =
            Dict.get id model.starredBy

        serverView : ( String, StarredByServer ) -> Html Msg
        serverView ( server, list ) =
            let
                person : Author -> Html Msg
                person author =
                    Authors.link accountsPanelModel.mainFrontendHost
                        server
                        (RellmServers.rellmServerForHost accountsPanelModel.servers server)
                        (RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts server)
                        (Just author)
            in
            div [ class "starred-by-server" ]
                (div [ classes [ "starred-by-server-name", hostnameToCSSClass server, "text-color-primary-anchor" ] ] [ text server ]
                    :: List.map person list.people
                    ++ (if list.loading then
                            [ span [ class "starred-by-note" ] [ text "Loading…" ] ]

                        else if list.failed then
                            [ button [ class "starred-by-more", onClick (MoreStarredBy id server) ] [ text "Couldn't load. Try Again" ] ]

                        else if list.more then
                            [ button [ class "starred-by-more", onClick (MoreStarredBy id server) ] [ text "More" ] ]

                        else
                            []
                       )
                )
    in
    if accountStars == 0 && open == Nothing then
        text ""

    else
        let
            isWorthShowing : ( String, StarredByServer ) -> Bool
            isWorthShowing ( server, list ) =
                List.member server (reachableServers accountsPanelModel model) && (list.loading || list.failed || not (List.isEmpty list.people))
        in
        div [ class "starred-by" ]
            [ button
                [ class "starred-by-toggle"
                , onClick (ToggleStarredBy host post)
                , attribute "aria-expanded"
                    (if open == Nothing then
                        "false"

                     else
                        "true"
                    )
                ]
                [ text "Starred by "
                , span [ classes [ "expandable-section-arrow", openClosedClass (open /= Nothing) ] ] [ text "▼" ]
                ]
            , case open |> Maybe.map (Dict.toList >> List.filter isWorthShowing) of
                Nothing ->
                    text ""

                Just [] ->
                    span [ class "starred-by-note" ] [ text "Nobody whose profile you can see." ]

                Just shown ->
                    div [ class "starred-by-list" ] (List.map serverView shown)
            ]



-- THE ACCOUNTS' OWN LISTS (Rellm stars and saves / Mastodon favourites and bookmarks / Bluesky likes and saved posts)


{-| The host a `ServerAccount`'s own server-side stars are filed under in `serverStars`.
-}
serverHostOf : ServerAccount -> String
serverHostOf account =
    case account of
        MastodonServerAccount a ->
            "mastodon:" ++ a.instanceHost

        BlueskyServerAccount _ ->
            "bluesky:"


serverAccountKey : ServerAccount -> String
serverAccountKey account =
    case account of
        MastodonServerAccount a ->
            a.instanceHost ++ "/" ++ a.username

        BlueskyServerAccount a ->
            a.handle


{-| What `serverStars` files the list of one kind under for an account on `host`; the same string is its section's key in the panel.
-}
listKey : Mark -> String -> String
listKey mark host =
    case mark of
        Star ->
            host

        Save ->
            "saved|" ++ host


parseListKey : String -> ( Mark, String )
parseListKey key =
    if String.startsWith "saved|" key then
        ( Save, String.dropLeft 6 key )

    else
        ( Star, key )


{-| Which of a row's collapse animations `tab` uses: a post can be on two tabs, with only one of its sections collapsed.
-}
collapseKey : StarredTab -> String -> String
collapseKey tab key =
    if tab == SavedTab then
        "saved|" ++ key

    else
        key


type ListSource
    = FromRellm RellmAccount
    | FromNetwork ServerAccount


listSourceKey : ListSource -> String
listSourceKey source =
    case source of
        FromRellm account ->
            RellmAccounts.rellmAccountId account

        FromNetwork account ->
            serverAccountKey account


{-| Every list there is an account to fetch as, by `listKey`: each account's stars and its saves.
-}
listSources : AccountsPanel.Model -> Model -> List ( String, ListSource )
listSources accountsPanelModel model =
    let
        networkHosts : List String
        networkHosts =
            (accountsPanelModel.mastodonAccounts |> List.map (\a -> "mastodon:" ++ a.instanceHost))
                ++ [ "bluesky:" ]
                |> List.foldl
                    (\host acc ->
                        if List.member host acc then
                            acc

                        else
                            acc ++ [ host ]
                    )
                    []

        sources : List ( String, ListSource )
        sources =
            List.map (\account -> ( account.server, FromRellm account )) (usableRellmAccounts accountsPanelModel model)
                ++ (networkHosts
                        |> List.filterMap (\host -> serverAccountFor accountsPanelModel host |> Maybe.map (\account -> ( serverHostOf account, FromNetwork account )))
                        -- An instance whose account has to be reconnected is answered with another instance's.
                        |> Dict.fromList
                        |> Dict.toList
                   )
    in
    List.concatMap (\( host, source ) -> [ ( listKey Star host, source ), ( listKey Save host, source ) ]) sources


{-| Drops cached lists of accounts that are no longer usable (or changed), and fetches whichever are missing -- idempotent, so
`kickOffFetches`/`Shared.update` can call it freely. A `ServerStarsFailed` entry stays put (it's
only cleared by opening the panel, see `ToggleStarredPanel`) so a persistently failing fetch isn't
retried on every account message. Also asks newly switched-on servers for their stars on what is being shown
(`fetchOtherServers`), and drops switched-off ones'.
-}
refreshServerStars : AccountsPanel.Model -> Model -> ( Model, Cmd Msg )
refreshServerStars accountsPanelModel model =
    let
        sources : List ( String, ListSource )
        sources =
            listSources accountsPanelModel model

        stillValid : String -> ServerStars -> Bool
        stillValid key stars =
            List.any (\( sourceKey, source ) -> sourceKey == key && listSourceKey source == stars.account) sources

        kept : Dict String ServerStars
        kept =
            Dict.filter stillValid model.serverStars

        missing : List ( String, ListSource )
        missing =
            List.filter (\( key, _ ) -> not (Dict.member key kept)) sources

        current : Model
        current =
            keepCurrentServers accountsPanelModel
                { model
                    | serverStars =
                        List.foldl
                            (\( key, source ) -> Dict.insert key { account = listSourceKey source, status = ServerStarsFetching, more = False, olderMedia = [] })
                            kept
                            missing
                }

        accountsOf : Model -> List ( String, String )
        accountsOf m =
            Dict.toList m.otherServers |> List.map (Tuple.mapSecond .account)

        ( asked, otherServersCmd ) =
            -- This runs on every message of the Accounts panel, nearly none of which change this.
            if accountsOf current == accountsOf model then
                ( current, Cmd.none )

            else
                let
                    ( fetching, starsCmd ) =
                        fetchOtherServers accountsPanelModel current

                    -- An open list is read again as whoever is asking now.
                    changed : List String
                    changed =
                        List.filter (\pair -> not (List.member pair (accountsOf model))) (accountsOf current) |> List.map Tuple.first

                    ( listing, starredByCmd ) =
                        fetchMissingStarredBy accountsPanelModel
                            { fetching | starredBy = Dict.map (\_ lists -> List.foldl Dict.remove lists changed) fetching.starredBy }
                in
                ( listing, Cmd.batch [ starsCmd, starredByCmd ] )
    in
    ( asked
    , Cmd.batch (otherServersCmd :: List.map (\( key, source ) -> fetchList accountsPanelModel key source) missing)
    )


fetchList : AccountsPanel.Model -> String -> ListSource -> Cmd Msg
fetchList accountsPanelModel key source =
    let
        ( mark, host ) =
            parseListKey key

        attemptNetwork : Task.Task Http.Error ( Maybe AccountsPanel.Msg, ( List Post, Bool ) ) -> Cmd Msg
        attemptNetwork =
            Task.map (\( accountsPanelMsg, ( posts, more ) ) -> ( accountsPanelMsg, { posts = List.map (listedFrom host) posts, more = more, olderMedia = [] } ))
                >> Task.mapError httpFailure
                >> Task.attempt (GotServerStars key (listSourceKey source))
    in
    case source of
        FromNetwork (MastodonServerAccount a) ->
            MastodonAccounts.performWithMastodonAccount a
                (\token ->
                    case mark of
                        Star ->
                            Mastodon.fetchFavourites a.instanceHost token

                        Save ->
                            Mastodon.fetchBookmarks a.instanceHost token
                )
                |> Task.map (Tuple.mapFirst (rotatedMastodon a))
                |> attemptNetwork

        FromNetwork (BlueskyServerAccount a) ->
            BlueskyAccounts.performWithBlueskyAccount a
                (\auth ->
                    case mark of
                        Star ->
                            Bluesky.fetchLikes auth a.handle

                        Save ->
                            Bluesky.fetchBookmarks auth
                )
                |> Task.map (Tuple.mapFirst (rotatedBluesky a))
                |> attemptNetwork

        FromRellm account ->
            Task.map2
                (\( postsMsg, ( posts, morePosts ) ) ( mediaMsg, ( media, moreMedia ) ) ->
                    ( if mediaMsg == Nothing then
                        postsMsg

                      else
                        mediaMsg
                    , mergeMarked account.server ( posts, morePosts ) ( media, moreMedia )
                    )
                )
                (fetchMarked accountsPanelModel account (markedPostsPage mark) 0 [])
                (fetchMarked accountsPanelModel account (markedMediaPage mark) 0 [])
                |> Task.mapError grpcFailure
                |> Task.attempt (GotServerStars key (listSourceKey source))


type alias SendRpc request response =
    Grpc.RpcRequest request response -> Task.Task Grpc.Error response


markedPostsPage : Mark -> Int -> RellmServer -> Maybe String -> Task.Task Grpc.Error ( List MarkedPost, Bool )
markedPostsPage mark page server token =
    case mark of
        Star ->
            sendAs server token (Grpc.new Rellm.getStarredPosts { page = page }) |> Task.map (\response -> ( response.posts, response.hasNextPage ))

        Save ->
            sendAs server token (Grpc.new Rellm.getSavedPosts { page = page }) |> Task.map (\response -> ( response.posts, response.hasNextPage ))


markedMediaPage : Mark -> Int -> RellmServer -> Maybe String -> Task.Task Grpc.Error ( List MarkedMedia, Bool )
markedMediaPage mark page server token =
    case mark of
        Star ->
            sendAs server token (Grpc.new Rellm.getStarredMedia { page = page }) |> Task.map (\response -> ( response.media, response.hasNextPage ))

        Save ->
            sendAs server token (Grpc.new Rellm.getSavedMedia { page = page }) |> Task.map (\response -> ( response.media, response.hasNextPage ))


sendAs : RellmServer -> Maybe String -> SendRpc request response
sendAs server token request =
    request
        |> Grpc.setHost (RellmServers.rellmServerUrl server)
        |> RellmServers.withAccessToken token
        |> Grpc.toTask


{-| Everything the account starred or saved of one kind, page by page up to `maxServerStars`, and whether there is more.
-}
fetchMarked : AccountsPanel.Model -> RellmAccount -> (Int -> RellmServer -> Maybe String -> Task.Task Grpc.Error ( List item, Bool )) -> Int -> List item -> Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, ( List item, Bool ) )
fetchMarked accountsPanelModel account fetchPage page collected =
    AccountsPanel.performWithOptionalAccountServer accountsPanelModel ( Just account.userId, account.server ) (fetchPage page)
        |> Task.andThen
            (\( accountsPanelMsg, ( items, more ) ) ->
                let
                    all : List item
                    all =
                        collected ++ items
                in
                if more && List.length all < maxServerStars then
                    fetchMarked accountsPanelModel account fetchPage (page + 1) all
                        |> Task.map
                            (Tuple.mapFirst
                                (\later ->
                                    if later == Nothing then
                                        accountsPanelMsg

                                    else
                                        later
                                )
                            )

                else
                    Task.succeed ( accountsPanelMsg, ( all, more ) )
            )


{-| Posts and media in one list, most recently starred (or saved) first. If one kind has more than was read, what the other has from before
the last item read is left out: it would stand where the unread ones belong. (Media that is comes apart, see `ServerStars.olderMedia`.)
-}
mergeMarked : String -> ( List MarkedPost, Bool ) -> ( List MarkedMedia, Bool ) -> ListRead
mergeMarked server ( posts, morePosts ) ( media, moreMedia ) =
    let
        millis : Maybe Timestamp -> Int
        millis =
            Maybe.map (timestampToPosix >> Time.posixToMillis) >> Maybe.withDefault 0

        readTo : Bool -> List { item | markedAt : Maybe Timestamp } -> Int
        readTo more items =
            if more then
                items |> List.map (.markedAt >> millis) |> List.minimum |> Maybe.withDefault 0

            else
                0

        from : Int
        from =
            max (readTo morePosts posts) (readTo moreMedia media)

        ( recentMedia, olderMedia ) =
            media
                |> List.map (\marked -> ( millis marked.markedAt, listedFromMarkedMedia server marked ))
                |> List.partition (\( at, _ ) -> at >= from)

        recentPosts : List ( Int, Maybe Listed )
        recentPosts =
            posts
                |> List.map (\marked -> ( millis marked.markedAt, listedFromMarked server marked ))
                |> List.filter (\( at, _ ) -> at >= from)
    in
    { posts = recentPosts ++ recentMedia |> List.sortBy (Tuple.first >> negate) |> List.filterMap Tuple.second
    , more = morePosts || moreMedia
    , olderMedia = List.filterMap Tuple.second olderMedia
    }


{-| A server's `MarkedPost`: its own posts come whole (or not at all, once the viewer can't see them any more: the ID is then
fetched, and shown as failed, so that it can be taken off the list), other servers' as just their federated ID.
-}
listedFromMarked : String -> MarkedPost -> Maybe Listed
listedFromMarked server marked =
    case marked.post of
        Just post ->
            Just (listedFrom server post)

        Nothing ->
            let
                federatedId : String
                federatedId =
                    if String.contains "@" marked.postId then
                        marked.postId

                    else
                        marked.postId ++ "@" ++ server
            in
            PostId.hostAndId federatedId
                |> Maybe.map (\( host, id ) -> { host = canonicalHost host, id = federatedId, post = { defaultPost | id = id }, loaded = False })


{-| `listedFromMarked` for media.
-}
listedFromMarkedMedia : String -> MarkedMedia -> Maybe Listed
listedFromMarkedMedia server marked =
    case marked.media of
        Just media ->
            Just (listedFrom server (MediaId.asPost media))

        Nothing ->
            let
                federatedId : String
                federatedId =
                    MediaId.named server marked.mediaId
            in
            PostId.hostAndId federatedId
                |> Maybe.map (\( host, id ) -> { host = host, id = federatedId, post = { defaultPost | id = id }, loaded = False })


{-| The like record URI remembered for `postId` as the Bluesky account `accountKey` (`serverAccountKey`) --
never another account's: a like record belongs to whoever made it, and handing one account's URI to
another's `setLike` would make it think there is nothing left to like.
-}
knownLike : String -> String -> Model -> Maybe String
knownLike accountKey postId model =
    Dict.get (likeRecordKey accountKey postId) model.likeRecords


{-| Remembers (or, once deleted, forgets) the like record a Bluesky like/unlike just changed -- see `knownLike`.
-}
noteLikeChange : String -> String -> Bluesky.LikeChange -> Model -> Model
noteLikeChange accountKey postId change model =
    { model
        | likeRecords =
            case change of
                Bluesky.Created likeUri ->
                    Dict.insert (likeRecordKey accountKey postId) likeUri model.likeRecords

                Bluesky.Deleted ->
                    Dict.remove (likeRecordKey accountKey postId) model.likeRecords

                Bluesky.NothingToDo ->
                    model.likeRecords
    }


likeRecordKey : String -> String -> String
likeRecordKey accountKey postId =
    accountKey ++ "|" ++ postId


{-| Favourites (`starring`) or unfavourites `post` on the service. A failure comes back as
`ServerStarFailed` (with a reason to show), and a 401/403 from Mastodon (a token connected before
`write:favourites` was requested -- see `public/index.html`) also flags the account `needsReauth` so it
shows its "Reconnect" affordance.

A Mastodon status id only means something to the instance that served it, so one viewed through another
instance is first looked up there for its ActivityPub `uri` (`Mastodon.fetchStatusUri`; the post's own
`link` if that fails), which the account's instance then resolves to its own copy
(`Mastodon.resolveStatusId`).
-}
pushServerStar : String -> ServerAccount -> Bool -> Int -> Maybe String -> Post -> Cmd Msg
pushServerStar host account starring countChange rememberedLike post =
    case account of
        MastodonServerAccount a ->
            MastodonAccounts.performWithMastodonAccount a
                (\token -> statusIdOn a host post token |> Task.andThen (Mastodon.setFavourite starring a.instanceHost token))
                |> Task.map (\( refreshed, () ) -> rotatedMastodon a refreshed)
                |> Task.attempt
                    (\result ->
                        case result of
                            Ok maybeAccountsPanelMsg ->
                                GotServerStarPushed maybeAccountsPanelMsg

                            Err err ->
                                ServerStarFailed host
                                    ("mastodon:" ++ a.instanceHost)
                                    starring
                                    countChange
                                    post
                                    (pushFailureText ((if starring then "favourite" else "unfavourite") ++ " on " ++ a.instanceHost) err)
                                    (if MastodonAccounts.isReauthError err then
                                        Just (AccountsPanel.MarkMastodonAccountNeedsReauth a.instanceHost a.accessToken)

                                     else
                                        Nothing
                                    )
                    )

        BlueskyServerAccount a ->
            BlueskyAccounts.performWithBlueskyAccount a (\token -> Bluesky.setLike starring a.handle token rememberedLike post.id)
                |> Task.map (\( refreshed, change ) -> ( rotatedBluesky a refreshed, change ))
                |> Task.attempt
                    (\result ->
                        case result of
                            Ok ( maybeAccountsPanelMsg, Bluesky.NothingToDo ) ->
                                if starring then
                                    -- Already liked: nothing to undo or hold.
                                    GotServerStarPushed maybeAccountsPanelMsg

                                else
                                    -- No like record to delete could be found (not even one remembered from this
                                    -- session): the like is still on Bluesky, so say so rather than pretend, and
                                    -- don't hold the post out of the list.
                                    ServerStarFailed host
                                        "bluesky:"
                                        False
                                        countChange
                                        post
                                        "Couldn't unlike on Bluesky: it hasn't finished registering that like yet -- try again in a moment."
                                        maybeAccountsPanelMsg

                            Ok ( maybeAccountsPanelMsg, change ) ->
                                GotLikeChange (serverAccountKey account) post.id change maybeAccountsPanelMsg

                            Err err ->
                                ServerStarFailed host
                                    "bluesky:"
                                    starring
                                    countChange
                                    post
                                    (pushFailureText ((if starring then "like" else "unlike") ++ " on Bluesky") err)
                                    Nothing
                    )


{-| `post`'s ID on `account`'s own instance, looking it up there if it was read through another (`host`).
-}
statusIdOn : MastodonAccounts.MastodonAccount -> String -> Post -> String -> Task.Task Http.Error String
statusIdOn account host post token =
    let
        -- What identifies the post across instances: its `uri` from its origin instance, else its link.
        fromLink : Http.Error -> Task.Task Http.Error String
        fromLink err =
            case post.link of
                Just url ->
                    Task.succeed url

                Nothing ->
                    Task.fail err
    in
    if host == "mastodon:" ++ account.instanceHost then
        Task.succeed post.id

    else if String.startsWith "mastodon:" host then
        Mastodon.fetchStatusUri (String.dropLeft 9 host) post.id
            |> Task.onError fromLink
            |> Task.andThen (Mastodon.resolveStatusId account.instanceHost token)

    else
        fromLink (Http.BadStatus 404) |> Task.andThen (Mastodon.resolveStatusId account.instanceHost token)


{-| `post` with its star count one higher (`starring`) or one lower (never below zero) -- what a star or
unstar by the viewer does to the count the network reported, shown at once rather than waiting for a refetch
(which, for Bluesky, lags behind a like anyway). Mastodon and Bluesky have no endpoint that hands the new
count back from a like, so this is the optimistic value.
-}
withStarCountChange : Bool -> Post -> Post
withStarCountChange starring =
    withStarCountDelta
        (if starring then
            1

         else
            -1
        )


{-| `post` with its star count moved by `delta` (never below zero) -- `withStarCountChange`'s general form,
which is also how a failed push takes back exactly what its toggle applied.
-}
withStarCountDelta : Int -> Post -> Post
withStarCountDelta delta post =
    let
        unauthenticated : Int
        unauthenticated =
            int64ToInt post.unauthenticatedStarCount + delta
    in
    if unauthenticated >= 0 then
        { post | unauthenticatedStarCount = int64FromInt unauthenticated }

    else
        { post
            | unauthenticatedStarCount = int64FromInt 0
            , authenticatedStarCount = int64FromInt (max 0 (int64ToInt post.authenticatedStarCount + unauthenticated))
        }


{-| "Couldn't `action`: reason" for a failed favourite/like push.
-}
pushFailureText : String -> Http.Error -> String
pushFailureText action err =
    "Couldn't " ++ action ++ ": " ++ pushFailureReason err


pushFailureReason : Http.Error -> String
pushFailureReason err =
    case err of
        Http.BadStatus 401 ->
            "the account needs to be reconnected."

        Http.BadStatus 403 ->
            "the account needs to be reconnected."

        Http.BadStatus 404 ->
            "the post wasn't found."

        Http.BadStatus 429 ->
            "rate limited -- try again in a bit."

        Http.BadStatus code ->
            "the server returned an error (" ++ String.fromInt code ++ ")."

        Http.BadBody _ ->
            "the account's server couldn't find or fetch this post."

        Http.Timeout ->
            "the server took too long to respond."

        Http.NetworkError ->
            "network error."

        Http.BadUrl _ ->
            "bad address."


{-| The accounts' lists of one kind (by `listKey`) that have `post`.
-}
listsWith : Mark -> String -> Post -> Model -> List String
listsWith mark host post model =
    let
        wanted : Listed
        wanted =
            listedFrom host post
    in
    listsOf mark model
        |> List.filter
            (\( key, stars ) ->
                case Dict.get key model.pendingServerStars of
                    -- What was just done here says more than a list read before it.
                    Just pending ->
                        if pending.account /= stars.account then
                            List.any (samePost wanted) (everyListed stars)

                        else
                            List.any (samePost wanted) (pending.posts ++ everyListed stars) && not (List.any (samePost wanted) pending.removed)

                    Nothing ->
                        List.any (samePost wanted) (everyListed stars)
            )
        |> List.map Tuple.first


{-| Whether two listed posts are one and the same: by federated ID (which a Mastodon status keeps whichever instance it is read
through), or by public address where an ID couldn't be told from it.
-}
samePost : Listed -> Listed -> Bool
samePost a b =
    a.id == b.id || (a.post.link /= Nothing && a.post.link == b.post.link && Posts.isFederatedHost a.host && Posts.isFederatedHost b.host)


{-| Keeps a loaded list in step with a just-made change (no-op for a list that isn't loaded). A post it already has keeps its place.
-}
updateList : String -> Bool -> Listed -> Dict String ServerStars -> Dict String ServerStars
updateList key on listed =
    Dict.update key
        (Maybe.map
            (\stars ->
                case stars.status of
                    ServerStarsLoaded posts ->
                        { stars
                            | olderMedia =
                                if on && List.any (samePost listed) posts then
                                    stars.olderMedia

                                else
                                    List.filter (not << samePost listed) stars.olderMedia
                            , status =
                                ServerStarsLoaded
                                    (if not on then
                                        List.filter (not << samePost listed) posts

                                     else if List.any (samePost listed) posts then
                                        posts

                                     else
                                        listed :: posts
                                    )
                        }

                    _ ->
                        stars
            )
        )


{-| Whether there's anything to show in the panel at all: a star on this device or an account, or something saved.
-}
hasAnyStars : Model -> Bool
hasAnyStars model =
    not (Set.isEmpty model.starredPostIds) || List.any (not << List.isEmpty << listedPosts) (Dict.values model.serverStars)


{-| Posts starred in this browser (`starredPostIds`) -- the nav button's top-right count.
-}
browserStarCount : Model -> Int
browserStarCount model =
    Set.size model.starredPostIds


{-| One refetch of `host` finished: counts it down, dropping the entry at zero.
-}
finishRefresh : String -> Dict String Int -> Dict String Int
finishRefresh host =
    Dict.update host
        (\count ->
            case count of
                Just n ->
                    if n > 1 then
                        Just (n - 1)

                    else
                        Nothing

                Nothing ->
                    Nothing
        )


{-| Whether any server-side star list is being fetched (first load) or refetched -- the nav button's
bottom-right badge shows a spinner meanwhile.
-}
serverStarsLoading : Model -> Bool
serverStarsLoading model =
    not (Dict.isEmpty model.serverRefreshing)
        || (model.serverStars |> Dict.values |> List.any (\stars -> stars.status == ServerStarsFetching))



-- THE UNIFIED LIST


{-| One row of the panel's single FLIP list -- both tabs render from it (see `view`): a post, or
(Server tab only) an account's heading chip.
-}
type StarredItem
    = PostRowItem String
    | ChipRowItem String


itemKey : StarredItem -> String
itemKey item =
    case item of
        PostRowItem key ->
            key

        ChipRowItem host ->
            "chip:" ++ host


postItemKey : StarredItem -> Maybe String
postItemKey item =
    case item of
        PostRowItem key ->
            Just key

        ChipRowItem _ ->
            Nothing


{-| How many posts the Server (`Star`) or Saved (`Save`) tab lists: every account section's.
-}
listedCount : Mark -> Model -> Int
listedCount mark model =
    markGroups mark model |> List.map (Tuple.second >> List.length) |> List.sum


serverTabCount : Model -> Int
serverTabCount =
    listedCount Star


{-| Whether any account has more server-side stars than are loaded (see `ServerStars.more`) -- the tab and
the nav badge then say "40+", not "40", since the real total is unknown.
-}
serverTabHasMore : Model -> Bool
serverTabHasMore =
    listsHaveMore Star


listsHaveMore : Mark -> Model -> Bool
listsHaveMore mark model =
    listsOf mark model |> List.any (Tuple.second >> .more)


{-| "40", or "40+" when there are more than that.
-}
countText : Int -> Bool -> String
countText count more =
    String.fromInt count
        ++ (if more then
                "+"

            else
                ""
           )


{-| Every account's list of one kind, by `listKey`.
-}
listsOf : Mark -> Model -> List ( String, ServerStars )
listsOf mark model =
    model.serverStars |> Dict.toList |> List.filter (\( key, _ ) -> Tuple.first (parseListKey key) == mark)


listedPosts : ServerStars -> List Listed
listedPosts stars =
    case stars.status of
        ServerStarsLoaded posts ->
            posts

        _ ->
            []


{-| `listedPosts`, and what My Media alone shows.
-}
everyListed : ServerStars -> List Listed
everyListed stars =
    listedPosts stars ++ stars.olderMedia


{-| Every account's loaded, non-empty stars or saves, by `listKey` in its order. A post that two accounts have (someone starred it on
two servers) is listed once, under the first: one row can't be in two places.
-}
markGroups : Mark -> Model -> List ( String, List Listed )
markGroups mark model =
    listsOf mark model
        |> List.foldl
            (\( key, stars ) ( seen, groups ) ->
                let
                    fresh : List Listed
                    fresh =
                        listedPosts stars |> List.filter (\listed -> not (Set.member (listedKey listed) seen))
                in
                ( List.foldl (listedKey >> Set.insert) seen fresh
                , if List.isEmpty fresh then
                    groups

                  else
                    ( key, fresh ) :: groups
                )
            )
            ( Set.empty, [] )
        |> Tuple.second
        |> List.reverse


{-| The tabs there are to choose from. The Saved one is there as soon as some account can save, so that it can be found before
anything is in it.
-}
availableTabs : Model -> List StarredTab
availableTabs model =
    [ ( BrowserTab, not (Set.isEmpty model.starredPostIds) )
    , ( ServerTab, not (List.isEmpty (markGroups Star model)) )
    , ( SavedTab, not (List.isEmpty (listsOf Save model)) )
    ]
        |> List.filter Tuple.second
        |> List.map Tuple.first


{-| Which tab is actually showing: the user's pick while it is there, else the first that is.
-}
effectiveTab : Model -> StarredTab
effectiveTab model =
    let
        tabs : List StarredTab
        tabs =
            availableTabs model
    in
    if List.member model.activeTab tabs then
        model.activeTab

    else
        List.head tabs |> Maybe.withDefault BrowserTab


{-| What `tab` shows, in order: the browser tab is just `starOrder`; the other two are each account's
chip followed by its posts (a collapsed section's stay in place, rendered collapsed -- see
`effectiveFlipState`).
-}
tabItems : StarredTab -> Model -> List StarredItem
tabItems tab model =
    let
        grouped : Mark -> List StarredItem
        grouped mark =
            markGroups mark model
                |> List.concatMap (\( key, posts ) -> ChipRowItem key :: List.map (listedKey >> PostRowItem) posts)
    in
    case tab of
        BrowserTab ->
            List.map PostRowItem model.starOrder

        ServerTab ->
            grouped Star

        SavedTab ->
            grouped Save


{-| Every item in any tab, collapsed sections' posts included -- what has to stay mounted so it
can come back.
-}
allItems : Model -> List StarredItem
allItems model =
    List.concatMap (\tab -> tabItems tab model) [ BrowserTab, ServerTab, SavedTab ]


allItemKeys : Model -> List String
allItemKeys model =
    allItems model
        |> List.map itemKey
        |> List.foldl
            (\k acc ->
                if List.member k acc then
                    acc

                else
                    k :: acc
            )
            []
        |> List.reverse


{-| Render order for the one keyed list: whatever the showing tab shows, in its order, then
everything else (rendered instantly hidden -- see `view`). Each `Bool` is "shown".
-}
orderedItems : Model -> List ( StarredItem, Bool )
orderedItems model =
    let
        shownWithFlags : List ( StarredItem, Bool )
        shownWithFlags =
            case model.transition of
                Just transition ->
                    let
                        byKey : Dict String StarredItem
                        byKey =
                            allItems model |> List.map (\item -> ( itemKey item, item )) |> Dict.fromList
                    in
                    -- Incoming items stay hidden until `EnterTabItems` -- see `TabTransition`.
                    transition.order
                        |> List.filterMap
                            (\key ->
                                Dict.get key byKey
                                    |> Maybe.map (\item -> ( item, transition.enterStarted || not (List.member key transition.entering) ))
                            )

                Nothing ->
                    tabItems (effectiveTab model) model |> List.map (\item -> ( item, True ))

        shownKeys : Set String
        shownKeys =
            shownWithFlags |> List.map (Tuple.first >> itemKey) |> Set.fromList

        rest : List StarredItem
        rest =
            allItems model
                |> List.filter (\item -> not (Set.member (itemKey item) shownKeys))
                |> List.foldl
                    (\item ( seen, acc ) ->
                        if Set.member (itemKey item) seen then
                            ( seen, acc )

                        else
                            ( Set.insert (itemKey item) seen, item :: acc )
                    )
                    ( Set.empty, [] )
                |> Tuple.second
                |> List.reverse
    in
    shownWithFlags ++ List.map (\item -> ( item, False )) rest


applyViewChange : ViewChange -> Model -> Model
applyViewChange change model =
    case change of
        SwitchTab tab ->
            { model | activeTab = tab }


{-| Starts a tab switch as a FLIP: measure where every post that'll still be
shown afterwards is now; `GotMeasuredGroupRects` then applies `change`, waits a frame, and measures
again so each of those posts slides from its old spot to its new one -- the same round trip
`OrganizeStarred` does. Posts that stop being shown first collapse in place (`AwaitingTabLeave`), since
animating their collapse while also moving them in the DOM gets cancelled by the browser -- see
`UI.Flip.remove`'s doc.
-}
beginViewChange : ViewChange -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
beginViewChange change model =
    let
        leavingKeys : List String
        leavingKeys =
            tabChangeKeys model (applyViewChange change model)
    in
    if List.isEmpty leavingKeys then
        ( { model | groupMeasurementPhase = AwaitingOldViewRects change }
        , UI.Flip.measureElementsCmd measureOwner starEntryDomId (sharedPostKeys change model)
        , Nothing
        )

    else
        -- The outgoing items collapse where they are while the incoming ones expand -- both at once;
        -- the reorder slide for the posts both tabs share waits until they're done. See `TabTransition`.
        let
            switched : Model
            switched =
                applyViewChange change model

            keysOf : Model -> List String
            keysOf m =
                tabItems (effectiveTab m) m |> List.map itemKey

            enteringKeys : List String
            enteringKeys =
                tabChangeKeys switched model

            -- Everything outgoing stays put, in its old order; each incoming item goes right after
            -- whichever item precedes it in the new tab (or at the very front), i.e. close to where
            -- it'll finally sit.
            order : List String
            order =
                List.foldl
                    (\key ( acc, previous ) ->
                        if List.member key acc then
                            ( acc, Just key )

                        else
                            ( insertAfter previous key acc, Just key )
                    )
                    ( keysOf model, Nothing )
                    (keysOf switched)
                    |> Tuple.first
        in
        ( { switched
            | groupMeasurementPhase = AwaitingTabLeave change
            , transition =
                Just
                    { from = effectiveTab model
                    , leaving = Set.fromList leavingKeys
                    , entering = enteringKeys
                    , order = order
                    , enterStarted = False
                    }
          }
        , Cmd.batch
            [ Task.attempt (\_ -> EnterTabItems change) Dom.getViewport
            , Process.sleep (UI.Flip.flipDurationMs + 60) |> Task.perform (\_ -> TabLeaveFinished change)
            ]
        , Nothing
        )


{-| Starts the collapse-in-place of every one of `keys` (`UI.Flip.remove`; an already-removing one is
left alone).
-}
collapseKeys : List String -> Dict String (UI.Flip.State Msg) -> Dict String (UI.Flip.State Msg)
collapseKeys keys animations =
    List.foldl
        (\key acc ->
            case Dict.get key acc of
                Just state ->
                    if state.removing then
                        acc

                    else
                        Dict.insert key (UI.Flip.remove NoOp state) acc

                Nothing ->
                    acc
        )
        animations
        keys


{-| `key` inserted right after `previous` in `keys` (at the front if `previous` is `Nothing` or absent).
-}
insertAfter : Maybe String -> String -> List String -> List String
insertAfter previous key keys =
    case previous |> Maybe.andThen (\p -> indexOf p keys) of
        Just i ->
            List.take (i + 1) keys ++ key :: List.drop (i + 1) keys

        Nothing ->
            key :: keys


indexOf : String -> List String -> Maybe Int
indexOf target keys =
    keys
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, key ) -> key == target)
        |> List.head
        |> Maybe.map Tuple.first


{-| Keys of the items `before` shows that `after` doesn't.
-}
tabChangeKeys : Model -> Model -> List String
tabChangeKeys before after =
    let
        keysOf : Model -> List String
        keysOf m =
            tabItems (effectiveTab m) m |> List.map itemKey
    in
    List.filter (\key -> not (List.member key (keysOf after))) (keysOf before)


{-| Posts shown both before and after `change` -- the ones that slide.
-}
sharedPostKeys : ViewChange -> Model -> List String
sharedPostKeys change model =
    let
        shownPostKeys : Model -> List String
        shownPostKeys m =
            tabItems (effectiveTab m) m |> List.filterMap postItemKey

        afterKeys : List String
        afterKeys =
            shownPostKeys (applyViewChange change model)
    in
    List.filter (\key -> List.member key afterKeys) (shownPostKeys model)


{-| Gives every item `after` shows that `before` didn't a fresh `UI.Flip.enter`, so it fades/expands in
once it's been moved into place (still collapsed, so the move doesn't cancel the transition). Posts in
a collapsed Server-tab section stay collapsed.
-}
enterNewlyShownItems : Model -> Model -> Model
enterNewlyShownItems before after =
    let
        collapsed : String -> Bool
        collapsed key =
            Dict.get (collapseKey (effectiveTab after) key) after.collapseAnimations |> Maybe.map .removing |> Maybe.withDefault False
    in
    { after
        | starAnimations =
            tabChangeKeys after before
                |> List.foldl
                    (\key acc ->
                        if collapsed key then
                            Dict.remove key acc

                        else
                            Dict.insert key UI.Flip.enter acc
                    )
                    after.starAnimations
    }


{-| The post `key` is showing as: its browser-side fetch if that's loaded, else a server-side list's
copy of it (a server-only star has no browser-side entry at all).
-}
postStatusFor : Model -> String -> Maybe PostFetchStatus
postStatusFor model key =
    case Dict.get key model.posts of
        Just (PostFetchLoaded host post) ->
            Just (PostFetchLoaded host post)

        other ->
            case
                Dict.values model.serverStars
                    |> List.concatMap everyListed
                    |> List.filter (\listed -> listed.loaded && listedKey listed == key)
                    |> List.head
            of
                Just listed ->
                    Just (PostFetchLoaded listed.host listed.post)

                Nothing ->
                    other



-- VIEW


{-| The Starred panel's content -- always rendered (even "closed"), same
as `UI.elm`'s Accounts/Admin panels, so opening/closing can be a plain CSS
transition. Returns `Html Msg` (this module's own `Msg`, mapped into
`Shared.Msg` by `UI.elm`'s `starredPostsMenu`) rather than `Html Shared.Msg`
directly -- unlike those other panels' view code, which lives in `UI.elm`
itself and so can reach `Shared.Msg` freely, this one can't (`Shared` imports
`Shared.StarredPanel`, so the reverse import would be a cycle).
-}
view : SharedTime.Model -> String -> AccountsPanel.Model -> Maybe String -> Maybe String -> Model -> MediaRenderer.Model -> Html Msg
view time browserName accountsPanelModel currentPostKey currentOccasionId model mediaRendererModel =
    let
        stateClass : String
        stateClass =
            openClosedClass model.showStarredPanel

        tab : StarredTab
        tab =
            effectiveTab model

        tabButton : StarredTab -> Html Msg
        tabButton candidate =
            case candidate of
                BrowserTab ->
                    starredTabButton tab candidate browserName (String.fromInt (browserStarCount model))

                ServerTab ->
                    starredTabButton tab candidate "Server" (countText (listedCount Star model) (listsHaveMore Star model))

                SavedTab ->
                    starredTabButton tab candidate "Saved" (countText (listedCount Save model) (listsHaveMore Save model))
    in
    div [ classes [ "starred-panel", "nav-panel", stateClass ] ]
        (div [ class "starred-panel-header" ]
            (text "Starred"
                :: (case availableTabs model of
                        (_ :: _ :: _) as tabs ->
                            [ div [ class "starred-panel-tabs" ] (List.map tabButton tabs) ]

                        _ ->
                            []
                   )
                -- Always mounted, toggling `hidden` (which animates it to nothing) rather than
                -- appearing/disappearing -- same as `EventsPage`'s filter button.
                ++ (let
                        shown : Bool
                        shown =
                            tab == BrowserTab && starredPanelHasBothGroups model
                    in
                    [ button
                        ([ classes
                            ("starred-panel-organize-button"
                                :: "background-color-nav"
                                :: (if shown then
                                        []

                                    else
                                        [ "hidden" ]
                                   )
                            )
                         , onClick OrganizeStarred
                         , title "Organize"
                         , attribute "aria-label" "Organize"
                         ]
                            ++ (if shown then
                                    []

                                else
                                    [ attribute "tabindex" "-1", attribute "aria-hidden" "true" ]
                               )
                        )
                        [ text "⇅" ]
                    ]
                   )
            )
            :: serverStarErrorView model.serverStarError
            :: (if not (List.isEmpty (tabItems tab model)) then
                    text ""

                else if tab == SavedTab then
                    div [ class "starred-panel-empty" ] [ text "Nothing saved yet." ]

                else
                    div [ class "starred-panel-empty" ] [ text "Nothing starred yet." ]
               )
            :: (if not (hasAnyStars model) then
                    []

                else
                    -- One FLIP list for every tab: every item of any tab stays mounted, the
                    -- showing tab's first (in its own order) and the rest instantly hidden, so
                    -- switching tabs is just a reorder + show/hide -- see `beginViewChange`.
                    [ Html.Keyed.node "div"
                        [ classes [ "starred-panel-list", "flip-animated-column" ] ]
                        (List.map
                            (\( item, shown ) -> renderStarredItem time accountsPanelModel currentPostKey currentOccasionId model mediaRendererModel (rowTab model tab item) shown item)
                            (orderedItems model)
                        )
                    ]
               )
            ++ UI.Drag.overlay DragMsg UI.Flip.Vertical model.drag
        )


{-| Why the last favourite/like push failed. Always mounted, toggling `hidden` (CSS fades and collapses it);
the text stays after it's hidden so it doesn't blank mid-fade.
-}
serverStarErrorView : { token : Int, text : String, visible : Bool } -> Html Msg
serverStarErrorView error =
    div
        ([ classes ("starred-panel-error" :: (if error.visible then [] else [ "hidden" ]))
         , attribute "role" "alert"
         ]
            ++ (if error.visible then
                    []

                else
                    [ attribute "aria-hidden" "true" ]
               )
        )
        [ text error.text
        , button
            [ class "starred-panel-error-dismiss"
            , onClick (ClearServerStarError error.token)
            , title "Dismiss"
            , attribute "tabindex"
                (if error.visible then
                    "0"

                 else
                    "-1"
                )
            ]
            [ text "✕" ]
        ]


{-| A tab's label and how many posts it lists. The nav button's two badges show these same two numbers
(`browserStarCount`, `serverTabCount`), so they always agree with the tabs.
-}
starredTabButton : StarredTab -> StarredTab -> String -> String -> Html Msg
starredTabButton activeTab tab label count =
    button
        [ classes
            ("starred-panel-tab"
                :: (if activeTab == tab then
                        [ "active" ]

                    else
                        []
                   )
            )
        , onClick (SetStarredTab tab)
        ]
        [ text label, span [ class "tab-count-badge" ] [ text count ] ]


{-| The tab whose row styling `item` renders with: an item still collapsing out during a `TabTransition`
keeps its old tab's look until it's gone, everything else uses the (already switched) showing tab.
-}
rowTab : Model -> StarredTab -> StarredItem -> StarredTab
rowTab model tab item =
    case model.transition of
        Just transition ->
            if Set.member (itemKey item) transition.leaving then
                transition.from

            else
                tab

        Nothing ->
            tab


{-| An instantly-collapsed, invisible `UI.Flip.State` -- how an item the showing tab doesn't show
renders (see `orderedItems`).
-}
hiddenFlipState : UI.Flip.State Msg
hiddenFlipState =
    { removing = True
    , entering = False
    , style = Animation.style [ Animation.opacity 0, Animation.scale 0.92 ]
    }


{-| The enter/leave state `key`'s row renders with: instantly hidden if the showing tab doesn't show it;
else its own (enter / unstar-fade) state while that's removing; else, on the Server and Saved tabs, its section's
collapse state (if it has one); else its own.
-}
effectiveFlipState : Model -> StarredTab -> Bool -> String -> UI.Flip.State Msg
effectiveFlipState model tab shown key =
    if not shown then
        hiddenFlipState

    else
        let
            own : UI.Flip.State Msg
            own =
                Dict.get key model.starAnimations |> Maybe.withDefault UI.Flip.restingState
        in
        if own.removing || own.entering || tab == BrowserTab then
            own

        else
            Dict.get (collapseKey tab key) model.collapseAnimations |> Maybe.withDefault own


{-| One row of the unified list, wrapped in `UI.Flip`'s enter/leave item (fading/scaling/collapsing
on star/unstar, or `hiddenFlipState` when the showing tab doesn't show it), same two-layer reasoning
as `UI.accountRowFlip` (that fade/collapse vs. `starredPostRow`'s own, independent slide).
-}
renderStarredItem : SharedTime.Model -> AccountsPanel.Model -> Maybe String -> Maybe String -> Model -> MediaRenderer.Model -> StarredTab -> Bool -> StarredItem -> ( String, Html Msg )
renderStarredItem time accountsPanelModel currentPostKey currentOccasionId model mediaRendererModel tab shown item =
    let
        key : String
        key =
            itemKey item

        flipState : UI.Flip.State Msg
        flipState =
            effectiveFlipState model tab shown key

        isMoving : Bool
        isMoving =
            Dict.get key model.moveAnimations |> Maybe.map .moving |> Maybe.withDefault False

        pointerEventsAttr : List (Html.Attribute Msg)
        pointerEventsAttr =
            if flipState.removing then
                [ style "pointer-events" "none" ]

            else
                []
    in
    ( key
    , div (UI.Flip.itemAttributes UI.Flip.Vertical flipState isMoving)
        [ div pointerEventsAttr
            [ case item of
                PostRowItem postKey ->
                    starredPostRow time accountsPanelModel currentPostKey currentOccasionId model mediaRendererModel tab postKey

                ChipRowItem host ->
                    serverChipView accountsPanelModel model host
            ]
        ]
    )


{-| An account's heading on the Server and Saved tabs: avatar + name + server/handle, styled with
`accounts_panel.css`' own `.account-row` classes so it reads like the Accounts panel's row (see
`UI.accountRow`/`UI.mastodonAccountRow`/`blueskyAccountRow`), plus the collapse chevron -- one static glyph rotated
by CSS (`.expandable-section-arrow`, as in `SettingsTab`'s collapsible sections). Clicking collapses
or expands that account's posts (`ToggleServerGroupCollapsed`).
-}
serverChipView : AccountsPanel.Model -> Model -> String -> Html Msg
serverChipView accountsPanelModel model key =
    let
        host : String
        host =
            Tuple.second (parseListKey key)

        colorHost : String
        colorHost =
            if Posts.isFederatedHost host then
                accountsPanelModel.mainFrontendHost

            else
                host

        collapsed : Bool
        collapsed =
            Set.member key model.collapsedServerGroups

        chip : ( Maybe String, String, String ) -> Html Msg
        chip ( avatarUrl, name, badge ) =
            div
                [ classes [ "starred-server-account-chip", "account-row", "federated-account-row", hostnameToCSSClass colorHost, "background-color-nav", "border-color-accent" ]
                , onClick (ToggleServerGroupCollapsed key)
                ]
                [ div [ class "account-row-main" ]
                    [ case avatarUrl of
                        Just url ->
                            img [ class "account-avatar", src url, alt name ] []

                        Nothing ->
                            div [ classes [ "placeholder", "account-avatar" ] ] [ text (RellmServers.initialLetter name) ]
                    , div [ class "account-row-label" ]
                        [ div [ class "account-row-username" ]
                            [ text
                                (if Posts.isFederatedHost host then
                                    "⇄ " ++ name

                                 else
                                    name
                                )
                            ]
                        , div [ classes [ "account-row-server-badge", hostnameToCSSClass colorHost, "background-color-primary" ] ] [ text badge ]
                        ]
                    , div [ class "starred-server-group-arrow" ]
                        [ span [ classes [ "expandable-section-arrow", openClosedClass (not collapsed) ] ] [ text "▼" ] ]
                    ]
                ]
    in
    case ( serverAccountFor accountsPanelModel host, RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host ) of
        ( Just (MastodonServerAccount a), _ ) ->
            chip ( Nothing, "@" ++ a.username, a.instanceHost )

        ( Just (BlueskyServerAccount a), _ ) ->
            chip ( a.avatarUrl, a.displayName |> Maybe.withDefault ("@" ++ a.handle), "@" ++ a.handle )

        ( Nothing, Just a ) ->
            chip ( RellmAccounts.rellmAccountAvatarUrl accountsPanelModel.servers a, RellmAccounts.rellmAccountDisplayName a, a.server )

        ( Nothing, Nothing ) ->
            chip ( Nothing, host, host )


{-| Wraps `starredPostView`'s content with `UI.Flip`'s slide-on-reorder
transform and the up/down reorder buttons (mirrors `UI.accountRow`'s equivalent for Accounts). On the
Server tab those buttons fade out and the same left slot shows the section's colored bar instead.
-}
starredPostRow : SharedTime.Model -> AccountsPanel.Model -> Maybe String -> Maybe String -> Model -> MediaRenderer.Model -> StarredTab -> String -> Html Msg
starredPostRow time accountsPanelModel currentPostKey currentOccasionId model mediaRendererModel tab key =
    let
        moveAttrs : List (Html.Attribute Msg)
        moveAttrs =
            model.moveAnimations
                |> Dict.get key
                |> Maybe.map UI.Flip.moveAttributes
                |> Maybe.withDefault []

        count : Int
        count =
            List.length model.starOrder

        index : Int
        index =
            model.starOrder
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, k ) -> k == key)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0
    in
    div
        (id (starEntryDomId key)
            :: classes
                ("starred-post-row"
                    :: (if UI.Drag.isDragging model.drag key then
                            [ "reorder-dragging" ]

                        else
                            []
                       )
                    ++ (if tab /= BrowserTab then
                            [ "starred-post-row-grouped", "border-color-primary-anchor-50" ]

                        else
                            []
                       )
                )
            :: moveAttrs
        )
        -- The same two children on both tabs, so a post in both is literally the same FLIP row: the
        -- left slot holds the sort arrows on the Browser tab and (via CSS, `-grouped`) the section's
        -- colored bar on the Server tab, leaving the card's own x position unchanged -- it just
        -- slides up/down.
        [ UI.Flip.reorderButtons
            { moveUp = UI.Drag.onClick model.drag (MoveStarUpClicked key)
            , moveDown = UI.Drag.onClick model.drag (MoveStarDownClicked key)
            , canMoveUp = index > 0
            , canMoveDown = index < count - 1

            -- The Server tab hides these arrows (the section's colored bar takes their slot).
            , dragAttrs =
                if tab == BrowserTab then
                    UI.Drag.handleAttrs DragMsg UI.Flip.Vertical key model.drag

                else
                    []
            }
        , starredPostView time accountsPanelModel currentPostKey currentOccasionId model mediaRendererModel tab key
        ]


starredPostView : SharedTime.Model -> AccountsPanel.Model -> Maybe String -> Maybe String -> Model -> MediaRenderer.Model -> StarredTab -> String -> Html Msg
starredPostView time accountsPanelModel currentPostKey currentOccasionId model mediaRendererModel tab key =
    case postStatusFor model key of
        Just (PostFetchLoaded host post) ->
            if MediaId.isMedia post.id then
                starredMediaView accountsPanelModel model mediaRendererModel host post

            else if post.context == OCCASION then
                starredOccasionView time accountsPanelModel currentOccasionId model mediaRendererModel tab key host post

            else
                let
                    current : Bool
                    current =
                        currentPostKey == Just key

                    maybeServer : Maybe RellmServer
                    maybeServer =
                        RellmServers.rellmServerForHost accountsPanelModel.servers host

                    maybeAccount : Maybe RellmAccount
                    maybeAccount =
                        RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host

                    onMediaClicked : String -> Msg
                    onMediaClicked mediaId =
                        MediaClicked host post mediaId

                    onMediaPlayClicked : String -> Msg
                    onMediaPlayClicked mediaId =
                        MediaRendererMsg (MediaRenderer.PlayClicked mediaId)
                in
                div [ class "starred-post-entry" ]
                    [ case Posts.postContextLabel post.context of
                        Just contextLabel ->
                            div [ class "starred-post-context" ] [ text contextLabel ]

                        Nothing ->
                            text ""
                    , Posts.postCard time accountsPanelModel.mainFrontendHost host maybeServer maybeAccount onMediaClicked mediaRendererModel onMediaPlayClicked True current (starsView accountsPanelModel model host post) False Nothing (\_ -> False) (\_ -> Nothing) (\_ -> NoOp) (\_ _ -> NoOp) (text "") post
                    ]

        Just FetchingPost ->
            div [ class "starred-post-entry post-loading" ] [ text "Loading…" ]

        Just PostFetchFailed ->
            let
                host : String
                host =
                    String.split "@" key
                        |> List.reverse
                        |> List.head
                        |> Maybe.withDefault ""
            in
            div [ classes [ hostnameToCSSClass host, "starred-post-entry", "post-error" ] ]
                [ text ((if MediaId.isMedia key then
                                "Couldn't load media item "

                              else
                                "Couldn't load Post "
                             )
                                ++ key ++ ". Maybe it doesn't exist, or maybe you need to be logged in?")
                , removeFailedButton tab host key
                ]

        Just ServerUnavailable ->
            let
                -- `ServerUnavailable` covers both "server not connected at
                -- all" and "server connected but disabled" (see `fetchGroup`'s
                -- use of `ServerDependentView.availableServer`) -- only the
                -- latter has anything to offer a button for, so re-derive the
                -- actual `Server` (if disabled) from `key`'s host.
                maybeDisabledServer : Maybe RellmServer
                maybeDisabledServer =
                    parseStarKey key
                        |> Maybe.andThen (\( _, host ) -> RellmServers.rellmServerForHost accountsPanelModel.servers host)
                        |> Maybe.andThen
                            (\server ->
                                if server.enabled then
                                    Nothing

                                else
                                    Just server
                            )
            in
            div [ class "starred-post-entry post-error" ]
                (text "That post's server isn't reachable right now."
                    :: (case maybeDisabledServer of
                            Just server ->
                                [ button
                                    [ class "server-action-button"
                                    , onClick (EnableServerClicked server.frontendHost)
                                    , title ("Enable " ++ server.frontendHost)
                                    ]
                                    [ text "Enable "
                                    , ServerDependentView.hostLabel
                                        (RellmServers.previewOf accountsPanelModel.servers accountsPanelModel.recommendedServerConnections server.frontendHost)
                                    ]
                                ]

                            Nothing ->
                                []
                       )
                )

        Nothing ->
            text ""


{-| A starred or saved media item: the item as a post would show it (a track plays in the audio player), its name, whose it is, and its marks.
-}
starredMediaView : AccountsPanel.Model -> Model -> MediaRenderer.Model -> String -> Post -> Html Msg
starredMediaView accountsPanelModel model mediaRendererModel host post =
    let
        maybeServer : Maybe RellmServer
        maybeServer =
            RellmServers.rellmServerForHost accountsPanelModel.servers host

        maybeAccount : Maybe RellmAccount
        maybeAccount =
            RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host

        open : List (Html.Attribute Msg)
        open =
            case post.media of
                item :: _ ->
                    [ onClick (MediaClicked host post item.id) ]

                [] ->
                    []
    in
    div [ class "starred-post-entry" ]
        [ div [ class "starred-post-context" ] [ text (mediaKindLabel post.media) ]
        , div [ classes [ "post-card", "starred-media-card", hostnameToCSSClass host, "border-color-primary-anchor-50", "background-color-primary-5" ] ]
            [ case maybeServer of
                Just server ->
                    MultiMediaRenderer.previewExtraSmall server maybeAccount mediaRendererModel (MediaRenderer.PlayClicked >> MediaRendererMsg) (MediaClicked host post) post.media

                Nothing ->
                    text ""
            , button (class "starred-media-title" :: open) [ text (post.title |> Maybe.withDefault "Untitled") ]
            , div [ class "post-card-meta" ]
                [ Authors.link accountsPanelModel.mainFrontendHost host maybeServer maybeAccount post.author
                , Posts.starButton host (starsView accountsPanelModel model host post)
                ]
            ]
        ]


mediaKindLabel : List MediaReference -> String
mediaKindLabel media =
    case List.head media |> Maybe.map (MediaRenderer.contentTypeOf >> String.split "/" >> List.head >> Maybe.withDefault "") of
        Just "video" ->
            "Video"

        Just "audio" ->
            "Audio"

        Just "image" ->
            "Image"

        _ ->
            "Media"


{-| Takes a post that couldn't be loaded off the list it is shown in -- the only thing left to do with it.
-}
removeFailedButton : StarredTab -> String -> String -> Html Msg
removeFailedButton tab host key =
    let
        ( mark, label ) =
            if tab == SavedTab then
                ( Save, "Unsave" )

            else
                ( Star, "Unstar" )
    in
    button [ onClick (RemoveFailedPost mark key), classes [ "background-color-primary", hostnameToCSSClass host ] ] [ text label ]


{-| `starredPostView`'s branch for a starred post whose own `context` is
`OCCASION` -- renders `Components.Events.eventCard` (the same card
`Components.Pages.EventsPage` uses for its own listing) instead of
`Posts.postCard`, sourcing the `Event`/`Occasion` data it needs from
`model.events` (see `kickOffEventFetches`). `post` here is always the
freshest known copy of the `Occasion`'s own Post (`Dict.get key
model.posts`, same as `starredPostView`'s own `PostFetchLoaded` branch) --
overlaid onto the fetched `occasion.post` (via `displayOccasion`, below)
before rendering, so a just-toggled star's fresh count (see `GotStarResult`,
which updates `model.posts` directly) shows immediately without waiting on a
whole fresh `GetEvents` round-trip, mirroring
`Components.Pages.EventsPage.eventCardView`'s own `displayOccasion` swap.
-}
starredOccasionView : SharedTime.Model -> AccountsPanel.Model -> Maybe String -> Model -> MediaRenderer.Model -> StarredTab -> String -> String -> Post -> Html Msg
starredOccasionView time accountsPanelModel currentOccasionId model mediaRendererModel tab key host post =
    case Dict.get key model.events of
        Just (EventFetchLoaded event occasion) ->
            let
                current : Bool
                current =
                    currentOccasionId == (occasion.post |> Maybe.map .id)

                maybeServer : Maybe RellmServer
                maybeServer =
                    RellmServers.rellmServerForHost accountsPanelModel.servers host

                maybeAccount : Maybe RellmAccount
                maybeAccount =
                    RellmAccounts.enabledRellmAccountForServer accountsPanelModel.accounts host

                displayOccasion : Occasion
                displayOccasion =
                    { occasion | post = Just post }

                onMediaClicked : String -> Msg
                onMediaClicked mediaId =
                    case event.post of
                        Just eventPost ->
                            MediaClicked host eventPost mediaId

                        Nothing ->
                            MediaClicked host post mediaId

                onMediaPlayClicked : String -> Msg
                onMediaPlayClicked mediaId =
                    MediaRendererMsg (MediaRenderer.PlayClicked mediaId)
            in
            div [ class "starred-post-entry" ]
                [ case Posts.postContextLabel post.context of
                    Just contextLabel ->
                        div [ class "starred-post-context" ] [ text contextLabel ]

                    Nothing ->
                        text ""
                , Events.eventCard time accountsPanelModel.mainFrontendHost host maybeServer maybeAccount onMediaClicked mediaRendererModel onMediaPlayClicked MediaRenderer.ExtraSmall (starsView accountsPanelModel model host post) current False False Nothing (\_ -> False) (\_ -> Nothing) (\_ -> NoOp) (\_ _ -> NoOp) Events.noCardSlots event displayOccasion
                ]

        Just FetchingEvent ->
            div [ class "starred-post-entry post-loading" ] [ text "Loading…" ]

        Just EventFetchFailed ->
            div [ class "starred-post-entry post-error" ]
                [ text ("Couldn't load Event for Post " ++ key ++ ".")
                , removeFailedButton tab host key
                ]

        Nothing ->
            div [ class "starred-post-entry post-loading" ] [ text "Loading…" ]


{-| The persisted key for a Post on `frontendHost`. Always includes the host
explicitly -- unlike `Components.Posts.postHref`'s "bare id implies
mainFrontendHost" convention -- since `mainFrontendHost` can change later
(`AccountsPanel.ResetMainFrontendHost`) and a starred post needs to keep
pointing at the server it actually came from regardless.
-}
starKey : String -> Post -> String
starKey frontendHost post =
    post.id ++ "@" ++ canonicalHost frontendHost


{-| Every Bluesky post is the one host, `"bluesky:"` -- a Bluesky post reached from a feed carries
`"bluesky:" ++ handle` (see `Components.Pages.PostsPage.feedSourceKey`) while one from its own page or
the server-side likes list carries bare `"bluesky:"`, and the same post must be the same star (and the
same row in the unified list) whichever way it was reached. A Mastodon host is already just its
instance, and a Rellm server's its own.
-}
canonicalHost : String -> String
canonicalHost host =
    if String.startsWith "bluesky:" host then
        "bluesky:"

    else
        host


{-| `canonicalHost` applied to the host half of a persisted `postId@host` key -- migrates keys saved
before it existed.
-}
canonicalKey : String -> String
canonicalKey key =
    case String.split "@" key of
        [ postId, host ] ->
            postId ++ "@" ++ canonicalHost host

        _ ->
            key


{-| This panel's "self" for `UI.Flip.measure`/`measuredResults` -- see them for why a component sharing
`Ports.elementsMeasured` tags its measurements.
-}
measureOwner : String
measureOwner =
    "starred-panel"


{-| The DOM `id` a starred post's entry is rendered with (see
`starredPostEntry`) -- purely so `MoveStarUpClicked`/`MoveStarDownClicked` can
measure its position before/after a reorder (`Browser.Dom.getElement`) to
drive its `UI.Flip` slide.
-}
starEntryDomId : String -> String
starEntryDomId key =
    "starred-post-entry-" ++ escapeCSSClass key


rawKey : String -> String -> String
rawKey postId host =
    postId ++ "@" ++ canonicalHost host


{-| Starred on this device, or by any account of the viewer's that this app can see: on the post's own server or network, or on any
other Rellm server that is switched on.
-}
isStarred : String -> Post -> Model -> Bool
isStarred host post model =
    Set.member (starKey host post) model.starredPostIds || isMarked Star host post model


{-| Saved by any of the viewer's accounts. There are no saves without one.
-}
isSaved : String -> Post -> Model -> Bool
isSaved =
    isMarked Save


isMarked : Mark -> String -> Post -> Model -> Bool
isMarked mark host post model =
    let
        id : String
        id =
            PostId.forPost host post
    in
    hasOwnMark mark (freshestPost host post model)
        || not (List.isEmpty (listsWith mark host post model))
        || List.any (\server -> Dict.get id server.stars |> Maybe.map (markedHere mark) |> Maybe.withDefault False) (Dict.values model.otherServers)


{-| What the post itself says about the viewer: only its own Rellm server fills these in.
-}
hasOwnMark : Mark -> Post -> Bool
hasOwnMark mark post =
    case mark of
        Star ->
            post.currentUserStarredAt /= Nothing

        Save ->
            post.currentUserSavedAt /= Nothing


markedHere : Mark -> OtherServerStars -> Bool
markedHere mark stars =
    case mark of
        Star ->
            stars.starred

        Save ->
            stars.saved


{-| The freshest known version of `post` -- if it's ever been starred/unstarred
this session (see `ToggleStar`), `model.posts` holds either the optimistic
snapshot from that click or (once the RPC replies) the server's actual updated
`Post`, complete with its current star count. Falls back to `post` itself
(whatever the caller fetched it as) if it's never been touched.

Because this always wins over whatever `Post` a page fetched for itself, a
page that edits and re-saves a `Post` (e.g. `Pages.Post.PostId_`'s visibility/
content editors) must also feed its freshly-saved copy back in here (see
`PostUpdated`), or this cache entry goes stale and `freshestPost` keeps
serving the old one right back to it.

-}
freshestPost : String -> Post -> Model -> Post
freshestPost frontendHost post model =
    case Dict.get (starKey frontendHost post) model.posts of
        Just (PostFetchLoaded _ freshPost) ->
            freshPost

        _ ->
            post


groupByHost : List ( String, String ) -> List ( String, List String )
groupByHost pairs =
    pairs
        |> List.foldl
            (\( postId, host ) -> Dict.update host (\existing -> Just (postId :: Maybe.withDefault [] existing)))
            Dict.empty
        |> Dict.toList


{-| Whether any starred post or occasion is still waiting on a fetch that `PollStarredPosts` would
(re)try -- what `Shared.subscriptions` gates its poll timer on, so an open panel with everything
loaded (or permanently failed) isn't woken (and re-rendered) every 1.5s for nothing.
-}
hasPendingFetches : Model -> Bool
hasPendingFetches model =
    let
        postPending : Bool
        postPending =
            wantedKeys model
                |> List.filterMap parseStarKey
                |> List.any (\( postId, host ) -> needsFetch model.posts (rawKey postId host))

        eventPending : Bool
        eventPending =
            loadedOccasions model
                |> List.any (\( host, post ) -> needsEventFetch model.events (starKey host post))
    in
    postPending || eventPending


needsFetch : Dict String PostFetchStatus -> String -> Bool
needsFetch posts key =
    case Dict.get key posts of
        Just (PostFetchLoaded _ _) ->
            False

        Just FetchingPost ->
            False

        Just PostFetchFailed ->
            False

        Just ServerUnavailable ->
            True

        Nothing ->
            True


{-| `needsFetch`'s counterpart for `events` -- simpler than `needsFetch`
itself since there's no `ServerUnavailable` state to retry here (see
`kickOffEventFetches`'s own doc: a starred post already `PostFetchLoaded`
already proves its server is reachable, so nothing here ever needs that
retry path).
-}
needsEventFetch : Dict String EventFetchStatus -> String -> Bool
needsEventFetch events key =
    case Dict.get key events of
        Just (EventFetchLoaded _ _) ->
            False

        Just FetchingEvent ->
            False

        Just EventFetchFailed ->
            False

        Nothing ->
            True


{-| The inverse of `starKey ++ "@" ++ host` -- a starred post's id and the
host it was starred from.
-}
parseStarKey : String -> Maybe ( String, String )
parseStarKey key =
    case String.split "@" key of
        [ postId, host ] ->
            Just ( postId, host )

        _ ->
            Nothing


{-| Stars `post` or takes its star off -- `Nothing` if `host` is neither a server this app knows nor Mastodon/Bluesky, so there is
nothing to star it against. See `ToggleStar`.
-}
toggleStarMsg : AccountsPanel.Model -> String -> Post -> Maybe Msg
toggleStarMsg accountsPanelModel host post =
    if Posts.isFederatedHost host || RellmServers.rellmServerForHost accountsPanelModel.servers host /= Nothing then
        Just (ToggleStar host post)

    else
        Nothing


{-| Everything a card's or page's star and save buttons need, for `post` as read from `host` -- what every page hands
`Components.Posts`/`Components.Events`, so they all count and act alike.

The count is the post's own (its server's, or its network's) plus the stars given on every other Rellm server that is switched on:
that is what makes counts move as servers are switched on and off.

-}
starsView : AccountsPanel.Model -> Model -> String -> Post -> Posts.StarsView Msg
starsView accountsPanelModel model host post =
    let
        starred : Bool
        starred =
            isStarred host post model

        saved : Bool
        saved =
            isSaved host post model
    in
    { count = starCount host post model
    , starred = starred
    , onStar =
        if starred || markTarget accountsPanelModel Star host post.id model /= Nothing then
            toggleStarMsg accountsPanelModel host post

        else
            Nothing
    , saved = saved
    , onSave =
        -- Only an account can save, so with none there is no button at all.
        if saved || markTarget accountsPanelModel Save host post.id model /= Nothing then
            Just (ToggleSave host post)

        else
            Nothing
    }


{-| The media in the list of stars or saves of the account on `server`, in its order, each with the host it is on -- what My Media's Starred
and Saved tabs show. For a Mastodon or Bluesky account, the posts in it that have any. Whether the list is still being read, or
couldn't be, comes with it.
-}
markedMedia : Mark -> String -> Model -> { loading : Bool, failed : Bool, media : List ( String, Post ) }
markedMedia mark server model =
    case Dict.get (listKey mark server) model.serverStars of
        Just stars ->
            let
                shown : Listed -> Maybe ( String, Post )
                shown listed =
                    case postStatusFor model (listedKey listed) of
                        Just (PostFetchLoaded host post) ->
                            Just ( host, post )

                        _ ->
                            Nothing

                isShown : Post -> Bool
                isShown post =
                    if Posts.isFederatedHost server then
                        not (List.isEmpty post.media)

                    else
                        MediaId.isMedia post.id
            in
            { loading = stars.status == ServerStarsFetching
            , failed = stars.status == ServerStarsFailed
            , media = everyListed stars |> List.filterMap shown |> List.filter (Tuple.second >> isShown)
            }

        Nothing ->
            { loading = False, failed = False, media = [] }


starCount : String -> Post -> Model -> Int
starCount host post model =
    Posts.postStarCount (freshestPost host post model) + otherServersStarCount host post model


{-| The stars given on the switched-on Rellm servers `post` doesn't live on.
-}
otherServersStarCount : String -> Post -> Model -> Int
otherServersStarCount host post model =
    let
        id : String
        id =
            PostId.forPost host post
    in
    model.otherServers
        |> Dict.values
        |> List.filterMap (\server -> Dict.get id server.stars)
        |> List.map .count
        |> List.sum


{-| Whether the starred entry `key` is a starred Event (i.e. its fetched
`Post`'s `context` is `OCCASION` -- see `starredOccasionView`).
An entry that's still loading, failed, or unavailable is treated as not an
Event -- its actual context isn't known yet, and `groupStarredOrder` needs
_some_ answer for every key in `starOrder`.
-}
isEventKey : Model -> String -> Bool
isEventKey model key =
    case Dict.get key model.posts of
        Just (PostFetchLoaded _ post) ->
            post.context == OCCASION

        _ ->
            False


{-| Whether the "Organize" button (`OrganizeStarred`) should show at all -- only
worth offering when `starOrder` actually mixes both kinds, per `isEventKey`.
-}
starredPanelHasBothGroups : Model -> Bool
starredPanelHasBothGroups model =
    List.any (isEventKey model) model.starOrder && List.any (not << isEventKey model) model.starOrder


{-| `OrganizeStarred`'s reorder: partitions `starOrder` into Events and Posts,
each keeping its original relative order (`List.partition` is stable) --
then, if `starOrder` isn't already exactly "all Events, then all Posts",
returns that arrangement. If it already is (i.e. this is a second click),
flips to "all Posts, then all Events" instead, so the button toggles between
the two groupings rather than being a no-op once already grouped.
-}
groupStarredOrder : Model -> List String
groupStarredOrder model =
    let
        ( events, posts ) =
            List.partition (isEventKey model) model.starOrder

        eventsFirst : List String
        eventsFirst =
            events ++ posts
    in
    if model.starOrder == eventsFirst then
        posts ++ events

    else
        eventsFirst
