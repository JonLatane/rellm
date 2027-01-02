port module Ports exposing
    ( accountsAndServersUpdated
    , closeInboxStream
    , inboxStreamEvent
    , openInboxStream
    , pageVisibilityChanged
    , anchorScroll
    , blueskyAccountsUpdated
    , broadcastPushSubscriptionChange
    , calendarEventClicked
    , calendarGroupClicked
    , calendarRangeChanged
    , checkPushSubscription
    , clearFederatedAuthKeyPair
    , controlAudioPlayer
    , copyToClipboard
    , fileSliced
    , sliceFile
    , elementsMeasured
    , facebookLoginPopup
    , facebookLoginResult
    , isLoginResultFrom
    , federatedAuthDecrypt
    , federatedAuthDecrypted
    , federatedAuthEncrypt
    , federatedAuthEncrypted
    , federatedAuthGenerateKeyPair
    , federatedAuthKeyPairGenerated
    , federatedAuthStartSignIn
    , flipChildren
    , hideSplash
    , mastodonAccountsAndServersUpdated
    , measureElements
    , audioHandoffRequested
    , postLinkNoted
    , mediaDurationReported
    , miniVideoRequested
    , miniVideoState
    , persistAccountsAndServers
    , persistBlueskyAccounts
    , persistMastodonAccountsAndServers
    , persistStarredPosts
    , persistThemePreference
    , persistUserPreferences
    , pushNotificationClicked
    , pushSubscribed
    , pushSubscriptionChangeReceived
    , pushSubscriptionChecked
    , renderCalendar
    , restoreListAnchor
    , scrollElementLeft
    , scrubMedia
    , setCustomCssStylesheet
    , setNavBarColor
    , setTheme
    , starredPostsUpdated
    , subscribeToPush
    , systemPrefersDarkChanged
    , unsubscribeFromPush
    )

import Json.Decode as Decode
import Json.Encode as Encode


{-| Persists the full account/server list (with their enabled flags) to
localStorage, and broadcasts it (see `public/index.html`'s `BroadcastChannel`)
to any other tab open on the same origin, which applies it via
`accountsAndServersUpdated` -- see `Shared.AccountsPanel.subscriptions`.
-}
port persistAccountsAndServers : Encode.Value -> Cmd msg


{-| Fires in _other_ tabs (never the tab that called `persistAccountsAndServers`
itself) whenever one tab's accounts/servers change, carrying the same value
`persistAccountsAndServers` was given -- decode with
`Shared.AccountsPanel.persistedStateDecoder`. Lets multiple tabs on the same
origin stay in sync (e.g. signing in on one tab shows the new account on all
the others) without each tab polling localStorage.
-}
port accountsAndServersUpdated : (Encode.Value -> msg) -> Sub msg


{-| Persists `Shared.AccountsPanel.Model.blueskyAccounts` and `blueskyAppViews` to their own localStorage key -- decode with
`Shared.AccountsPanel.BlueskyAppViews.stateDecoder` at `init` (its `{ accounts, appViews }` shape; a bare list of
accounts, from before AppViews existed, also decodes). Kept independent of `persistAccountsAndServers`
for the same reason `persistStarredPosts` is: these aren't real Rellm `Server`/`Account`s, just a
translated feed source (see `Shared.Federation.Bluesky`). Also broadcasts it (see `public/index.html`'s
`BroadcastChannel`) to any other tab open on the same origin, which applies it via
`blueskyAccountsUpdated` -- see `Shared.AccountsPanel.subscriptions` -- so an enable/disable toggle or a
reorder (see `Shared.AccountsPanel.CombinedAccountItem`) shows up live in every open tab, mirroring
`persistAccountsAndServers`/`accountsAndServersUpdated`.
-}
port persistBlueskyAccounts : Encode.Value -> Cmd msg


{-| Fires in _other_ tabs (never the tab that called `persistBlueskyAccounts` itself) whenever one
tab's Bluesky accounts change, carrying the same value `persistBlueskyAccounts` was given -- decode
with `Shared.AccountsPanel.BlueskyAppViews.stateDecoder`.
-}
port blueskyAccountsUpdated : (Encode.Value -> msg) -> Sub msg


{-| Persists `Shared.AccountsPanel.Model.mastodonAccounts` (OAuth-connected accounts) and
`browsedMastodonInstances` (anonymously-browsed instances) together, to their own localStorage key --
decode with `Shared.AccountsPanel.MastodonAccountAndServers.decoder` at `init`. See
`persistBlueskyAccounts`'s own doc for why this is separate from `persistAccountsAndServers`, and for
why it also broadcasts to other tabs (via `mastodonAccountsAndServersUpdated`).
-}
port persistMastodonAccountsAndServers : Encode.Value -> Cmd msg


{-| Fires in _other_ tabs (never the tab that called `persistMastodonAccountsAndServers` itself)
whenever one tab's Mastodon accounts/browsed instances change, carrying the same value
`persistMastodonAccountsAndServers` was given -- decode with
`Shared.AccountsPanel.MastodonAccountAndServers.decoder`.
-}
port mastodonAccountsAndServersUpdated : (Encode.Value -> msg) -> Sub msg


{-| Persists the set of starred Posts (as a list of `postId@frontendHost`
strings, see `Shared.StarredPanel.starKey`) to its own localStorage key
-- kept independent of `persist` for the same reason `persistThemePreference`
is: `Shared.StarredPanel` doesn't need to know `Shared.AccountsPanel`'s
persisted shape, or vice versa. Also broadcasts it (see `public/index.html`'s
`BroadcastChannel`) to any other tab open on the same origin, which applies it
via `starredPostsUpdated` -- see `Shared.StarredPanel.subscriptions`,
mirroring `persistAccountsAndServers`/`accountsAndServersUpdated`.
-}
port persistStarredPosts : Encode.Value -> Cmd msg


{-| Fires in _other_ tabs (never the tab that called `persistStarredPosts`
itself) whenever one tab's starred posts change, carrying the same value
`persistStarredPosts` was given -- decode with `Decode.list Decode.string`,
same as `Shared.StarredPanel.init`'s flags.
-}
port starredPostsUpdated : (Encode.Value -> msg) -> Sub msg


{-| Persists `Shared.UserPreferences.Model` (currently just `{ prefersCalendar
: Bool }`) to its own localStorage key -- kept independent of `persist`/
`persistStarredPosts` for the same reason those are: `Shared.UserPreferences`
doesn't need to know any other module's persisted shape, or vice versa.
Unlike `persistStarredPosts`/`persistAccountsAndServers`, this doesn't
broadcast to other tabs via a `BroadcastChannel` -- these preferences are read
back out at `Shared.init` (a fresh page load) rather than needing to update
an already-open tab live, so there's no counterpart `Sub` for this one.
-}
port persistUserPreferences : Encode.Value -> Cmd msg


{-| Persists the appearance ("auto"/"light"/"dark") preference to its own
localStorage key -- kept independent of `persist` so `Shared` and
`Shared.AccountsPanel` don't need to know about each other's persisted shape.
-}
port persistThemePreference : String -> Cmd msg


{-| Controls `index.html`'s `<style id="custom-css-link">` (or, if its request couldn't be made, a `<link>` with that id)
holding the server's `/custom_css.css`: `enabled`
turns that stylesheet on/off (off while the Custom CSS editor previews a draft, so the draft replaces the
saved CSS instead of piling onto it -- see `Shared.AccountsPanel.Model.customCssPreview`), and `reload`
re-fetches it (after a save, so the new CSS shows without a page reload; the browser would otherwise keep
using what it loaded at startup). A no-op on the Elm dev server, which has no such stylesheet.
-}
port setCustomCssStylesheet : { enabled : Bool, reload : Bool } -> Cmd msg


{-| Applies the effective dark/light mode to the page: "dark" or "light" sets
`<html data-theme>` (overriding the system preference); "auto" clears it
(falling back to the `prefers-color-scheme` media query).
-}
port setTheme : String -> Cmd msg


{-| Scrolls the element with the given `id` (a `{ id : String, left : Float }`
JSON payload, see `public/index.html`) so its `scrollLeft` becomes `left` --
animated if it (or an ancestor) has CSS `scroll-behavior: smooth`. Exists
because `Browser.Dom.setViewportOf` always performs its own `scrollLeft`
assignment from inside a `requestAnimationFrame` callback (see `elm/browser`'s
kernel code) -- which, at least in the environments this was tested in,
silently fails to take effect at all on an element with `scroll-behavior:
smooth` set, even though the `Task` itself reports success. A plain
port-triggered assignment runs as a normal JS callback, not wrapped in
`requestAnimationFrame`, and doesn't have this problem. See
`Pages.Event.PostId_.scrollToOccasion`, the only current caller.
-}
port scrollElementLeft : Encode.Value -> Cmd msg


{-| Holds the page still across the next change to the children of the element with the given DOM id: JS
notes the first child that is on screen (and where), and once the re-render that follows this command has
changed that element's children -- posts dropped from or restored above the viewport, see
`Components.Pages.PostsPage.holdScrollEffect` -- scrolls (instantly, past the page's `scroll-behavior:
smooth`) by however far that child moved. The browser's own scroll anchoring would do this, but `main.css`
turns it off for the whole page. Fire-and-forget; gives up if nothing changes within a second.
-}
port anchorScroll : String -> Cmd msg


{-| Scrolls back to the post the reader clicked to leave the list with the given `data-cache-key` (its
`PostsPage.Model.path`): JS notes which `data-post-key` card was clicked, and where it was on screen, as the click
happens, and -- after a back-navigation restored the list from `Shared.PostsCache` -- puts that card back there,
then keeps it there for a couple of seconds (or until the reader touches the page) while content above it, like
Home's events, finishes loading. Fire-and-forget; does nothing if no card was clicked.
-}
port restoreListAnchor : String -> Cmd msg


{-| `{ id : String }` -- FLIP-animates the direct children of the element with
that DOM id across its next class change (a layout switch, e.g.
`Components.Pages.EventPage`'s strip/grid toggle): JS records each child's
current position right away (before Elm's deferred re-render), then, when a
`MutationObserver` sees the container's `class` change, slides each child from
its old position to its new one with the Web Animations API. Self-contained --
no Elm-side animation state or result message. Children must keep their DOM
nodes across the re-render (i.e. be keyed). Fire-and-forget.
-}
port flipChildren : Encode.Value -> Cmd msg


{-| Measures every DOM element named in the given `{ owner : String, items : [ { key : String, id : String }, ... ] }`
object (build it with `UI.Flip.measure`, which takes the `owner` -- a per-component name echoed back so
components sharing `elementsMeasured` can ignore each other's results; read it back with
`UI.Flip.measuredResults`). Each item (`id` is the actual DOM id to look
up; `key` is the caller's own correlation id, echoed back verbatim in the
result -- see `elementsMeasured`) via a single plain JS callback -- exists
for exactly the reason `scrollElementLeft` does (see its own doc comment):
`Browser.Dom.getElement` (elm/browser's kernel code, see `_Browser_withNode`)
wraps _every single call_ in its own `requestAnimationFrame`, and Elm's
`Task`s compose strictly sequentially (no real concurrency), so measuring N
elements via `Task.sequence` over N separate `Dom.getElement` calls costs N
whole animation frames, one after another. For
`Components.Pages.EventsPage`'s FLIP layout-switch measurement (up to
`maxDisplayedEvents` elements, twice per switch), that added up to a highly
visible multi-hundred-millisecond gap between the layout actually switching
and the slide-back animation starting -- confirmed by instrumenting a real
transition (a `requestAnimationFrame` sampler logging the container's class
and the moving element's `transform` every frame) and finding a ~150-250ms
window on each side where the new layout had already rendered at its plain,
un-inverted resting position before the invert transform was applied. A
single port round-trip measures every requested id in one JS turn, with no
`requestAnimationFrame` involved at all, so it costs the same one turn
regardless of how many ids are given.
-}
port measureElements : Encode.Value -> Cmd msg


{-| `{ owner : String, results : [ { key : String, x : Float, y : Float, width : Float, height : Float }, ... ] }`
-- the result of `measureElements` (`owner` echoed from the request), one entry per `key` whose `id` was
actually found in the DOM (a missing one is just omitted, not an error).
`key` is exactly whatever the caller sent as that item's own `key` (its own
correlation id -- e.g. `Components.Pages.EventsPage`'s animation key, not the
DOM id derived from it), never the DOM `id` itself -- this is what lets the
Elm side avoid ever needing to reverse-derive its own key back out of a DOM
id string. `x`/`y` are page (not viewport) coordinates, matching
`Browser.Dom.Element.element`'s own convention. See
`Components.Pages.EventsPage.rectsDecoder`.
-}
port elementsMeasured : (Encode.Value -> msg) -> Sub msg


{-| Renders (or, for a container `id` it's already rendered into, refreshes)
a [FullCalendar](https://fullcalendar.io/) view showing `events` --
`{ id : String, initialView : String, events : List { id, title, start, end, classNames } }`,
where `id` is the DOM id of the container `div` to render into and each
event's own `start`/`end` are ISO 8601 UTC strings (`start` omitted for an
event with no `startsAt`, `end` likewise) -- see `Components.Pages.EventsPage`'s
`Calendar` display mode, the only current caller. `initialView` is a
FullCalendar view name (`"dayGridMonth"`/`"timeGridWeek"`/`"timeGridDay"` --
see `Components.Pages.EventsPage.fullCalendarInitialView`) only actually read
the first time a given container mounts; `public/index.html`'s
reused-container branch (refreshing `events` on an already-mounted calendar)
never re-reads it. `classNames` (a `List String`) is passed straight through
to FullCalendar's own `EventInput.classNames` --
`Components.Pages.EventsPage.calendarEventEncoder` sets it to that event's
host's `hostnameToCSSClass`/`"background-color-primary"`, so it's colored by
the same per-server `UI.EmittedStylesheet` rule every other per-server-colored
element in the app already uses, rather than this port needing raw color hex
strings of its own. No result comes back over a `Sub`; this is
fire-and-forget, same as `setNavBarColor`/`copyToClipboard`.
-}
port renderCalendar : Encode.Value -> Cmd msg


{-| Fires the `id` (an `eventAnimationKey`) of whichever `Calendar`-mode event
was clicked -- `public/index.html`'s `renderCalendar` subscriber wires this to
FullCalendar's own `eventClick` callback. See
`Components.Pages.EventsPage.CalendarEventClicked`, the only current
subscriber, which opens/scrolls its own preview strip to that event's card.
-}
port calendarEventClicked : (String -> msg) -> Sub msg


{-| A group of `Calendar`-mode events was clicked -- one of the week/day views' "N events" blocks (`stack`), or a day's
all-day "+N more" link -- as `{ keys : List String, selected : Maybe String }`: every event in it (`eventAnimationKey`s)
and the one to start on (`null`: the first). `public/index.html`'s `renderCalendar` subscriber raises it from FullCalendar's
`eventClick`/`moreLinkClick`. See `Components.Pages.EventsPage.CalendarGroupClicked`.
-}
port calendarGroupClicked : ({ keys : List String, selected : Maybe String } -> msg) -> Sub msg


{-| The days the calendar is showing (milliseconds, `end` exclusive), raised by FullCalendar's `datesSet` -- on its
first render and every move or view change. See `Components.Pages.EventsPage.widenCalendar`.
-}
port calendarRangeChanged : ({ start : Int, end : Int } -> msg) -> Sub msg


{-| A post card's audio asked to carry on in the audio bar -- playing when its page was navigated away from, or its "play in
the audio player" button pressed (`public/rellm-media.js` raises a `rellm-audio-handoff` window event, `public/index.html`
forwards its `detail` here). Decoded by `Shared.AudioPlayerPanel.handoffDecoder`.
-}
port audioHandoffRequested : (Encode.Value -> msg) -> Sub msg


{-| A post card's video was enlarged: which media it is and the post it is on (`public/rellm-video.js` raises
`rellm-post-link`). Decoded by `Shared.AudioPlayerPanel`'s subscription, which remembers it for "Opened from post".
-}
port postLinkNoted : (Encode.Value -> msg) -> Sub msg


{-| What the miniplayer's video reports as it plays (`public/rellm-video.js` raises `rellm-miniplayer-state`, `public/index.html`
forwards its `detail` here): `{ playing, positionMs, durationMs, ended }`, decoded by `Shared.VideoPlayerPanel.reportDecoder`.
`Shared.update` hands it to the queue (the bar's position, "next" at the end).
-}
port miniVideoState : (Encode.Value -> msg) -> Sub msg


{-| A video asked to carry on in the floating miniplayer -- its miniplayer button, or a video someone was playing when its page
was navigated away from (`public/rellm-video.js` raises a `rellm-miniplayer` window event, `public/index.html` forwards its
`detail` here). Decoded by `Shared.VideoPlayerPanel.decoder`.
-}
port miniVideoRequested : (Encode.Value -> msg) -> Sub msg


{-| Sets every `<meta name="theme-color">` tag's `content` to `mainFrontendHost`'s
current `primaryColor` (a `#rrggbb` string -- see `UI.ServerTheme.ColorMeta`),
so the browser/OS chrome (e.g. a mobile browser's tab bar) tints to match the
server being browsed. Called from `Shared.navBarColorCmd` whenever that color
actually changes -- `mainFrontendHost` switching, or its `Server`'s branding
being (re)populated.
-}
port setNavBarColor : String -> Cmd msg


{-| Hides `index.html`'s `#splash` overlay (adds its `.hidden` class -- see
`Main.elm`'s `splashOverlay`, which renders the same `#splash`/`<img>` node
Elm's own view owns from its very first render onward, so this survives every
later re-render undisturbed: Elm's vdom only ever diffs attributes _it_
declared on that node, and never declares a `class`, so it never touches or
resets whatever this port adds). Called from `Shared.splashHiddenCmd` the
moment `browsingHost`'s own `ServerConfiguration` request settles, success or
failure alike -- see `Shared.AccountsPanel.Model.browsingHostConfigResolved`.
Fire-and-forget, same as `setNavBarColor`/`copyToClipboard`.
-}
port hideSplash : () -> Cmd msg


{-| `{ attempt, file, from, to }`: cuts bytes `from` up to `to` out of `file` (a JS `File`, which Elm can hold but not cut), answered
by `fileSliced`. See `Shared.Uploads`.
-}
port sliceFile : Encode.Value -> Cmd msg


{-| `sliceFile`'s answer: `{ attempt, slice }`, the slice a JS `File` too.
-}
port fileSliced : (Decode.Value -> msg) -> Sub msg


{-| Writes `text` to the system clipboard via `navigator.clipboard.writeText`
-- see `Components.Pages.EventsPage`'s "Export" popover, the only current
caller.
-}
port copyToClipboard : String -> Cmd msg


{-| Fires when the OS-level dark/light preference changes while the app is
open (relevant only in "auto" mode).
-}
port systemPrefersDarkChanged : (Bool -> msg) -> Sub msg


{-| Opens an OAuth login popup for `Components.SyncDestinations` (via
`Components.Pages.UserProfilePage`'s "Sign in to Facebook Page"/"Sign in to Instagram"/"Connect
Threads"/"Connect X (Twitter)" buttons) or `Shared.AccountsPanel` (via its "Connect" button on a
Mastodon instance chip -- see `UI.mastodonConnectButton`), for the given `provider` (`"facebook"`,
`"threads"`, `"x_twitter"`, or `"mastodon"`) and that provider's own OAuth Client/App ID -- Threads
rides on the very same Meta App as Facebook/Instagram (a product added to it, not a
separately-registered app), so `appId` is the same value for all three, but X requires its own
separately-registered app, so `appId` there is `XTwitterAuthConfig.clientId` instead (see
`Components.Pages.UserProfilePage`'s `facebookAppId`/`xTwitterAppId`) -- either way it's just
interpreted against a different OAuth dialog per `provider`. `instanceHost` is used only by
`"mastodon"` (the others pass `""`): unlike the other three providers, there's no fixed app to
register against -- the instance is user-chosen. `appId` there is the admin-registered
`MastodonServer.appId` for that instance if one exists (see `Shared.AccountsPanel.mastodonServerFor`,
`MastodonConnectClicked`), so every user connecting through it authorizes the same,
consistently-branded app; only when it's blank (no admin registration for that instance) does the
popup dynamically self-register a throwaway one on the spot (`POST /api/v1/apps`) before it has
anything to redirect to at all. Deliberately
hand-rolled (a plain `window.open` at the provider's own OAuth dialog URL, with our own tiny static
`oauth-callback.html` as the `redirect_uri`) rather than loading a JS SDK -- see
`public/index.html`'s subscription for why: the popup has to open synchronously inside the click
that requested it to reliably avoid being blocked (especially on mobile Safari), and loading a
third-party SDK first would introduce an async gap that breaks that. X's popup uses PKCE's `plain`
challenge method (challenge == a synchronously `crypto.getRandomValues`-generated verifier) rather
than the stronger `S256` for exactly that reason -- computing a SHA-256 challenge needs
`crypto.subtle`, which is only ever available asynchronously. Mastodon's popup can't avoid an async
gap at all (the app registration itself is an async fetch), so it opens a blank popup synchronously
first and only navigates it once registration resolves -- since that gap already exists, it uses the
stronger `S256` challenge instead of `plain`. Its result is an access token for a self-registered app, but
only the authorization code for the admin's, which the Rellm server exchanges (`ExchangeMastodonCode`)
since Mastodon requires that app's secret. The result arrives via `facebookLoginResult`.

`attempt` comes back unchanged in every result, so a sign-in can tell its own from one it replaced (`"mastodon"`
only; the others send 0). There is one popup window: opening another gives up on the one before.
-}
port facebookLoginPopup : { provider : String, appId : String, instanceHost : String, attempt : Int } -> Cmd msg


{-| `{ ok : Bool, value : String, codeVerifier : String }` (the `codeVerifier` field is present
only for the `"x_twitter"` provider's successful result -- see below) -- on success, `value` is a
short-lived credential to send straight through on `CreateSyncDestination`: a Facebook user access
token (`FacebookPage.shortLivedUserAccessToken`) for the `"facebook"`/`"instagram"` popup flow, or
an OAuth authorization code (`ThreadsAccount.authorizationCode`/`XTwitterAccount.authorizationCode`)
for the `"threads"`/`"x_twitter"` flow -- the backend exchanges either server-side and never
stores/returns it as given. For `"x_twitter"` specifically, `codeVerifier` is the PKCE verifier the
popup generated before sending its paired `code_challenge` to X's authorize endpoint (see
`facebookLoginPopup`'s own doc) -- the server needs this alongside the code to complete X's token
exchange (`XTwitterAccount.codeVerifier`), so it has to travel back through this port too.
Every result also carries the `provider` and `attempt` its popup was opened with: all the flows subscribe to
this one port, so each must ignore another's (`isLoginResultFrom`), as well as anything that arrives when it
isn't waiting on a popup. On
failure, `value` is either `"cancelled"` (the user closed the popup without finishing, or opened another
provider's in its place) or a
human-readable error message -- callers should treat `"cancelled"` as "silently go back to
not-logged-in," not as an error to display.
-}
port facebookLoginResult : (Encode.Value -> msg) -> Sub msg


{-| Whether a `facebookLoginResult` payload answers `provider`'s popup.
-}
isLoginResultFrom : String -> Encode.Value -> Bool
isLoginResultFrom provider value =
    Decode.decodeValue (Decode.field "provider" Decode.string) value == Ok provider



-- FEDERATED AUTH (see `Shared.FederatedAuth`) -- SSO-style cross-server
-- account hand-off, by one-time code or (with servers from before those)
-- encrypted with a per-browser ECDH keypair, via the browser's WebCrypto
-- `SubtleCrypto` API (no crypto primitives in Elm itself). See
-- `public/index.html` for the JS side of all of these.


{-| Generates a fresh one-time secret and ECDH (P-256) keypair, for one
sign-in; the result arrives via `federatedAuthKeyPairGenerated`. The
argument is unused.
-}
port federatedAuthGenerateKeyPair : Encode.Value -> Cmd msg


{-| `{ publicKey, privateKey, codeVerifier, codeChallenge : String }`, all
base64url -- see `Shared.FederatedAuth.secretsDecoder`.
-}
port federatedAuthKeyPairGenerated : (Encode.Value -> msg) -> Sub msg


{-| `{ pending, url }`: persists `pending` (what the answer will need) to its own localStorage key, then leaves for `url`, the other server's sign-in page.
-}
port federatedAuthStartSignIn : Encode.Value -> Cmd msg


{-| Drops what `federatedAuthStartSignIn` persisted from localStorage -- called once a received
account has been accepted or declined (see `Shared.FederatedAuth.Discarded`),
so a used private key doesn't linger. The argument is unused, same as
`federatedAuthGenerateKeyPair`.
-}
port clearFederatedAuthKeyPair : Encode.Value -> Cmd msg


{-| Encrypts `{ publicKey : String, plaintext : String }` (the recipient's
public key and the plaintext to encrypt to it) via ECIES-style hybrid
encryption (ephemeral ECDH + HKDF-SHA256 + AES-256-GCM); the result arrives
via `federatedAuthEncrypted`.
-}
port federatedAuthEncrypt : Encode.Value -> Cmd msg


{-| `{ ok : Bool, value : String }` -- `value` is the encrypted, url-safe
ciphertext string on success, or an error message on failure.
-}
port federatedAuthEncrypted : (Encode.Value -> msg) -> Sub msg


{-| Decrypts `{ privateKey : String, encoded : String }` (this origin's own
private key and a ciphertext string produced by `federatedAuthEncrypt`
elsewhere); the result arrives via `federatedAuthDecrypted`.
-}
port federatedAuthDecrypt : Encode.Value -> Cmd msg


{-| `{ ok : Bool, value : String }` -- `value` is the decrypted plaintext on
success, or an error message on failure (wrong key, tampered ciphertext,
etc).
-}
port federatedAuthDecrypted : (Encode.Value -> msg) -> Sub msg



-- WEB PUSH (see `Shared.AccountsPanel`'s "Enable notifications") -- browser
-- Service Worker push subscription registration. See `public/index.html` for
-- the JS side and `public/service-worker.js` for the `push`/`notificationclick`
-- handlers themselves.


{-| Requests a browser Web Push subscription for `{ accountId : String, publicKey : String }`
(`publicKey` is that account's server's VAPID public key, base64url) --
registers the service worker (if not already), prompts for Notification
permission if needed, then calls `PushManager.subscribe()`. The result
(success or failure, either way carrying the same `accountId` back) arrives
via `pushSubscribed`.
-}
port subscribeToPush : Encode.Value -> Cmd msg


{-| `{ accountId : String, ok : Bool, endpoint : String, p256dhKey : String, authKey : String }`
on success, or `{ accountId : String, ok : Bool, error : String }` (`ok = False`) on failure --
e.g. permission denied, or the browser doesn't support Push. `accountId` is always the same value
`subscribeToPush` was called with, so the Elm side can tell which account's request this answers.
-}
port pushSubscribed : (Encode.Value -> msg) -> Sub msg


{-| Unsubscribes the browser's Web Push subscription for `{ accountId : String, endpoint : String }`,
if the browser's current subscription still matches `endpoint` -- fire-and-forget, no response port;
the Elm side already optimistically drops its own record of the subscription (and calls
`UnregisterPushSubscription` server-side) the moment this is sent.
-}
port unsubscribeFromPush : Encode.Value -> Cmd msg


{-| Asks the browser for whatever Web Push subscription (if any) currently exists for this
origin's service worker -- there's at most one, browser-wide, no matter how many Rellm accounts
are signed in (`PushSubscriptionCheckReceived`'s own doc comment covers how that's reconciled back
to a specific account). Called once at `Shared.AccountsPanel.init`, since `pushSubscriptions` is
otherwise session-only state -- without this, a page refresh would show every account's
notification toggle as off even though the browser (and server) still have an active subscription.
The argument is unused (ports need a JSON-encodable payload) -- always call with `Encode.null`.
-}
port checkPushSubscription : Encode.Value -> Cmd msg


{-| `{ endpoint : String, publicKey : String, p256dhKey : String, authKey : String } | null` -- the
browser's current Web Push subscription's endpoint, the VAPID public key (base64url) it was created
with and its own `p256dh`/`auth` keys (what `RegisterPushSubscription` takes, so an account whose
session was replaced can register it again), or `null` if there's no active subscription at all. `publicKey` is what lets `PushSubscriptionCheckReceived`
figure out _which_ account this belongs to: matched against each signed-in account's own server's
`RellmServers.rellmServerWebPushPublicKey`, since the Push API itself has no concept of "which
account" -- only one subscription can ever exist per origin.
-}
port pushSubscriptionChecked : (Encode.Value -> msg) -> Sub msg


{-| Broadcasts a change to _this_ tab's own understanding of `AccountsPanel.pushSubscriptions` --
`{ accountId : String, endpoint : String } | { accountId : String, endpoint : null }` (present
`endpoint` for an account just enabled, `null` for one just disabled) -- to every other open tab on
this origin, so an Enable/Disable click in one tab is reflected in the others immediately instead
of only on their own next reload. Mirrors `persistAccountsAndServers`'s cross-tab `BroadcastChannel`
sync, but deliberately _not_ combined with an actual `persist*`-style port: `pushSubscriptions` is
itself never written to `localStorage` (see its own doc comment -- it's re-derived fresh from the
browser's real subscription every page load), so there's nothing to persist here, only to announce.
-}
port broadcastPushSubscriptionChange : Encode.Value -> Cmd msg


{-| Fires in _other_ tabs (never the tab that called `broadcastPushSubscriptionChange` itself)
whenever one tab's `pushSubscriptions` changes, carrying the same value that port was given --
decode with `AccountsPanel.pushSubscriptionChangeDecoder`.
-}
port pushSubscriptionChangeReceived : (Encode.Value -> msg) -> Sub msg



{-| Fires when a push notification is clicked and `service-worker.js` can't just navigate the open
tab itself -- i.e. the notification's `url` is on a different origin than this tab (a server other
than the one this PWA was loaded from, sharing its VAPID key; see
`AccountsPanel.canUsePushNotifications`), where `WindowClient.navigate()` isn't allowed. The `String`
is the notification's full absolute URL; `Shared.PushNotificationLink.toInAppPath` turns it into a
path this app can route to itself.
-}
port pushNotificationClicked : (Encode.Value -> msg) -> Sub msg


{-| `Shared.MediaViewerPanel`'s time sliders: `{ timeMs : Int | null }`. With an int, seeks the
playing `<video>`/`<audio>` inside `.media-viewer-panel-media` to that time, pausing it first if it
was playing -- and, after 5s with no further `scrubMedia`, resumes it (only if it had been playing)
from where it was before scrubbing began. With `null`, doesn't seek at all and only reports the
element's duration via `mediaDurationReported` (waiting for its metadata to load if needed). See
`public/index.html`.
-}
port scrubMedia : Encode.Value -> Cmd msg


{-| Reply to `scrubMedia`'s duration probe: the media element's total length, in milliseconds.
-}
port mediaDurationReported : (Float -> msg) -> Sub msg


{-| Imperative commands for `Shared.AudioPlayerPanel`'s `<audio>` (`.audio-player-audio`):
`{ action : "toggle" | "play" | "pause" | "seek", timeMs : Float }` -- `timeMs` only for `"seek"`. Its
state flows back through the element's own events (see that module), not a return port.
-}
port controlAudioPlayer : Encode.Value -> Cmd msg


{-| `Shared.InboxStreams`' side of `public/rellm-inbox-stream.js`: opens the gRPC-Web `StreamInbox` stream for one
account (`{ key, generation, url, token, request }` -- `request` is the base64 `StreamInboxRequest`), replacing any
stream already open under `key`.
-}
port openInboxStream : Encode.Value -> Cmd msg


{-| Closes the stream open under this key, or every stream for `""`.
-}
port closeInboxStream : String -> Cmd msg


{-| What an open inbox stream reports: `{ key, generation, type }` with `type` `"open"` (the server accepted it),
`"frame"` (plus `data`: one base64 `InboxFrame`) or `"end"` (plus `status`, the gRPC status or `null`, and `reason`).
See `public/rellm-inbox-stream.js`.
-}
port inboxStreamEvent : (Encode.Value -> msg) -> Sub msg


{-| `True` when the tab becomes visible, `False` when it is hidden -- lets `Shared.InboxStreams` drop its streams once
nobody has looked at the tab for a minute.
-}
port pageVisibilityChanged : (Bool -> msg) -> Sub msg
