module Shared.AccountsPanel exposing
    ( AcceptedCreateAccount
    , AccountForm
    , AccountOrServerFormType(..)
    , AddServerForm
    , BlueskyConnectForm
    , CombinedAccountItem(..)
    , CombinedServerFeedItem(..)
    , FormStatus(..)
    , MaybeAccountServer
    , Model
    , Msg(..)
    , NewAccountType(..)
    , PendingCreateAccount
    , PolicyPrompt
    , Tab(..)
    , accountRowDomId
    , activeAddAccountServerFormType
    , canUsePushNotifications
    , combinedAccountItemKey
    , combinedAccountItems
    , combinedServerFeedItemKey
    , combinedServerFeedItems
    , connectableMastodonServers
    , createAccountModalBodyId
    , policyModalBodyId
    , currentFocusedAccountContactMethods
    , enabledAccounts
    , enabledServers
    , freshFocusedAccount
    , grpcErrorToString
    , contactLoginRequest
    , authErrorToString
    , verificationCodeInputId
    , hasAdminAccount
    , init
    , isFocusedAccount
    , isKnownServer
    , isMainServer
    , mainServerTheme
    , mastodonServerFor
    , performWithAccountServer
    , tokenRefreshOf
    , performWithOptionalAccountServer
    , activeBlueskyAccount
    , allBlueskyServers
    , browsedBlueskyAuth
    , recommendedBlueskyServers
    , recommendedFederatedServers
    , recommendedMastodonServers
    , serverFeedItemChipDomId
    , shouldShowAddAccountForm
    , subscriptions
    , unreachableAccountHosts
    , update
    , updateServerConfig
    , onlyChangedSiteSettings
    , updateSubdomainSettings
    )

{-| Everything behind the Accounts Panel: known servers, signed-into accounts,
the login/add-server forms, and the connectivity logic (host negotiation,
CDN backend\_host discovery) that gets you from a typed-in hostname to a
working connection.
-}

import Animation
import Browser.Dom as Dom
import Components.Users.Username as Username
import Dict exposing (Dict)
import Grpc
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Ports
import Process
import Proto.Google.Protobuf exposing (Timestamp)
import Proto.Rellm exposing (EmailLoginRequest, SMSLoginRequest, UsernamePasswordLoginRequest, AccessTokenResponse, BlueskyServer, ExchangeMastodonCodeResponse, ContactMethod, CustomCSSConfiguration, PendingPolicies, FederatedServer, GetPushSubscriptionStatusResponse, MastodonServer, PushSubscription, RefreshTokenResponse, ServerConfiguration, ServerInfo, User, defaultServerInfo)
import Proto.Rellm.LoginRequest.Request as LoginRequest
import Proto.Rellm.Rellm as Rellm
import Proto.Rellm.ContactConsentState exposing (ContactConsentState(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Request exposing (Request)
import Set exposing (Set)
import Shared.AccountsPanel.BlueskyAccounts as BlueskyAccounts exposing (BlueskyAccount)
import Shared.AccountsPanel.BlueskyAppViews as BlueskyAppViews exposing (BlueskyAppView)
import Shared.AccountsPanel.ContactAuth as ContactAuth
import Shared.AccountsPanel.DebugTab as DebugTab
import Shared.AccountsPanel.MastodonAccounts as MastodonAccounts exposing (MastodonAccount)
import Shared.AccountsPanel.MastodonServers as MastodonServers exposing (BrowsedMastodonInstance, MastodonInstanceInfo)
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount, RellmContactMethods, contactMethodEditValue, contactMethodVisibilityFromText, rellmAccountId)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (Branding, Connection, PersistedRellmServer, RellmServer)
import Shared.AccountsPanel.SortOrder as SortOrder
import Shared.Federation.Common exposing (BlueskyAuth, anonymousBlueskyAuth, blueskyAuthFor)
import Shared.Conversions as Conversions
import Task exposing (Task)
import Time
import UI.Classes exposing (escapeCSSClass)
import UI.Drag
import UI.Flip
import UI.ServerTheme


type alias Model =
    { accounts : List RellmAccount
    , servers : List RellmServer
    , accountForm : AccountForm
    , addServerForm : AddServerForm
    , showAccountsPanel : Bool

    -- Whether the panel has ever been opened this session. `UI.formView` (the username/password
    -- inputs) is only mounted once it has, so password managers (1Password etc.) don't offer to
    -- sign in the moment any page loads, before the user has asked for the Accounts Panel.
    , accountsPanelOpened : Bool

    -- Whether the "X Recommended Servers..." button (see `UI.recommendedServersStrip`)
    -- has been expanded into its horizontally-scrollable strip of chips.
    -- Purely session-transient UI state, not persisted -- reset to `False`
    -- whenever the Accounts Panel closes (`CloseAccountsPanel`/
    -- `ToggleAccountsPanel`), so it always starts collapsed again next time
    -- the panel opens, same as `addAccountFormExpanded` starting points but
    -- unconditionally rather than only-if-idle.
    , recommendedServersExpanded : Bool

    -- Once-fetched `ServerConfiguration`s (as `RellmServer`s, so the same
    -- `RellmServers.rellmServerNameAndLogo`/branding machinery renders them) for hosts
    -- currently recommended via `recommendedFederatedServers` -- keyed by
    -- `frontendHost`, populated lazily by `ToggleRecommendedServersExpanded`
    -- (a fresh disconnected placeholder inserted immediately, replaced once
    -- `GotRecommendedServerConfig` resolves) rather than eagerly for every
    -- federated server up front. Cleared for a host once it stops being
    -- recommended by getting added (`GotRecommendedServerAddResult`) or by
    -- being removed again (`FinishRemoveServer`, which also immediately
    -- refetches if the strip is still open) -- otherwise the host would
    -- reappear in the strip still pointing at stale/placeholder branding.
    -- Simply closing the panel leaves it in place -- harmless, and means
    -- reopening the strip doesn't re-fetch hosts it already has cached.
    , recommendedServerConnections : Dict String RellmServer

    -- Hosts a preview connection (`fetchServerPreviews`) was attempted for and failed -- i.e. hosts that
    -- aren't (reachable) Rellm servers. A negative cache so a link in a post to some ordinary website is only
    -- ever probed once per session, however many posts mention it (`Shared.QuoteLinks`, the main reader;
    -- see `isKnownNonRellmHost`). It can't tell "not a Rellm server" from "a Rellm server that's down right
    -- now", so for a recommended-servers chip a failure here is just as sticky as its dimmed placeholder in
    -- `recommendedServerConnections` already was -- retried next session. Never persisted.
    , nonRellmHosts : Set String

    -- The account whose avatar menu (Media/Sync Sources/Sync Destinations/AI Models -- see
    -- `UI.accountAvatarMenuView`) is currently expanded open, if any -- toggled by clicking that
    -- account's avatar (`AccountAvatarClicked`), and cleared by picking a menu item or closing the
    -- whole Accounts Panel (`CloseAccountsPanel`/`ToggleAccountsPanel`). Only one account's menu can
    -- be open at a time, mirroring `addAccountServerFormType`'s own single-`Maybe` reasoning. Not a
    -- floating popover -- expands the account row itself taller to hold the menu (see
    -- `ui/accounts_panel.css`'s `.account-avatar-menu`), so it needs no positioning/z-index/overflow-
    -- escape logic of its own; the row's existing FLIP-collapse height transition does that for free.
    , focusedAccount : Maybe RellmAccount

    -- The `combinedAccountItemKey` of the connected Mastodon/Bluesky account whose row is expanded into its
    -- own small menu (`UI.federatedAccountMenuView`: "Media"), if any -- the same single-`Maybe`, expanding-row
    -- idea as `focusedAccount`, kept separate because those accounts aren't `RellmAccount`s. Cleared with it.
    , focusedFederatedAccount : Maybe String

    -- `focusedAccount`'s own nested "Contact Methods" item state (see `UI.accountAvatarMenuView`'s
    -- "Contact Methods" item, and `RellmContactMethods`'s own doc for why it's one record rather
    -- than several separate fields here). Kept in lockstep with `focusedAccount` -- `Just
    -- RellmAccounts.emptyRellmContactMethods` whenever that's `Just _`, `Nothing` whenever it's
    -- `Nothing` (see `resetFocusedAccountContactMethods`, run alongside every place `focusedAccount`
    -- itself changes: `AccountAvatarClicked`/`CloseFocusedAccount`/`CloseAccountsPanel`/
    -- `ToggleAccountsPanel`) -- editing only ever targets whichever account's menu is currently open.
    , focusedAccountContactMethods : Maybe RellmContactMethods

    -- Which tab of the merged "Add Account/Server" form (see
    -- `AccountOrServerFormType`) is showing, once there's at least one account
    -- already -- `Nothing` collapses the whole area behind its "Add
    -- Account/Server..." button (see `shouldShowAddAccountForm`), covering
    -- what `addAccountFormExpanded`/`mastodonServerFormOpen`/
    -- `blueskyConnectForm`'s own `Maybe`-as-open/closed each used to track
    -- independently -- only one of the three tabs can be open at a time
    -- anyway, so one shared `Maybe` replaces all three. Irrelevant (the form
    -- always shows, defaulting to `RellmServerFormType` -- see
    -- `activeAddAccountServerFormType`) when `accounts` is empty. Reset to `Nothing` by a
    -- successful Rellm/Mastodon/Bluesky login or reauth, so the accounts list re-appears.
    , addAccountServerFormType : Maybe AccountOrServerFormType

    -- The (server, username) of the account a "Reauthentication Required"/"Password Required"
    -- button (see `ReauthenticateButtonClicked`) opened the form for. While the form is open
    -- (`addAccountServerFormType /= Nothing`), `UI.accountsList` hides every account row -- except
    -- this one, when set. Every other way of opening the form (`ShowAddAccountFormClicked`,
    -- `ServerChipClicked`, ...) clears it, so the whole list hides instead.
    , reauthenticatingAccount : Maybe ( String, String )

    -- Once the Username field names a known server, whether (and which of)
    -- "Log In"/"Create Account" has been picked -- see `ChooseLoginClicked`/
    -- `ChooseCreateAccountClicked`. `Nothing` while still at the
    -- Username-only step, before either's been picked: the Password field
    -- (see `UI.addAccountForm`) only renders once this is `Just _`, so its
    -- `autocomplete`/`name` can be set to "new-password" or "current-password"
    -- up front, rather than the field existing from the start with an
    -- autocomplete hint that's only a guess. For Log In, set the moment
    -- "Log In" is clicked; for Create Account, only once the policy
    -- confirmation modal's been accepted (`ConfirmCreateAccountClicked`) --
    -- see `acceptedCreateAccount`. Once set, the same button (now alongside a
    -- "<- Back" button, `NewAccountBackClicked`) actually submits via
    -- `LoginClicked`/`CreateAccountClicked`. Reset to `Nothing` by
    -- `NewAccountBackClicked`, a successful `GotAuthResult`, or the RellmServer
    -- field changing (`setServerField`).
    , newAccountType : Maybe NewAccountType

    -- The SMS/email halves of the login and create-account forms: which "Sign in with" method is
    -- picked, the phone/email/code fields, and any two-phase verification challenge awaiting its
    -- code -- see `ContactAuth`. Idle (`ContactAuth.initial`, password method) unless the server
    -- offers SMS/email and the user picks it, so servers without those features behave exactly as
    -- before. Reset alongside `newAccountType` (`setServerField`, `HideAddAccountFormClicked`, a
    -- successful `GotAuthResult`).
    , contactAuth : ContactAuth.State

    -- Id of the latest login/create-account request (`sendLoginRequest`, `sendContactLogin`,
    -- `sendCreateAccount`; either phase), echoed back by its `GotAuthResult`. Anything that resets
    -- the form (`invalidateAuthRequest`: server edit, method change, back, hiding the form, ...)
    -- bumps it, so a reply to a request the user has since abandoned is ignored instead of landing
    -- on a form that no longer matches it. See `ContactAuth.replyIsCurrent`.
    , authRequestId : Int

    -- Set once `ChooseCreateAccountClicked` (the Username-step "Create
    -- Account" button) has resolved the target server's configuration, until
    -- the user accepts or cancels -- see `UI.createAccountConfirmationModal`.
    -- `Nothing` the rest of the time. Accepting moves the target
    -- server/username into `acceptedCreateAccount` and reveals the Password
    -- field; nothing here carries a password -- it doesn't exist yet.
    , createAccountConfirmation : Maybe PendingCreateAccount

    -- By `rellmAccountId`: the server policies each account has yet to accept, as its last
    -- `Login`/`CreateAccount`/`GetCurrentUser` said (`User.pendingPolicies`). Not persisted.
    , pendingPolicies : Dict String PendingPolicies

    -- The prompt to accept them, for one account at a time (see `openPolicyPrompt`).
    , policyPrompt : Maybe PolicyPrompt

    -- Set once the policy confirmation modal's been accepted
    -- (`ConfirmCreateAccountClicked`, "Accept and Continue") -- from then on,
    -- until the real `CreateAccount` RPC fires (`CreateAccountClicked`, now
    -- the Password field's own submit) or the flow's abandoned, this is what
    -- that RPC reads its server/username from (see `AcceptedCreateAccount`).
    -- `Nothing` the rest of the time.
    , acceptedCreateAccount : Maybe AcceptedCreateAccount

    -- The host this app is actually being viewed from (immutable for the
    -- session -- it's a plain SPA reload to change it).
    , browsingHost : String

    -- `browsingHost`'s port as served (`Nothing` for default 80/443). Only used
    -- to give localhost federated sign-in a port-accurate return address (see
    -- `UI.signInFromButton`/`Pages.Auth.To.Key_`).
    , browsingPort : Maybe Int

    -- Whether `browsingHost`'s own `ServerConfiguration` request has settled,
    -- success or failure alike -- flips `True` exactly once, in
    -- `GotMainServerResult` (a first-ever visit to this host) or
    -- `GotReconnectResult` for `browsingHost` specifically (an already-known
    -- host, reconnected via `init`'s ordinary per-server sweep). Drives
    -- `Shared.splashHiddenCmd`, which hides `index.html`'s `#splash` overlay
    -- once this is `True` -- the app can still be used before every *other*
    -- server's config has loaded, but not before this one's, since that's
    -- what supplies the page's own theming.
    , browsingHostConfigResolved : Bool

    -- A custom stylesheet rendered by Elm itself (`UI.CustomCssStylesheet`), on top of whatever the
    -- page's `<link>` to `/custom_css.css` already loaded: the Elm dev server (port 1234) has no
    -- Rust server behind that `<link>`, so `GotDevCustomCss` fills this from `GetCustomCSS`
    -- instead; and `CustomCssSaved` sets it to a just-saved config. Only ever about
    -- `mainFrontendHost`'s own CSS -- it's the page's server.
    , customCssOverride : Maybe CustomCSSConfiguration

    -- True while the page's own stylesheet (`index.html`'s `<style>`/`<link>`) is switched off because the
    -- main server was switched (`MainServerSelected`) to another server, whose CSS `customCssOverride` carries.
    -- Session-only. Not derivable from `mainFrontendHost /= browsingHost`: opened through a backend host,
    -- those differ from the start while the page's own stylesheet is the right one.
    , ownCssSwitchedOff : Bool

    -- The Theme tab's Custom CSS editor's "Preview" of an unsaved draft. While `Just`, it is the *only*
    -- custom stylesheet applied -- `SetCustomCssPreview` switches the `<link>` off (see
    -- `Ports.setCustomCssStylesheet`) and `UI.CustomCssStylesheet` renders this instead of
    -- `customCssOverride` -- so the draft replaces the saved CSS rather than layering onto it.
    -- Session-only: nothing persists it, and navigating away clears it (`Main`'s `ChangedUrl`).
    , customCssPreview : Maybe CustomCSSConfiguration

    -- The server that host resolves to, once known: usually `browsingHost`
    -- itself, but corrected to a CDN's public `frontendHost` if `browsingHost`
    -- turns out to be a backend host presenting a different public identity
    -- (see `RellmServers.resolvedFrontendHost`). A mismatch between the two is shown as a
    -- warning (`UI.hostMismatchWarning`), which the user can click to force it
    -- back to `browsingHost` (`ResetMainFrontendHost`) -- same as the brief
    -- window before the main server's first connect resolves, this leaves
    -- `mainFrontendHost` pointing at a host with no `servers` entry until a
    -- reconnect adds one, which `UI.mainServer` already tolerates. This is
    -- also (ordinarily) the one server entry the user isn't allowed to remove
    -- from the Accounts Panel -- see `MainServerSelected` for how an admin
    -- can change it.
    , mainFrontendHost : String

    -- In-flight/settling FLIP slide animations for the combined account list (Rellm accounts,
    -- connected Mastodon accounts, and connected Bluesky accounts together -- see
    -- `CombinedAccountItem`) reordered via `MoveAccountItemUpClicked`/`MoveAccountItemDownClicked`,
    -- keyed by `combinedAccountItemKey`. An item with no entry here (the common case) just renders
    -- at rest.
    , moveAnimations : Dict String (UI.Flip.MoveState Msg)

    -- Same as `moveAnimations`, but for the combined server feed strip (servers and browsed
    -- Mastodon instances together -- see `CombinedServerFeedItem`) reordered via
    -- `MoveServerFeedItemLeftClicked`/`MoveServerFeedItemRightClicked`, keyed by
    -- `combinedServerFeedItemKey`. Kept separate from `moveAnimations` (rather than one dict shared
    -- by both lists) since they're two independent keyed lists -- an account item key and a server
    -- feed item key happening to collide as plain strings would otherwise cross-wire their
    -- animations.
    , serverMoveAnimations : Dict String (UI.Flip.MoveState Msg)

    -- Drag-to-reorder by each list's reorder arrows (see `UI.Drag`): the account list (vertical) and
    -- the server feed strip (horizontal) are independent lists, so each has its own state.
    , accountDrag : UI.Drag.State
    , serverDrag : UI.Drag.State

    -- Each combined account item's enter/leave `UI.Flip.State` (see `CombinedAccountItem`), keyed
    -- by `combinedAccountItemKey` -- `update`'s very last step (see `syncItemAnimations`) is always
    -- `UI.Flip.syncEnter combinedAccountItemKey (combinedAccountItems model)`, which inserts a
    -- fresh `UI.Flip.enter` for any item that doesn't have an entry yet, so a newly-added
    -- account/connection animates in with no need to hunt down every single "this added an item"
    -- code path by hand. A Rellm account mid fade-out after `RemoveAccountClicked` (confirmed via
    -- `UI.deleteConfirmationModal`) stays in `accounts` -- and its entry here keeps
    -- `removing = True` -- until its fade actually finishes (`FinishRemoveAccount`), so it keeps
    -- rendering (fading/collapsing) instead of just vanishing; `RemoveBlueskyAccountClicked`/
    -- `FinishRemoveBlueskyAccount` do the same for a Bluesky account. `init` seeds this with a
    -- plain `UI.Flip.restingState` (not `enter`) for every persisted item, so reloading the app
    -- doesn't replay their entrances.
    , accountAnimations : Dict String (UI.Flip.State Msg)

    -- Same as `accountAnimations`, but for the combined server feed strip (servers and browsed
    -- Mastodon instances together -- see `CombinedServerFeedItem`), keyed by
    -- `combinedServerFeedItemKey` -- covers `RemoveServerClicked`/
    -- `RemoveBrowsedMastodonInstanceClicked` and their `Finish*` counterparts, plus
    -- `syncEnter combinedServerFeedItemKey (combinedServerFeedItems model)`. See
    -- `accountAnimations`'s own doc for why these stay separate dicts.
    , serverAnimations : Dict String (UI.Flip.State Msg)

    -- Whether `init`'s startup sweep -- reconnecting to every persisted server
    -- and checking/refreshing every one of its accounts' access tokens (see
    -- `refreshPermissionsForServer`) -- has fully settled. `persist` no-ops
    -- until this flips `True`, so a page load doesn't write (and broadcast to
    -- every other open tab -- see `Ports.persistAccountsAndServers`) a rapid
    -- burst of intermediate "0 servers, 1 server, 2 servers..." states as each
    -- reconnect/refresh trickles in -- see `pendingServerChecks` and
    -- `finishStartupUnit`.
    , accessTokenRefreshChecked : Bool

    -- How many of `init`'s startup reconnect attempts (one per persisted/
    -- missing server, plus the browsing host's own if it's not already known)
    -- haven't yet fully settled -- decremented by `finishStartupUnit` as each
    -- one finishes (immediately, on a failed reconnect; once every one of its
    -- accounts' access tokens has been checked, on a successful one -- see
    -- `GotServerPermissionsRefresh`). `accessTokenRefreshChecked` flips `True`
    -- (see `finishStartupUnit`) once this reaches zero. Meaningless (never
    -- read) once `accessTokenRefreshChecked` is `True`.
    , pendingServerChecks : Int

    -- Which of the Accounts Panel's tabs is showing (see `Tab`), plus the
    -- Debug tab's own state -- see `Shared.AccountsPanel.DebugTab`. There's no
    -- `accountsAndServersTab` or `userPreferencesTab` field alongside it: the former's
    -- content is everything else in this `Model` (the Accounts & Servers tab *is* the
    -- Accounts Panel, as far as this module's concerned), and the latter's is
    -- `Shared.UserPreferences`, which lives on `Shared.Model`.
    , activeTab : Tab
    , debugTab : DebugTab.Model

    -- Every account (keyed by `rellmAccountId`) with an active Web Push subscription registered by
    -- this browser -- the value is the subscription's `endpoint`, so `DisableNotificationsClicked`
    -- can pass it back to both `Ports.unsubscribeFromPush` and `UnregisterPushSubscription`. The
    -- Push API allows only *one* active subscription per browser origin, tied to one VAPID key --
    -- but every account `canUsePushNotifications` shares that same key (it's gated on the account's
    -- server advertising the same `publicVapidKey` as the app's own server), so any number of
    -- accounts, on one server or several, can legitimately share the exact same `endpoint` value at
    -- once, all riding the browser's one real subscription together. `DisableNotificationsClicked`
    -- only actually tears that subscription down (`Ports.unsubscribeFromPush`) once no other entry
    -- here still points at the same `endpoint` -- see its own `lastAccountOnThisEndpoint`. Not
    -- persisted across page loads -- `Ports.checkPushSubscription` (fired at `init`) tells us the
    -- browser's current `endpoint`, but not *which* local accounts are actually registered for it
    -- (a browser subscription carries no notion of "account") -- so
    -- `resolvePendingPushSubscriptionCheck` verifies each candidate individually via
    -- `GetPushSubscriptionStatus` (see `GotPushSubscriptionStatusResult`) before adding it here,
    -- rather than assuming every local account on a matching server is registered.
    , pushSubscriptions : Dict String String

    -- Last known reason "Enable notifications" (or the register/unregister RPC that follows it)
    -- failed for a given `rellmAccountId`, if any -- e.g. "Notification permission wasn't granted.",
    -- or a `grpcErrorToString`. Surfaced by `UI.pushNotificationsMenuItem` so a failure (silently
    -- swallowed prior to this field's existence -- see its own git history) is actually visible
    -- instead of the button just doing nothing. Cleared whenever that account's button is clicked
    -- again, so a retry starts from a clean slate.
    , notificationErrors : Dict String String

    -- The `rellmAccountId` `EnableNotificationsClicked`/`DisableNotificationsClicked` most recently
    -- fired for -- `PushSubscriptionPortReceived` already carries its own `rellmAccountId` back, but
    -- `GotRegisterPushSubscriptionResult`/`GotUnregisterPushSubscriptionResult`'s `Err` case is
    -- just a bare `Grpc.Error` with no account info of its own, so this is what lets those two
    -- still know which `notificationErrors` entry to fill in.
    , pendingNotificationAccountId : Maybe String

    -- `Ports.checkPushSubscription`'s result, still waiting to be matched against an account (see
    -- `resolvePendingPushSubscriptionCheck`) -- fired once at `init`, but `model.servers` doesn't
    -- have any `RellmServer.connected`/`webPushConfig` populated yet at that point (reconnects are all
    -- still in flight), so the very first match attempt almost always fails. Kept around (instead
    -- of discarded on that first failed attempt) and retried on every subsequent update until it
    -- either resolves or the app decides there's truly no matching account, so a page refresh
    -- correctly restores the notification toggle's "on" state once the relevant server actually
    -- finishes reconnecting, rather than only working by lucky timing.
    , pendingPushSubscriptionCheck : Maybe PushSubscriptionCheck

    -- The browser's own Web Push subscription as `Ports.checkPushSubscription` last reported it
    -- (kept after `pendingPushSubscriptionCheck` has been matched, unlike that field), with the keys
    -- a server needs to send to it -- what lets an account register it again without asking the
    -- reader to click "Enable notifications" again, see `pushReregistrations`. `Nothing` when the
    -- browser has no subscription (or can't tell).
    , browserPushSubscription : Maybe PushSubscriptionCheck

    -- The `rellmAccountId`s the reader has turned notifications on for, *persisted* (it is part of
    -- `PersistedState`, so other tabs and later page loads see it). A push registration belongs to
    -- the session that made it (`RegisterPushSubscription`): signing out, a password reset or an
    -- expired session deletes it on the server, and signing in again is a new session -- so what the
    -- reader asked for has to be remembered here, not read back from the server, for
    -- `pushReregistrations` to put it back when a session is replaced.
    , pushEnabledAccounts : List String

    -- The accounts in `pushEnabledAccounts` whose session changed but whose registration couldn't be
    -- made *yet* -- the browser's subscription isn't known, or the account's server isn't connected --
    -- retried after every update until it can (`pushReregistrations`), then dropped. Not persisted: a
    -- page load re-checks every account against the server (`resolvePendingPushSubscriptionCheck`).
    , pendingPushReregistrations : List String

    -- The accounts the reader has clicked "Enable notifications" for and not since turned off or failed (not persisted). Every answer to
    -- a click is checked against it, so two clicks' answers both land, while turning notifications off meanwhile (which takes the account
    -- out of here) makes any late answer be taken off the server again instead of recorded. A failed registration takes out only the
    -- account it was sent for.
    , pushEnableRequests : List String

    -- The account `FederatedAccountReceived` most recently landed -- either side of the
    -- cross-server SSO hand-off (`Pages.Auth.From.EncryptedAccountAuthTokens_` auto-adding a
    -- transferred account, or `Pages.Auth.To.Key_`'s own "sign back in here" second login), both of
    -- which land the new account with no form submission of their own to react to. `UI.layout`
    -- renders it as a brief "Signed in as ..." notice (reusing `avatarOrPlaceholder`/`displayName`,
    -- same as `UI.accountRow`) so the user has *some* confirmation the hand-off actually worked, even
    -- though it's landed them on a page they didn't navigate to by hand. Cleared by
    -- `DismissFederatedSignInNotice`, fired either by clicking it or a few seconds after it appears.
    , federatedSignInNotice : Maybe RellmAccount

    -- Mastodon accounts connected via `UI.mastodonConnectButton`'s "Connect" button (see
    -- `MastodonConnectClicked`) -- each one's `accessToken` came straight out of an OAuth popup Elm
    -- never touched directly (see `Ports.facebookLoginPopup`'s `"mastodon"` provider). Persisted
    -- alongside `browsedMastodonInstances` via `Ports.persistMastodonAccountsAndServers` -- see that
    -- port's own doc. No remove/disconnect UI yet, unlike `browsedMastodonInstances`/
    -- `blueskyAccounts` -- once connected, an account here now survives reloads with no way to clear
    -- it short of clearing site data, an accepted first-pass limitation.
    , mastodonAccounts : List MastodonAccount

    -- The Mastodon sign-in under way, from `MastodonConnectClicked` until its account is added or it fails --
    -- `Nothing` the rest of the time. Starting another replaces it: whatever a replaced attempt still
    -- brings back (popup, code exchange, credentials) is ignored, by its `attempt` number.
    , mastodonConnect : Maybe MastodonConnect
    , mastodonConnectAttempts : Int

    -- Why the last `MastodonConnectClicked` sign-in failed, for the Add Account form's Mastodon tab. Cleared
    -- when another one starts or the form is reopened/switched to another tab.
    , mastodonConnectError : Maybe String

    -- Mastodon instances the user just wants to browse the public timeline of -- no OAuth, no
    -- admin-registered app, no account at all (see `Shared.Federation.Mastodon.fetchPosts`'s own
    -- doc: it's a plain unauthenticated `GET`), the same "just add a host" affordance
    -- `AddServerClicked`'s server strip already offers for real Rellm servers. `enabled` mirrors
    -- `RellmServer.enabled`/`BlueskyAccount.enabled` -- a disabled instance stays in this list (so its
    -- chip keeps showing, switched off) but is dropped from
    -- `Components.Pages.PostsPage.relevantFeedSources`, the same as a disabled `RellmServer` is from
    -- `enabledServers`. Persisted alongside `mastodonAccounts` via `Ports.persistMastodonAccountsAndServers`.
    , browsedMastodonInstances : List BrowsedMastodonInstance

    -- `UI.mastodonBrowseSection`'s "add an instance to browse" `<input>` value -- mirrors
    -- `AddServerForm`'s own text-input-plus-button shape, just without needing a whole record
    -- (`hostInput` there also tracks in-flight validation status, which this has none of -- adding
    -- a browsed instance is instant, synchronous, and can't fail, unlike adding a real server).
    , browseMastodonInstanceInput : String

    -- Bluesky accounts connected via the Bluesky tab's form (see
    -- `BlueskyConnectClicked`/`GotBlueskyConnectResult`) -- persisted via
    -- `Ports.persistBlueskyAccounts`, same as `mastodonAccounts`/`browsedMastodonInstances` are via
    -- `Ports.persistMastodonAccountsAndServers` (see that port's own doc).
    , blueskyAccounts : List BlueskyAccount

    -- Bluesky AppViews (`public.api.bsky.app`, i.e. "bsky.app", by default) being browsed anonymously,
    -- with no account at all -- the Bluesky counterpart of `browsedMastodonInstances`, and so
    -- (unlike `blueskyAccounts`, which are PDS logins) shown in the server strip as a
    -- `CombinedBlueskyAppView`. At most one Bluesky source (an AppView here, or an account in
    -- `blueskyAccounts`) is enabled at a time -- both read the same global network -- and enabling
    -- either disables the other kind (see `BlueskyAppViews.disableAll`/`enableOnly` and
    -- `BlueskyAccounts.disableOtherBlueskyAccounts`); disabling one deliberately does _not_ re-enable
    -- the other. Persisted alongside `blueskyAccounts` via `Ports.persistBlueskyAccounts` (see
    -- `persistBluesky`).
    , blueskyAppViews : List BlueskyAppView

    -- The Bluesky tab's own handle/App Password fields -- always present (unlike the `Maybe` this
    -- used to be, back when this form's own open/closed state was tracked independently of the
    -- Rellm/Mastodon ones -- see `addAccountServerFormType`), but only rendered/reachable while
    -- `addAccountServerFormType == Just BlueskyAccountFormType`. See `BlueskyConnectForm`'s own doc.
    , blueskyConnectForm : BlueskyConnectForm
    }


{-| A Mastodon sign-in under way (`Model.mastodonConnect`). `appServer` is the Rellm server whose admin registered the
app it uses, if any, and so the only one that can exchange its code.
-}
type alias MastodonConnect =
    { attempt : Int
    , instanceHost : String
    , appServer : Maybe RellmServers.Connection
    }


type Msg
    = TabSelected Tab
    | DebugTabMsg DebugTab.Msg
    | ServerChanged String
    | UsernameChanged String
    | PasswordChanged String
    | PasswordVisibilityToggled
    | LoginClicked
    | CreateAccountClicked
    | ChooseLoginClicked
    | ChooseCreateAccountClicked
    | NewAccountBackClicked
    | HideAddAccountFormClicked
    | ContactAuthMsg ContactAuth.Msg
    | SendLoginCodeClicked
    | SubmitLoginCodeClicked
    | ResendCreateCodeClicked
    | CreateAccountInsteadClicked
    | GotCreateAccountServerInfo (Result Grpc.Error ( Connection, ServerConfiguration ))
    | GotCreateAccountModalViewport (Result Dom.Error Dom.Viewport)
    | AccessTokenResponseReceived RellmAccount AccessTokenResponse
    | KeepSessionsFresh Time.Posix
    | GotSessionKeptFresh String RellmAccount (Result Grpc.Error ( RellmAccount, AccessTokenResponse ))
    | CreateAccountModalScrolled Bool
    | ConfirmCreateAccountClicked
    | GotCreateAccountAcceptedTime Time.Posix
    | CancelCreateAccountClicked
    | GotPolicyPromptConfiguration String (Result Grpc.Error ServerConfiguration)
    | GotPolicyModalViewport (Result Dom.Error Dom.Viewport)
    | PolicyModalScrolled Bool
    | AcceptPoliciesClicked
    | RetryPolicyLoadClicked
    | GotPoliciesAccepted String (Result Grpc.Error ( RellmAccount, User ))
    | DeclinePoliciesClicked
    | GotAuthResult Int (Result Grpc.Error ( Connection, ServerConfiguration, RefreshTokenResponse ))
    | FederatedAccountReceived RellmAccount
    | GotReconnectResult String Bool Bool (Result Grpc.Error ( Connection, ServerConfiguration ))
    | GotMainServerResult (Result Grpc.Error ( Connection, ServerConfiguration ))
    | AccountsAndServersBroadcastReceived Decode.Value
    | BlueskyAccountsBroadcastReceived Decode.Value
    | MastodonAccountsAndServersBroadcastReceived Decode.Value
    | ToggleAccountEnabled String
    | RemoveAccountClicked String
    | ToggleServerEnabled String
    | ReconnectServerClicked String
    | AddServerClicked
    | GotNewServerResult (Result Grpc.Error ( Connection, ServerConfiguration ))
    | ToggleRecommendedServersExpanded
    | EnsureServerPreviews (List String)
    | GotRecommendedServerConfig String (Result Grpc.Error ( Connection, ServerConfiguration ))
    | RecommendedServerClicked String
    | GotRecommendedServerAddResult String (Result Grpc.Error ( Connection, ServerConfiguration ))
    | RemoveServerClicked String
    | ToggleAccountsPanel
    | CloseAccountsPanel
    | AccountAvatarClicked RellmAccount
    | FederatedAccountClicked String
    | CloseFocusedAccount
    | ContactMethodsMenuToggled
    | ContactMethodPhoneEditClicked
    | ContactMethodPhoneInputChanged String
    | ContactMethodPhoneVisibilityChanged String
    | ContactMethodPhoneCancelClicked
    | ContactMethodPhoneHistoryToggled
    | ContactMethodEmailEditClicked
    | ContactMethodEmailInputChanged String
    | ContactMethodEmailVisibilityChanged String
    | ContactMethodEmailCancelClicked
    | ContactMethodEmailHistoryToggled
    | ContactMethodPhoneVerificationCodeChanged String
    | ContactMethodPhoneVerificationCooldownElapsed
    | GotContactMethodPhoneSaveResult (Result Grpc.Error User)
    | GotContactMethodEmailSaveResult (Result Grpc.Error User)
    | GotContactMethodPhoneConsentResult (Result Grpc.Error User)
    | GotContactMethodEmailConsentResult (Result Grpc.Error User)
    | GotContactMethodStartPhoneVerificationResult (Result Grpc.Error ContactMethod)
    | GotContactMethodVerifyPhoneCodeResult (Result Grpc.Error ContactMethod)
    | ShowAddAccountFormClicked
    | ReauthenticateButtonClicked RellmAccount
    | GotPermissionsRefresh String (Result Grpc.Error ( RellmAccount, User ))
    | GotServerPermissionsRefresh (List ( String, Result Grpc.Error ( RellmAccount, User ) ))
    | MainServerSelected String
    | ResetMainFrontendHost
    | ServerChipClicked String
    | MastodonServerChipClicked String
    | BlueskyAppViewChipClicked
    | RenameServerClicked String String
    | GotRenameServerResult (Result Grpc.Error ( RellmAccount, ServerConfiguration ))
    | ChangeServerShortNameClicked String String
    | GotChangeServerShortNameResult (Result Grpc.Error ( RellmAccount, ServerConfiguration ))
    | GotServerConfigSaveResult String ServerConfiguration
    | SetCustomCssPreview (Maybe CustomCSSConfiguration)
    | CustomCssSaved String CustomCSSConfiguration
    | GotDevCustomCss String (Result Grpc.Error CustomCSSConfiguration)
    | GotMainServerCustomCss String (Result Grpc.Error CustomCSSConfiguration)
    | FocusInput String
    | ClearFieldClicked String Msg
    | ServerConnected RellmServer
    | MoveAccountItemUpClicked String
    | MoveAccountItemDownClicked String
    | GotPreMoveAccountItemPositions String String (Result Dom.Error ( Dom.Element, Dom.Element ))
    | AccountDragMsg UI.Drag.Msg
    | ServerDragMsg UI.Drag.Msg
    | MoveServerFeedItemLeftClicked String
    | MoveServerFeedItemRightClicked String
    | GotPreMoveServerFeedItemPositions String String (Result Dom.Error ( Dom.Element, Dom.Element ))
    | AnimateMove Animation.Msg
    | AccountItemMoveSettled String
    | ServerFeedItemMoveSettled String
    | FinishRemoveAccount String
    | FinishRemoveServer String
    | AnimateItemFlip Animation.Msg
    | EnableNotificationsClicked RellmAccount
    | DisableNotificationsClicked RellmAccount
    | PushSubscriptionPortReceived Decode.Value
    | GotRegisterPushSubscriptionResult String (Result Grpc.Error ( RellmAccount, PushSubscription ))
    | GotUnregisterPushSubscriptionResult String (Result Grpc.Error RellmAccount)
    | GotPushReregisterResult String (Result Grpc.Error ( RellmAccount, PushSubscription ))
    | PushReregisterRetryDue String
    | PushSubscriptionCheckReceived Decode.Value
    | GotPushSubscriptionStatusResult String String Bool (Result Grpc.Error ( RellmAccount, GetPushSubscriptionStatusResponse ))
    | PushSubscriptionChangeReceived Decode.Value
    | DismissFederatedSignInNotice
    | MastodonConnectClicked String
    | GotMastodonLoginResult Decode.Value
    | GotMastodonCodeExchanged Int String (Result Grpc.Error ExchangeMastodonCodeResponse)
    | GotMastodonVerifyCredentialsResult Int MastodonAccounts.MastodonLoginResult (Result Http.Error MastodonAccounts.MastodonProfile)
    | MastodonAccountRefreshed MastodonAccounts.MastodonAccount
    | MarkMastodonAccountNeedsReauth String String
    | AddAccountServerFormTypeSelected AccountOrServerFormType
    | BlueskyHandleChanged String
    | BlueskyAppPasswordChanged String
    | BlueskyConnectClicked
    | GotBlueskyConnectResult (Result Http.Error BlueskyAccount)
    | GotBlueskyProfileResult String (Result Http.Error BlueskyAccounts.BlueskyProfile)
    | RemoveBlueskyAccountClicked String
    | FinishRemoveBlueskyAccount String
    | ToggleBlueskyAccountEnabled String
    | BlueskyAccountRefreshed BlueskyAccount
    | MarkBlueskyAccountNeedsReauth String String
    | ReconnectBlueskyAccountClicked String
    | BrowseMastodonInstanceInputChanged String
    | BrowseMastodonInstanceClicked
    | RecommendedMastodonServerClicked String
    | GotMastodonInstanceInfoResult String (Result Http.Error MastodonInstanceInfo)
    | RemoveBrowsedMastodonInstanceClicked String
    | FinishRemoveBrowsedMastodonInstance String
    | ToggleBrowsedMastodonInstanceEnabled String
    | AddBlueskyAppViewClicked String
    | ToggleBlueskyAppViewEnabled String
    | RemoveBlueskyAppViewClicked String
    | FinishRemoveBlueskyAppView String
    | NoOp


{-| The Bluesky tab's own handle/App Password fields and submit status -- see
`Model.blueskyConnectForm`'s own doc for why this is no longer wrapped in a `Maybe`. Reset back to
`emptyBlueskyConnectForm` on a successful `GotBlueskyConnectResult`, same as `newAccountType`
clearing on a successful `GotAuthResult`.
-}
type alias BlueskyConnectForm =
    { handle : String
    , appPassword : String
    , status : FormStatus
    }


emptyBlueskyConnectForm : BlueskyConnectForm
emptyBlueskyConnectForm =
    { handle = "", appPassword = "", status = Idle }



-- `RellmServer`/`ConnectedServer`/`Branding`/`Connection` all live in `RellmServers` now -- see
-- that module's own docs.


type FormStatus
    = Idle
    | Submitting
    | Errored String


{-| Which of the two flows `Model.newAccountType` is mid-way through --
picked by `ChooseLoginClicked`/`ChooseCreateAccountClicked` -- so the Password
field (see `UI.addAccountForm`) knows whether to ask the browser for a
"new-password" (with generation offered) or a "current-password" (with saved
passwords offered) autofill.
-}
type NewAccountType
    = CreateNewAccount
    | LoginToAccount


{-| Which of the three tabs `UI.addAccountServerForm` -- the one merged "Add Account/Server" area,
replacing what used to be three separate forms/toggles (`addAccountFormExpanded`'s Rellm form, the
"+ Bluesky Account" button/form, the "+ Mastodon Server" button/form, and the former
`mastodonServersStrip`'s own "Connect" buttons for admin-registered instances) -- is currently
showing. See
`Model.addAccountServerFormType`'s own doc for how "which tab, or none at all" is actually modeled.
-}
type AccountOrServerFormType
    = RellmServerFormType
    | MastodonServerFormType
    | BlueskyAccountFormType


{-| Which of the Accounts Panel's tabs (see `UI.elm`'s `accountsPanel`/
`accountsPanelTabBar`) is showing -- `TabAccountsAndServers` is the default (and only
one always shown, along with `TabUserPreferences`; `TabDebug` only appears once `UI.elm`'s
`debugCount`/`hasAdminAccount` say there's something to show). Named inverted from
`Shared.AccountsPanel.DebugTab` (`TabDebug`, not `DebugTab`), mirroring
`Components.Pages.ServerInformationPage`'s own `Tab`/`TabAbout`/`TabTheme`/etc.
-}
type Tab
    = TabAccountsAndServers
    | TabUserPreferences
    | TabDebug


type alias AccountForm =
    { server : String
    , username : String
    , password : String
    , status : FormStatus

    -- Whether the password field (see `UI.addAccountForm`) is currently
    -- rendered as plain text rather than masked -- toggled by its "show
    -- password" button (`PasswordVisibilityToggled`).
    , showPasswordAsText : Bool
    }


{-| The policy confirmation modal's own pending state, captured when
`ChooseCreateAccountClicked` first resolves the server (see
`GotCreateAccountServerInfo`) rather than re-read from `accountForm` later --
so the modal (and the `AcceptedCreateAccount` it produces) always names the
username that was on screen at the moment "Create Account" was clicked, even
if the form's fields somehow changed while the confirmation step
(`UI.createAccountConfirmationModal`) was up. There's no password here yet --
this step happens _before_ the Password field even renders (see
`Model.newAccountType`).
-}
type alias PendingCreateAccount =
    { server : RellmServer
    , username : String

    -- Whether the user has scrolled the confirmation modal's policy text
    -- (see `UI.createAccountConfirmationModal`) to its bottom -- or it never
    -- needed scrolling in the first place, per `GotCreateAccountModalViewport`
    -- -- gating the modal's own "Accept and Continue" button so it can't be
    -- clicked past unread policy text.
    , reachedBottom : Bool
    }


{-| What's kept around once the user's actually accepted the policies
(`ConfirmCreateAccountClicked`, "Accept and Continue") -- from then on, until
the real `CreateAccount` RPC fires (`CreateAccountClicked`, now the Password
field's own submit) or the flow's abandoned (`NewAccountBackClicked`,
`setServerField`, a successful `GotAuthResult`), `server`/`username` are read
from here rather than `accountForm`, same reasoning as `PendingCreateAccount`.

`acceptedAt` is the click time of "Accept and Continue" itself, captured via
`Time.now` (see `GotCreateAccountAcceptedTime`) -- not yet sent with the
`CreateAccount` RPC (the API has no field for it), but kept on hand ready for
when it does.

-}
type alias AcceptedCreateAccount =
    { server : RellmServer
    , username : String
    , acceptedAt : Maybe Time.Posix

    -- The versions of the policies that were shown, recorded with the new account.
    , privacyPolicyUpdatedAt : Maybe Timestamp
    , mediaPolicyUpdatedAt : Maybe Timestamp
    }


{-| The "our policies changed" dialog (`UI.policyUpdateModal`). `info` is `Nothing` while the
server's current policies are still being read.
-}
type alias PolicyPrompt =
    { accountId : String
    , server : RellmServer
    , username : String
    , pending : PendingPolicies
    , info : Maybe ServerInfo
    , reachedBottom : Bool
    , submitting : Bool
    , error : Maybe String
    }


policyModalBodyId : String
policyModalBodyId =
    "policy-update-modal-body"


{-| Remembers (or forgets) what `user` says the account has to accept.
-}
notePendingPolicies : String -> User -> Model -> Model
notePendingPolicies accId user model =
    { model
        | pendingPolicies =
            case user.pendingPolicies of
                Just pending ->
                    Dict.insert accId pending model.pendingPolicies

                Nothing ->
                    Dict.remove accId model.pendingPolicies
    }


noteRefreshedPolicies : ( String, Result Grpc.Error ( RellmAccount, User ) ) -> Model -> Model
noteRefreshedPolicies ( accId, result ) model =
    case result of
        Ok ( _, user ) ->
            notePendingPolicies accId user model

        Err _ ->
            model


{-| Reads the current text of the policies the prompt asks about.
-}
loadPolicies : String -> RellmServers.Connection -> Cmd Msg
loadPolicies accId connection =
    Grpc.new Rellm.getServerConfiguration {}
        |> Grpc.setHost (RellmServers.connectionUrl connection)
        |> Grpc.toTask
        |> Task.attempt (GotPolicyPromptConfiguration accId)


{-| Opens the policy prompt for the first signed-in, enabled account with something to accept,
unless one is already open for such an account, and reads that server's current policies.
-}
openPolicyPrompt : Model -> ( Model, Cmd Msg )
openPolicyPrompt model =
    let
        due : RellmAccount -> Bool
        due account =
            account.enabled && not account.needsPassword && Dict.member (rellmAccountId account) model.pendingPolicies

        openStillDue : Bool
        openStillDue =
            case model.policyPrompt of
                Just prompt ->
                    List.any (\a -> rellmAccountId a == prompt.accountId && due a) model.accounts

                Nothing ->
                    False
    in
    if openStillDue then
        ( model, Cmd.none )

    else
        let
            next : Maybe ( RellmAccount, RellmServer, PendingPolicies )
            next =
                model.accounts
                    |> List.filter due
                    |> List.filterMap
                        (\account ->
                            Maybe.map2 (\server pending -> ( account, server, pending ))
                                (model.servers |> List.filter (\s -> s.frontendHost == account.server && s.connected /= Nothing) |> List.head)
                                (Dict.get (rellmAccountId account) model.pendingPolicies)
                        )
                    |> List.head
        in
        case next of
            Just ( account, server, pending ) ->
                case RellmServers.connectionOf server of
                    Just connection ->
                        ( { model
                            | policyPrompt =
                                Just
                                    { accountId = rellmAccountId account
                                    , server = server
                                    , username = account.username
                                    , pending = pending
                                    , info = Nothing
                                    , reachedBottom = False
                                    , submitting = False
                                    , error = Nothing
                                    }
                          }
                        , loadPolicies (rellmAccountId account) connection
                        )

                    Nothing ->
                        ( { model | policyPrompt = Nothing }, Cmd.none )

            Nothing ->
                ( { model | policyPrompt = Nothing }, Cmd.none )


acceptPolicies : PolicyPrompt -> ServerInfo -> RellmAccount -> Cmd Msg
acceptPolicies prompt info account =
    case RellmServers.connectionOf prompt.server of
        Just connection ->
            RellmAccounts.performWithRellmAccount
                connection
                account
                (\accessToken ->
                    Grpc.new Rellm.acceptPolicies
                        { privacyPolicyUpdatedAt = Maybe.andThen (\_ -> info.privacyPolicyUpdatedAt) prompt.pending.privacyPolicyUpdatedAt
                        , mediaPolicyUpdatedAt = Maybe.andThen (\_ -> info.mediaPolicyUpdatedAt) prompt.pending.mediaPolicyUpdatedAt
                        }
                        |> Grpc.setHost (RellmServers.connectionUrl connection)
                        |> RellmServers.withAccessToken (Just accessToken)
                        |> Grpc.toTask
                )
                |> Task.attempt (GotPoliciesAccepted prompt.accountId)

        Nothing ->
            Cmd.none


{-| The "Add Server" control's own status -- separate from `AccountForm`'s
since adding a server (an unauthenticated `GetServerConfiguration` probe) and
logging in are independent flows that can be in-flight/erroring independently.
The host being added is `AccountForm.server` itself -- the Server field is
shared between the two flows (see `AddServerClicked`).
-}
type alias AddServerForm =
    { status : FormStatus
    }



-- `Token` lives in `RellmAccounts` now -- see that module's own doc.


type alias Flags =
    Decode.Value


type alias PersistedState =
    { accounts : List RellmAccount
    , servers : List PersistedRellmServer

    -- `Model.pushEnabledAccounts`. Absent in state written before it existed (no account had
    -- notifications remembered then, and the server's own status check re-learns the ones that did).
    , pushAccounts : List String
    }


{-| Identifies "act as this account (if any) on this server" by identity --
`( maybe userId, hostname )` -- rather than a live `RellmAccount`/`RellmServer`
snapshot: `( Nothing, host )` means anonymous on `host`; `( Just userId,
host )` means that specific (must be enabled) account. Resolved fresh
against the current `Model` inside `performWithAccountServer`/
`performWithOptionalAccountServer`, so callers elsewhere in the app (see
`Components.PostCard`, `Components.Users`, `Shared.MarkdownPanel`) can store
just this pair -- e.g. across a page's own `Model` -- rather than a copy of
`RellmAccount`/`RellmServer` that can go stale, and never need to know how tokens get
refreshed/persisted (`AccessTokenResponseReceived`) at all.
-}
type alias MaybeAccountServer =
    ( Maybe String, String )


{-| The DOM `id` a combined account item row is rendered with (see `UI.accountRow`/
`UI.mastodonAccountRow`/`UI.blueskyAccountRow`), keyed by its `combinedAccountItemKey` -- purely so
`MoveAccountItemUpClicked`/`MoveAccountItemDownClicked` can measure its position before/after a
reorder (`Browser.Dom.getElement`) to drive its `UI.Flip` slide.
-}
accountRowDomId : String -> String
accountRowDomId key =
    "account-row-" ++ escapeCSSClass key


{-| Whether `account` may enable Web Push notifications from this browser: its server must advertise
the same VAPID public key as the server this app is running from (`browsingHost`, or
`mainFrontendHost` when that was corrected to a CDN's public host -- see
`RellmServers.sharesPushKeyWithAnchor`). The browser's one push subscription is bound to that key,
so any server sharing it can register the same subscription; one with a different key (or none)
can't, since there's no second subscription to give it. `UI.pushNotificationsMenuItem` shows its
toggle only for accounts this returns `True` for.
-}
canUsePushNotifications : Model -> RellmAccount -> Bool
canUsePushNotifications model account =
    RellmServers.sharesPushKeyWithAnchor model.servers [ model.browsingHost, model.mainFrontendHost ] account.server


{-| Whether `account` is the one whose avatar popover menu is currently open (see
`Model.focusedAccount`) -- compared by `rellmAccountId` rather than structural equality, so a
popover stays open across e.g. a permissions refresh landing mid-open and changing some other field
on the same account.
-}
isFocusedAccount : Model -> RellmAccount -> Bool
isFocusedAccount model account =
    model.focusedAccount
        |> Maybe.map (\focused -> rellmAccountId focused == rellmAccountId account)
        |> Maybe.withDefault False


{-| `model.focusedAccount`'s own entry in `model.accounts`, looked up fresh by `rellmAccountId`
rather than trusting `focusedAccount`'s own (possibly stale, see that field's own doc) copy --
`applyPermissionsRefreshResult`/`GotContactMethodPhoneSaveResult`/etc. can all update `model.accounts`
out from under an already-open menu, and reading straight from `focusedAccount` instead would silently
seed an edit from (or clobber a save back onto) out-of-date `phone`/`email`/`username`/etc.
-}
freshFocusedAccount : Model -> Maybe RellmAccount
freshFocusedAccount model =
    model.focusedAccount
        |> Maybe.andThen (\focused -> model.accounts |> List.filter (\a -> rellmAccountId a == rellmAccountId focused) |> List.head)


{-| Puts `focusedAccountContactMethods` back in lockstep with `focusedAccount` -- called (after
`focusedAccount` itself has already been updated in the same record literal) everywhere that field
changes (`AccountAvatarClicked`/`CloseFocusedAccount`/`CloseAccountsPanel`/`ToggleAccountsPanel`'s
closing branch): `Just RellmAccounts.emptyRellmContactMethods` if a (possibly different) account is
now focused, `Nothing` if none is -- either way, none of the old contact-methods state makes sense
once the account it was editing is no longer the one in view.
-}
resetFocusedAccountContactMethods : Model -> Model
resetFocusedAccountContactMethods model =
    { model | focusedAccountContactMethods = model.focusedAccount |> Maybe.map (\_ -> RellmAccounts.emptyRellmContactMethods) }


{-| `focusedAccountContactMethods`'s current value, defaulted -- since that field is only ever
`Nothing` when `focusedAccount` itself is (see `resetFocusedAccountContactMethods`), every
`ContactMethod*` `Msg` handler that only touches one field of it reads the current whole record
through this (rather than pattern-matching `Maybe` at every call site) before writing back
`Just { current | ... }`.
-}
currentFocusedAccountContactMethods : Model -> RellmContactMethods
currentFocusedAccountContactMethods model =
    model.focusedAccountContactMethods |> Maybe.withDefault RellmAccounts.emptyRellmContactMethods


{-| Folds a freshly-saved `User`'s `phone`/`email` back into whichever `RellmAccount` in
`model.accounts` matches `model.focusedAccount` -- the "Contact Methods" counterpart of
`applyPermissionsRefreshResult`, but for a single field pair rather than a whole permissions
refresh, and sourced from an `UpdateUser` response rather than `GetCurrentUser`. A no-op if
`focusedAccount` is somehow unset by the time a save result lands (the menu was closed mid-request).
-}
updateFocusedAccountFromUser : User -> Model -> Model
updateFocusedAccountFromUser updatedUser model =
    case freshFocusedAccount model of
        Just account ->
            { model | accounts = RellmAccounts.upsertRellmAccount { account | phone = updatedUser.phone, email = updatedUser.email, hasPassword = updatedUser.hasPassword } model.accounts }

        Nothing ->
            model


{-| Like `updateFocusedAccountFromUser`, but for the phone-verification flow's own
`StartContactMethodVerification`/`VerifyContactMethod` responses, which echo back just the updated
Phone `ContactMethod` rather than a whole `User`.
-}
updateFocusedAccountPhone : ContactMethod -> Model -> Model
updateFocusedAccountPhone updatedContactMethod model =
    case freshFocusedAccount model of
        Just account ->
            { model | accounts = RellmAccounts.upsertRellmAccount { account | phone = Just updatedContactMethod } model.accounts }

        Nothing ->
            model


{-| The DOM `id` a combined server feed item chip (server or browsed Mastodon instance -- see
`CombinedServerFeedItem`) is rendered with, keyed by its `combinedServerFeedItemKey` -- the
`UI.Flip.Horizontal` counterpart of `accountRowDomId`, for `MoveServerFeedItemLeftClicked`/
`MoveServerFeedItemRightClicked`.
-}
serverFeedItemChipDomId : String -> String
serverFeedItemChipDomId key =
    "server-chip-" ++ escapeCSSClass key


{-| `UI.Drag`'s view of the combined account list: a vertical column where the `mainFrontendHost`
server's accounts (always the leading group -- see `combinedAccountItems`) and everyone else's are
separate groups, since an account can't be dragged across that boundary (the arrows hide there too).
-}
accountDragConfig : Model -> UI.Drag.Config
accountDragConfig model =
    let
        mainKeys : List String
        mainKeys =
            model.accounts
                |> List.filter (\a -> a.server == model.mainFrontendHost)
                |> List.map (\a -> "account:" ++ rellmAccountId a)
    in
    { axis = UI.Flip.Vertical
    , owner = "accounts-list"
    , domId = accountRowDomId
    , keys = combinedAccountItems model |> List.map combinedAccountItemKey
    , groupOf =
        \key ->
            if List.member key mainKeys then
                "main"

            else
                "other"
    }


{-| `UI.Drag`'s view of the combined server feed strip: a horizontal row where the pinned
`mainFrontendHost` server is a group of one, so nothing is ever dragged past it.
-}
serverDragConfig : Model -> UI.Drag.Config
serverDragConfig model =
    { axis = UI.Flip.Horizontal
    , owner = "servers-strip"
    , domId = serverFeedItemChipDomId
    , keys = combinedServerFeedItems model |> List.map combinedServerFeedItemKey
    , groupOf =
        \key ->
            if key == "server:" ++ model.mainFrontendHost then
                "pinned"

            else
                "movable"
    }


{-| Writes a dragged-into `newKeys` order back as `sortOrder`s: within each `groupOf` group, the group's
existing `sortOrder` values (sorted) are handed out to its items in their new order -- so unlike a
single adjacent swap (`swapSortOrders`), any number of items can move at once, and items of other
groups, and the values they hold, are untouched.
-}
applyDraggedOrder : SortOrderSpace -> (String -> String) -> List String -> List String -> Model -> Model
applyDraggedOrder space groupOf oldKeys newKeys model =
    let
        groups : List String
        groups =
            oldKeys |> List.map groupOf |> Set.fromList |> Set.toList

        inGroup : String -> List String -> List String
        inGroup group =
            List.filter (\key -> groupOf key == group)

        reorderGroup : String -> Model -> Model
        reorderGroup group current =
            let
                oldGroup : List String
                oldGroup =
                    inGroup group oldKeys

                newGroup : List String
                newGroup =
                    inGroup group newKeys
            in
            if oldGroup == newGroup then
                current

            else
                let
                    sortOrders : List Int
                    sortOrders =
                        oldGroup |> List.filterMap (\key -> space.itemSortOrder key model) |> List.sort
                in
                List.map2 Tuple.pair newGroup sortOrders
                    |> List.foldl (\( key, sortOrder ) -> space.setItemSortOrder key sortOrder) current
    in
    List.foldl reorderGroup model groups


persistIfReordered : List UI.Drag.Output -> Model -> Cmd Msg
persistIfReordered outputs model =
    if List.any isReordered outputs then
        persistCombinedItemOrder model

    else
        Cmd.none


isReordered : UI.Drag.Output -> Bool
isReordered output =
    case output of
        UI.Drag.Reordered _ ->
            True

        UI.Drag.Slide _ ->
            False


{-| The bookkeeping any reorderable combined-item list built from several otherwise-separate
`Model` lists (`CombinedServerFeedItem`'s server strip, `CombinedAccountItem`'s account list) needs
around its own shared `sortOrder` space: how to read/write one item's `sortOrder` by its own kind of
key, and every _non-main_ item's current `sortOrder` (for `nextFrontSortOrderIn`/`nextBackSortOrderIn`).
Pulled out so the actual swap/next-front/next-back arithmetic is written once instead of twice, even
though each space still has to dispatch into its own, differently-shaped `Model` fields to actually
read or write anything -- see `serverFeedItemSortOrderSpace`/`accountItemSortOrderSpace`, the two
concrete instances.
-}
type alias SortOrderSpace =
    { itemSortOrder : String -> Model -> Maybe Int
    , setItemSortOrder : String -> Int -> Model -> Model
    , nonMainSortOrders : Model -> List Int
    }


{-| Reorders two adjacent items of the same `SortOrderSpace` by swapping their `sortOrder` values --
not their position in whichever underlying list each happens to live in, since e.g. a Rellm server
and a browsed Mastodon instance swapping places can't be expressed as a move within either list
alone. A no-op if either key's current item can't be found.
-}
swapSortOrders : SortOrderSpace -> String -> String -> Model -> Model
swapSortOrders space keyA keyB model =
    case ( space.itemSortOrder keyA model, space.itemSortOrder keyB model ) of
        ( Just orderA, Just orderB ) ->
            model
                |> space.setItemSortOrder keyA orderB
                |> space.setItemSortOrder keyB orderA

        _ ->
            model


{-| The `sortOrder` a brand-new item in `space` should get so it appears first -- "just after the
main item" -- among every other movable item in that same space. One less than the current lowest,
or `-1` if there's nothing else yet.
-}
nextFrontSortOrderIn : SortOrderSpace -> Model -> Int
nextFrontSortOrderIn space model =
    (space.nonMainSortOrders model |> List.minimum |> Maybe.withDefault 0) - 1


{-| Like `nextFrontSortOrderIn`, but for an item that should land at the _end_ of `space` instead.
-}
nextBackSortOrderIn : SortOrderSpace -> Model -> Int
nextBackSortOrderIn space model =
    (space.nonMainSortOrders model |> List.maximum |> Maybe.withDefault -1) + 1


{-| A Rellm server, browsed Mastodon instance or browsed Bluesky AppView, as they appear together in
`UI.combinedServerFeedItemsStrip`'s one merged, reorderable chip strip -- the two underlying lists
(`servers`, `browsedMastodonInstances`) stay separate (each persisted through its own port --
`Ports.persistAccountsAndServers`/`persistMastodonAccountsAndServers`), so this is purely a
rendering-time view over both at once, built by `combinedServerFeedItems`. Connected Bluesky
accounts _don't_ appear here -- unlike a Rellm server or a browsed Mastodon instance, a Bluesky
account is a PDS _login_ (connecting _is_ signing in), so it belongs alongside the other accounts
in `CombinedAccountItem`/`UI.accountsList` instead -- see that type's own doc. An anonymously-browsed
Bluesky _AppView_ (`BlueskyAppView`) is the server half of that split, and so does appear here.
-}
type CombinedServerFeedItem
    = CombinedRellmServer RellmServer
    | CombinedMastodonInstance BrowsedMastodonInstance
    | CombinedBlueskyAppView BlueskyAppView


{-| A stable, cross-type identity for one `CombinedServerFeedItem` -- namespaced by kind (`"server:"`/
`"mastodon:"`) so a browsed Mastodon `host` can never collide with a Rellm `frontendHost`, even
though both are plain strings. Used as the shared key for `serverAnimations`/`serverMoveAnimations`
(fade in/out, reorder-slide) and `serverFeedItemChipDomId` (for `UI.Flip.beginReorder`'s DOM
measurement) across both types at once.
-}
combinedServerFeedItemKey : CombinedServerFeedItem -> String
combinedServerFeedItemKey item =
    case item of
        CombinedRellmServer server ->
            "server:" ++ server.frontendHost

        CombinedMastodonInstance instance ->
            "mastodon:" ++ instance.host

        CombinedBlueskyAppView appView ->
            "bluesky-appview:" ++ appView.host


combinedServerFeedItemSortOrder : CombinedServerFeedItem -> Int
combinedServerFeedItemSortOrder item =
    case item of
        CombinedRellmServer server ->
            server.sortOrder

        CombinedMastodonInstance instance ->
            instance.sortOrder

        CombinedBlueskyAppView appView ->
            appView.sortOrder


{-| The full, ordered contents of `UI.combinedServerFeedItemsStrip`: the `mainFrontendHost` server first
(unmovable, same as `sortMainServerFirst` already pins it within `servers` alone), then every other
server and browsed Mastodon instance together, sorted by `sortOrder` ascending -- the one field that
lets two otherwise-separate lists interleave into a single reorderable order (plain adjacent-swap
reordering, as `UI.Flip.moveListItemBy` already does for a single list, can't reach across both of
them on its own). Lower `sortOrder` sorts earlier, i.e. closer to the main server. See
`nextFrontSortOrder`/`nextBackSortOrder` for how a freshly-added item gets one, and
`swapServerFeedItemSortOrders` for how reordering changes them.
-}
combinedServerFeedItems : Model -> List CombinedServerFeedItem
combinedServerFeedItems model =
    let
        ( mainServers, otherServers ) =
            List.partition (\s -> s.frontendHost == model.mainFrontendHost) model.servers

        others : List CombinedServerFeedItem
        others =
            (otherServers |> List.map CombinedRellmServer)
                ++ (model.browsedMastodonInstances |> List.map CombinedMastodonInstance)
                ++ (model.blueskyAppViews |> List.map CombinedBlueskyAppView)
                |> List.sortBy combinedServerFeedItemSortOrder
    in
    (mainServers |> List.map CombinedRellmServer) ++ others


{-| Every non-main item's current `sortOrder`, across both lists -- the main server is excluded
since its `sortOrder` is never meaningful (it's always pinned first regardless of its value), and
including it here would let a stale/arbitrary value skew `nextFrontSortOrder`/`nextBackSortOrder`.
-}
nonMainServerFeedItemSortOrders : Model -> List Int
nonMainServerFeedItemSortOrders model =
    (model.servers |> List.filter (\s -> s.frontendHost /= model.mainFrontendHost) |> List.map .sortOrder)
        ++ (model.browsedMastodonInstances |> List.map .sortOrder)
        ++ (model.blueskyAppViews |> List.map .sortOrder)


{-| Looks up one `CombinedServerFeedItem`'s current `sortOrder` by its `combinedServerFeedItemKey`, across
both underlying lists.
-}
serverFeedItemSortOrder : String -> Model -> Maybe Int
serverFeedItemSortOrder key model =
    combinedServerFeedItems model
        |> List.filter (\item -> combinedServerFeedItemKey item == key)
        |> List.head
        |> Maybe.map combinedServerFeedItemSortOrder


{-| Sets one item's `sortOrder` in place, dispatching to whichever of the two underlying lists its
`combinedServerFeedItemKey` namespace names -- a no-op if `key` doesn't match any current item.
-}
setServerFeedItemSortOrder : String -> Int -> Model -> Model
setServerFeedItemSortOrder key newSortOrder model =
    if String.startsWith "server:" key then
        { model
            | servers =
                List.map
                    (\s ->
                        if "server:" ++ s.frontendHost == key then
                            { s | sortOrder = newSortOrder }

                        else
                            s
                    )
                    model.servers
        }

    else if String.startsWith "bluesky-appview:" key then
        { model
            | blueskyAppViews =
                List.map
                    (\a ->
                        if "bluesky-appview:" ++ a.host == key then
                            { a | sortOrder = newSortOrder }

                        else
                            a
                    )
                    model.blueskyAppViews
        }

    else
        { model
            | browsedMastodonInstances =
                List.map
                    (\i ->
                        if "mastodon:" ++ i.host == key then
                            { i | sortOrder = newSortOrder }

                        else
                            i
                    )
                    model.browsedMastodonInstances
        }


serverFeedItemSortOrderSpace : SortOrderSpace
serverFeedItemSortOrderSpace =
    { itemSortOrder = serverFeedItemSortOrder
    , setItemSortOrder = setServerFeedItemSortOrder
    , nonMainSortOrders = nonMainServerFeedItemSortOrders
    }


{-| The `sortOrder` a brand-new item (a manually-added server, a newly-browsed Mastodon instance)
should get so it appears first -- "just after the main server" -- among every other movable item,
same as adding a server used to prepend it to `servers` before `sortOrder` existed.
-}
nextFrontSortOrder : Model -> Int
nextFrontSortOrder model =
    nextFrontSortOrderIn serverFeedItemSortOrderSpace model


{-| Like `nextFrontSortOrder`, but for an item that should land at the _end_ instead -- mirrors
`RellmServers.upsertRellmServerAppend`'s pre-`sortOrder` append-to-end behavior, still used for a server discovered via
federation recommendations rather than added deliberately (see `GotReconnectResult`'s `appendToEnd`).
-}
nextBackSortOrder : Model -> Int
nextBackSortOrder model =
    nextBackSortOrderIn serverFeedItemSortOrderSpace model


swapServerFeedItemSortOrders : String -> String -> Model -> Model
swapServerFeedItemSortOrders =
    swapSortOrders serverFeedItemSortOrderSpace


{-| A Rellm account, connected Mastodon account, or connected Bluesky account, as they appear
together in `UI.accountsList`'s one merged, reorderable vertical list -- the three underlying lists
(`accounts`, `mastodonAccounts`, `blueskyAccounts`) stay separate (each persisted through its own
port), so this is purely a rendering-time view over all three at once, built by
`combinedAccountItems`. Mirrors `CombinedServerFeedItem` in every way that matters -- see that
type's own doc -- just one level down: a server/instance is something the app merely _watches_
(browses/federates with), while every kind here is something the app is _signed in as_.
-}
type CombinedAccountItem
    = CombinedRellmAccount RellmAccount
    | CombinedMastodonAccount MastodonAccount
    | CombinedBlueskyAccount BlueskyAccount


{-| A stable, cross-type identity for one `CombinedAccountItem` -- namespaced by kind (`"account:"`/
`"mastodon-account:"`/`"bluesky:"`) so none of the three can ever collide with each other, even
though all three ultimately key off plain strings. Used as the shared key for
`accountAnimations`/`moveAnimations` (fade in/out, reorder-slide) and `accountRowDomId` (for
`UI.Flip.beginReorder`'s DOM measurement) across all three types at once.
-}
combinedAccountItemKey : CombinedAccountItem -> String
combinedAccountItemKey item =
    case item of
        CombinedRellmAccount account ->
            "account:" ++ rellmAccountId account

        CombinedMastodonAccount account ->
            "mastodon-account:" ++ account.instanceHost ++ "|" ++ account.username

        CombinedBlueskyAccount account ->
            "bluesky:" ++ account.handle


combinedAccountItemSortOrder : CombinedAccountItem -> Int
combinedAccountItemSortOrder item =
    case item of
        CombinedRellmAccount account ->
            account.sortOrder

        CombinedMastodonAccount account ->
            account.sortOrder

        CombinedBlueskyAccount account ->
            account.sortOrder


{-| The full, ordered contents of `UI.accountsList`: every account on `mainFrontendHost` first (see
`sortMainServerAccountsFirst`), sorted among themselves by `sortOrder`, then every other Rellm
account, connected Mastodon account, and connected Bluesky account together, also sorted by
`sortOrder` ascending -- the one field that lets three otherwise-separate lists interleave into a
single reorderable order. See `nextFrontAccountSortOrder`/`nextBackAccountSortOrder` for how a
freshly-added item gets one, and `swapAccountItemSortOrders` for how reordering changes them.
-}
combinedAccountItems : Model -> List CombinedAccountItem
combinedAccountItems model =
    let
        ( mainAccounts, otherAccounts ) =
            List.partition (\a -> a.server == model.mainFrontendHost) model.accounts

        mainItems : List CombinedAccountItem
        mainItems =
            mainAccounts |> List.sortBy .sortOrder |> List.map CombinedRellmAccount

        otherItems : List CombinedAccountItem
        otherItems =
            (otherAccounts |> List.map CombinedRellmAccount)
                ++ (model.mastodonAccounts |> List.map CombinedMastodonAccount)
                ++ (model.blueskyAccounts |> List.map CombinedBlueskyAccount)
                |> List.sortBy combinedAccountItemSortOrder
    in
    mainItems ++ otherItems


{-| Every non-main item's current `sortOrder`, across all three lists -- mirrors
`nonMainServerFeedItemSortOrders`'s own reasoning, except main-server _accounts_ aren't excluded for
the same "never meaningful" reason (there can be more than one, and they're still individually
reorderable amongst themselves -- see `combinedAccountItems`); they're excluded purely so a fresh
non-main item's `sortOrder` doesn't get skewed by whatever range the main group happens to occupy.
-}
nonMainAccountItemSortOrders : Model -> List Int
nonMainAccountItemSortOrders model =
    (model.accounts |> List.filter (\a -> a.server /= model.mainFrontendHost) |> List.map .sortOrder)
        ++ (model.mastodonAccounts |> List.map .sortOrder)
        ++ (model.blueskyAccounts |> List.map .sortOrder)


{-| Looks up one `CombinedAccountItem`'s current `sortOrder` by its `combinedAccountItemKey`, across
all three underlying lists.
-}
accountItemSortOrder : String -> Model -> Maybe Int
accountItemSortOrder key model =
    combinedAccountItems model
        |> List.filter (\item -> combinedAccountItemKey item == key)
        |> List.head
        |> Maybe.map combinedAccountItemSortOrder


{-| Sets one item's `sortOrder` in place, dispatching to whichever of the three underlying lists its
`combinedAccountItemKey` namespace names -- a no-op if `key` doesn't match any current item.
-}
setAccountItemSortOrder : String -> Int -> Model -> Model
setAccountItemSortOrder key newSortOrder model =
    if String.startsWith "account:" key then
        { model
            | accounts =
                List.map
                    (\a ->
                        if "account:" ++ rellmAccountId a == key then
                            { a | sortOrder = newSortOrder }

                        else
                            a
                    )
                    model.accounts
        }

    else if String.startsWith "mastodon-account:" key then
        { model
            | mastodonAccounts =
                List.map
                    (\a ->
                        if "mastodon-account:" ++ a.instanceHost ++ "|" ++ a.username == key then
                            { a | sortOrder = newSortOrder }

                        else
                            a
                    )
                    model.mastodonAccounts
        }

    else
        { model
            | blueskyAccounts =
                List.map
                    (\a ->
                        if "bluesky:" ++ a.handle == key then
                            { a | sortOrder = newSortOrder }

                        else
                            a
                    )
                    model.blueskyAccounts
        }


accountItemSortOrderSpace : SortOrderSpace
accountItemSortOrderSpace =
    { itemSortOrder = accountItemSortOrder
    , setItemSortOrder = setAccountItemSortOrder
    , nonMainSortOrders = nonMainAccountItemSortOrders
    }


{-| The `sortOrder` a brand-new account item (a fresh login/`CreateAccount`, a freshly-connected
Mastodon or Bluesky account) should get so it appears first among every other movable account item
-- mirrors `nextFrontSortOrder`'s own reasoning, one level down (see `CombinedAccountItem`'s doc).
-}
nextFrontAccountSortOrder : Model -> Int
nextFrontAccountSortOrder model =
    nextFrontSortOrderIn accountItemSortOrderSpace model


swapAccountItemSortOrders : String -> String -> Model -> Model
swapAccountItemSortOrders =
    swapSortOrders accountItemSortOrderSpace


{-| Pins the `mainFrontendHost` server (if known yet) at the front of
`servers`, preserving the relative order of everything else -- run
unconditionally after every `update` (see its doc) so this holds both right
after app startup resolves `mainFrontendHost` from `browsingHost`
(`GotMainServerResult`) and whenever it's changed afterward
(`MainServerSelected`/`ResetMainFrontendHost`), without needing to fix up
`servers` by hand at each of those call sites. `UI.serverChip` relies on this
to special-case index `0` as the one, unmovable main server.
-}
sortMainServerFirst : Model -> Model
sortMainServerFirst model =
    let
        ( mainServers, otherServers ) =
            List.partition (\s -> s.frontendHost == model.mainFrontendHost) model.servers
    in
    { model | servers = mainServers ++ otherServers }


{-| Same idea as `sortMainServerFirst`, for `accounts` -- pins every account on the
`mainFrontendHost` server at the front, preserving the relative order of everything else. Run at
the same two points (see `sortMainServerFirst`'s doc). `combinedAccountItems` itself re-derives the
main/non-main partition live from `.server` on every call (not from this list's own physical
order), so this is no longer load-bearing for render order the way it once was -- kept purely to
keep `encodeState`'s own on-disk ordering tidy, same as `sortMainServerFirst`'s own doc on that.
-}
sortMainServerAccountsFirst : Model -> Model
sortMainServerAccountsFirst model =
    let
        ( mainAccounts, otherAccounts ) =
            List.partition (\a -> a.server == model.mainFrontendHost) model.accounts
    in
    { model | accounts = mainAccounts ++ otherAccounts }


{-| Whether any _signed-in_ (enabled) account has `ADMIN` on its server --
gates showing the Server Admin Panel button at all.
-}
hasAdminAccount : Model -> Bool
hasAdminAccount model =
    List.any (\a -> a.enabled && RellmAccounts.isAdmin a) model.accounts


{-| Signed-in accounts -- what the accounts-menu toggle button renders as a
row of avatars instead of the "Login" label (see `UI.elm`'s
`accountsMenuButtonContent`).
-}
enabledAccounts : Model -> List RellmAccount
enabledAccounts model =
    List.filter .enabled model.accounts


{-| Like `RellmServers.rellmServerThemeOf`, but looks a server up by `frontendHost` (for e.g. an
account's `server` field).
-}
serverThemeFor : Bool -> Model -> String -> UI.ServerTheme.ServerTheme
serverThemeFor darkMode model frontendHost =
    let
        branding : Branding
        branding =
            RellmServers.brandingFor model.servers frontendHost
    in
    UI.ServerTheme.fromColorMetas darkMode branding.primary branding.nav


{-| The theme for chrome that isn't scoped to any one server/account row (nav
links, form buttons, etc.) -- currently always `mainFrontendHost`'s theme.
-}
mainServerTheme : Bool -> Model -> UI.ServerTheme.ServerTheme
mainServerTheme darkMode model =
    serverThemeFor darkMode model model.mainFrontendHost


{-| `Ports.persistMastodonAccountsAndServers`'s wire format -- `MastodonAccount`s
and `BrowsedMastodonInstance`s bundled into one value, since they're persisted
together (see that port's own doc), even though they're two separate `Model` fields rendered in two
entirely different places -- `mastodonAccounts` in `UI.accountsList` (see `CombinedAccountItem`),
`browsedMastodonInstances` in `UI.combinedServerFeedItemsStrip` (see `CombinedServerFeedItem`).
-}
type alias MastodonAccountsAndServers =
    { accounts : List MastodonAccount
    , browsedInstances : List BrowsedMastodonInstance
    }


emptyMastodonAccountsAndServers : MastodonAccountsAndServers
emptyMastodonAccountsAndServers =
    { accounts = [], browsedInstances = [] }


mastodonAccountsAndServersDecoder : Decoder MastodonAccountsAndServers
mastodonAccountsAndServersDecoder =
    Decode.map2 MastodonAccountsAndServers
        (Decode.field "accounts" (Decode.list MastodonAccounts.mastodonAccountDecoder))
        (Decode.field "browsedInstances" (Decode.list MastodonServers.browsedMastodonInstanceDecoder))


persistBluesky : Model -> Cmd Msg
persistBluesky model =
    Ports.persistBlueskyAccounts (BlueskyAppViews.encodeState { accounts = model.blueskyAccounts, appViews = model.blueskyAppViews })


init : Request -> Flags -> Flags -> Flags -> ( Model, Cmd Msg )
init req flags blueskyAccountsFlags mastodonAccountsAndServersFlags =
    let
        rawPersisted : PersistedState
        rawPersisted =
            Decode.decodeValue persistedStateDecoder flags
                |> Result.withDefault emptyPersistedState

        rawBluesky : BlueskyAppViews.BlueskyState
        rawBluesky =
            Decode.decodeValue BlueskyAppViews.stateDecoder blueskyAccountsFlags
                |> Result.withDefault BlueskyAppViews.emptyState

        rawBlueskyAccounts : List BlueskyAccount
        rawBlueskyAccounts =
            rawBluesky.accounts

        rawMastodon : MastodonAccountsAndServers
        rawMastodon =
            Decode.decodeValue mastodonAccountsAndServersDecoder mastodonAccountsAndServersFlags
                |> Result.withDefault emptyMastodonAccountsAndServers

        -- Assigns real `sortOrder` values (see `migrateServerFeedItemSortOrders`'s/
        -- `migrateAccountItemSortOrders`'s own docs) the first time any of these five lists is seen
        -- without them -- i.e. essentially always, the first time a client loads this version.
        -- Every other binding in this `let` that reads `persisted`/`persistedMastodon`/
        -- `persistedBlueskyAccounts` (rather than the `raw*` values directly) already sees the
        -- migrated ones.
        ( migratedServers, migratedBrowsedInstances, persistedBlueskyAppViews ) =
            migrateServerFeedItemSortOrders rawPersisted.servers rawMastodon.browsedInstances rawBluesky.appViews

        ( migratedAccounts, migratedMastodonAccounts, persistedBlueskyAccounts ) =
            migrateAccountItemSortOrders rawPersisted.accounts rawMastodon.accounts rawBlueskyAccounts

        persisted : PersistedState
        persisted =
            { rawPersisted | accounts = migratedAccounts, servers = migratedServers }

        persistedMastodon : MastodonAccountsAndServers
        persistedMastodon =
            { rawMastodon | accounts = migratedMastodonAccounts, browsedInstances = migratedBrowsedInstances }

        pageIsSecure : Bool
        pageIsSecure =
            RellmServers.isSecure req

        browsingHost : String
        browsingHost =
            req.url.host

        -- The app is very often served up by a Rellm server itself, so whichever
        -- host it's being viewed from is worth auto-connecting to, same as any other
        -- server. If it's already a known server, this is a no-op -- the persisted
        -- entry (and its enabled flag) wins, and we already know it's not a
        -- backend-only host (see `GotMainServerResult`), so no correction is needed.
        browsingHostAlreadyKnown : Bool
        browsingHostAlreadyKnown =
            List.any (\s -> s.frontendHost == browsingHost) persisted.servers

        mainServerCmd : Cmd Msg
        mainServerCmd =
            if browsingHostAlreadyKnown then
                Cmd.none

            else
                RellmServers.negotiateRellmServerConfig pageIsSecure browsingHost
                    |> Task.attempt GotMainServerResult

        reconnectCmds : List (Cmd Msg)
        reconnectCmds =
            List.map
                (\ps ->
                    RellmServers.negotiateRellmServerConfigWith ps.lastConnection pageIsSecure ps.frontendHost
                        |> Task.attempt (GotReconnectResult ps.frontendHost ps.enabled False)
                )
                persisted.servers

        -- Accounts whose server host has no persisted RellmServer entry at all (stale/
        -- corrupted localStorage, a server dropped by an old bug, etc.) would
        -- otherwise never get a reconnect attempt and stay permanently
        -- "unreachable" (see `unreachableAccountHosts`) even though we still have
        -- credentials for them. Treat each such host like any other reconnect,
        -- enabling it if any of its accounts are themselves enabled -- mirrors
        -- `ToggleAccountEnabled` bringing a disabled server along with an account
        -- being re-enabled.
        missingServerHosts : List String
        missingServerHosts =
            persisted.accounts
                |> List.map .server
                |> List.filter (\host -> not (List.any (\s -> s.frontendHost == host) persisted.servers))
                |> Set.fromList
                |> Set.toList

        missingServerCmds : List (Cmd Msg)
        missingServerCmds =
            List.map
                (\host ->
                    RellmServers.negotiateRellmServerConfig pageIsSecure host
                        |> Task.attempt (GotReconnectResult host (List.any (\a -> a.server == host && a.enabled) persisted.accounts) False)
                )
                missingServerHosts

        -- The next back `sortOrder` to hand out to each of `missingServerHosts`' fresh
        -- placeholders below (see `nextBackSortOrder`'s own doc -- this mirrors it, but there's no
        -- `Model` yet to call that with here).
        nextMissingServerSortOrder : Int
        nextMissingServerSortOrder =
            ((persisted.servers |> List.map .sortOrder)
                ++ (persistedMastodon.browsedInstances |> List.map .sortOrder)
                |> List.maximum
                |> Maybe.withDefault -1
            )
                + 1

        -- One "unit" per reconnect attempt just dispatched above -- see
        -- `pendingServerChecks`/`finishStartupUnit`.
        initialPendingServerChecks : Int
        initialPendingServerChecks =
            (if browsingHostAlreadyKnown then
                0

             else
                1
            )
                + List.length persisted.servers
                + List.length missingServerHosts
    in
    ( { accounts = persisted.accounts

      -- Seeded disconnected (see `RellmServer.connected`/`RellmServers.disconnectedRellmServer`), in
      -- persisted order, rather than starting empty -- so a server stays in
      -- its place (and keeps showing, as disconnected, rather than just
      -- vanishing) if `reconnectCmds`/`missingServerCmds` below never bring
      -- it back this session. Each entry gets replaced in place (see
      -- `RellmServers.upsertRellmServer`) once/if its own reconnect actually succeeds
      -- (`GotReconnectResult`).
      , servers =
            (persisted.servers |> List.map RellmServers.disconnectedRellmServer)
                ++ (missingServerHosts
                        |> List.indexedMap
                            (\idx host ->
                                RellmServers.disconnectedRellmServer
                                    { frontendHost = host
                                    , enabled = List.any (\a -> a.server == host && a.enabled) persisted.accounts
                                    , sortOrder = nextMissingServerSortOrder + idx
                                    , lastConnection = Nothing
                                    }
                            )
                   )
      , accountForm = { emptyForm | server = browsingHost }
      , addServerForm = emptyAddServerForm
      , showAccountsPanel = False
      , accountsPanelOpened = False
      , recommendedServersExpanded = False
      , recommendedServerConnections = Dict.empty
      , nonRellmHosts = Set.empty
      , focusedAccount = Nothing
      , focusedFederatedAccount = Nothing
      , focusedAccountContactMethods = Nothing
      , addAccountServerFormType = Nothing
      , reauthenticatingAccount = Nothing
      , newAccountType = Nothing
      , contactAuth = ContactAuth.initial
      , authRequestId = 0
      , createAccountConfirmation = Nothing
      , pendingPolicies = Dict.empty
      , policyPrompt = Nothing
      , acceptedCreateAccount = Nothing
      , browsingHost = browsingHost
      , browsingPort = req.url.port_
      , browsingHostConfigResolved = False
      , customCssOverride = Nothing
      , ownCssSwitchedOff = False
      , customCssPreview = Nothing
      , mainFrontendHost = browsingHost
      , moveAnimations = Dict.empty
      , serverMoveAnimations = Dict.empty
      , accountDrag = UI.Drag.init
      , serverDrag = UI.Drag.init

      -- Seeded with a *resting* (not `enter`) state for everything already
      -- persisted, so `syncItemAnimations` -- which would otherwise treat any
      -- id with no entry as "just appeared" -- doesn't replay every account's/
      -- feed item's entrance on every reload. Only genuinely new ones (signed
      -- in, or added, after this) start from `Dict.empty`-implied absence and
      -- so actually animate in. Covers all three `CombinedAccountItem`/both
      -- `CombinedServerFeedItem` kinds -- see `serverAnimations`'s own doc.
      , accountAnimations =
            ((persisted.accounts |> List.map (\account -> "account:" ++ rellmAccountId account))
                ++ (persistedMastodon.accounts |> List.map (\account -> "mastodon-account:" ++ account.instanceHost ++ "|" ++ account.username))
                ++ (persistedBlueskyAccounts |> List.map (\account -> "bluesky:" ++ account.handle))
            )
                |> List.map (\key -> ( key, UI.Flip.restingState ))
                |> Dict.fromList
      , serverAnimations =
            ((persisted.servers |> List.map (\server -> "server:" ++ server.frontendHost))
                ++ (persistedMastodon.browsedInstances |> List.map (\instance -> "mastodon:" ++ instance.host))
                ++ (persistedBlueskyAppViews |> List.map (\appView -> "bluesky-appview:" ++ appView.host))
            )
                |> List.map (\key -> ( key, UI.Flip.restingState ))
                |> Dict.fromList
      , accessTokenRefreshChecked = initialPendingServerChecks <= 0
      , pendingServerChecks = initialPendingServerChecks
      , activeTab = TabAccountsAndServers
      , debugTab = DebugTab.init
      , pushSubscriptions = Dict.empty
      , notificationErrors = Dict.empty
      , pendingNotificationAccountId = Nothing
      , pendingPushSubscriptionCheck = Nothing
      , browserPushSubscription = Nothing
      , pushEnabledAccounts = persisted.pushAccounts
      , pendingPushReregistrations = []
      , pushEnableRequests = []
      , federatedSignInNotice = Nothing
      , mastodonAccounts = persistedMastodon.accounts
      , mastodonConnect = Nothing
      , mastodonConnectAttempts = 0
      , mastodonConnectError = Nothing
      , browsedMastodonInstances = persistedMastodon.browsedInstances
      , browseMastodonInstanceInput = ""
      , blueskyAccounts = persistedBlueskyAccounts
      , blueskyAppViews = BlueskyAppViews.normalize persistedBlueskyAccounts persistedBlueskyAppViews
      , blueskyConnectForm = emptyBlueskyConnectForm
      }
    , Cmd.batch
        (Ports.checkPushSubscription Encode.null
            :: mainServerCmd
            :: (List.map healthCheckMastodonAccountCmd persistedMastodon.accounts
                    ++ List.map missingBlueskyAvatarCmd persistedBlueskyAccounts
                    ++ reconnectCmds
                    ++ missingServerCmds
               )
        )
    )


{-| Best-effort profile (avatar/display name) fetch at startup for a Bluesky account that has none yet
-- it's what the Accounts Panel toggle button shows instead of "Login". A no-op for an account that
already has one, and a failure (e.g. an expired token) is silently ignored, same as at connect time (see
`GotBlueskyProfileResult`).
-}
missingBlueskyAvatarCmd : BlueskyAccount -> Cmd Msg
missingBlueskyAvatarCmd account =
    if account.avatarUrl == Nothing && not account.needsReauth then
        Task.attempt (GotBlueskyProfileResult account.handle) (BlueskyAccounts.fetchProfileTask account)

    else
        Cmd.none


{-| Ends the account's session on its server (`DeleteRefreshToken`, no `id`: this session) as it is removed here,
so a copy of its tokens -- a browser profile on a shared computer, say -- stops working rather than living
on forever (refresh tokens don't expire by default). Best effort and in the background: the account is forgotten
locally either way, and an account whose tokens are already dead (`needsPassword`), whose server is unreachable or
that no longer exists server-side simply has nothing to end.
-}
signOutOnServer : Model -> String -> Cmd Msg
signOutOnServer model id =
    model.accounts
        |> List.filter (\account -> rellmAccountId account == id && not account.needsPassword)
        |> List.head
        |> Maybe.andThen
            (\account ->
                model.servers
                    |> List.filter (\s -> s.frontendHost == account.server)
                    |> List.head
                    |> Maybe.andThen RellmServers.connectionOf
                    |> Maybe.map
                        (\connection ->
                            RellmAccounts.performWithRellmAccount connection
                                account
                                (\token ->
                                    Grpc.new Rellm.deleteRefreshToken { id = Nothing, others = False }
                                        |> Grpc.setHost (RellmServers.connectionUrl connection)
                                        |> RellmServers.withAccessToken (Just token)
                                        |> Grpc.toTask
                                )
                                |> Task.attempt (\_ -> NoOp)
                        )
            )
        |> Maybe.withDefault Cmd.none


keepSessionsFreshIntervalMillis : Float
keepSessionsFreshIntervalMillis =
    5 * 60 * 1000


{-| An access token lives 15 minutes; one with less than this left at a tick is renewed, so (with ticks every
`keepSessionsFreshIntervalMillis`) a signed-in account's stored access token is never more than a few minutes
from expiring.
-}
keepSessionsFreshMarginMillis : Int
keepSessionsFreshMarginMillis =
    6 * 60 * 1000


{-| Just the accounts' reorder-slide animations (see `moveAnimations`) --
`Shared.subscriptions` batches this in with everything else.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ UI.Flip.moveSubscription AnimateMove
            (Dict.values model.moveAnimations ++ Dict.values model.serverMoveAnimations)
        , Sub.map AccountDragMsg (UI.Drag.subscriptions model.accountDrag)
        , Sub.map ServerDragMsg (UI.Drag.subscriptions model.serverDrag)
        , UI.Flip.subscription AnimateItemFlip
            (Dict.values model.accountAnimations ++ Dict.values model.serverAnimations)
        , Ports.accountsAndServersUpdated AccountsAndServersBroadcastReceived
        , Ports.blueskyAccountsUpdated BlueskyAccountsBroadcastReceived
        , Ports.mastodonAccountsAndServersUpdated MastodonAccountsAndServersBroadcastReceived
        , Ports.pushSubscribed PushSubscriptionPortReceived
        , Ports.pushSubscriptionChecked PushSubscriptionCheckReceived
        , Ports.pushSubscriptionChangeReceived PushSubscriptionChangeReceived
        , Ports.facebookLoginResult GotMastodonLoginResult

        -- Keeps signed-in accounts' access tokens fresh while the app sits open and idle: requests refresh a
        -- token on demand, but a token embedded in a URL (an avatar, private media -- `?authorization=`) is
        -- only as good as the stored one, and nothing else renews that on a page that makes no requests.
        , if List.any (\a -> a.enabled && not a.needsPassword) model.accounts then
            Time.every keepSessionsFreshIntervalMillis KeepSessionsFresh

          else
            Sub.none

        -- Only while a verification code is awaited: ticks the resend/expiry countdowns.
        , if model.contactAuth.loginChallenge /= Nothing || model.contactAuth.createChallenge /= Nothing then
            Time.every 1000 (ContactAuth.Tick >> ContactAuthMsg)

          else
            Sub.none
        ]


{-| Starts loading preview branding (name, colors, logo -- a `GetServerConfiguration`, via
`RellmServers.negotiateRellmServerConfig`) for each of `hosts` that isn't already in
`recommendedServerConnections`, whether or not the user has added that server: each is seeded there as a
disconnected placeholder immediately (so there's something to render while loading), then filled in by
`GotRecommendedServerConfig`. Hosts already cached -- loading or loaded -- are left alone, so calling this
again and again with the same hosts is safe and cheap; this is what both the recommended-servers strip
(`ToggleRecommendedServersExpanded`) and any page listing servers it doesn't own (`EnsureServerPreviews`) use.
-}
fetchServerPreviews : Request -> List String -> Model -> ( Model, Cmd Msg )
fetchServerPreviews req hosts model =
    let
        hostsToFetch : List String
        hostsToFetch =
            hosts
                |> List.filter (\host -> not (Dict.member host model.recommendedServerConnections))
                |> Set.fromList
                |> Set.toList
    in
    -- Seeded disconnected immediately (same idea as `init`'s own
    -- `RellmServers.disconnectedRellmServer` seeding), so each chip has something to
    -- render -- a "loading" look, via the same `server-chip-disconnected` styling -- the
    -- instant it's asked for, rather than staying blank until its fetch resolves.
    ( { model
        | recommendedServerConnections =
            List.foldl
                (\host -> Dict.insert host (RellmServers.disconnectedRellmServer { frontendHost = host, enabled = False, sortOrder = 0, lastConnection = Nothing }))
                model.recommendedServerConnections
                hostsToFetch
      }
    , hostsToFetch
        |> List.map
            (\host ->
                RellmServers.negotiateRellmServerConfig (RellmServers.isSecure req) host
                    |> Task.attempt (GotRecommendedServerConfig host)
            )
        |> Cmd.batch
    )


{-| The Elm dev server (`RellmServers.isElmDevServer`, i.e. port 1234) has no Rust server behind
`index.html`'s `<link>` to `/custom_css.css` (it just answers with `index.html`), so there the page's
own server's Custom CSS is fetched with `GetCustomCSS` and rendered by `UI.CustomCssStylesheet`
instead -- see `Model.customCssOverride`. A no-op everywhere else. Fired from both ways the page's own server
gets connected at startup: `GotMainServerResult` (first time this browser has seen it) and `GotReconnectResult`
(every later visit, once it's persisted).
-}
devCustomCssCmd : Model -> RellmServer -> Cmd Msg
devCustomCssCmd model server =
    if RellmServers.isElmDevServer (RellmServers.returnHost model.browsingHost model.browsingPort) && server.frontendHost == model.mainFrontendHost then
        Grpc.new Rellm.getCustomCSS {}
            |> Grpc.setHost (RellmServers.rellmServerUrl server)
            |> Grpc.toTask
            |> Task.attempt (GotDevCustomCss server.frontendHost)

    else
        Cmd.none


{-| Makes the page use `mainFrontendHost`'s custom CSS after the main server was switched (`MainServerSelected`,
`ResetMainFrontendHost`; the caller has already cleared `customCssOverride`/`customCssPreview`). The `<link>`/`<style>`
in `index.html` only ever holds the *page's own* server's stylesheet (`browsingHost`), so: back on that server it's
switched on again (`devCustomCssCmd` covers the Elm dev server, which has none); on any other server it's switched off
and that server's stylesheet is fetched with `GetCustomCSS` and rendered by `UI.CustomCssStylesheet` via
`customCssOverride`.
-}
mainServerCustomCssCmd : Model -> Cmd Msg
mainServerCustomCssCmd model =
    let
        maybeServer : Maybe RellmServer
        maybeServer =
            model.servers |> List.filter (\s -> s.frontendHost == model.mainFrontendHost) |> List.head
    in
    if not model.ownCssSwitchedOff then
        Cmd.batch
            [ Ports.setCustomCssStylesheet { enabled = True, reload = False }
            , maybeServer |> Maybe.map (devCustomCssCmd model) |> Maybe.withDefault Cmd.none
            ]

    else
        Cmd.batch
            [ Ports.setCustomCssStylesheet { enabled = False, reload = False }
            , case maybeServer of
                Just server ->
                    Grpc.new Rellm.getCustomCSS {}
                        |> Grpc.setHost (RellmServers.rellmServerUrl server)
                        |> Grpc.toTask
                        |> Task.attempt (GotMainServerCustomCss server.frontendHost)

                Nothing ->
                    Cmd.none
            ]


{-| `sendUpdate`'s actual per-`Msg` logic, plus `syncItemAnimations`,
`sortMainServerFirst`, and `sortMainServerAccountsFirst` run unconditionally
afterward -- so every code path that can add an account/server, or change
`mainFrontendHost`, gets its enter animation/correct ordering for free,
without auditing each one by hand. Cheap enough (`accounts`/`servers` are
small) to run after every single message.
-}
update : Request -> Msg -> Model -> ( Model, Cmd Msg )
update req msg model =
    case msg of
        -- A login/create cancelled (`HideAddAccountFormClicked` resets the status to `Idle`) while
        -- its request was in flight: drop the late result rather than signing in behind the
        -- user's back. Both senders (`LoginClicked`/`CreateAccountClicked`) set `Submitting` first.
        GotAuthResult requestId _ ->
            if not (ContactAuth.replyIsCurrent { currentId = model.authRequestId, replyId = requestId, submitting = model.accountForm.status == Submitting }) then
                ( model, Cmd.none )

            else
                updateHelp req msg model

        _ ->
            updateHelp req msg model


updateHelp : Request -> Msg -> Model -> ( Model, Cmd Msg )
updateHelp req msg model =
    let
        ( updatedModel, cmd ) =
            sendUpdate req msg model
                |> Tuple.mapFirst syncItemAnimations
                |> Tuple.mapFirst sortMainServerFirst
                |> Tuple.mapFirst sortMainServerAccountsFirst

        ( resolvedModel, resolveCmd ) =
            resolvePendingPushSubscriptionCheck updatedModel
    in
    pushReregistrations model resolvedModel
        |> Tuple.mapBoth identity (\reregisterCmd -> Cmd.batch [ cmd, resolveCmd, reregisterCmd ])


{-| Registers the browser's Web Push subscription again for every account that has notifications on
(`pushEnabledAccounts`) and whose *session* just changed between `before` and `after` -- a sign-in
(including after a password reset or an expired session), a password typed again, a session another
tab or a federated sign-in brought in. A registration belongs to the session that made it
(`RegisterPushSubscription`), so the one the old session had is gone with it; this puts it back
without the reader having to find "Enable notifications" again. Compared by the refresh token's
string: a refresh renews it *in place* (same token, later expiry), which keeps the registration, so
that is not a change. Needs the browser's subscription to be known and to belong to the account's
server's VAPID key (it cannot be registered with one that doesn't), and does nothing for an account
whose session is over.
-}
pushReregistrations : Model -> Model -> ( Model, Cmd Msg )
pushReregistrations before after =
    let
        sessionChanged : RellmAccount -> Bool
        sessionChanged account =
            before.accounts
                |> List.filter (\old -> rellmAccountId old == rellmAccountId account)
                |> List.head
                |> Maybe.map (\old -> old.refreshToken.token /= account.refreshToken.token || old.needsPassword)
                |> Maybe.withDefault True

        -- What still wants a registration: a session that just changed, or one that changed earlier and couldn't be registered
        -- yet (its server was still connecting, say), for an account that still has notifications on and a live session.
        wanting : List RellmAccount
        wanting =
            after.accounts
                |> List.filter
                    (\account ->
                        List.member (rellmAccountId account) after.pushEnabledAccounts
                            && not account.needsPassword
                            && (sessionChanged account || List.member (rellmAccountId account) after.pendingPushReregistrations)
                    )

        attempts : List ( RellmAccount, Maybe (Cmd Msg) )
        attempts =
            wanting
                |> List.map
                    (\account ->
                        ( account
                        , after.browserPushSubscription |> Maybe.andThen (\subscription -> reregisterPushCmd after subscription account)
                        )
                    )

        -- Waiting: those that couldn't be sent yet (nothing to send, no connection). One that *was* sent leaves the list here -- so it
        -- isn't sent again on every update while the answer is on its way -- and comes back through `PushReregisterRetryDue` if the
        -- request fails, so a transient error doesn't leave notifications off until the next sign-in or page load.
        stillWaiting : List String
        stillWaiting =
            attempts
                |> List.filter
                    (\( _, attempt ) ->
                        case attempt of
                            Nothing ->
                                True

                            Just _ ->
                                False
                    )
                |> List.map (\( account, _ ) -> rellmAccountId account)
    in
    ( if stillWaiting == after.pendingPushReregistrations then
        after

      else
        { after | pendingPushReregistrations = stillWaiting }
    , attempts |> List.filterMap Tuple.second |> Cmd.batch
    )


addPushEnabledAccount : String -> List String -> List String
addPushEnabledAccount id ids =
    if List.member id ids then
        ids

    else
        id :: ids


{-| The account book after an answer to a request made as `account` with refresh token `sentWith`
(already refreshed, as the answer carries it): the refreshed account is stored only while the book
still holds that account *under the session the request was made with*. An answer that arrives
after a sign-out must not bring the account back, and one that arrives after a fresh sign-in
replaced the session must not put the older session's credentials over the newer ones.
-}
accountsAfterPushAnswer : Model -> String -> RellmAccount -> List RellmAccount
accountsAfterPushAnswer model sentWith refreshed =
    case model.accounts |> List.filter (\account -> rellmAccountId account == rellmAccountId refreshed) |> List.head of
        Just current ->
            if current.refreshToken.token == sentWith then
                -- Only what the request could have changed -- its tokens -- not the whole snapshot it was made with (the reader may
                -- have switched this account off, or reordered it, meanwhile).
                model.accounts
                    |> List.map
                        (\account ->
                            if rellmAccountId account == rellmAccountId refreshed then
                                { account | accessToken = refreshed.accessToken, refreshToken = refreshed.refreshToken }

                            else
                                account
                        )

            else
                model.accounts

        Nothing ->
            model.accounts


{-| Whether `account` is still signed in on the session (refresh token) `sentWith` -- what a reply to a request made under that session
needs before it may change anything the reader's preferences record.
-}
accountStillOnSession : Model -> String -> RellmAccount -> Bool
accountStillOnSession model sentWith account =
    model.accounts
        |> List.any (\other -> rellmAccountId other == rellmAccountId account && other.refreshToken.token == sentWith)


{-| The book's own record of `account` (under whatever session it holds now), if it is still signed in and its session isn't over: what a
registration made after an answer arrives must be made as -- not as the snapshot the answered request began with.
-}
currentAccountFor : Model -> RellmAccount -> Maybe RellmAccount
currentAccountFor model account =
    model.accounts
        |> List.filter (\other -> rellmAccountId other == rellmAccountId account && not other.needsPassword)
        |> List.head


accountStillSignedIn : Model -> RellmAccount -> Bool
accountStillSignedIn model account =
    model.accounts |> List.any (\other -> rellmAccountId other == rellmAccountId account)


{-| `UnregisterPushSubscription` for `account`'s `endpoint` (silently: nothing the reader is waiting on). -}
unregisterPushCmd : Model -> RellmAccount -> String -> Cmd Msg
unregisterPushCmd model account endpoint =
    RellmServers.rellmServerForHost model.servers account.server
        |> Maybe.andThen RellmServers.connectionOf
        |> Maybe.map
            (\connection ->
                RellmAccounts.performWithRellmAccount
                    connection
                    account
                    (\accessToken ->
                        Grpc.new Rellm.unregisterPushSubscription { endpoint = endpoint }
                            |> Grpc.setHost (RellmServers.connectionUrl connection)
                            |> RellmServers.withAccessToken (Just accessToken)
                            |> Grpc.toTask
                    )
                    |> Task.map Tuple.first
                    |> Task.attempt (GotUnregisterPushSubscriptionResult account.refreshToken.token)
            )
        |> Maybe.withDefault Cmd.none


{-| `RegisterPushSubscription` for `account` with `subscription`, answered as `GotPushReregisterResult`
(whose failure is silent: nothing the reader clicked, so there is no button to show an error on).
`Nothing` when it can't apply: the account's server isn't connected or advertises a different VAPID
key than the one the subscription was made with, or the browser gave no keys.
-}
reregisterPushCmd : Model -> PushSubscriptionCheck -> RellmAccount -> Maybe (Cmd Msg)
reregisterPushCmd model subscription account =
    if subscription.p256dhKey == "" || subscription.authKey == "" || RellmServers.rellmServerWebPushPublicKey model.servers account.server /= Just subscription.publicKey then
        Nothing

    else
        RellmServers.rellmServerForHost model.servers account.server
            |> Maybe.andThen RellmServers.connectionOf
            |> Maybe.map
                (\connection ->
                    RellmAccounts.performWithRellmAccount
                        connection
                        account
                        (\accessToken ->
                            Grpc.new Rellm.registerPushSubscription
                                { endpoint = subscription.endpoint, p256dhKey = subscription.p256dhKey, authKey = subscription.authKey }
                                |> Grpc.setHost (RellmServers.connectionUrl connection)
                                |> RellmServers.withAccessToken (Just accessToken)
                                |> Grpc.toTask
                        )
                        |> Task.attempt (GotPushReregisterResult account.refreshToken.token)
                )


{-| Adds `host` (trimmed by the caller) to `model.browsedMastodonInstances` and kicks off its
logo/name fetch (`GotMastodonInstanceInfoResult`) -- shared by `BrowseMastodonInstanceClicked` (a
manually-typed host) and `RecommendedMastodonServerClicked` (one of `recommendedMastodonServers`).
A no-op for a blank host or one already browsed, exactly like `BrowseMastodonInstanceClicked` used
to check inline.
-}
addBrowsedMastodonInstance : Model -> String -> ( Model, Cmd Msg )
addBrowsedMastodonInstance model host =
    if String.isEmpty host || List.any (\i -> i.host == host) model.browsedMastodonInstances then
        ( model, Cmd.none )

    else
        let
            newModel : Model
            newModel =
                { model
                    | browsedMastodonInstances =
                        { host = host, enabled = True, logoUrl = Nothing, displayName = Nothing, sortOrder = nextFrontSortOrder model }
                            :: model.browsedMastodonInstances
                }
        in
        ( newModel
        , Cmd.batch
            [ Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel)
            , Task.attempt (GotMastodonInstanceInfoResult host) (MastodonServers.fetchMastodonInstanceInfoTask host)
            ]
        )


{-| Retries matching `pendingPushSubscriptionCheck` (see its own doc comment) against
`model.accounts`/`model.servers` on every update, not just when it first arrives -- the servers a
`PushSubscriptionCheck`'s `publicKey` needs to match against are usually still reconnecting (no
`RellmServer.connected` yet) at the moment `checkPushSubscription`'s result actually comes back, so the
very first attempt almost always finds nothing. A no-op once there's nothing pending, or once a
match has already been dispatched -- cheap enough to run unconditionally alongside
`syncItemAnimations`/etc.

Doesn't just trust every matching account straight into `pushSubscriptions` -- the browser's
subscription only proves _some_ account on this server is registered for it, not which ones (see
`GetPushSubscriptionStatus`'s own RPC doc comment) -- so instead this fires one verification call
per matching account and lets `GotPushSubscriptionStatusResult` fill in `pushSubscriptions` only
for the ones the server actually confirms.

-}
resolvePendingPushSubscriptionCheck : Model -> ( Model, Cmd Msg )
resolvePendingPushSubscriptionCheck model =
    case model.pendingPushSubscriptionCheck of
        Nothing ->
            ( model, Cmd.none )

        Just check ->
            let
                matchingAccounts : List RellmAccount
                matchingAccounts =
                    model.accounts
                        |> List.filter (\account -> RellmServers.rellmServerWebPushPublicKey model.servers account.server == Just check.publicKey)
            in
            if List.isEmpty matchingAccounts then
                ( model, Cmd.none )

            else
                ( { model | pendingPushSubscriptionCheck = Nothing }
                , matchingAccounts
                    |> List.filterMap
                        (\account ->
                            RellmServers.rellmServerForHost model.servers account.server
                                |> Maybe.andThen RellmServers.connectionOf
                                |> Maybe.map
                                    (\connection ->
                                        RellmAccounts.performWithRellmAccount
                                            connection
                                            account
                                            (\accessToken ->
                                                Grpc.new Rellm.getPushSubscriptionStatus { endpoint = check.endpoint }
                                                    |> Grpc.setHost (RellmServers.connectionUrl connection)
                                                    |> RellmServers.withAccessToken (Just accessToken)
                                                    |> Grpc.toTask
                                            )
                                            |> Task.attempt (GotPushSubscriptionStatusResult check.endpoint account.refreshToken.token (List.member (rellmAccountId account) model.pushEnabledAccounts))
                                    )
                        )
                    |> Cmd.batch
                )


{-| Inserts a fresh `UI.Flip.enter` into `accountAnimations`/`serverAnimations` for any combined
account item (`CombinedAccountItem`) or combined server feed item (`CombinedServerFeedItem`) that
doesn't have an entry yet -- see those fields' own docs, and `UI.Flip.syncEnter`.
-}
syncItemAnimations : Model -> Model
syncItemAnimations model =
    { model
        | accountAnimations = UI.Flip.syncEnter combinedAccountItemKey (combinedAccountItems model) model.accountAnimations
        , serverAnimations = UI.Flip.syncEnter combinedServerFeedItemKey (combinedServerFeedItems model) model.serverAnimations
    }


{-| DOM id of the verification code `<input>` (`UI.ContactAuthView.codeStep`), focused once a code's
been sent.
-}
verificationCodeInputId : String
verificationCodeInputId =
    "account-form-code"


{-| Shows the code step for a first-phase `verification_challenge` (login or create-account, per
`newAccountType`), clears any stale code, starts the countdown clock and focuses the code field.
-}
applyVerificationChallenge : RefreshTokenResponse -> Model -> ( Model, Cmd Msg )
applyVerificationChallenge resp model =
    case resp.verificationChallenge of
        Just challenge ->
            let
                contactAuth : ContactAuth.State
                contactAuth =
                    model.contactAuth
            in
            ( updateForm (\f -> { f | status = Idle })
                (if model.newAccountType == Just CreateNewAccount then
                    { model | contactAuth = { contactAuth | createPhoneCode = "", createEmailCode = "", createChallenge = Just (ContactAuth.challengeFromProto challenge) } }

                 else
                    { model | contactAuth = { contactAuth | code = "", loginChallenge = Just (ContactAuth.challengeFromProto challenge) } }
                )
            , Cmd.batch
                [ Task.perform (ContactAuth.Tick >> ContactAuthMsg) Time.now
                , Task.attempt (\_ -> NoOp) (Dom.focus verificationCodeInputId)
                ]
            )

        Nothing ->
            ( model, Cmd.none )


{-| Abandons whatever login/create-account request is in flight: bumps `authRequestId` so its reply is
ignored (`ContactAuth.replyIsCurrent`), and frees the form from `Submitting` (nothing is left to
wait for). Run by everything that resets the form -- server edit, method change, back, hiding the
form.
-}
invalidateAuthRequest : Model -> Model
invalidateAuthRequest model =
    { model | authRequestId = model.authRequestId + 1 }
        |> updateForm
            (\f ->
                if f.status == Submitting then
                    { f | status = Idle }

                else
                    f
            )


{-| `grpcErrorToString`, with friendlier wording for the SMS/email verification errors
(`ContactAuth.friendlyMessage`). Anything else -- every password login/create-account error
included -- is formatted exactly as before.
-}
authErrorToString : Grpc.Error -> String
authErrorToString err =
    case err of
        Grpc.BadStatus { errMessage } ->
            ContactAuth.friendlyMessage errMessage
                |> Maybe.withDefault (grpcErrorToString err)

        _ ->
            grpcErrorToString err


{-| Backing out of the create-account step: forgets the phone/email/consent/codes typed there (and
any pending challenge), keeping the picked login method and its field.
-}
resetContactCreate : ContactAuth.State -> ContactAuth.State
resetContactCreate state =
    { state
        | createPhone = ""
        , createEmail = ""
        , createConsent = False
        , createPhoneCode = ""
        , createEmailCode = ""
        , createChallenge = Nothing
    }


{-| The SMS/email `Login` request `state` describes: the first phase (`Nothing` code, which makes the server text/email one -- also what
"Resend" does) or the second, with the code. `Nothing` for the password method. Also what `Pages.Auth.To.Key_` signs in with.
-}
contactLoginRequest : ContactAuth.State -> Maybe String -> Maybe (LoginRequest.Request UsernamePasswordLoginRequest SMSLoginRequest EmailLoginRequest)
contactLoginRequest state code =
    case state.method of
        ContactAuth.SmsMethod ->
            Just
                (LoginRequest.Sms
                    { phoneNumber = ContactAuth.normalizePhone state.contact
                    , code = code
                    , expiresAt = Nothing
                    , deviceName = Nothing
                    , userId = Nothing
                    , consentToContact = state.loginConsent
                    }
                )

        ContactAuth.EmailMethod ->
            Just
                (LoginRequest.Email
                    { email = ContactAuth.emailValue state.contact
                    , code = code
                    , expiresAt = Nothing
                    , deviceName = Nothing
                    , userId = Nothing
                    , consentToContact = state.loginConsent
                    }
                )

        ContactAuth.PasswordMethod ->
            Nothing


{-| Sends the SMS/email `Login` RPC for `model.contactAuth`: the first phase (no code, which makes
the server text/email one -- also what "Resend" does) or, with `withCode`, the second phase with the
code typed. The answer arrives as `GotAuthResult` like every other login: tokens on success, or a
`verification_challenge` the first time.
-}
sendContactLogin : Request -> Bool -> Model -> ( Model, Cmd Msg )
sendContactLogin req withCode model =
    let
        state : ContactAuth.State
        state =
            model.contactAuth

        body : Maybe (LoginRequest.Request UsernamePasswordLoginRequest SMSLoginRequest EmailLoginRequest)
        body =
            contactLoginRequest state
                (if withCode then
                    Just state.code

                 else
                    Nothing
                )
    in
    case body of
        Nothing ->
            ( model, Cmd.none )

        Just request ->
            ( { model | authRequestId = model.authRequestId + 1 }
                |> updateForm (\f -> { f | status = Submitting })
                |> updateAddServerForm (\f -> { f | status = clearErrored f.status })
            , RellmServers.resolveHost (RellmServers.isSecure req) model.servers (String.trim model.accountForm.server)
                |> Task.andThen
                    (\( connection, config ) ->
                        Grpc.new Rellm.login { request = Just request, codeChallenge = Nothing }
                            |> Grpc.setHost (RellmServers.connectionUrl connection)
                            |> Grpc.toTask
                            |> Task.map (\resp -> ( connection, config, resp ))
                    )
                |> Task.attempt (GotAuthResult (model.authRequestId + 1))
            )


{-| Sends the `CreateAccount` RPC for the accepted server/username and the Password step's fields
-- plus, when the server verifies contact methods at sign-up (`ContactAuth.createPhoneEnabled`/
`createEmailEnabled`) and one was typed, that phone/email as a `ContactMethod` with the consent the
backend requires before it may message it. `withCodes` is the second phase: it adds the codes typed
for the pending challenge; without it (the first request, or "Resend") the server just sends them.
A server without those features never sees a phone/email, so this is the classic request.
-}
sendCreateAccount : Bool -> Model -> ( Model, Cmd Msg )
sendCreateAccount withCodes model =
    case model.acceptedCreateAccount of
        Nothing ->
            -- The submit button only renders once `newAccountType`
            -- is `Just CreateNewAccount`, which only happens once
            -- `acceptedCreateAccount` is set (`ConfirmCreateAccountClicked`)
            -- -- unreachable in practice.
            ( model, Cmd.none )

        Just accepted ->
            case ( RellmServers.connectionOf accepted.server, accepted.server.connected ) of
                ( Just connection, Just { configuration } ) ->
                    let
                        form : AccountForm
                        form =
                            model.accountForm

                        state : ContactAuth.State
                        state =
                            model.contactAuth

                        contactMethod : String -> String -> Maybe ContactMethod
                        contactMethod scheme value =
                            if String.isEmpty value then
                                Nothing

                            else
                                Just
                                    { value = Just (scheme ++ value)
                                    , visibility = PRIVATE
                                    , supportedByServer = False
                                    , verifiedAt = Nothing
                                    , verificationInProgress = Nothing
                                    , consentState = CONTACTCONSENTGRANTED
                                    , consentHistory = []

                                    -- Set by the server: a contact method verified at sign-up is
                                    -- implicitly a sign-in method.
                                    , useForSignIn = Nothing
                                    }

                        phone : Maybe ContactMethod
                        phone =
                            if ContactAuth.createPhoneEnabled configuration then
                                contactMethod "tel:" (ContactAuth.normalizePhone state.createPhone)

                            else
                                Nothing

                        email : Maybe ContactMethod
                        email =
                            if ContactAuth.createEmailEnabled configuration then
                                contactMethod "mailto:" (ContactAuth.emailValue state.createEmail)

                            else
                                Nothing

                        code : String -> Maybe ContactMethod -> Maybe String
                        code typed contact =
                            if withCodes && contact /= Nothing && typed /= "" then
                                Just typed

                            else
                                Nothing
                    in
                    ( { model | authRequestId = model.authRequestId + 1 }
                        |> updateForm (\f -> { f | status = Submitting })
                    , Grpc.new Rellm.createAccount
                        { username = accepted.username
                        , password = form.password
                        , email = email
                        , phone = phone
                        , expiresAt = Nothing
                        , deviceName = Nothing
                        , phoneVerificationCode = code state.createPhoneCode phone
                        , emailVerificationCode = code state.createEmailCode email
                        , acceptedPrivacyPolicyUpdatedAt = accepted.privacyPolicyUpdatedAt
                        , acceptedMediaPolicyUpdatedAt = accepted.mediaPolicyUpdatedAt
                        }
                        |> Grpc.setHost (RellmServers.connectionUrl connection)
                        |> Grpc.toTask
                        |> Task.map (\resp -> ( connection, configuration, resp ))
                        |> Task.attempt (GotAuthResult (model.authRequestId + 1))
                    )

                -- `accepted.server` was built by `RellmServers.rellmServerFrom` (see
                -- `GotCreateAccountServerInfo`), which is always connected --
                -- unreachable in practice.
                _ ->
                    ( model, Cmd.none )


sendUpdate : Request -> Msg -> Model -> ( Model, Cmd Msg )
sendUpdate req msg model =
    case msg of
        TabSelected tab ->
            ( { model | activeTab = tab }, Cmd.none )

        DebugTabMsg subMsg ->
            ( { model | debugTab = DebugTab.update subMsg model.debugTab }, Cmd.none )

        ServerChanged server ->
            ( setServerField server model, Cmd.none )

        UsernameChanged username ->
            ( updateForm (\form -> { form | username = username }) model, Cmd.none )

        PasswordChanged password ->
            ( updateForm
                (\form ->
                    { form
                        | password = password
                        , showPasswordAsText = form.showPasswordAsText && not (String.isEmpty password)
                    }
                )
                model
            , Cmd.none
            )

        PasswordVisibilityToggled ->
            ( updateForm (\form -> { form | showPasswordAsText = not form.showPasswordAsText }) model, Cmd.none )

        ChooseLoginClicked ->
            ( { model | newAccountType = Just LoginToAccount }
            , Task.attempt (\_ -> NoOp) (Dom.focus "account-form-password")
            )

        ChooseCreateAccountClicked ->
            let
                form : AccountForm
                form =
                    model.accountForm
            in
            -- Same rules as `UserProfilePage`'s Edit Username (and unlike Log In, which has to
            -- keep accepting whatever an existing account is called).
            case Username.validate (String.trim form.username) of
                Just problem ->
                    ( updateForm (\f -> { f | status = Errored problem }) model, Cmd.none )

                Nothing ->
                    ( model
                        |> updateForm (\f -> { f | status = Submitting })
                        |> updateAddServerForm (\f -> { f | status = clearErrored f.status })
                    , RellmServers.resolveHost
                        (RellmServers.isSecure req)
                        model.servers
                        (String.trim form.server)
                        |> Task.attempt GotCreateAccountServerInfo
                    )

        NewAccountBackClicked ->
            ( { model | newAccountType = Nothing, acceptedCreateAccount = Nothing, contactAuth = resetContactCreate model.contactAuth }
                |> invalidateAuthRequest
                |> updateForm (\f -> { f | password = "", showPasswordAsText = False })
            , Cmd.none
            )

        HideAddAccountFormClicked ->
            -- The "←" collapse button also abandons any Rellm login/create flow in progress: back
            -- to the Username step (`NewAccountBackClicked`'s own reset), no pending create-account
            -- confirmation, password cleared, and no in-flight/errored status -- an `Idle` status is
            -- also what makes a still-pending `GotAuthResult` get ignored (see its guard clause).
            ( { model | addAccountServerFormType = Nothing, reauthenticatingAccount = Nothing, newAccountType = Nothing, acceptedCreateAccount = Nothing, createAccountConfirmation = Nothing, contactAuth = ContactAuth.initial }
                |> invalidateAuthRequest
                |> updateForm (\f -> { f | password = "", showPasswordAsText = False, status = Idle })
            , Cmd.none
            )

        LoginClicked ->
            let
                form : AccountForm
                form =
                    model.accountForm

                server : String
                server =
                    String.trim form.server
            in
            ( { model | authRequestId = model.authRequestId + 1 }
                |> updateForm (\f -> { f | status = Submitting })
                |> updateAddServerForm (\f -> { f | status = clearErrored f.status })
            , RellmServers.resolveHost (RellmServers.isSecure req) model.servers server
                |> Task.andThen
                    (\( connection, config ) ->
                        Grpc.new Rellm.login
                            { request =
                                Just
                                    (LoginRequest.UsernamePassword
                                        { username = form.username
                                        , password = form.password
                                        , expiresAt = Nothing
                                        , deviceName = Nothing
                                        , userId = Nothing
                                        }
                                    )
                            , codeChallenge = Nothing
                            }
                            |> Grpc.setHost (RellmServers.connectionUrl connection)
                            |> Grpc.toTask
                            |> Task.map (\resp -> ( connection, config, resp ))
                    )
                |> Task.attempt (GotAuthResult (model.authRequestId + 1))
            )

        CreateAccountClicked ->
            sendCreateAccount True model

        ResendCreateCodeClicked ->
            sendCreateAccount False model

        ContactAuthMsg contactMsg ->
            let
                updated : Model
                updated =
                    { model | contactAuth = ContactAuth.update contactMsg model.contactAuth }
            in
            ( if ContactAuth.resetsForm contactMsg then
                invalidateAuthRequest updated

              else
                updated
            , Cmd.none
            )

        SendLoginCodeClicked ->
            sendContactLogin req False model

        SubmitLoginCodeClicked ->
            sendContactLogin req True model

        CreateAccountInsteadClicked ->
            -- Creating an account starts from a username, which only the Password method's form has.
            ( { model | contactAuth = ContactAuth.update (ContactAuth.MethodSelected ContactAuth.PasswordMethod) model.contactAuth }
                |> invalidateAuthRequest
                |> updateForm (\f -> { f | status = clearErrored f.status })
            , Task.attempt (\_ -> NoOp) (Dom.focus "account-form-username")
            )

        GotCreateAccountServerInfo (Ok ( connection, config )) ->
            let
                form : AccountForm
                form =
                    model.accountForm

                newModel : Model
                newModel =
                    { model
                        | createAccountConfirmation =
                            Just
                                { server = RellmServers.rellmServerFrom connection True config
                                , username = String.trim form.username
                                , reachedBottom = False
                                }
                    }
            in
            ( updateForm (\f -> { f | status = Idle }) newModel
            , Task.attempt GotCreateAccountModalViewport (Dom.getViewportOf createAccountModalBodyId)
            )

        GotCreateAccountServerInfo (Err err) ->
            ( updateForm (\f -> { f | status = Errored (grpcErrorToString err) }) model
            , Cmd.none
            )

        GotCreateAccountModalViewport result ->
            case result of
                Ok viewport ->
                    -- The policy text didn't even need scrolling to begin
                    -- with (it all already fits) -- nothing more to wait on.
                    if viewport.scene.height <= viewport.viewport.height + 1 then
                        ( markCreateAccountBottomReached model, Cmd.none )

                    else
                        ( model, Cmd.none )

                Err _ ->
                    ( model, Cmd.none )

        CreateAccountModalScrolled atBottom ->
            ( if atBottom then
                markCreateAccountBottomReached model

              else
                model
            , Cmd.none
            )

        CancelCreateAccountClicked ->
            ( { model | createAccountConfirmation = Nothing }, Cmd.none )

        ConfirmCreateAccountClicked ->
            case model.createAccountConfirmation of
                Nothing ->
                    ( model, Cmd.none )

                Just pending ->
                    ( { model
                        | createAccountConfirmation = Nothing
                        , acceptedCreateAccount =
                            Just
                                { server = pending.server
                                , username = pending.username
                                , acceptedAt = Nothing
                                , privacyPolicyUpdatedAt = (RellmServers.rellmServerInfoOf pending.server).privacyPolicyUpdatedAt
                                , mediaPolicyUpdatedAt = (RellmServers.rellmServerInfoOf pending.server).mediaPolicyUpdatedAt
                                }
                        , newAccountType = Just CreateNewAccount
                      }
                    , Cmd.batch
                        [ Task.perform GotCreateAccountAcceptedTime Time.now
                        , Task.attempt (\_ -> NoOp) (Dom.focus "account-form-password")
                        ]
                    )

        GotCreateAccountAcceptedTime time ->
            ( { model
                | acceptedCreateAccount =
                    Maybe.map (\accepted -> { accepted | acceptedAt = Just time }) model.acceptedCreateAccount
              }
            , Cmd.none
            )

        GotAuthResult _ (Ok ( connection, config, resp )) ->
            case ( resp.user, resp.refreshToken, resp.accessToken ) of
                ( Just user, Just refreshToken, Just accessToken ) ->
                    let
                        account : RellmAccount
                        account =
                            { server = connection.frontendHost
                            , userId = user.id
                            , username = user.username
                            , refreshToken = RellmAccounts.tokenFromExpirable refreshToken
                            , accessToken = RellmAccounts.tokenFromExpirable accessToken
                            , enabled = True
                            , avatarMediaId = Maybe.map .id user.avatar
                            , permissions = user.permissions
                            , realName = user.realName
                            , needsPassword = False
                            , sortOrder = nextFrontAccountSortOrder model

                            -- Login/CreateAccount's `User` never carries these (only a
                            -- self-or-Admin `GetUsers` lookup does, see `RellmAccount`'s own doc) --
                            -- read straight from `user` anyway rather than hardcoding `[]`, so
                            -- this doesn't have to change if that's ever loosened.
                            , syncDestinations = user.syncDestinations
                            , syncSources = user.syncSources
                            , aiModels = user.aiModels
                            , marketSubscriptions = user.marketSubscriptions
                            , mediaStorageBytesUsed = Conversions.int64ToInt user.mediaStorageBytesUsed
                            , mediaStorageLimitBytes = Maybe.map Conversions.int64ToInt user.mediaStorageLimitBytes
                            , phone = user.phone
                            , email = user.email
                            , hasPassword = user.hasPassword
                            }

                        newModel : Model
                        newModel =
                            { model
                                | accounts =
                                    RellmAccounts.upsertRellmAccount account model.accounts
                                        |> RellmAccounts.disableOtherRellmAccountsOnServer (rellmAccountId account) account.server
                                , servers =
                                    RellmServers.upsertRellmServer (nextFrontSortOrder model) (RellmServers.rellmServerFrom connection True config) model.servers
                                        |> RellmServers.enableRellmServerFor connection.frontendHost
                                , accountForm =
                                    let
                                        form : AccountForm
                                        form =
                                            model.accountForm
                                    in
                                    { form | password = "", showPasswordAsText = False, status = Idle }
                                , newAccountType = Nothing
                                , acceptedCreateAccount = Nothing
                                , contactAuth = ContactAuth.initial
                                , authRequestId = model.authRequestId + 1

                                -- Collapse the form (and any reauth filter) so the accounts list re-appears.
                                , addAccountServerFormType = Nothing
                                , reauthenticatingAccount = Nothing
                            }

                        ( promptModel, promptCmd ) =
                            openPolicyPrompt (notePendingPolicies (rellmAccountId account) user newModel)
                    in
                    ( promptModel, Cmd.batch [ persist promptModel, promptCmd ] )

                -- First phase of a two-phase SMS/email login or create-account: a code went out, and
                -- the form now asks for it (`UI.ContactAuthView.codeStep`).
                _ ->
                    case resp.verificationChallenge of
                        Just _ ->
                            if model.newAccountType /= Just CreateNewAccount && model.contactAuth.method == ContactAuth.PasswordMethod then
                                -- A login code can only be for an SMS/email method; with Password
                                -- picked there's no step to show it on.
                                ( updateForm (\f -> { f | status = Idle }) model, Cmd.none )

                            else
                                applyVerificationChallenge resp model

                        Nothing ->
                            ( updateForm (\f -> { f | status = Errored "Server response was missing user/token data." }) model
                            , Cmd.none
                            )

        GotAuthResult _ (Err err) ->
            ( updateForm (\f -> { f | status = Errored (authErrorToString err) }) model
            , Cmd.none
            )

        FederatedAccountReceived account ->
            -- Same upsert as `GotAuthResult`, but the account arrived already
            -- signed-in (via `Pages.Auth.From.EncryptedAccountAuthTokens_`'s SSO hand-off, or
            -- `Pages.Auth.To.Key_`'s own "sign back in here" second login) rather than through this
            -- form's own `LoginClicked` -- always enabled once accepted, regardless of what `enabled`
            -- it carried across the wire. Either way there's no form submission of its own for the
            -- user to have watched settle, so `federatedSignInNotice` surfaces a brief confirmation
            -- (see its own doc) that something just happened.
            let
                enabledAccount : RellmAccount
                enabledAccount =
                    -- `account.sortOrder` crossed the wire from whatever it meant in the sending
                    -- origin's own account list -- meaningless here, so it's reassigned fresh
                    -- (unless this account's already known locally, in which case `RellmAccounts.upsertRellmAccount`
                    -- below keeps its existing local `sortOrder` anyway -- see that function's own
                    -- doc).
                    { account | enabled = True, sortOrder = nextFrontAccountSortOrder model }

                newModel : Model
                newModel =
                    { model
                        | accounts =
                            RellmAccounts.upsertRellmAccount enabledAccount model.accounts
                                |> RellmAccounts.disableOtherRellmAccountsOnServer (rellmAccountId enabledAccount) enabledAccount.server
                        , servers = RellmServers.enableRellmServerFor enabledAccount.server model.servers
                        , federatedSignInNotice = Just enabledAccount
                    }

                -- The account's server may not be known (or may be known but
                -- disconnected) on this origin yet -- same situation `init`'s
                -- `missingServerHosts` handles for accounts surviving from stale/
                -- corrupted localStorage. When it's already connected, `GotReconnectResult`
                -- won't fire again the way it does for a fresh reconnect below (which itself
                -- calls `refreshPermissionsForServer` on success) -- so this account's
                -- `permissions`/`syncDestinations`/`syncSources`/`aiModels`
                -- (see `RellmAccount`'s own doc) would otherwise sit stale (whatever `account`
                -- carried across the SSO hand-off) until some later, unrelated reconnect.
                -- Refresh it directly here instead so it's current immediately.
                existingConnectedServer : Maybe RellmServer
                existingConnectedServer =
                    model.servers
                        |> List.filter (\s -> s.frontendHost == enabledAccount.server && s.connected /= Nothing)
                        |> List.head

                refreshCmd : Cmd Msg
                refreshCmd =
                    case existingConnectedServer of
                        Just server ->
                            refreshPermissions server enabledAccount

                        Nothing ->
                            RellmServers.negotiateRellmServerConfig (RellmServers.isSecure req) enabledAccount.server
                                |> Task.attempt (GotReconnectResult enabledAccount.server True False)
            in
            ( newModel
            , Cmd.batch
                [ persist newModel
                , refreshCmd
                , Process.sleep federatedSignInNoticeDuration |> Task.perform (\_ -> DismissFederatedSignInNotice)
                ]
            )

        KeepSessionsFresh now ->
            ( model
            , model.accounts
                |> List.filter (\a -> a.enabled && not a.needsPassword && RellmAccounts.expiresWithin keepSessionsFreshMarginMillis now a.accessToken)
                |> List.filterMap
                    (\account ->
                        model.servers
                            |> List.filter (\s -> s.frontendHost == account.server)
                            |> List.head
                            |> Maybe.andThen RellmServers.connectionOf
                            |> Maybe.map
                                (\connection ->
                                    RellmAccounts.refreshAccessToken connection account
                                        |> Task.attempt (GotSessionKeptFresh (rellmAccountId account) account)
                                )
                    )
                |> Cmd.batch
            )

        GotSessionKeptFresh _ account (Ok ( _, response )) ->
            update req (AccessTokenResponseReceived account response) model

        -- Same rules as any other refresh: only the server rejecting the refresh token itself (`Unauthenticated`)
        -- means the account needs its password again; an unreachable server is retried at the next tick.
        GotSessionKeptFresh accId _ (Err err) ->
            update req (GotPermissionsRefresh accId (Err err)) model

        AccessTokenResponseReceived account accessTokenResponse ->
            let
                newModel : Model
                newModel =
                    { model
                        | accounts =
                            List.map
                                (\a ->
                                    if a.userId == account.userId && a.server == account.server then
                                        case ( accessTokenResponse.accessToken, accessTokenResponse.refreshToken ) of
                                            ( Just accessToken, Just refreshToken ) ->
                                                { a
                                                    | accessToken = RellmAccounts.tokenFromExpirable accessToken
                                                    , refreshToken = RellmAccounts.tokenFromExpirable refreshToken
                                                }

                                            ( Just accessToken, Nothing ) ->
                                                { a | accessToken = RellmAccounts.tokenFromExpirable accessToken }

                                            ( Nothing, Just refreshToken ) ->
                                                { a | refreshToken = RellmAccounts.tokenFromExpirable refreshToken }

                                            ( Nothing, Nothing ) ->
                                                a

                                    else
                                        a
                                )
                                model.accounts
                    }
            in
            ( newModel, persist newModel )

        GotReconnectResult frontendHost enabled appendToEnd result ->
            let
                newItemSortOrder : Int
                newItemSortOrder =
                    if appendToEnd then
                        nextBackSortOrder model

                    else
                        nextFrontSortOrder model

                insert : RellmServer -> List RellmServer -> List RellmServer
                insert =
                    if appendToEnd then
                        RellmServers.upsertRellmServerAppend newItemSortOrder

                    else
                        RellmServers.upsertRellmServer newItemSortOrder
            in
            case result of
                Ok ( connection, config ) ->
                    let
                        server : RellmServer
                        server =
                            RellmServers.rellmServerFrom connection enabled config

                        newModel : Model
                        newModel =
                            { model
                                | servers = insert server model.servers
                                , browsingHostConfigResolved = model.browsingHostConfigResolved || frontendHost == model.browsingHost
                            }
                    in
                    -- Replaces (rather than just skipping) any existing entry for this host,
                    -- keeping its place in the list (see `RellmServers.upsertRellmServer`) -- this fires on
                    -- every reconnect (app startup/reload, `init`'s `reconnectCmds`), so an
                    -- unconditional append here would otherwise duplicate the server on each
                    -- successful reconnect. Also refresh permissions for any of its accounts
                    -- now that we can actually reach it -- this is what makes permissions
                    -- (and access tokens -- see `needsPassword`) current on app startup/
                    -- reload, not just after a fresh login. `refreshPermissionsForServer`
                    -- itself persists (this server's own addition included) once that
                    -- settles -- see its own doc.
                    ( newModel
                    , Cmd.batch
                        [ refreshPermissionsForServer server newModel.accounts

                        -- A returning browser already knows its own server (it's persisted), so on the Elm dev
                        -- server this -- not `GotMainServerResult`, which only fires for a server seen for the
                        -- first time -- is the startup path that has to fetch its custom CSS. (A no-op unless
                        -- this is the page's own server on the dev server -- see `devCustomCssCmd`.)
                        , devCustomCssCmd newModel server
                        ]
                    )

                Err _ ->
                    -- Couldn't reconnect (server's down, moved, etc.). Rather than dropping it
                    -- (which would silently erase it from what's persisted, see
                    -- `RellmServers.encodePersistedRellmServer`, the very next time `persist` fires), mark/keep
                    -- it disconnected in place -- `RellmServers.disconnectedRellmServer` if this host has no
                    -- entry yet at all (e.g. a federated server whose very first negotiation
                    -- failed), otherwise leave any existing entry (already disconnected, or
                    -- about to be replaced by a still-in-flight reconnect for the same host)
                    -- untouched. Still settles this server's startup-sweep unit, if one's
                    -- pending -- see `settleStartupUnit`.
                    let
                        newModel : Model
                        newModel =
                            (if List.any (\s -> s.frontendHost == frontendHost) model.servers then
                                model

                             else
                                { model | servers = insert (RellmServers.disconnectedRellmServer { frontendHost = frontendHost, enabled = enabled, sortOrder = 0, lastConnection = Nothing }) model.servers }
                            )
                                |> (\m -> { m | browsingHostConfigResolved = m.browsingHostConfigResolved || frontendHost == m.browsingHost })
                    in
                    settleStartupUnit newModel

        GotMainServerResult result ->
            case result of
                Ok ( connection, config ) ->
                    let
                        -- If the host we're browsing from turns out to be a backend-only
                        -- host presenting a different public identity (e.g. we ended up on
                        -- jonline.io.getj.online, a CDN's backend, when jonline.io is the
                        -- real front door), treat *that* as the main server instead --
                        -- exactly as if the user had typed it in directly.
                        resolvedFrontend : String
                        resolvedFrontend =
                            RellmServers.resolvedFrontendHost model.browsingHost config

                        correctedConnection : Connection
                        correctedConnection =
                            { connection | frontendHost = resolvedFrontend }

                        server : RellmServer
                        server =
                            RellmServers.rellmServerFrom correctedConnection True config

                        -- Mirrors `federatedServerCmds` below, for `FederationInfo.mastodonServers`
                        -- instead of `.servers` -- but unlike a real `FederatedServer`, browsing a
                        -- Mastodon instance needs no negotiation/connection at all (see
                        -- `Shared.Federation.Mastodon.fetchPosts`'s own doc: it's a plain
                        -- unauthenticated `GET`), so this can just fold straight into `newModel`
                        -- rather than firing its own `Cmd`s. `configuredByDefault` alone decides
                        -- whether an instance gets added to the browse list at all;
                        -- `pinnedByDefault` alone decides whether it starts `enabled` (a merely
                        -- `configuredByDefault` one is added but starts switched off, for the user
                        -- to opt into) -- same split `federatedServerCmds` below already makes for
                        -- real `FederatedServer`s.
                        defaultBrowsedMastodonInstances : List BrowsedMastodonInstance
                        defaultBrowsedMastodonInstances =
                            config.federationInfo
                                |> Maybe.map .mastodonServers
                                |> Maybe.withDefault []
                                |> List.filter
                                    (\ms ->
                                        Maybe.withDefault False ms.configuredByDefault || Maybe.withDefault False ms.pinnedByDefault
                                    )
                                |> List.map
                                    (\ms ->
                                        { host = ms.domain
                                        , enabled = Maybe.withDefault False ms.pinnedByDefault
                                        , logoUrl = Nothing
                                        , displayName = Nothing
                                        , sortOrder = 0
                                        }
                                    )

                        -- (Like the Mastodon defaults above, one the user later removes comes back on the
                        -- next first-visit sweep -- there's no "dismissed" memory for either.)
                        --
                        -- Same idea for `FederationInfo.blueskyServers`: an AppView needs no negotiation
                        -- either (it's anonymous reads from a public host). Only one Bluesky source is
                        -- ever enabled at once, so just the first `pinnedByDefault` one starts on --
                        -- and only if no Bluesky account/AppView is already enabled from a previous
                        -- visit's choices.
                        defaultBlueskyAppViews : List BlueskyAppView
                        defaultBlueskyAppViews =
                            let
                                nothingEnabledYet : Bool
                                nothingEnabledYet =
                                    not (List.any .enabled model.blueskyAccounts || List.any .enabled model.blueskyAppViews)

                                wanted : List BlueskyServer
                                wanted =
                                    config.federationInfo
                                        |> Maybe.map .blueskyServers
                                        |> Maybe.withDefault []
                                        |> List.filter
                                            (\bs ->
                                                not (String.isEmpty bs.host)
                                                    && (Maybe.withDefault False bs.configuredByDefault || Maybe.withDefault False bs.pinnedByDefault)
                                                    && not (List.any (\a -> a.host == bs.host) model.blueskyAppViews)
                                            )

                                firstPinned : Maybe String
                                firstPinned =
                                    wanted
                                        |> List.filter (\bs -> Maybe.withDefault False bs.pinnedByDefault)
                                        |> List.head
                                        |> Maybe.map .host
                            in
                            wanted
                                |> List.indexedMap
                                    (\idx bs ->
                                        { host = bs.host
                                        , enabled = nothingEnabledYet && firstPinned == Just bs.host
                                        , sortOrder = nextBackSortOrder model + List.length newlyAddedMastodonInstances + idx
                                        }
                                    )

                        -- Appended at the back (like `federatedServerCmds`'s own servers, via
                        -- `appendToEnd`), each getting the next sequential back `sortOrder` so
                        -- they keep their own relative order among themselves too.
                        newlyAddedMastodonInstances : List BrowsedMastodonInstance
                        newlyAddedMastodonInstances =
                            defaultBrowsedMastodonInstances
                                |> List.filter (\di -> not (List.any (\i -> i.host == di.host) model.browsedMastodonInstances))
                                |> List.indexedMap (\idx di -> { di | sortOrder = nextBackSortOrder model + idx })

                        newModel : Model
                        newModel =
                            { model
                                | mainFrontendHost = resolvedFrontend
                                , servers = RellmServers.upsertRellmServer 0 server model.servers
                                , browsingHostConfigResolved = True
                                , browsedMastodonInstances = model.browsedMastodonInstances ++ newlyAddedMastodonInstances
                                , blueskyAppViews = model.blueskyAppViews ++ defaultBlueskyAppViews
                            }

                        -- Fetches each newly-added default instance's logo/name, same as
                        -- `BrowseMastodonInstanceClicked` does for a manually-added one.
                        mastodonInstanceLogoCmds : List (Cmd Msg)
                        mastodonInstanceLogoCmds =
                            newlyAddedMastodonInstances
                                |> List.map (\i -> Task.attempt (GotMastodonInstanceInfoResult i.host) (MastodonServers.fetchMastodonInstanceInfoTask i.host))

                        -- The base host may recommend other servers to federate with (see
                        -- `federation.proto`'s `FederatedServer`). At this first-setup moment
                        -- (this whole branch only runs the first time we've ever seen this
                        -- browsing host -- see `init`'s `browsingHostAlreadyKnown`), connect to
                        -- each one that's `configuredByDefault`, appending it to the *end* of
                        -- the server list once negotiated (see `RellmServers.upsertRellmServerAppend`) -- unlike
                        -- a server added later (which lands right after the current server, see
                        -- `RellmServers.upsertRellmServer`), these are recommendations the user didn't ask for, so
                        -- they shouldn't jump ahead of any server already in the list.
                        -- `pinnedByDefault` ones are enabled immediately, the rest added
                        -- disabled for the user to opt into.
                        federatedServerCmds : List (Cmd Msg)
                        federatedServerCmds =
                            config.federationInfo
                                |> Maybe.map .servers
                                |> Maybe.withDefault []
                                |> List.filter
                                    (\fs ->
                                        fs.host /= resolvedFrontend && Maybe.withDefault False fs.configuredByDefault
                                    )
                                |> List.map
                                    (\fs ->
                                        RellmServers.negotiateRellmServerConfig (RellmServers.isSecure req) fs.host
                                            |> Task.attempt (GotReconnectResult fs.host (Maybe.withDefault False fs.pinnedByDefault) True)
                                    )
                    in
                    -- `refreshPermissionsForServer` persists (this server's own addition/
                    -- `mainFrontendHost` change included) once it settles -- see its own doc.
                    -- `browsedMastodonInstances` uses its own separate port, so its default-browsed
                    -- additions above need their own explicit persist here rather than riding along.
                    ( newModel
                    , Cmd.batch
                        (refreshPermissionsForServer server newModel.accounts
                            :: devCustomCssCmd newModel server
                            :: Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel)
                            :: persistBluesky newModel
                            :: federatedServerCmds
                            ++ mastodonInstanceLogoCmds
                        )
                    )

                Err _ ->
                    -- Still settles this server's startup-sweep unit, if one's pending -- see
                    -- `settleStartupUnit`.
                    settleStartupUnit { model | browsingHostConfigResolved = True }

        AccountsAndServersBroadcastReceived value ->
            case Decode.decodeValue persistedStateDecoder value of
                Err _ ->
                    ( model, Cmd.none )

                Ok persisted ->
                    let
                        -- Every host the broadcast still lists, keeping this tab's existing
                        -- entry (connected or disconnected -- see `RellmServer.connected`) in place
                        -- if it has one, adopting the broadcasting tab's `enabled` flag;
                        -- otherwise seeding a fresh disconnected placeholder (e.g. a server
                        -- added in another tab this one hasn't reconnected to yet -- mirrors
                        -- `init`'s own seeding). Drops any host this tab knows about that the
                        -- broadcast no longer lists (removed there via `RemoveServerClicked`).
                        keptServers : List RellmServer
                        keptServers =
                            persisted.servers
                                |> List.map
                                    (\ps ->
                                        model.servers
                                            |> List.filter (\s -> s.frontendHost == ps.frontendHost)
                                            |> List.head
                                            |> Maybe.map (\s -> { s | enabled = ps.enabled, sortOrder = ps.sortOrder })
                                            |> Maybe.withDefault (RellmServers.disconnectedRellmServer ps)
                                    )

                        -- Hosts already connected -- no need to attempt another reconnect for
                        -- those; anything else (never known, or known but still disconnected)
                        -- gets one, mirroring `init`'s `reconnectCmds`.
                        connectedHosts : List String
                        connectedHosts =
                            keptServers |> List.filter (\s -> s.connected /= Nothing) |> List.map .frontendHost

                        newServerCmds : List (Cmd Msg)
                        newServerCmds =
                            persisted.servers
                                |> List.filter (\ps -> not (List.member ps.frontendHost connectedHosts))
                                |> List.map
                                    (\ps ->
                                        RellmServers.negotiateRellmServerConfigWith ps.lastConnection (RellmServers.isSecure req) ps.frontendHost
                                            |> Task.attempt (GotReconnectResult ps.frontendHost ps.enabled False)
                                    )

                        -- Same as `init`'s `missingServerHosts`/`missingServerCmds`: accounts
                        -- whose server host isn't in `persisted.servers` at all (stale/
                        -- corrupted state in the broadcasting tab) still deserve a reconnect
                        -- attempt here.
                        missingServerHosts : List String
                        missingServerHosts =
                            persisted.accounts
                                |> List.map .server
                                |> List.filter (\host -> not (List.any (\ps -> ps.frontendHost == host) persisted.servers))
                                |> Set.fromList
                                |> Set.toList

                        missingServerCmds : List (Cmd Msg)
                        missingServerCmds =
                            List.map
                                (\host ->
                                    RellmServers.negotiateRellmServerConfig (RellmServers.isSecure req) host
                                        |> Task.attempt (GotReconnectResult host (List.any (\a -> a.server == host && a.enabled) persisted.accounts) False)
                                )
                                missingServerHosts

                        newModel : Model
                        newModel =
                            { model
                                | accounts = persisted.accounts
                                , servers = keptServers
                                , pushEnabledAccounts = persisted.pushAccounts

                                -- (An account the other tab removed took its registration with it, and one it turned notifications off
                                -- for -- possibly while that account's server was unreachable, so the opt-out was only persisted --
                                -- no longer shows them as on here.)
                                , pushSubscriptions =
                                    Dict.filter
                                        (\id _ ->
                                            List.any (\account -> rellmAccountId account == id) persisted.accounts
                                                && not (List.member id model.pushEnabledAccounts && not (List.member id persisted.pushAccounts))
                                        )
                                        model.pushSubscriptions
                            }

                        -- A prompt for an account the other tab switched off or removed comes down here too.
                        ( promptedModel, promptCmd ) =
                            openPolicyPrompt newModel
                    in
                    ( promptedModel, Cmd.batch (promptCmd :: newServerCmds ++ missingServerCmds) )

        BlueskyAccountsBroadcastReceived value ->
            -- Unlike `AccountsAndServersBroadcastReceived`'s `servers`, a `BlueskyAccount` carries no
            -- separate "connected this session" state to preserve -- the broadcast value is already
            -- the other tab's complete, authoritative state (same shape `persistBlueskyAccounts` itself
            -- persists), so this can just replace `blueskyAccounts`/`blueskyAppViews` outright.
            case Decode.decodeValue BlueskyAppViews.stateDecoder value of
                Ok bluesky ->
                    ( { model | blueskyAccounts = bluesky.accounts, blueskyAppViews = BlueskyAppViews.normalize bluesky.accounts bluesky.appViews }, Cmd.none )

                Err _ ->
                    ( model, Cmd.none )

        MastodonAccountsAndServersBroadcastReceived value ->
            -- Same reasoning as `BlueskyAccountsBroadcastReceived` -- a full, authoritative
            -- replacement of both fields this port bundles together.
            case Decode.decodeValue mastodonAccountsAndServersDecoder value of
                Ok mastodon ->
                    ( { model | mastodonAccounts = mastodon.accounts, browsedMastodonInstances = mastodon.browsedInstances }, Cmd.none )

                Err _ ->
                    ( model, Cmd.none )

        ToggleAccountEnabled id ->
            let
                toggledAccounts : List RellmAccount
                toggledAccounts =
                    List.map
                        (\account ->
                            if rellmAccountId account == id then
                                { account | enabled = not account.enabled }

                            else
                                account
                        )
                        model.accounts

                justEnabledAccount : Maybe RellmAccount
                justEnabledAccount =
                    toggledAccounts
                        |> List.filter (\a -> rellmAccountId a == id && a.enabled)
                        |> List.head

                -- Only one account per server may be enabled (signed in) at a time --
                -- enabling this one disables any other account already enabled on the
                -- same server.
                exclusiveAccounts : List RellmAccount
                exclusiveAccounts =
                    case justEnabledAccount of
                        Just account ->
                            RellmAccounts.disableOtherRellmAccountsOnServer id account.server toggledAccounts

                        Nothing ->
                            toggledAccounts

                newServers : List RellmServer
                newServers =
                    case justEnabledAccount of
                        Just account ->
                            RellmServers.enableRellmServerFor account.server model.servers

                        Nothing ->
                            model.servers

                newModel : Model
                newModel =
                    { model | accounts = exclusiveAccounts, servers = newServers }

                refreshCmd : Cmd Msg
                refreshCmd =
                    justEnabledAccount
                        |> Maybe.andThen
                            (\account ->
                                RellmServers.rellmServerForHost newModel.servers account.server
                                    |> Maybe.map (\server -> refreshPermissions server account)
                            )
                        |> Maybe.withDefault Cmd.none
            in
            ( newModel, Cmd.batch [ persist newModel, refreshCmd ] )

        RemoveAccountClicked id ->
            -- Doesn't actually remove the account yet -- starts its fade-out
            -- (see `accountAnimations`), which sends `FinishRemoveAccount` once
            -- that finishes to do the real removal. Keyed by `combinedAccountItemKey`'s
            -- `"account:"` namespace, same as every other `CombinedAccountItem` kind sharing this
            -- dict -- `FinishRemoveAccount` itself still takes the bare `id`, since that's what
            -- `rellmAccountId`/`Shared.ConfirmAccountDelete` actually compare against.
            let
                key : String
                key =
                    "account:" ++ id

                currentState : UI.Flip.State Msg
                currentState =
                    Dict.get key model.accountAnimations |> Maybe.withDefault UI.Flip.restingState
            in
            ( { model | accountAnimations = Dict.insert key (UI.Flip.remove (FinishRemoveAccount id) currentState) model.accountAnimations }
            , Cmd.none
            )

        FinishRemoveAccount id ->
            let
                newModel : Model
                newModel =
                    { model
                        | accounts = List.filter (\account -> rellmAccountId account /= id) model.accounts
                        , accountAnimations = Dict.remove ("account:" ++ id) model.accountAnimations

                        -- Its session ends on the server just below, which takes its push registration along
                        -- (`RegisterPushSubscription`); nothing is left to put back.
                        , pushSubscriptions = Dict.remove id model.pushSubscriptions
                        , pushEnabledAccounts = List.filter ((/=) id) model.pushEnabledAccounts
                    }
            in
            -- Ending the session on the server waits for the account to really go (not the start of its fade-out):
            -- until then pages are still making requests with it, which would all start failing.
            ( newModel, Cmd.batch [ persist newModel, signOutOnServer model id ] )

        MoveAccountItemUpClicked id ->
            ( model
            , UI.Flip.beginReorder combinedAccountItemKey
                accountRowDomId
                (\movedId neighborId _ result -> GotPreMoveAccountItemPositions movedId neighborId result)
                -1
                id
                (combinedAccountItems model)
            )

        MoveAccountItemDownClicked id ->
            ( model
            , UI.Flip.beginReorder combinedAccountItemKey
                accountRowDomId
                (\movedId neighborId _ result -> GotPreMoveAccountItemPositions movedId neighborId result)
                1
                id
                (combinedAccountItems model)
            )

        GotPreMoveAccountItemPositions id neighborId (Err _) ->
            let
                newModel : Model
                newModel =
                    swapAccountItemSortOrders id neighborId model
            in
            ( newModel, persistCombinedItemOrder newModel )

        GotPreMoveAccountItemPositions id neighborId (Ok ( movedEl, neighborEl )) ->
            let
                newModel : Model
                newModel =
                    swapAccountItemSortOrders id neighborId model
            in
            ( { newModel
                | moveAnimations =
                    UI.Flip.applyReorder UI.Flip.Vertical AccountItemMoveSettled id neighborId movedEl neighborEl newModel.moveAnimations
              }
            , persistCombinedItemOrder newModel
            )

        MoveServerFeedItemLeftClicked id ->
            ( model
            , UI.Flip.beginReorder combinedServerFeedItemKey
                serverFeedItemChipDomId
                (\movedId neighborId _ result -> GotPreMoveServerFeedItemPositions movedId neighborId result)
                -1
                id
                (combinedServerFeedItems model)
            )

        MoveServerFeedItemRightClicked id ->
            ( model
            , UI.Flip.beginReorder combinedServerFeedItemKey
                serverFeedItemChipDomId
                (\movedId neighborId _ result -> GotPreMoveServerFeedItemPositions movedId neighborId result)
                1
                id
                (combinedServerFeedItems model)
            )

        GotPreMoveServerFeedItemPositions id neighborId (Err _) ->
            let
                newModel : Model
                newModel =
                    swapServerFeedItemSortOrders id neighborId model
            in
            ( newModel, persistCombinedItemOrder newModel )

        GotPreMoveServerFeedItemPositions id neighborId (Ok ( chipEl, neighborEl )) ->
            let
                newModel : Model
                newModel =
                    swapServerFeedItemSortOrders id neighborId model
            in
            ( { newModel
                | serverMoveAnimations =
                    UI.Flip.applyReorder UI.Flip.Horizontal ServerFeedItemMoveSettled id neighborId chipEl neighborEl newModel.serverMoveAnimations
              }
            , persistCombinedItemOrder newModel
            )

        AccountDragMsg dragMsg ->
            let
                config : UI.Drag.Config
                config =
                    accountDragConfig model

                ( newDrag, dragCmd, outputs ) =
                    UI.Drag.update config dragMsg model.accountDrag

                applyOutput : UI.Drag.Output -> Model -> Model
                applyOutput output current =
                    case output of
                        UI.Drag.Reordered newKeys ->
                            applyDraggedOrder accountItemSortOrderSpace config.groupOf config.keys newKeys current

                        UI.Drag.Slide slides ->
                            { current | moveAnimations = UI.Drag.applySlides AccountItemMoveSettled slides current.moveAnimations }

                newModel : Model
                newModel =
                    List.foldl applyOutput { model | accountDrag = newDrag } outputs
            in
            ( newModel
            , Cmd.batch [ Cmd.map AccountDragMsg dragCmd, persistIfReordered outputs newModel ]
            )

        ServerDragMsg dragMsg ->
            let
                config : UI.Drag.Config
                config =
                    serverDragConfig model

                ( newDrag, dragCmd, outputs ) =
                    UI.Drag.update config dragMsg model.serverDrag

                applyOutput : UI.Drag.Output -> Model -> Model
                applyOutput output current =
                    case output of
                        UI.Drag.Reordered newKeys ->
                            applyDraggedOrder serverFeedItemSortOrderSpace config.groupOf config.keys newKeys current

                        UI.Drag.Slide slides ->
                            { current | serverMoveAnimations = UI.Drag.applySlides ServerFeedItemMoveSettled slides current.serverMoveAnimations }

                newModel : Model
                newModel =
                    List.foldl applyOutput { model | serverDrag = newDrag } outputs
            in
            ( newModel
            , Cmd.batch [ Cmd.map ServerDragMsg dragCmd, persistIfReordered outputs newModel ]
            )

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

                ( newServerMoveAnimations, serverMoveCmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.serverMoveAnimations
            in
            ( { model | moveAnimations = newMoveAnimations, serverMoveAnimations = newServerMoveAnimations }
            , Cmd.batch (moveCmds ++ serverMoveCmds)
            )

        AccountItemMoveSettled id ->
            ( { model | moveAnimations = Dict.update id (Maybe.map (\state -> { state | moving = False })) model.moveAnimations }
            , Cmd.none
            )

        ServerFeedItemMoveSettled id ->
            ( { model | serverMoveAnimations = Dict.update id (Maybe.map (\state -> { state | moving = False })) model.serverMoveAnimations }
            , Cmd.none
            )

        AnimateItemFlip animMsg ->
            let
                step : String -> UI.Flip.State Msg -> ( Dict String (UI.Flip.State Msg), List (Cmd Msg) ) -> ( Dict String (UI.Flip.State Msg), List (Cmd Msg) )
                step key state ( states, cmds ) =
                    let
                        ( newState, cmd ) =
                            UI.Flip.animate animMsg state
                    in
                    ( Dict.insert key newState states, cmd :: cmds )

                ( newAccountAnimations, accountCmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.accountAnimations

                ( newServerAnimations, serverCmds ) =
                    Dict.foldl step ( Dict.empty, [] ) model.serverAnimations
            in
            ( { model | accountAnimations = newAccountAnimations, serverAnimations = newServerAnimations }
            , Cmd.batch (accountCmds ++ serverCmds)
            )

        ToggleServerEnabled frontendHost ->
            let
                wasEnabled : Bool
                wasEnabled =
                    RellmServers.rellmServerForHost model.servers frontendHost
                        |> Maybe.map .enabled
                        |> Maybe.withDefault False

                newModel : Model
                newModel =
                    { model
                        | servers =
                            List.map
                                (\server ->
                                    if server.frontendHost == frontendHost then
                                        { server | enabled = not server.enabled }

                                    else
                                        server
                                )
                                model.servers

                        -- Disabling a server takes its accounts along with it -- an account
                        -- signed into a server that's no longer included in aggregated data
                        -- shouldn't itself keep counting as "signed in" (e.g. for
                        -- `enabledAccounts`, or the Home feed). Re-enabling the server
                        -- doesn't reverse this automatically -- that's a deliberate,
                        -- separate choice per account, same as signing in fresh.
                        , accounts =
                            if wasEnabled then
                                List.map
                                    (\account ->
                                        if account.server == frontendHost then
                                            { account | enabled = False }

                                        else
                                            account
                                    )
                                    model.accounts

                            else
                                model.accounts
                    }
            in
            ( newModel, persist newModel )

        ReconnectServerClicked frontendHost ->
            -- Manual retry for a disconnected server (see `RellmServer.connected`) --
            -- functionally identical to `init`'s own `reconnectCmds`, just fired
            -- on demand rather than at startup. Keeps whatever `enabled` this
            -- host currently has; `GotReconnectResult` replaces the placeholder
            -- in place (preserving its position) on success, or leaves it
            -- disconnected on failure.
            let
                enabled : Bool
                enabled =
                    RellmServers.rellmServerForHost model.servers frontendHost
                        |> Maybe.map .enabled
                        |> Maybe.withDefault False
            in
            ( model
            , RellmServers.negotiateRellmServerConfig (RellmServers.isSecure req) frontendHost
                |> Task.attempt (GotReconnectResult frontendHost enabled False)
            )

        AddServerClicked ->
            let
                host : String
                host =
                    String.trim model.accountForm.server
            in
            if String.isEmpty host then
                ( model, Cmd.none )

            else if List.any (\s -> s.frontendHost == host && s.connected /= Nothing) model.servers then
                ( model
                    |> updateAddServerForm (\f -> { f | status = Errored "That server is already in your list." })
                    |> updateForm (\f -> { f | status = clearErrored f.status })
                , Cmd.none
                )

            else
                -- Also reached for a host that's already in the list but currently
                -- disconnected (see `RellmServer.connected`) -- functions as that
                -- placeholder's "Reconnect" (see `ReconnectServerClicked`), just via
                -- the Add Server form instead of a dedicated button.
                ( model
                    |> updateAddServerForm (\f -> { f | status = Submitting })
                    |> updateForm (\f -> { f | status = clearErrored f.status })
                , RellmServers.negotiateRellmServerConfig (RellmServers.isSecure req) host
                    |> Task.attempt GotNewServerResult
                )

        GotNewServerResult result ->
            case result of
                Ok ( connection, config ) ->
                    let
                        newModel : Model
                        newModel =
                            { model
                                | servers = RellmServers.upsertRellmServer (nextFrontSortOrder model) (RellmServers.rellmServerFrom connection True config) model.servers
                                , addServerForm = emptyAddServerForm
                            }
                    in
                    -- The server just typed into the (shared) Server field is now valid, so
                    -- Username/Password become enabled -- move focus there, same as if the
                    -- user had hit Enter on an already-known server (see `formView`).
                    ( newModel
                    , Cmd.batch [ persist newModel, Task.attempt (\_ -> NoOp) (Dom.focus "account-form-username") ]
                    )

                Err err ->
                    ( updateAddServerForm (\f -> { f | status = Errored (grpcErrorToString err) }) model
                    , Cmd.none
                    )

        ToggleRecommendedServersExpanded ->
            let
                newlyExpanded : Bool
                newlyExpanded =
                    not model.recommendedServersExpanded

                -- Only fetch hosts we haven't already cached (see
                -- `recommendedServerConnections`'s own doc) -- reopening the
                -- strip after having already expanded it once this session
                -- shouldn't re-fetch everything from scratch.
                hosts : List String
                hosts =
                    if newlyExpanded then
                        recommendedFederatedServers model
                            |> List.map .host

                    else
                        []

                ( newModel, fetchCmd ) =
                    fetchServerPreviews req hosts { model | recommendedServersExpanded = newlyExpanded }
            in
            ( newModel, fetchCmd )

        -- Same preview fetch as the recommended strip's, for any other page that shows servers
        -- the user hasn't added (e.g. the Federation tab's list) -- see `fetchServerPreviews`.
        -- A host that's already one of the user's own connected servers has its own branding (see
        -- `RellmServers.previewOf`), so it's skipped.
        EnsureServerPreviews hosts ->
            let
                ( newModel, fetchCmd ) =
                    fetchServerPreviews req
                        (List.filter
                            (\host -> (RellmServers.rellmServerForHost model.servers host |> Maybe.andThen .connected) == Nothing)
                            hosts
                        )
                        model
            in
            ( newModel, fetchCmd )

        GotRecommendedServerConfig host result ->
            case result of
                Ok ( connection, config ) ->
                    ( { model | recommendedServerConnections = Dict.insert host (RellmServers.rellmServerFrom connection False config) model.recommendedServerConnections }
                    , Cmd.none
                    )

                Err _ ->
                    -- Leaves the disconnected placeholder `ToggleRecommendedServersExpanded`
                    -- already inserted in place -- same "still shows, just dimmed" treatment
                    -- as any other unreachable server chip -- and remembers the host didn't answer
                    -- like a Rellm server (`nonRellmHosts`).
                    ( { model | nonRellmHosts = Set.insert host model.nonRellmHosts }, Cmd.none )

        RecommendedServerClicked host ->
            -- Reuses the connection already cached in `recommendedServerConnections`
            -- (see `RellmServers.resolveHost`) if its fetch already resolved, rather than
            -- renegotiating one from scratch.
            ( model
            , RellmServers.resolveHost (RellmServers.isSecure req) (Dict.values model.recommendedServerConnections) host
                |> Task.attempt (GotRecommendedServerAddResult host)
            )

        GotRecommendedServerAddResult host result ->
            case result of
                Ok ( connection, config ) ->
                    let
                        -- An explicit tap on a recommended-server chip is exactly the
                        -- same kind of deliberate "add this server" action as
                        -- `GotNewServerResult`'s manual Add Server flow -- enabled
                        -- immediately, same as that.
                        newModel : Model
                        newModel =
                            { model
                                | servers = RellmServers.upsertRellmServer (nextFrontSortOrder model) (RellmServers.rellmServerFrom connection True config) model.servers
                                , recommendedServerConnections = Dict.remove host model.recommendedServerConnections
                            }
                    in
                    ( newModel, persist newModel )

                Err _ ->
                    ( model, Cmd.none )

        RemoveServerClicked frontendHost ->
            -- Same "fade first, actually remove once that finishes" deferral as
            -- `RemoveAccountClicked` -- see `serverAnimations`.
            if RellmAccounts.rellmServerHasRellmAccounts model.accounts frontendHost || frontendHost == model.mainFrontendHost then
                ( model, Cmd.none )

            else
                let
                    key : String
                    key =
                        "server:" ++ frontendHost

                    currentState : UI.Flip.State Msg
                    currentState =
                        Dict.get key model.serverAnimations |> Maybe.withDefault UI.Flip.restingState
                in
                ( { model | serverAnimations = Dict.insert key (UI.Flip.remove (FinishRemoveServer frontendHost) currentState) model.serverAnimations }
                , Cmd.none
                )

        FinishRemoveServer frontendHost ->
            let
                removedModel : Model
                removedModel =
                    { model
                        | servers = List.filter (\s -> s.frontendHost /= frontendHost) model.servers
                        , serverAnimations = Dict.remove ("server:" ++ frontendHost) model.serverAnimations

                        -- Drop any stale branding cached from before this host was
                        -- added (see `recommendedServerConnections`'s doc) -- otherwise
                        -- it reappears in the recommended strip still pointing at the
                        -- placeholder left behind by `GotRecommendedServerAddResult`'s
                        -- `Dict.remove`, and never gets refetched.
                        , recommendedServerConnections = Dict.remove frontendHost model.recommendedServerConnections
                    }

                -- If the strip is open right now, the chip for this host is already
                -- back on screen (it just became "recommended" again) -- refetch its
                -- branding immediately instead of waiting on a collapse/re-expand,
                -- mirroring `ToggleRecommendedServersExpanded`'s own fetch.
                needsRefetch : Bool
                needsRefetch =
                    removedModel.recommendedServersExpanded
                        && List.any (\fs -> fs.host == frontendHost) (recommendedFederatedServers removedModel)

                newModel : Model
                newModel =
                    if needsRefetch then
                        { removedModel
                            | recommendedServerConnections =
                                Dict.insert frontendHost
                                    (RellmServers.disconnectedRellmServer { frontendHost = frontendHost, enabled = False, sortOrder = 0, lastConnection = Nothing })
                                    removedModel.recommendedServerConnections
                        }

                    else
                        removedModel
            in
            ( newModel
            , Cmd.batch
                [ persist newModel
                , if needsRefetch then
                    RellmServers.negotiateRellmServerConfig (RellmServers.isSecure req) frontendHost
                        |> Task.attempt (GotRecommendedServerConfig frontendHost)

                  else
                    Cmd.none
                ]
            )

        ToggleAccountsPanel ->
            let
                newlyShown : Bool
                newlyShown =
                    not model.showAccountsPanel

                newModel : Model
                newModel =
                    { model | showAccountsPanel = newlyShown, accountsPanelOpened = model.accountsPanelOpened || newlyShown }
            in
            ( if newlyShown then
                repopulateBlankServerField newModel

              else
                collapseAddAccountFormIfIdle
                    (resetFocusedAccountContactMethods { newModel | recommendedServersExpanded = False, focusedAccount = Nothing, focusedFederatedAccount = Nothing })
            , Cmd.none
            )

        CloseAccountsPanel ->
            ( collapseAddAccountFormIfIdle
                (resetFocusedAccountContactMethods
                    { model
                        | showAccountsPanel = False
                        , createAccountConfirmation = Nothing
                        , acceptedCreateAccount = Nothing
                        , recommendedServersExpanded = False
                        , focusedAccount = Nothing
                        , focusedFederatedAccount = Nothing
                    }
                )
            , Cmd.none
            )

        AccountAvatarClicked account ->
            if isFocusedAccount model account then
                ( resetFocusedAccountContactMethods { model | focusedAccount = Nothing }, Cmd.none )

            else
                ( resetFocusedAccountContactMethods { model | focusedAccount = Just account }, Cmd.none )

        FederatedAccountClicked key ->
            ( { model
                | focusedFederatedAccount =
                    if model.focusedFederatedAccount == Just key then
                        Nothing

                    else
                        Just key
              }
            , Cmd.none
            )

        CloseFocusedAccount ->
            ( resetFocusedAccountContactMethods { model | focusedAccount = Nothing, focusedFederatedAccount = Nothing }, Cmd.none )

        ContactMethodsMenuToggled ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | contactMethodsExpanded = not current.contactMethodsExpanded } }, Cmd.none )

        ContactMethodPhoneEditClicked ->
            case freshFocusedAccount model of
                Just account ->
                    let
                        current : RellmContactMethods
                        current =
                            currentFocusedAccountContactMethods model
                    in
                    ( { model
                        | focusedAccountContactMethods =
                            Just
                                { current
                                    | phoneEdit =
                                        Just
                                            { input = contactMethodEditValue "tel:" account.phone
                                            , visibility = account.phone |> Maybe.map .visibility |> Maybe.withDefault PRIVATE
                                            , status = RellmAccounts.Idle
                                            }
                                }
                      }
                    , Cmd.none
                    )

                Nothing ->
                    ( model, Cmd.none )

        ContactMethodPhoneInputChanged input ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | phoneEdit = current.phoneEdit |> Maybe.map (\edit -> { edit | input = input }) } }
            , Cmd.none
            )

        ContactMethodPhoneVisibilityChanged text ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model
                | focusedAccountContactMethods =
                    Just
                        { current
                            | phoneEdit =
                                current.phoneEdit
                                    |> Maybe.map (\edit -> { edit | visibility = contactMethodVisibilityFromText text |> Maybe.withDefault edit.visibility })
                        }
              }
            , Cmd.none
            )

        ContactMethodPhoneCancelClicked ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | phoneEdit = Nothing } }, Cmd.none )

        ContactMethodPhoneHistoryToggled ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | phoneHistoryExpanded = not current.phoneHistoryExpanded } }, Cmd.none )

        ContactMethodEmailEditClicked ->
            case freshFocusedAccount model of
                Just account ->
                    let
                        current : RellmContactMethods
                        current =
                            currentFocusedAccountContactMethods model
                    in
                    ( { model
                        | focusedAccountContactMethods =
                            Just
                                { current
                                    | emailEdit =
                                        Just
                                            { input = contactMethodEditValue "mailto:" account.email
                                            , visibility = account.email |> Maybe.map .visibility |> Maybe.withDefault PRIVATE
                                            , status = RellmAccounts.Idle
                                            }
                                }
                      }
                    , Cmd.none
                    )

                Nothing ->
                    ( model, Cmd.none )

        ContactMethodEmailInputChanged input ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | emailEdit = current.emailEdit |> Maybe.map (\edit -> { edit | input = input }) } }
            , Cmd.none
            )

        ContactMethodEmailVisibilityChanged text ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model
                | focusedAccountContactMethods =
                    Just
                        { current
                            | emailEdit =
                                current.emailEdit
                                    |> Maybe.map (\edit -> { edit | visibility = contactMethodVisibilityFromText text |> Maybe.withDefault edit.visibility })
                        }
              }
            , Cmd.none
            )

        ContactMethodEmailCancelClicked ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | emailEdit = Nothing } }, Cmd.none )

        ContactMethodEmailHistoryToggled ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | emailHistoryExpanded = not current.emailHistoryExpanded } }, Cmd.none )

        ContactMethodPhoneVerificationCodeChanged code ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | phoneVerification = current.phoneVerification |> Maybe.map (\pv -> { pv | code = code }) } }
            , Cmd.none
            )

        ContactMethodPhoneVerificationCooldownElapsed ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | phoneVerification = current.phoneVerification |> Maybe.map (\pv -> { pv | cooldownActive = False }) } }
            , Cmd.none
            )

        GotContactMethodPhoneSaveResult (Ok updatedUser) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( updateFocusedAccountFromUser updatedUser { model | focusedAccountContactMethods = Just { current | phoneEdit = Nothing } }
            , Cmd.none
            )

        GotContactMethodPhoneSaveResult (Err err) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model
                | focusedAccountContactMethods =
                    Just { current | phoneEdit = current.phoneEdit |> Maybe.map (\edit -> { edit | status = RellmAccounts.SubmitFailed (grpcErrorToString err) }) }
              }
            , Cmd.none
            )

        GotContactMethodEmailSaveResult (Ok updatedUser) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( updateFocusedAccountFromUser updatedUser { model | focusedAccountContactMethods = Just { current | emailEdit = Nothing } }
            , Cmd.none
            )

        GotContactMethodEmailSaveResult (Err err) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model
                | focusedAccountContactMethods =
                    Just { current | emailEdit = current.emailEdit |> Maybe.map (\edit -> { edit | status = RellmAccounts.SubmitFailed (grpcErrorToString err) }) }
              }
            , Cmd.none
            )

        GotContactMethodPhoneConsentResult (Ok updatedUser) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( updateFocusedAccountFromUser updatedUser { model | focusedAccountContactMethods = Just { current | phoneConsentStatus = RellmAccounts.Idle } }
            , Cmd.none
            )

        GotContactMethodPhoneConsentResult (Err err) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | phoneConsentStatus = RellmAccounts.SubmitFailed (grpcErrorToString err) } }, Cmd.none )

        GotContactMethodEmailConsentResult (Ok updatedUser) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( updateFocusedAccountFromUser updatedUser { model | focusedAccountContactMethods = Just { current | emailConsentStatus = RellmAccounts.Idle } }
            , Cmd.none
            )

        GotContactMethodEmailConsentResult (Err err) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model | focusedAccountContactMethods = Just { current | emailConsentStatus = RellmAccounts.SubmitFailed (grpcErrorToString err) } }, Cmd.none )

        GotContactMethodStartPhoneVerificationResult (Ok updatedContactMethod) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( updateFocusedAccountPhone updatedContactMethod
                { model
                    | focusedAccountContactMethods =
                        Just { current | phoneVerification = current.phoneVerification |> Maybe.map (\pv -> { pv | sendStatus = RellmAccounts.Idle, cooldownActive = True }) }
                }
            , Process.sleep 60000 |> Task.perform (\_ -> ContactMethodPhoneVerificationCooldownElapsed)
            )

        GotContactMethodStartPhoneVerificationResult (Err err) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model
                | focusedAccountContactMethods =
                    Just { current | phoneVerification = current.phoneVerification |> Maybe.map (\pv -> { pv | sendStatus = RellmAccounts.SubmitFailed (grpcErrorToString err) }) }
              }
            , Cmd.none
            )

        GotContactMethodVerifyPhoneCodeResult (Ok updatedContactMethod) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( updateFocusedAccountPhone updatedContactMethod { model | focusedAccountContactMethods = Just { current | phoneVerification = Nothing } }
            , Cmd.none
            )

        GotContactMethodVerifyPhoneCodeResult (Err err) ->
            let
                current : RellmContactMethods
                current =
                    currentFocusedAccountContactMethods model
            in
            ( { model
                | focusedAccountContactMethods =
                    Just { current | phoneVerification = current.phoneVerification |> Maybe.map (\pv -> { pv | verifyStatus = RellmAccounts.SubmitFailed (grpcErrorToString err) }) }
              }
            , Cmd.none
            )

        ShowAddAccountFormClicked ->
            ( { model | addAccountServerFormType = Just RellmServerFormType, reauthenticatingAccount = Nothing, mastodonConnectError = Nothing }, Cmd.none )

        AddAccountServerFormTypeSelected formType ->
            ( { model | addAccountServerFormType = Just formType, mastodonConnectError = Nothing }, Cmd.none )

        ReauthenticateButtonClicked account ->
            -- Reopens the (possibly-collapsed) Account form pre-filled with this
            -- account's server/username, focused straight on Password -- the
            -- quickest path back to a working access token once its refresh
            -- token's been rejected (see `GotPermissionsRefresh`).
            ( { model
                | addAccountServerFormType = Just RellmServerFormType
                , reauthenticatingAccount = Just ( account.server, account.username )
                , newAccountType = Just LoginToAccount
                , contactAuth = ContactAuth.initial
                , authRequestId = model.authRequestId + 1
                , accountForm =
                    { server = account.server
                    , username = account.username
                    , password = ""
                    , status = Idle
                    , showPasswordAsText = False
                    }
              }
            , Task.attempt (\_ -> NoOp) (Dom.focus "account-form-password")
            )

        GotPermissionsRefresh accId result ->
            let
                newModel : Model
                newModel =
                    { model | accounts = RellmAccounts.applyPermissionsRefreshResult accId result model.accounts }

                ( promptedModel, promptCmd ) =
                    openPolicyPrompt (noteRefreshedPolicies ( accId, result ) newModel)
            in
            ( promptedModel, Cmd.batch [ persist promptedModel, promptCmd ] )

        GotPolicyPromptConfiguration accId result ->
            case ( model.policyPrompt, result ) of
                ( Just prompt, Ok config ) ->
                    if prompt.accountId == accId then
                        let
                            info : ServerInfo
                            info =
                                Maybe.withDefault defaultServerInfo config.serverInfo

                            hasText : Maybe a -> Maybe String -> Bool
                            hasText pending policy =
                                pending /= Nothing && String.trim (Maybe.withDefault "" policy) /= ""
                        in
                        if hasText prompt.pending.privacyPolicyUpdatedAt info.privacyPolicy || hasText prompt.pending.mediaPolicyUpdatedAt info.mediaPolicy then
                            ( { model | policyPrompt = Just { prompt | info = Just info } }
                            , Task.attempt GotPolicyModalViewport (Dom.getViewportOf policyModalBodyId)
                            )

                        else
                            -- Removed since we heard of it: nothing to accept.
                            openPolicyPrompt { model | policyPrompt = Nothing, pendingPolicies = Dict.remove accId model.pendingPolicies }

                    else
                        ( model, Cmd.none )

                ( Just prompt, Err _ ) ->
                    if prompt.accountId == accId then
                        -- Still pending: the prompt stays, and offers to read the policies again.
                        ( { model | policyPrompt = Just { prompt | error = Just "Couldn't load the policies. Check your connection and try again." } }
                        , Cmd.none
                        )

                    else
                        ( model, Cmd.none )

                ( Nothing, _ ) ->
                    ( model, Cmd.none )

        GotPolicyModalViewport result ->
            case result of
                Ok viewport ->
                    ( if viewport.scene.height <= viewport.viewport.height + 1 then
                        { model | policyPrompt = Maybe.map (\p -> { p | reachedBottom = True }) model.policyPrompt }

                      else
                        model
                    , Cmd.none
                    )

                Err _ ->
                    ( model, Cmd.none )

        PolicyModalScrolled atBottom ->
            ( if atBottom then
                { model | policyPrompt = Maybe.map (\p -> { p | reachedBottom = True }) model.policyPrompt }

              else
                model
            , Cmd.none
            )

        RetryPolicyLoadClicked ->
            case model.policyPrompt of
                Just prompt ->
                    case RellmServers.connectionOf prompt.server of
                        Just connection ->
                            ( { model | policyPrompt = Just { prompt | error = Nothing } }
                            , loadPolicies prompt.accountId connection
                            )

                        Nothing ->
                            ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        AcceptPoliciesClicked ->
            case model.policyPrompt of
                Just prompt ->
                    case
                        ( prompt.info
                        , model.accounts |> List.filter (\a -> rellmAccountId a == prompt.accountId) |> List.head
                        )
                    of
                        ( Just info, Just account ) ->
                            ( { model | policyPrompt = Just { prompt | submitting = True, error = Nothing } }
                            , acceptPolicies prompt info account
                            )

                        _ ->
                            ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        GotPoliciesAccepted accId result ->
            case result of
                Ok ( _, user ) ->
                    let
                        newModel : Model
                        newModel =
                            { model
                                | accounts = RellmAccounts.applyPermissionsRefreshResult accId result model.accounts

                                -- Only the prompt this answer was given on: another account's may have taken its place.
                                , policyPrompt =
                                    if Maybe.map .accountId model.policyPrompt == Just accId then
                                        Nothing

                                    else
                                        model.policyPrompt
                            }

                        ( promptedModel, promptCmd ) =
                            openPolicyPrompt (notePendingPolicies accId user newModel)
                    in
                    ( promptedModel, Cmd.batch [ persist promptedModel, promptCmd ] )

                Err err ->
                    if Maybe.map .accountId model.policyPrompt /= Just accId then
                        ( model, Cmd.none )

                    else if String.contains "policy_changed" (grpcErrorToString err) then
                        -- Changed again while it was on screen: read it afresh.
                        openPolicyPrompt { model | policyPrompt = Nothing }

                    else
                        ( { model
                            | policyPrompt =
                                Maybe.map (\p -> { p | submitting = False, error = Just (grpcErrorToString err) }) model.policyPrompt
                          }
                        , Cmd.none
                        )

        DeclinePoliciesClicked ->
            case model.policyPrompt of
                Just prompt ->
                    let
                        closed : Model
                        closed =
                            { model | policyPrompt = Nothing }

                        -- Switching the account off keeps it signed in; turning it on again asks again. (Only switching
                        -- it off: another tab may have done that already.)
                        ( disabledModel, disableCmd ) =
                            if List.any (\a -> rellmAccountId a == prompt.accountId && a.enabled) model.accounts then
                                update req (ToggleAccountEnabled prompt.accountId) closed

                            else
                                ( closed, Cmd.none )

                        ( promptedModel, promptCmd ) =
                            openPolicyPrompt disabledModel
                    in
                    ( promptedModel, Cmd.batch [ disableCmd, promptCmd ] )

                Nothing ->
                    ( model, Cmd.none )

        GotServerPermissionsRefresh results ->
            let
                newModel : Model
                newModel =
                    { model
                        | accounts =
                            List.foldl
                                (\( accId, result ) accounts -> RellmAccounts.applyPermissionsRefreshResult accId result accounts)
                                model.accounts
                                results
                    }

                ( promptedModel, promptCmd ) =
                    openPolicyPrompt (List.foldl noteRefreshedPolicies newModel results)

                ( settledModel, settleCmd ) =
                    settleStartupUnit promptedModel
            in
            -- One `persist` for the whole server (every one of its accounts'
            -- results folded in above) rather than one per account -- see
            -- `refreshPermissionsForServer`'s own doc -- and, while `init`'s
            -- startup sweep is still in progress, deferred further still, into
            -- the single sweep-wide `persist` -- see `settleStartupUnit`/
            -- `Model.accessTokenRefreshChecked`.
            ( settledModel, Cmd.batch [ settleCmd, promptCmd ] )

        MainServerSelected frontendHost ->
            if List.any (\s -> s.frontendHost == frontendHost) model.servers then
                let
                    newModel : Model
                    newModel =
                        { model | mainFrontendHost = frontendHost, customCssOverride = Nothing, customCssPreview = Nothing, ownCssSwitchedOff = frontendHost /= model.browsingHost }
                            |> setServerField frontendHost
                in
                ( newModel, Cmd.batch [ persist newModel, mainServerCustomCssCmd newModel ] )

            else
                ( model, Cmd.none )

        ResetMainFrontendHost ->
            let
                newModel : Model
                newModel =
                    { model | mainFrontendHost = model.browsingHost, customCssOverride = Nothing, customCssPreview = Nothing, ownCssSwitchedOff = False }
            in
            ( newModel, Cmd.batch [ persist newModel, mainServerCustomCssCmd newModel ] )

        GotMainServerCustomCss host result ->
            -- Ignore a stale answer: the main server may have changed again while this was in flight.
            case result of
                Ok config ->
                    if host == model.mainFrontendHost && model.customCssOverride == Nothing then
                        ( { model | customCssOverride = Just config }, Cmd.none )

                    else
                        ( model, Cmd.none )

                Err _ ->
                    ( model, Cmd.none )

        ServerChipClicked frontendHost ->
            -- Also opens the Rellm tab of the add-account/server form, same as "Add Account/Server".
            ( setServerField frontendHost { model | addAccountServerFormType = Just RellmServerFormType, reauthenticatingAccount = Nothing }, Cmd.none )

        MastodonServerChipClicked host ->
            -- Mirror of `ServerChipClicked` for a browsed Mastodon instance's chip: fills the
            -- Mastodon tab's host field and opens that tab.
            ( { model | addAccountServerFormType = Just MastodonServerFormType, reauthenticatingAccount = Nothing, browseMastodonInstanceInput = host, mastodonConnectError = Nothing }
            , Cmd.none
            )

        BlueskyAppViewChipClicked ->
            -- Mirror of `MastodonServerChipClicked` for a browsed Bluesky AppView's chip: opens the
            -- Bluesky tab (handle + App Password). Logins don't depend on the AppView, so there's
            -- nothing to pre-fill.
            ( { model | addAccountServerFormType = Just BlueskyAccountFormType, reauthenticatingAccount = Nothing }
            , Cmd.none
            )

        RenameServerClicked id newName ->
            let
                maybeAccount : Maybe RellmAccount
                maybeAccount =
                    model.accounts |> List.filter (\a -> rellmAccountId a == id) |> List.head

                maybeServer : Maybe RellmServer
                maybeServer =
                    maybeAccount
                        |> Maybe.andThen (\a -> RellmServers.rellmServerForHost model.servers a.server)
            in
            case ( maybeAccount, maybeServer ) of
                ( Just account, Just server ) ->
                    ( model, renameServer server account newName )

                _ ->
                    ( model, Cmd.none )

        GotRenameServerResult result ->
            case result of
                Ok ( refreshedAccount, newConfig ) ->
                    let
                        newModel : Model
                        newModel =
                            { model
                                | accounts = RellmAccounts.upsertRellmAccount refreshedAccount model.accounts
                                , servers =
                                    List.map
                                        (\s ->
                                            if s.frontendHost == refreshedAccount.server then
                                                RellmServers.updateRellmServerConfiguration newConfig s

                                            else
                                                s
                                        )
                                        model.servers
                            }
                    in
                    ( newModel, persist newModel )

                Err _ ->
                    -- RellmServer unreachable, refresh token rejected, etc. -- surfaced to
                    -- the caller (see `Pages.RellmServer.ServerIdentifier_`) via this same
                    -- `Result` passing through `Main.notifyPageOfSharedMsg`.
                    ( model, Cmd.none )

        ChangeServerShortNameClicked id newShortName ->
            let
                maybeAccount : Maybe RellmAccount
                maybeAccount =
                    model.accounts |> List.filter (\a -> rellmAccountId a == id) |> List.head

                maybeServer : Maybe RellmServer
                maybeServer =
                    maybeAccount
                        |> Maybe.andThen (\a -> RellmServers.rellmServerForHost model.servers a.server)
            in
            case ( maybeAccount, maybeServer ) of
                ( Just account, Just server ) ->
                    ( model, changeServerShortName server account newShortName )

                _ ->
                    ( model, Cmd.none )

        GotChangeServerShortNameResult result ->
            case result of
                Ok ( refreshedAccount, newConfig ) ->
                    let
                        newModel : Model
                        newModel =
                            { model
                                | accounts = RellmAccounts.upsertRellmAccount refreshedAccount model.accounts
                                , servers =
                                    List.map
                                        (\s ->
                                            if s.frontendHost == refreshedAccount.server then
                                                RellmServers.updateRellmServerConfiguration newConfig s

                                            else
                                                s
                                        )
                                        model.servers
                            }
                    in
                    ( newModel, persist newModel )

                Err _ ->
                    -- RellmServer unreachable, refresh token rejected, etc. -- surfaced to
                    -- the caller (see `AboutTab`) via this same `Result` passing
                    -- through `Main.notifyPageOfSharedMsg`, same as `GotRenameServerResult`.
                    ( model, Cmd.none )

        SetCustomCssPreview maybeConfig ->
            ( { model | customCssPreview = maybeConfig }
            , if (maybeConfig == Nothing) /= (model.customCssPreview == Nothing) then
                -- Only on entering/leaving a preview, not every draft change while in one.
                Ports.setCustomCssStylesheet { enabled = maybeConfig == Nothing && not model.ownCssSwitchedOff, reload = False }

              else
                Cmd.none
            )

        -- The editor's own save, for the server `host`. That server's cached `ServerConfiguration` gets the new
        -- media/forced theme (without the stylesheet text, same as `GetServerConfiguration` serves it), so the
        -- forced theme (see `Shared.forcedDarkMode`) takes effect straight away. If `host` is the page's own
        -- server, its `<link>` still holds the pre-save CSS, so also reload it, and cover the gap (and the dev
        -- server, which has no `<link>`) with `customCssOverride`.
        CustomCssSaved host config ->
            let
                servers : List RellmServer
                servers =
                    List.map
                        (\s ->
                            if s.frontendHost == host then
                                RellmServers.updateRellmServerConfiguration
                                    (let
                                        configuration : ServerConfiguration
                                        configuration =
                                            RellmServers.configurationOf s
                                     in
                                     { configuration | customCssConfiguration = Just { config | customCss = Nothing } }
                                    )
                                    s

                            else
                                s
                        )
                        model.servers

                newModel : Model
                newModel =
                    { model | servers = servers }
            in
            if host == model.mainFrontendHost then
                ( { newModel | customCssOverride = Just config, customCssPreview = Nothing }
                , Cmd.batch
                    [ -- The page's own `<link>` only holds the browsing host's CSS; when another server is the main one, the override alone applies.
                      Ports.setCustomCssStylesheet { enabled = not model.ownCssSwitchedOff, reload = not model.ownCssSwitchedOff }
                    , persist newModel
                    ]
                )

            else
                ( newModel, persist newModel )

        GotDevCustomCss host (Ok config) ->
            -- Don't clobber a draft/saved override the Theme tab's editor set while this was in flight, and
            -- drop a reply for a server that has stopped being the main one meanwhile.
            ( { model
                | customCssOverride =
                    case model.customCssOverride of
                        Just existing ->
                            Just existing

                        Nothing ->
                            if host == model.mainFrontendHost then
                                Just config

                            else
                                Nothing
              }
            , Cmd.none
            )

        GotDevCustomCss _ (Err _) ->
            ( model, Cmd.none )

        GotServerConfigSaveResult host newConfig ->
            let
                newModel : Model
                newModel =
                    { model
                        | servers =
                            List.map
                                (\s ->
                                    if s.frontendHost == host then
                                        RellmServers.updateRellmServerConfiguration newConfig s

                                    else
                                        s
                                )
                                model.servers
                    }
            in
            ( newModel, persist newModel )

        FocusInput domId ->
            ( model, Task.attempt (\_ -> NoOp) (Dom.focus domId) )

        -- A field's "clear" button (see `UI.elm`'s `fieldClearButton`):
        -- applies the actual clear (`ServerChanged ""`/`UsernameChanged
        -- ""`/`PasswordChanged ""`) and refocuses the now-empty field, so
        -- clearing it doesn't also lose your place in the form.
        ClearFieldClicked domId clearMsg ->
            let
                ( clearedModel, clearCmd ) =
                    sendUpdate req clearMsg model
            in
            ( clearedModel, Cmd.batch [ clearCmd, Task.attempt (\_ -> NoOp) (Dom.focus domId) ] )

        ServerConnected server ->
            if List.any (\s -> s.frontendHost == server.frontendHost && s.connected /= Nothing) model.servers then
                ( model, Cmd.none )

            else
                let
                    newModel : Model
                    newModel =
                        { model | servers = RellmServers.upsertRellmServer (nextFrontSortOrder model) server model.servers }
                in
                ( newModel, persist newModel )

        EnableNotificationsClicked account ->
            case RellmServers.rellmServerWebPushPublicKey model.servers account.server of
                Nothing ->
                    -- No `WebPushConfig` on this account's server (see `UI.accountRow`, which
                    -- only shows the button at all when this is `Just _`) -- unreachable in
                    -- practice.
                    ( model, Cmd.none )

                Just publicKey ->
                    ( { model
                        | notificationErrors = Dict.remove (rellmAccountId account) model.notificationErrors
                        , pendingNotificationAccountId = Just (rellmAccountId account)
                        , pushEnableRequests = addPushEnabledAccount (rellmAccountId account) model.pushEnableRequests
                      }
                    , Ports.subscribeToPush
                        (Encode.object
                            [ ( "accountId", Encode.string (rellmAccountId account) )
                            , ( "publicKey", Encode.string publicKey )
                            ]
                        )
                    )

        DisableNotificationsClicked account ->
            let
                id : String
                id =
                    rellmAccountId account
            in
            case ( Dict.get id model.pushSubscriptions, RellmServers.rellmServerForHost model.servers account.server |> Maybe.andThen RellmServers.connectionOf ) of
                ( Just endpoint, Just connection ) ->
                    let
                        -- Multiple accounts on the same server share one real browser
                        -- subscription/`endpoint` (see `pushSubscriptions`'s own doc comment) --
                        -- only actually tear it down at the browser level if this was the *last*
                        -- account still relying on it, otherwise every other account sharing it
                        -- would silently stop receiving notifications too. Either way, this
                        -- account's own server-side registration is dropped.
                        lastAccountOnThisEndpoint : Bool
                        lastAccountOnThisEndpoint =
                            model.pushSubscriptions
                                |> Dict.toList
                                |> List.any (\( otherId, otherEndpoint ) -> otherId /= id && otherEndpoint == endpoint)
                                |> (||) (List.any (\otherId -> otherId /= id) model.pushEnabledAccounts)
                                |> not

                        newModel : Model
                        newModel =
                            { model
                                | pushSubscriptions = Dict.remove id model.pushSubscriptions
                                , pushEnabledAccounts = List.filter ((/=) id) model.pushEnabledAccounts
                                , pushEnableRequests = List.filter ((/=) id) model.pushEnableRequests
                                , notificationErrors = Dict.remove id model.notificationErrors
                                , pendingNotificationAccountId = Just id

                                -- (The browser's subscription is gone with its last account: nothing may register it again.)
                                , browserPushSubscription =
                                    if lastAccountOnThisEndpoint then
                                        Nothing

                                    else
                                        model.browserPushSubscription
                            }
                    in
                    ( newModel
                    , Cmd.batch
                        [ persist newModel
                        , if lastAccountOnThisEndpoint then
                            Ports.unsubscribeFromPush
                                (Encode.object
                                    [ ( "accountId", Encode.string id )
                                    , ( "endpoint", Encode.string endpoint )
                                    ]
                                )

                          else
                            Cmd.none
                        , RellmAccounts.performWithRellmAccount
                            connection
                            account
                            (\accessToken ->
                                Grpc.new Rellm.unregisterPushSubscription { endpoint = endpoint }
                                    |> Grpc.setHost (RellmServers.connectionUrl connection)
                                    |> RellmServers.withAccessToken (Just accessToken)
                                    |> Grpc.toTask
                            )
                            |> Task.map Tuple.first
                            |> Task.attempt (GotUnregisterPushSubscriptionResult account.refreshToken.token)
                        , broadcastPushSubscriptionChangeCmd id Nothing
                        ]
                    )

                _ ->
                    -- Not currently tracked as subscribed (or the server's since gone
                    -- disconnected) -- nothing to unregister (what the reader asked for is still forgotten).
                    let
                        newModel : Model
                        newModel =
                            { model
                                | pushSubscriptions = Dict.remove id model.pushSubscriptions
                                , pushEnabledAccounts = List.filter ((/=) id) model.pushEnabledAccounts
                                , pushEnableRequests = List.filter ((/=) id) model.pushEnableRequests
                            }
                    in
                    ( newModel, persist newModel )

        PushSubscriptionPortReceived value ->
            case Decode.decodeValue pushSubscriptionPortDecoder value of
                Ok ( id, Ok keys ) ->
                    case
                        model.accounts
                            |> List.filter (\a -> rellmAccountId a == id)
                            |> List.head
                            |> Maybe.andThen (\account -> RellmServers.rellmServerForHost model.servers account.server |> Maybe.andThen RellmServers.connectionOf |> Maybe.map (Tuple.pair account))
                    of
                        Just ( account, connection ) ->
                            ( { model
                                | -- What the browser just subscribed with, kept so a later sign-in can register it again
                                  -- (`pushReregistrations`): the startup check only knows a subscription that existed at load.
                                  browserPushSubscription =
                                    case RellmServers.rellmServerWebPushPublicKey model.servers account.server of
                                        Just publicKey ->
                                            Just { endpoint = keys.endpoint, publicKey = publicKey, p256dhKey = keys.p256dhKey, authKey = keys.authKey }

                                        Nothing ->
                                            model.browserPushSubscription
                              }
                            , RellmAccounts.performWithRellmAccount
                                connection
                                account
                                (\accessToken ->
                                    Grpc.new Rellm.registerPushSubscription
                                        { endpoint = keys.endpoint, p256dhKey = keys.p256dhKey, authKey = keys.authKey }
                                        |> Grpc.setHost (RellmServers.connectionUrl connection)
                                        |> RellmServers.withAccessToken (Just accessToken)
                                        |> Grpc.toTask
                                )
                                |> Task.attempt (GotRegisterPushSubscriptionResult account.refreshToken.token)
                            )

                        Nothing ->
                            ( model, Cmd.none )

                -- Permission denied, unsupported browser, subscribe failed, etc. -- surfaced via
                -- `notificationErrors` (see `UI.pushNotificationsMenuItem`) instead of silently no-oping,
                -- so a real failure (e.g. the browser blocking notifications for this site, or iOS
                -- Safari requiring the site be added to the Home Screen first) is actually visible.
                Ok ( id, Err reason ) ->
                    ( { model
                        | notificationErrors = Dict.insert id reason model.notificationErrors
                        , pushEnableRequests = List.filter ((/=) id) model.pushEnableRequests
                      }
                    , Cmd.none
                    )

                Err _ ->
                    ( model, Cmd.none )

        GotRegisterPushSubscriptionResult sentWith result ->
            case result of
                Ok ( refreshedAccount, pushSubscription ) ->
                    if not (accountStillOnSession model sentWith refreshedAccount) then
                        -- The session this was made under is over. Signed out: the server dropped the registration with it, so nothing
                        -- is recorded. *Replaced* by a sign-in another tab brought in: the old session is still live on the server and
                        -- now holds a registration this book doesn't know, which nothing would ever remove (signing out of the
                        -- replacement ends only the replacement) -- so the reader's click is carried over to the session in use: the
                        -- opt-in is recorded and the subscription registered again as it, which moves the server's row to that session.
                        case currentAccountFor model refreshedAccount of
                            Just current ->
                                let
                                    id : String
                                    id =
                                        rellmAccountId current

                                    stillWanted : Bool
                                    stillWanted =
                                        List.member id model.pushEnableRequests

                                    newModel : Model
                                    newModel =
                                        if stillWanted then
                                            { model
                                                | pushEnabledAccounts = addPushEnabledAccount id model.pushEnabledAccounts
                                                , notificationErrors = Dict.remove id model.notificationErrors
                                            }

                                        else
                                            model
                                in
                                if stillWanted then
                                    ( newModel
                                    , Cmd.batch
                                        [ persist newModel
                                        , newModel.browserPushSubscription
                                            |> Maybe.andThen (\subscription -> reregisterPushCmd newModel subscription current)
                                            |> Maybe.withDefault Cmd.none
                                        ]
                                    )

                                else
                                    -- The reader turned notifications off while this was in flight: the registration that has just landed
                                    -- (under a session that is still live) is taken off again, never carried over.
                                    ( newModel, unregisterPushCmd newModel current pushSubscription.endpoint )

                            Nothing ->
                                ( model, Cmd.none )

                    else if not (List.member (rellmAccountId refreshedAccount) model.pushEnableRequests) then
                        -- Turned off again while the click's registration was in flight: it is taken off, not recorded.
                        ( { model | accounts = accountsAfterPushAnswer model sentWith refreshedAccount }
                        , unregisterPushCmd model refreshedAccount pushSubscription.endpoint
                        )

                    else
                    let
                        newModel : Model
                        newModel =
                            { model
                                | accounts = accountsAfterPushAnswer model sentWith refreshedAccount

                                -- `Dict.insert`, not `Dict.singleton` -- `Ports.subscribeToPush`'s
                                -- JS side reuses the existing browser subscription when its key
                                -- already matches the one being requested (see its own doc
                                -- comment), which is exactly what happens when a *second* local
                                -- account on the same server enables notifications -- both truly
                                -- do end up sharing one active subscription, so both stay recorded
                                -- here instead of this one evicting the other.
                                , pushSubscriptions = Dict.insert (rellmAccountId refreshedAccount) pushSubscription.endpoint model.pushSubscriptions
                                , pushEnabledAccounts = addPushEnabledAccount (rellmAccountId refreshedAccount) model.pushEnabledAccounts
                                , notificationErrors = Dict.remove (rellmAccountId refreshedAccount) model.notificationErrors
                            }
                    in
                    ( newModel
                    , Cmd.batch
                        [ persist newModel
                        , broadcastPushSubscriptionChangeCmd (rellmAccountId refreshedAccount) (Just pushSubscription.endpoint)
                        ]
                    )

                Err error ->
                    -- The account whose registration failed is the one the request was *sent* for -- never `pendingNotificationAccountId`,
                    -- which is whichever account was clicked last.
                    case model.accounts |> List.filter (\a -> a.refreshToken.token == sentWith) |> List.head of
                        Just failed ->
                            ( { model
                                | notificationErrors = Dict.insert (rellmAccountId failed) (grpcErrorToString error) model.notificationErrors
                                , pushEnableRequests = List.filter ((/=) (rellmAccountId failed)) model.pushEnableRequests
                              }
                            , Cmd.none
                            )

                        Nothing ->
                            ( model, Cmd.none )

        GotPushReregisterResult sentWith result ->
            case result of
                Ok ( refreshedAccount, pushSubscription ) ->
                    if not (accountStillSignedIn model refreshedAccount) then
                        -- Signed out while it was in flight: the server dropped the registration with the session
                        -- (or does so now), and nothing here brings the account back.
                        ( model, Cmd.none )

                    else if not (List.member (rellmAccountId refreshedAccount) model.pushEnabledAccounts) then
                        -- The reader turned notifications off meanwhile: the registration that has just landed
                        -- is taken off again rather than recorded.
                        ( { model | accounts = accountsAfterPushAnswer model sentWith refreshedAccount }
                        , unregisterPushCmd model refreshedAccount pushSubscription.endpoint
                        )

                    else
                        -- Same bookkeeping as a click's registration, minus the error display.
                        let
                            id : String
                            id =
                                rellmAccountId refreshedAccount

                            newModel : Model
                            newModel =
                                { model
                                    | accounts = accountsAfterPushAnswer model sentWith refreshedAccount
                                    , pushSubscriptions = Dict.insert id pushSubscription.endpoint model.pushSubscriptions
                                }
                        in
                        ( newModel, Cmd.batch [ persist newModel, broadcastPushSubscriptionChangeCmd id (Just pushSubscription.endpoint) ] )

                Err _ ->
                    -- Tried again in a while (never at once: this runs after every update), for as long as the account is still signed in
                    -- with notifications on.
                    case model.accounts |> List.filter (\a -> a.refreshToken.token == sentWith) |> List.head of
                        Just account ->
                            ( model
                            , Process.sleep 30000 |> Task.perform (\_ -> PushReregisterRetryDue (rellmAccountId account))
                            )

                        Nothing ->
                            ( model, Cmd.none )

        PushReregisterRetryDue id ->
            -- `pushReregistrations` (after every update) picks it up from the pending list when it is still wanted.
            ( { model | pendingPushReregistrations = addPushEnabledAccount id model.pendingPushReregistrations }, Cmd.none )

        GotUnregisterPushSubscriptionResult sentWith result ->
            case result of
                Ok refreshedAccount ->
                    let
                        newModel : Model
                        newModel =
                            { model | accounts = accountsAfterPushAnswer model sentWith refreshedAccount }
                    in
                    ( newModel, persist newModel )

                Err _ ->
                    ( model, Cmd.none )

        PushSubscriptionCheckReceived value ->
            let
                check : Maybe PushSubscriptionCheck
                check =
                    Decode.decodeValue pushSubscriptionCheckDecoder value |> Result.withDefault Nothing
            in
            ( { model | pendingPushSubscriptionCheck = check, browserPushSubscription = check }
            , Cmd.none
            )

        GotPushSubscriptionStatusResult endpoint sentWith hadIntent result ->
            case result of
                Ok ( refreshedAccount, response ) ->
                    let
                        id : String
                        id =
                            rellmAccountId refreshedAccount

                        -- Signed out, or notifications turned off, while the check was in flight: it says nothing now.
                        stale : Bool
                        stale =
                            not (accountStillSignedIn model refreshedAccount) || (hadIntent && not (List.member id model.pushEnabledAccounts))
                    in
                    if stale then
                        ( { model | accounts = accountsAfterPushAnswer model sentWith refreshedAccount }, Cmd.none )

                    else
                        let
                            -- Registered on the server, or not but the reader had turned it on for this account
                            -- (the server forgot it with the session that made it): either way the subscription is
                            -- registered *again* now, under this session -- it binds a registration made before
                            -- registrations belonged to sessions, and puts back one a sign-out removed.
                            wanted : Bool
                            wanted =
                                response.registered || List.member id model.pushEnabledAccounts

                            newModel : Model
                            newModel =
                                { model
                                    | accounts = accountsAfterPushAnswer model sentWith refreshedAccount
                                    , pushSubscriptions =
                                        if response.registered then
                                            Dict.insert id endpoint model.pushSubscriptions

                                        else
                                            model.pushSubscriptions
                                    , pushEnabledAccounts =
                                        if wanted && not (List.member id model.pushEnabledAccounts) then
                                            id :: model.pushEnabledAccounts

                                        else
                                            model.pushEnabledAccounts
                                }
                        in
                        ( newModel
                        , if wanted then
                            Cmd.batch
                                [ model.browserPushSubscription
                                    |> Maybe.andThen (\subscription -> currentAccountFor newModel refreshedAccount |> Maybe.andThen (reregisterPushCmd newModel subscription))
                                    |> Maybe.withDefault Cmd.none
                                , if newModel.pushEnabledAccounts /= model.pushEnabledAccounts then
                                    persist newModel

                                  else
                                    Cmd.none
                                ]

                          else
                            Cmd.none
                        )

                Err _ ->
                    -- Best-effort hydration -- if the check itself fails (network blip, an
                    -- unrefreshable expired token, etc.), just leave that account showing as
                    -- disabled; nothing here was user-initiated, so there's no `notificationErrors`
                    -- entry to fill in the way a real click's failure gets one.
                    ( model, Cmd.none )

        PushSubscriptionChangeReceived value ->
            case Decode.decodeValue pushSubscriptionChangeDecoder value of
                Ok ( id, Just endpoint ) ->
                    ( { model
                        | pushSubscriptions = Dict.insert id endpoint model.pushSubscriptions
                        , notificationErrors = Dict.remove id model.notificationErrors
                      }
                    , -- Another tab subscribed this browser: read its keys here too, so this tab can register it again for a
                      -- later sign-in. (Only while this tab knows of none, or of a different one -- another tab replaced the browser's
                      -- subscription, so the keys held here are dead. A re-registration broadcasts too, and two tabs that already
                      -- agree must not keep answering each other.)
                      if (model.browserPushSubscription |> Maybe.map .endpoint) /= Just endpoint then
                        Ports.checkPushSubscription Encode.null

                      else
                        Cmd.none
                    )

                Ok ( id, Nothing ) ->
                    let
                        remaining : Dict String String
                        remaining =
                            Dict.remove id model.pushSubscriptions
                    in
                    ( { model
                        | pushSubscriptions = remaining

                        -- The other tab took the browser's subscription down with its last account: this tab's copy of it is dead.
                        , browserPushSubscription =
                            case model.browserPushSubscription of
                                Just subscription ->
                                    if List.member subscription.endpoint (Dict.values remaining) then
                                        model.browserPushSubscription

                                    else
                                        Nothing

                                Nothing ->
                                    Nothing
                      }
                    , Cmd.none
                    )

                Err _ ->
                    ( model, Cmd.none )

        DismissFederatedSignInNotice ->
            ( { model | federatedSignInNotice = Nothing }, Cmd.none )

        MastodonConnectClicked instanceHost ->
            let
                attempt : Int
                attempt =
                    model.mastodonConnectAttempts + 1

                appId : String
                appId =
                    mastodonServerFor model instanceHost |> Maybe.map .appId |> Maybe.withDefault ""

                connect : MastodonConnect
                connect =
                    { attempt = attempt
                    , instanceHost = instanceHost

                    -- Remembered now, as `appId` is this server's: the main server may change while the popup is open.
                    , appServer = RellmServers.rellmServerForHost model.servers model.mainFrontendHost |> Maybe.andThen RellmServers.connectionOf
                    }
            in
            ( { model | mastodonConnect = Just connect, mastodonConnectAttempts = attempt, mastodonConnectError = Nothing }
            , Ports.facebookLoginPopup { provider = "mastodon", appId = appId, instanceHost = instanceHost, attempt = attempt }
            )

        GotMastodonLoginResult value ->
            -- Ignores another provider's popup too (this port fans out to every subscriber): only Mastodon's
            -- attempts are numbered from 1.
            case currentMastodonConnect (MastodonAccounts.popupAttempt value) model of
                Nothing ->
                    ( model, Cmd.none )

                Just { attempt, instanceHost, appServer } ->
                    case MastodonAccounts.mastodonPopupResultDecoder value of
                        Ok (MastodonAccounts.SignedIn loginResult) ->
                            ( model, verifyMastodonLogin attempt instanceHost loginResult )

                        Ok (MastodonAccounts.CodeToExchange { clientId, code, codeVerifier, redirectUri }) ->
                            case appServer of
                                Just connection ->
                                    ( model
                                    , Grpc.new Rellm.exchangeMastodonCode
                                        { instanceHost = instanceHost, code = code, codeVerifier = codeVerifier, redirectUri = redirectUri }
                                        |> Grpc.setHost (RellmServers.connectionUrl connection)
                                        |> Grpc.toTask
                                        |> Task.attempt (GotMastodonCodeExchanged attempt clientId)
                                    )

                                Nothing ->
                                    ( mastodonConnectFailed ("Couldn't reach this server to finish connecting to " ++ instanceHost ++ ".") model, Cmd.none )

                        Err "cancelled" ->
                            ( { model | mastodonConnect = Nothing }, Cmd.none )

                        Err message ->
                            ( mastodonConnectFailed message model, Cmd.none )

        GotMastodonCodeExchanged attempt clientId result ->
            case ( currentMastodonConnect (Just attempt) model, result ) of
                ( Nothing, _ ) ->
                    ( model, Cmd.none )

                ( Just { instanceHost }, Ok { accessToken, refreshToken } ) ->
                    ( model
                    , verifyMastodonLogin attempt instanceHost { accessToken = accessToken, refreshToken = refreshToken, clientId = clientId }
                    )

                ( Just { instanceHost }, Err error ) ->
                    ( mastodonConnectFailed (MastodonAccounts.exchangeErrorMessage instanceHost error) model, Cmd.none )

        GotMastodonVerifyCredentialsResult attempt loginResult result ->
            case ( currentMastodonConnect (Just attempt) model, result ) of
                ( Nothing, _ ) ->
                    ( model, Cmd.none )

                ( Just { instanceHost }, Ok profile ) ->
                    let
                        newModel : Model
                        newModel =
                            addMastodonAccount instanceHost loginResult profile model
                    in
                    ( newModel, Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel) )

                ( Just { instanceHost }, Err _ ) ->
                    ( mastodonConnectFailed ("Signed in to " ++ instanceHost ++ ", but couldn't read your account there. Please try again.") model, Cmd.none )

        MastodonAccountRefreshed refreshedAccount ->
            -- `MastodonAccounts.performWithMastodonAccount` rotated `refreshedAccount`'s tokens (see
            -- its own doc) while resolving some other request -- persisted here the same way
            -- `BlueskyAccountRefreshed` persists a rotated Bluesky token pair.
            let
                newModel : Model
                newModel =
                    { model
                        | mastodonAccounts =
                            List.map
                                (\a ->
                                    if a.instanceHost == refreshedAccount.instanceHost && a.username == refreshedAccount.username then
                                        refreshedAccount

                                    else
                                        a
                                )
                                model.mastodonAccounts
                    }
            in
            ( newModel, Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel) )

        MarkMastodonAccountNeedsReauth instanceHost failedAccessToken ->
            -- Ignored if the stored account's access token has since changed (a concurrent request
            -- already rotated it) -- see `MarkBlueskyAccountNeedsReauth`.
            -- Sent once `MastodonAccounts.performWithMastodonAccount`'s own refresh-and-retry has
            -- been exhausted (see `MastodonAccounts.isReauthError`) -- mirrors
            -- `MarkBlueskyAccountNeedsReauth` exactly. There's no remove/disconnect UI for a Mastodon
            -- account yet (see `Model.mastodonAccounts`'s own doc), so this is currently surfaced only
            -- via `UI.mastodonAccountRow`'s own reauth affordance, with no automated recovery path.
            let
                newModel : Model
                newModel =
                    { model
                        | mastodonAccounts =
                            List.map
                                (\a ->
                                    if a.instanceHost == instanceHost && a.accessToken == failedAccessToken then
                                        { a | needsReauth = True }

                                    else
                                        a
                                )
                                model.mastodonAccounts
                    }
            in
            ( newModel, Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel) )

        BlueskyHandleChanged handle ->
            ( { model | blueskyConnectForm = (\form -> { form | handle = handle }) model.blueskyConnectForm }, Cmd.none )

        BlueskyAppPasswordChanged appPassword ->
            ( { model | blueskyConnectForm = (\form -> { form | appPassword = appPassword }) model.blueskyConnectForm }, Cmd.none )

        BlueskyConnectClicked ->
            let
                form : BlueskyConnectForm
                form =
                    model.blueskyConnectForm
            in
            ( { model | blueskyConnectForm = { form | status = Submitting } }
            , Task.attempt GotBlueskyConnectResult (BlueskyAccounts.connectTask form.handle form.appPassword)
            )

        GotBlueskyConnectResult (Ok connectedAccount) ->
            let
                sameHandle : BlueskyAccount -> Bool
                sameHandle a =
                    String.toLower a.handle == String.toLower connectedAccount.handle

                -- A reconnect (see `ReconnectBlueskyAccountClicked`) of an already-listed handle
                -- replaces that entry -- keeping its place in the list -- rather than adding a
                -- second one alongside it.
                account : BlueskyAccount
                account =
                    { connectedAccount
                        | sortOrder =
                            model.blueskyAccounts
                                |> List.filter sameHandle
                                |> List.head
                                |> Maybe.map .sortOrder
                                |> Maybe.withDefault (nextFrontAccountSortOrder model)
                    }

                -- `account.enabled` is always `True` fresh out of `connectTask` -- disables
                -- every previously-connected Bluesky account so this new one becomes the sole
                -- enabled one. See `BlueskyAccounts.disableOtherBlueskyAccounts`'s own doc.
                newAccounts : List BlueskyAccount
                newAccounts =
                    BlueskyAccounts.disableOtherBlueskyAccounts account.handle
                        (account :: List.filter (not << sameHandle) model.blueskyAccounts)

                -- A freshly connected account is enabled, which turns the anonymous AppView off (an
                -- account's view of the network is a superset of an anonymous one's).
                newModel : Model
                newModel =
                    { model
                        | blueskyConnectForm = emptyBlueskyConnectForm
                        , blueskyAccounts = newAccounts
                        , blueskyAppViews = BlueskyAppViews.disableAll model.blueskyAppViews
                        , addAccountServerFormType = Nothing
                        , reauthenticatingAccount = Nothing
                    }
            in
            ( newModel
            , Cmd.batch
                [ persistBluesky newModel
                , Task.attempt (GotBlueskyProfileResult account.handle) (BlueskyAccounts.fetchProfileTask account)
                ]
            )

        GotBlueskyConnectResult (Err err) ->
            ( { model | blueskyConnectForm = (\form -> { form | status = Errored (BlueskyAccounts.errorMessage err) }) model.blueskyConnectForm }
            , Cmd.none
            )

        GotBlueskyProfileResult _ (Err _) ->
            -- No avatar/name to show -- `UI.blueskyAccountRow` already falls back gracefully for
            -- `avatarUrl`/`displayName == Nothing`, so there's nothing more to do here.
            ( model, Cmd.none )

        GotBlueskyProfileResult handle (Ok profile) ->
            let
                newAccounts : List BlueskyAccount
                newAccounts =
                    List.map
                        (\a ->
                            if a.handle == handle then
                                { a | avatarUrl = profile.avatarUrl, displayName = profile.displayName }

                            else
                                a
                        )
                        model.blueskyAccounts
            in
            withBlueskyAccounts newAccounts model

        RemoveBlueskyAccountClicked handle ->
            -- Same "fade first, actually remove once that finishes" deferral as
            -- `RemoveAccountClicked` -- see `accountAnimations`.
            let
                key : String
                key =
                    "bluesky:" ++ handle

                currentState : UI.Flip.State Msg
                currentState =
                    Dict.get key model.accountAnimations |> Maybe.withDefault UI.Flip.restingState
            in
            ( { model | accountAnimations = Dict.insert key (UI.Flip.remove (FinishRemoveBlueskyAccount handle) currentState) model.accountAnimations }
            , Cmd.none
            )

        FinishRemoveBlueskyAccount handle ->
            let
                newModel : Model
                newModel =
                    { model
                        | blueskyAccounts = List.filter (\a -> a.handle /= handle) model.blueskyAccounts
                        , accountAnimations = Dict.remove ("bluesky:" ++ handle) model.accountAnimations
                    }
            in
            ( newModel, persistBluesky newModel )

        ToggleBlueskyAccountEnabled handle ->
            let
                toggledAccounts : List BlueskyAccount
                toggledAccounts =
                    List.map
                        (\a ->
                            if a.handle == handle then
                                { a | enabled = not a.enabled }

                            else
                                a
                        )
                        model.blueskyAccounts

                justEnabled : Bool
                justEnabled =
                    toggledAccounts |> List.any (\a -> a.handle == handle && a.enabled)

                -- Only one Bluesky account may be enabled at a time -- enabling this one disables
                -- every other. See `BlueskyAccounts.disableOtherBlueskyAccounts`'s own doc.
                newAccounts : List BlueskyAccount
                newAccounts =
                    if justEnabled then
                        BlueskyAccounts.disableOtherBlueskyAccounts handle toggledAccounts

                    else
                        toggledAccounts

                -- Enabling an account turns the anonymous AppView off; disabling one deliberately
                -- doesn't turn it back on.
                newModel : Model
                newModel =
                    { model
                        | blueskyAccounts = newAccounts
                        , blueskyAppViews =
                            if justEnabled then
                                BlueskyAppViews.disableAll model.blueskyAppViews

                            else
                                model.blueskyAppViews
                    }
            in
            ( newModel, persistBluesky newModel )

        BlueskyAccountRefreshed refreshedAccount ->
            -- `BlueskyAccounts.performWithBlueskyAccount` rotated `refreshedAccount`'s tokens (see
            -- its own doc) while resolving some other request (a post fetch, a profile refresh) --
            -- whichever caller reached that point sends this back so the rotated tokens actually get
            -- persisted; a stale, no-longer-working `accessToken`/`refreshToken` pair left in
            -- `blueskyAccounts` would otherwise force every subsequent request through a refresh of
            -- its own, and eventually fail outright once the old `refreshToken` itself gets rejected.
            let
                -- Only the session fields -- see `BlueskyAccounts.applyRefresh` on why not the whole
                -- (possibly stale) account, which could re-enable it behind an enabled AppView's back.
                newAccounts : List BlueskyAccount
                newAccounts =
                    List.map
                        (\a ->
                            if a.handle == refreshedAccount.handle then
                                BlueskyAccounts.applyRefresh refreshedAccount a

                            else
                                a
                        )
                        model.blueskyAccounts
            in
            withBlueskyAccounts newAccounts model

        MarkBlueskyAccountNeedsReauth handle failedRefreshToken ->
            -- `failedRefreshToken` is the refresh token the rejected request started with. Ignored if
            -- the stored account has since moved on to a different one: refresh tokens are
            -- single-use, so when several requests race, the losers' refreshes get rejected even
            -- though the winner's rotation (`BlueskyAccountRefreshed`) left the session healthy.
            -- Sent once `BlueskyAccounts.performWithBlueskyAccount`'s own refresh has been
            -- rejected (see `BlueskyAccounts.isReauthError`) -- `handle`'s refresh token itself is no
            -- longer valid, so there's no automatic recovery left; `UI.blueskyAccountRow` shows a
            -- "Reconnect" button (`ReconnectBlueskyAccountClicked`) for any account in this state,
            -- mirroring `RellmAccount.needsPassword`'s own "Reauthentication Required" button.
            let
                newAccounts : List BlueskyAccount
                newAccounts =
                    List.map
                        (\a ->
                            if a.handle == handle && a.refreshToken == failedRefreshToken then
                                { a | needsReauth = True }

                            else
                                a
                        )
                        model.blueskyAccounts
            in
            withBlueskyAccounts newAccounts model

        ReconnectBlueskyAccountClicked handle ->
            -- Opens the same Bluesky tab/form `BlueskyConnectClicked` submits, pre-filled with
            -- `handle` -- there's no way to "refresh" past a fully revoked/expired refresh token
            -- short of a brand new `connectTask` call with a fresh App Password, same as
            -- disconnecting and reconnecting from scratch. `GotBlueskyConnectResult` replaces the
            -- old entry for the same handle with the fresh one.
            ( { model
                | addAccountServerFormType = Just BlueskyAccountFormType
                , reauthenticatingAccount = Nothing
                , blueskyConnectForm = { emptyBlueskyConnectForm | handle = handle }
              }
            , Cmd.none
            )

        BrowseMastodonInstanceInputChanged text ->
            ( { model | browseMastodonInstanceInput = text }, Cmd.none )

        BrowseMastodonInstanceClicked ->
            addBrowsedMastodonInstance { model | browseMastodonInstanceInput = "" } (String.trim model.browseMastodonInstanceInput)

        RecommendedMastodonServerClicked host ->
            addBrowsedMastodonInstance model host

        GotMastodonInstanceInfoResult _ (Err _) ->
            -- No logo/name to show -- `mastodonServerFeedChip` already falls back gracefully for
            -- `logoUrl`/`displayName == Nothing`, so there's nothing more to do here.
            ( model, Cmd.none )

        GotMastodonInstanceInfoResult host (Ok info) ->
            let
                newModel : Model
                newModel =
                    { model
                        | browsedMastodonInstances =
                            List.map
                                (\i ->
                                    if i.host == host then
                                        { i | logoUrl = info.logoUrl, displayName = info.displayName }

                                    else
                                        i
                                )
                                model.browsedMastodonInstances
                    }
            in
            ( newModel, Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel) )

        RemoveBrowsedMastodonInstanceClicked host ->
            -- Same "fade first, actually remove once that finishes" deferral as
            -- `RemoveServerClicked` -- see `serverAnimations`.
            let
                key : String
                key =
                    "mastodon:" ++ host

                currentState : UI.Flip.State Msg
                currentState =
                    Dict.get key model.serverAnimations |> Maybe.withDefault UI.Flip.restingState
            in
            ( { model | serverAnimations = Dict.insert key (UI.Flip.remove (FinishRemoveBrowsedMastodonInstance host) currentState) model.serverAnimations }
            , Cmd.none
            )

        FinishRemoveBrowsedMastodonInstance host ->
            let
                newModel : Model
                newModel =
                    { model
                        | browsedMastodonInstances = List.filter (\i -> i.host /= host) model.browsedMastodonInstances
                        , serverAnimations = Dict.remove ("mastodon:" ++ host) model.serverAnimations
                    }
            in
            ( newModel, Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel) )

        ToggleBrowsedMastodonInstanceEnabled host ->
            let
                newModel : Model
                newModel =
                    { model
                        | browsedMastodonInstances =
                            List.map
                                (\i ->
                                    if i.host == host then
                                        { i | enabled = not i.enabled }

                                    else
                                        i
                                )
                                model.browsedMastodonInstances
                    }
            in
            ( newModel, Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers newModel) )

        AddBlueskyAppViewClicked host ->
            addBlueskyAppView model host

        ToggleBlueskyAppViewEnabled host ->
            let
                justEnabled : Bool
                justEnabled =
                    model.blueskyAppViews |> List.any (\a -> a.host == host && not a.enabled)

                -- Enabling an AppView turns every other Bluesky source off (the other AppViews, and
                -- every connected account); disabling one deliberately doesn't turn anything back on.
                newModel : Model
                newModel =
                    if justEnabled then
                        { model
                            | blueskyAppViews = BlueskyAppViews.enableOnly host model.blueskyAppViews
                            , blueskyAccounts = List.map (\a -> { a | enabled = False }) model.blueskyAccounts
                        }

                    else
                        { model
                            | blueskyAppViews =
                                List.map
                                    (\a ->
                                        if a.host == host then
                                            { a | enabled = False }

                                        else
                                            a
                                    )
                                    model.blueskyAppViews
                        }
            in
            ( newModel, persistBluesky newModel )

        RemoveBlueskyAppViewClicked host ->
            -- Same "fade first, actually remove once that finishes" deferral as
            -- `RemoveBrowsedMastodonInstanceClicked` -- see `serverAnimations`.
            let
                key : String
                key =
                    "bluesky-appview:" ++ host

                currentState : UI.Flip.State Msg
                currentState =
                    Dict.get key model.serverAnimations |> Maybe.withDefault UI.Flip.restingState
            in
            ( { model | serverAnimations = Dict.insert key (UI.Flip.remove (FinishRemoveBlueskyAppView host) currentState) model.serverAnimations }
            , Cmd.none
            )

        FinishRemoveBlueskyAppView host ->
            let
                newModel : Model
                newModel =
                    { model
                        | blueskyAppViews = List.filter (\a -> a.host /= host) model.blueskyAppViews
                        , serverAnimations = Dict.remove ("bluesky-appview:" ++ host) model.serverAnimations
                    }
            in
            ( newModel, persistBluesky newModel )

        NoOp ->
            ( model, Cmd.none )


{-| `withBlueskyAccounts newAccounts model` -- replaces `model.blueskyAccounts` and persists, for the
handlers that change nothing but the accounts.
-}
withBlueskyAccounts : List BlueskyAccount -> Model -> ( Model, Cmd Msg )
withBlueskyAccounts newAccounts model =
    let
        newModel : Model
        newModel =
            { model | blueskyAccounts = newAccounts }
    in
    ( newModel, persistBluesky newModel )


{-| Adds `host` (a `BlueskyServer.host`, trimmed by the caller) to `model.blueskyAppViews` at the front
of the strip, enabled -- which, as with toggling one on, turns every other Bluesky source off. A no-op
for a blank host or one already present.
-}
addBlueskyAppView : Model -> String -> ( Model, Cmd Msg )
addBlueskyAppView model host =
    if String.isEmpty host || List.any (\a -> a.host == host) model.blueskyAppViews then
        ( model, Cmd.none )

    else
        let
            newModel : Model
            newModel =
                { model
                    | blueskyAppViews =
                        { host = host, enabled = True, sortOrder = nextFrontSortOrder model }
                            :: BlueskyAppViews.disableAll model.blueskyAppViews
                    , blueskyAccounts = List.map (\a -> { a | enabled = False }) model.blueskyAccounts
                }
        in
        ( newModel, persistBluesky newModel )


emptyForm : AccountForm
emptyForm =
    { server = "localhost"
    , username = ""
    , password = ""
    , status = Idle
    , showPasswordAsText = False
    }


emptyAddServerForm : AddServerForm
emptyAddServerForm =
    { status = Idle }


{-| Hosts of accounts we're keeping around but that are currently disconnected
(see `RellmServer.connected`) -- e.g. the server's down, moved, or otherwise
unreachable right now (see `GotReconnectResult`'s `Err` branch, which marks a
failed-to-reconnect server disconnected in place rather than dropping its
accounts). Also includes any host with no `RellmServer` entry at all, though that
should only ever be transient (see `init`'s `missingServerHosts`, which seeds
one for every account's host). Deduplicated, for a "Couldn't reach: host1,
host2" warning below the Servers strip.
-}
unreachableAccountHosts : Model -> List String
unreachableAccountHosts model =
    model.accounts
        |> List.map .server
        |> List.filter
            (\host ->
                model.servers
                    |> List.filter (\s -> s.frontendHost == host)
                    |> List.head
                    |> Maybe.map (\s -> s.connected == Nothing)
                    |> Maybe.withDefault True
            )
        |> Set.fromList
        |> Set.toList


{-| Whether `frontendHost` (trimmed) is a server we're actually connected to --
used by the Account form to decide whether Username/Password/Login/Create
Account should be enabled, or whether "Add Server" should be offered instead
(see `AddServerClicked`, which adds whatever's currently typed into the
(shared) `AccountForm.server` field).
-}
isKnownServer : Model -> String -> Bool
isKnownServer model frontendHost =
    List.any (\s -> s.frontendHost == String.trim frontendHost) model.servers


{-| The `mainFrontendHost` server's own `federation_info.servers` (see
`federation.proto`'s `FederatedServer`) that aren't already in `model.servers`
-- in practice, the ones that weren't `configured_by_default` (see
`GotMainServerResult`), so never got auto-added in the first place. Drives
`UI.recommendedServersStrip`'s "X Recommended Servers..." button; empty (so
that button never shows) once there's no main server yet, the main server has
no federation info, or every federated server it names is already known.
-}
recommendedFederatedServers : Model -> List FederatedServer
recommendedFederatedServers model =
    RellmServers.rellmServerForHost model.servers model.mainFrontendHost
        |> Maybe.map RellmServers.configurationOf
        |> Maybe.andThen .federationInfo
        |> Maybe.map .servers
        |> Maybe.withDefault []
        |> List.filter (\fs -> not (isKnownServer model fs.host))


{-| Every admin-registered `MastodonServer` on `mainFrontendHost`'s own `FederationInfo`, regardless
of connection status -- `connectableMastodonServers`/`mastodonServerFor` both build on this.
-}
allMastodonServers : Model -> List MastodonServer
allMastodonServers model =
    RellmServers.rellmServerForHost model.servers model.mainFrontendHost
        |> Maybe.map RellmServers.configurationOf
        |> Maybe.andThen .federationInfo
        |> Maybe.map .mastodonServers
        |> Maybe.withDefault []


{-| Mirrors `recommendedFederatedServers` exactly (same `mainFrontendHost`-config sourcing), against
`federationInfo.mastodonServers` instead of `.servers` -- the Mastodon instances `UI.mastodonConnectButton`
shows for connecting, minus any already in `model.mastodonAccounts`. Unlike `FederatedServer`s, a
`MastodonServer` still shows here (with `UI.mastodonConnectButton`'s alert-icon treatment) even with a
blank `appId` -- there's no admin-configuration UI for the user themselves to fall back to, so
hiding it entirely would just look like the instance was never offered at all.
-}
connectableMastodonServers : Model -> List MastodonServer
connectableMastodonServers model =
    allMastodonServers model
        |> List.filter (\ms -> not (List.any (\a -> a.instanceHost == ms.domain) model.mastodonAccounts))


{-| Mirrors `recommendedFederatedServers` exactly, against `federationInfo.mastodonServers` instead
of `.servers` and `model.browsedMastodonInstances` instead of `model.servers` -- the admin-registered
Mastodon instances that aren't already browsed (see `browsedMastodonInstances`'s own doc on
`configuredByDefault`/`pinnedByDefault` auto-adding some of these already), driving
`UI.recommendedServersStrip`'s Mastodon chips. Distinct from `connectableMastodonServers` (which
filters against `model.mastodonAccounts`, an OAuth-connected _account_, for the separate "Connect a
real account" sub-section) -- clicking one of these just adds a no-login browsed feed, exactly like
`BrowseMastodonInstanceClicked`, so it's gated on `browsedMastodonInstances` instead.
-}
recommendedMastodonServers : Model -> List MastodonServer
recommendedMastodonServers model =
    allMastodonServers model
        |> List.filter (\ms -> not (List.any (\i -> i.host == ms.domain) model.browsedMastodonInstances))


{-| The connected Bluesky account to act as for one-off reads (a profile, a post and its thread, followers,
actor search, a starred post): the first one that's enabled and doesn't need re-authenticating. A
disabled account must not keep serving reads (its PDS and bearer token would be used even after the user
switched to an AppView), and one that needs re-auth would just fail -- both fall through to an anonymous
read via `browsedBlueskyAuth` instead.
-}
activeBlueskyAccount : Model -> Maybe BlueskyAccount
activeBlueskyAccount model =
    model.blueskyAccounts
        |> List.filter (\a -> a.enabled && not a.needsReauth)
        |> List.head


{-| How to read public Bluesky data with no connected account: from the enabled browsed AppView if
there is one, else Bluesky PBC's public one (`publicBlueskyAppViewHost`) -- for the pages (a profile, a
post, followers) that fall back to an anonymous read when no account is connected.
-}
browsedBlueskyAuth : Model -> BlueskyAuth
browsedBlueskyAuth model =
    model.blueskyAppViews
        |> List.filter .enabled
        |> List.head
        |> Maybe.map (.host >> blueskyAuthFor)
        |> Maybe.withDefault anonymousBlueskyAuth


{-| Every `BlueskyServer` on `mainFrontendHost`'s own `FederationInfo`, whether or not it's been added --
`recommendedBlueskyServers` filters it, and the AppView chips look their `logoUrl` up in it (see
`BlueskyAppViews.logoUrlFor`).
-}
allBlueskyServers : Model -> List BlueskyServer
allBlueskyServers model =
    RellmServers.rellmServerForHost model.servers model.mainFrontendHost
        |> Maybe.map RellmServers.configurationOf
        |> Maybe.andThen .federationInfo
        |> Maybe.map .blueskyServers
        |> Maybe.withDefault []


{-| `mainFrontendHost`'s own `FederationInfo.blueskyServers` that aren't already in
`model.blueskyAppViews` -- the Bluesky counterpart of `recommendedMastodonServers`, driving
`UI.recommendedServersStrip`'s Bluesky chips. (`configuredByDefault`/`pinnedByDefault` ones were already
added by `GotMainServerResult`, so in practice this is the rest.)
-}
recommendedBlueskyServers : Model -> List BlueskyServer
recommendedBlueskyServers model =
    allBlueskyServers model
        |> List.filter (\bs -> not (List.any (\a -> a.host == bs.host) model.blueskyAppViews))


{-| Ends a `MastodonConnectClicked` sign-in with `message`, shown on the Add Account form's Mastodon tab -- which is
opened for it, as a reconnect starts from an account's row with the form closed.
-}
mastodonConnectFailed : String -> Model -> Model
mastodonConnectFailed message model =
    { model
        | mastodonConnect = Nothing
        , mastodonConnectError = Just message
        , addAccountServerFormType = Just MastodonServerFormType
        , reauthenticatingAccount = Nothing
    }


{-| The last step of a Mastodon sign-in, however its token was obtained: whose account it is.
-}
verifyMastodonLogin : Int -> String -> MastodonAccounts.MastodonLoginResult -> Cmd Msg
verifyMastodonLogin attempt instanceHost loginResult =
    Task.attempt (GotMastodonVerifyCredentialsResult attempt loginResult)
        (MastodonAccounts.verifyMastodonCredentialsTask instanceHost loginResult.accessToken)


{-| The sign-in under way, if it is `attempt` -- `Nothing` for an answer to one since replaced or ended.
-}
currentMastodonConnect : Maybe Int -> Model -> Maybe MastodonConnect
currentMastodonConnect attempt model =
    case model.mastodonConnect of
        Just connect ->
            if attempt == Just connect.attempt then
                Just connect

            else
                Nothing

        Nothing ->
            Nothing


{-| Ends the sign-in under way with its account at the front of the list. A reconnect (`UI.mastodonAccountRow`'s
reauth button) lands here too, as a brand new OAuth result for an instance/username that already has a (now-stale)
entry -- which this replaces rather than duplicating.
-}
addMastodonAccount : String -> MastodonAccounts.MastodonLoginResult -> MastodonAccounts.MastodonProfile -> Model -> Model
addMastodonAccount instanceHost loginResult { username, avatarUrl } model =
    { model
        | mastodonConnect = Nothing
        , addAccountServerFormType = Nothing
        , reauthenticatingAccount = Nothing
        , mastodonAccounts =
            { instanceHost = instanceHost
            , accessToken = loginResult.accessToken
            , refreshToken = loginResult.refreshToken
            , clientId = loginResult.clientId
            , username = username
            , sortOrder = nextFrontAccountSortOrder model
            , needsReauth = False
            , avatarUrl = avatarUrl
            }
                :: List.filter
                    (\a -> not (a.instanceHost == instanceHost && a.username == username))
                    model.mastodonAccounts
    }


{-| The admin-registered `MastodonServer` entry for `instanceHost`, if one exists -- what
`MastodonConnectClicked` needs to pass the real `appId` through to `Ports.facebookLoginPopup` instead
of dynamically self-registering a throwaway app on every single login (see that port's own
`"mastodon"` provider doc).
-}
mastodonServerFor : Model -> String -> Maybe MastodonServer
mastodonServerFor model instanceHost =
    allMastodonServers model |> List.filter (\ms -> ms.domain == instanceHost) |> List.head


{-| Whether `frontendHost` (trimmed) is this app's own "home" server --
`browsingHost` (the host actually being viewed from) or `mainFrontendHost`
(what that resolves to, once negotiated -- see `mainFrontendHost`'s own doc).
Username/password auth (Login/Create Account) is only ever offered for one of
these -- everywhere else, `signInFromButton`'s cross-server SSO hand-off is
the only way in, unless an admin has flipped
`DebugTab.allowUsernamePasswordForOtherHosts` (`model.debugTab`).
-}
isMainServer : Model -> String -> Bool
isMainServer model frontendHost =
    let
        trimmed : String
        trimmed =
            String.trim frontendHost
    in
    trimmed == model.browsingHost || trimmed == model.mainFrontendHost


{-| Whether the merged Add Account/Server form (see `AccountOrServerFormType`) should be shown
outright, rather than collapsed behind an "Add Account/Server" button -- always true while there are
no accounts yet (there'd be nothing for the button to hide behind), otherwise only once the user's
expanded it (see `ShowAddAccountFormClicked`).
-}
shouldShowAddAccountForm : Model -> Bool
shouldShowAddAccountForm model =
    List.isEmpty model.accounts || model.addAccountServerFormType /= Nothing


{-| `model.addAccountServerFormType`, falling back to `RellmServerFormType` when it's `Nothing` but
the form is showing anyway (the unconditional case above -- there'd be no tab selected yet). Mirrors
`UI.activeTab`'s own "fall back to a sane default" pattern for the outer Accounts Panel tabs.
-}
activeAddAccountServerFormType : Model -> AccountOrServerFormType
activeAddAccountServerFormType model =
    Maybe.withDefault RellmServerFormType model.addAccountServerFormType


{-| Whether the user has unsaved progress in the Add Account/Server form that
would be surprising to lose by auto-collapsing it back behind the button --
the Rellm tab has typed something into Username/Password, or its typed-in Server
names a host we're not connected to yet (so "Add Server" is the button
actually showing, rather than Login/Create Account); the Mastodon tab has a
typed-in instance to browse; the Bluesky tab has a typed handle or App
Password. Shared by `ToggleAccountsPanel` and `CloseAccountsPanel`, the panel's
two ways of closing -- see `collapseAddAccountFormIfIdle`.
-}
hasInProgressAddAccountInput : Model -> Bool
hasInProgressAddAccountInput model =
    let
        form : AccountForm
        form =
            model.accountForm
    in
    (String.trim form.username /= "")
        || (String.trim form.password /= "")
        || (model.newAccountType /= Nothing)
        || (String.trim model.contactAuth.contact /= "")
        || (model.contactAuth.loginChallenge /= Nothing)
        || not (isKnownServer model form.server)
        || (String.trim model.browseMastodonInstanceInput /= "")
        || (String.trim model.blueskyConnectForm.handle /= "")
        || (String.trim model.blueskyConnectForm.appPassword /= "")


{-| Collapses the Add Account/Server form back behind its button when the
Accounts Panel closes, unless `hasInProgressAddAccountInput` says there's
progress worth keeping visible.
-}
collapseAddAccountFormIfIdle : Model -> Model
collapseAddAccountFormIfIdle model =
    if hasInProgressAddAccountInput model then
        model

    else
        { model | addAccountServerFormType = Nothing, reauthenticatingAccount = Nothing }


{-| Servers whose data should be included when aggregating across all of
them -- e.g. the Home page's recent-posts feed. Excludes disabled servers, as
well as ones that are currently disconnected (see `RellmServer.connected`) --
there's nothing to aggregate from a server that can't be reached right now.
-}
enabledServers : Model -> List RellmServer
enabledServers model =
    List.filter (\s -> s.enabled && s.connected /= Nothing) model.servers


updateAddServerForm : (AddServerForm -> AddServerForm) -> Model -> Model
updateAddServerForm fn model =
    { model | addServerForm = fn model.addServerForm }


updateForm : (AccountForm -> AccountForm) -> Model -> Model
updateForm fn model =
    { model | accountForm = fn model.accountForm }


{-| The `id` of the Create Account confirmation modal's scrolling policy-text
body -- shared between `Dom.getViewportOf` (see `GotCreateAccountServerInfo`)
and the `id` attribute `UI.createAccountConfirmationModal` puts on that same
element, so the two can't drift out of sync.
-}
createAccountModalBodyId : String
createAccountModalBodyId =
    "create-account-modal-body"


{-| Marks the pending Create Account confirmation (if any -- a no-op once the
user's already confirmed/canceled it away) as having had its policy text
fully read, per `GotCreateAccountModalViewport`/`CreateAccountModalScrolled`.
-}
markCreateAccountBottomReached : Model -> Model
markCreateAccountBottomReached model =
    { model
        | createAccountConfirmation =
            Maybe.map (\pending -> { pending | reachedBottom = True }) model.createAccountConfirmation
    }


{-| Resets an `Errored` status back to `Idle`, leaving `Submitting`/`Idle`
alone -- used to drop a stale error from the _other_ form (login vs. add-server)
sharing the Server field, without clobbering a submission that's actually
in flight (see `ServerChanged`, `LoginClicked`, `CreateAccountClicked`,
`AddServerClicked`).
-}
clearErrored : FormStatus -> FormStatus
clearErrored status =
    case status of
        Errored _ ->
            Idle

        other ->
            other


{-| Sets the (shared) Server field and clears any stale error left over from
either form -- both `AccountForm.status` and `AddServerForm.status` render
into the same message below the field (see `UI.elm`'s `formView`), so an old
error (a failed login, "That server is already in your list.", etc.) needs
clearing whenever the field changes for _any_ reason: typing
(`ServerChanged`), tapping a known server's chip (`ServerChipClicked`), or
picking a new main server (`MainServerSelected`). Also resets
`newAccountType`/`createAccountConfirmation`/`acceptedCreateAccount` back to
the Username-only step -- a Login/Create Account choice (or policy
confirmation) made for whatever server was previously named no longer
applies.
-}
setServerField : String -> Model -> Model
setServerField server model =
    { model | newAccountType = Nothing, createAccountConfirmation = Nothing, acceptedCreateAccount = Nothing, contactAuth = ContactAuth.initial }
        |> invalidateAuthRequest
        |> updateForm (\form -> { form | server = server, status = clearErrored form.status })
        |> updateAddServerForm (\f -> { f | status = clearErrored f.status })


{-| Repopulates the Server field with `mainFrontendHost` if it's blank -- e.g.
left cleared via the field's own "clear" button before the panel was last
closed. Called whenever the Accounts Panel reopens (`ToggleAccountsPanel`), so
a blanked-out Server field doesn't persist across a close/reopen cycle.
-}
repopulateBlankServerField : Model -> Model
repopulateBlankServerField model =
    if String.trim model.accountForm.server == "" then
        setServerField model.mainFrontendHost model

    else
        model


{-| Re-verifies a persisted `MastodonAccount`'s credentials once, at app startup (see `init`'s own
`Cmd.batch`) -- the only point today `mastodonAccounts` ever gets checked at all, since nothing else
in the app currently makes an authenticated request with one (see `Model.mastodonAccounts`'s own doc
on the "no remove/disconnect UI yet" first-pass limitation). Goes through
`MastodonAccounts.performWithMastodonAccount` so an access token that's since expired gets one
refresh-and-retry (see that function's own doc) before this gives up -- a bare `verifyMastodonCredentialsTask`
call would otherwise report a perfectly recoverable account as broken. `account.username` is
refreshed from the response too (not just assumed unchanged), same as the original connect flow --
a `MastodonAccountRefreshed`/`MarkMastodonAccountNeedsReauth` either way, so a stale or now-invalid
account doesn't just sit there silently until some future feature tries to use it.
-}
healthCheckMastodonAccountCmd : MastodonAccounts.MastodonAccount -> Cmd Msg
healthCheckMastodonAccountCmd account =
    MastodonAccounts.performWithMastodonAccount account (MastodonAccounts.verifyMastodonCredentialsTask account.instanceHost)
        |> Task.map (\( refreshedAccount, profile ) -> MastodonAccountRefreshed { refreshedAccount | username = profile.username, avatarUrl = profile.avatarUrl })
        |> Task.onError
            (\err ->
                if MastodonAccounts.isReauthError err then
                    Task.succeed (MarkMastodonAccountNeedsReauth account.instanceHost account.accessToken)

                else
                    Task.succeed NoOp
            )
        |> Task.perform identity


{-| Refreshes a single account's permissions -- fired when it's individually
(re-)enabled (`ToggleAccountEnabled`), so permissions granted/revoked
elsewhere stay current without the user doing anything. See
`refreshPermissionsForServer` for the whole-server, startup-time equivalent.
-}
refreshPermissions : RellmServer -> RellmAccount -> Cmd Msg
refreshPermissions server account =
    RellmAccounts.refreshPermissionsTask server account
        |> Task.attempt (GotPermissionsRefresh (rellmAccountId account))


{-| `RellmAccounts.refreshPermissionsTask` for every account on the given server that isn't
already known to need a password -- not just enabled (signed-in) ones, so a
disabled account's access token is refreshed (and `needsPassword` discovered)
right along with everyone else's, rather than only once the user re-enables
it.

Skips accounts already flagged `needsPassword` -- their refresh token is
already known to be dead, and retrying it on every single reconnect (app
startup/reload, this same function's own other callers) would just fail the
exact same way every time while persisting/broadcasting a no-op change --
effectively a boot loop on every future load. The only way out of
`needsPassword` is a fresh login (`PasswordNeededClicked` -> `GotAuthResult`),
which doesn't go through here at all.

Runs every account's refresh as one batch, settling into a single
`GotServerPermissionsRefresh` once _all_ of them finish, rather than each
independently dispatching (and persisting the result of) its own
`GotPermissionsRefresh` -- so a server with several accounts produces one
`persist` (and cross-tab broadcast -- see `Ports.persistAccountsAndServers`)
instead of one per account. Two tabs both reconnecting to the same servers at
startup would otherwise each re-broadcast every single account's result as it
trickles in, each broadcast in turn nudging the _other_ tab's own
`AccountsAndServersBroadcastReceived` -- see `Model.accessTokenRefreshChecked`,
which defers this even further, into one `persist` for the whole startup
sweep.

-}
refreshPermissionsForServer : RellmServer -> List RellmAccount -> Cmd Msg
refreshPermissionsForServer server accounts =
    accounts
        |> List.filter (\a -> a.server == server.frontendHost && not a.needsPassword)
        |> List.map
            (\account ->
                RellmAccounts.refreshPermissionsTask server account
                    |> Task.map Ok
                    |> Task.onError (Err >> Task.succeed)
                    |> Task.map (Tuple.pair (rellmAccountId account))
            )
        |> Task.sequence
        |> Task.perform GotServerPermissionsRefresh


{-| How long `federatedSignInNotice` stays up before `DismissFederatedSignInNotice` auto-fires --
see that field's own doc.
-}
federatedSignInNoticeDuration : Float
federatedSignInNoticeDuration =
    5000


{-| Sets `server`'s display name via `ConfigureServer`, authenticated as
`account` (only ever invoked for accounts with `ADMIN` on `server`, see
`Pages.RellmServer.ServerIdentifier_`'s rename button; the server itself also
validates that permission). This re-fetches the
server's configuration fresh (`GetServerConfiguration`) right before writing
it back, rather than starting from `server.configuration` (this page's own
possibly-stale cache) -- same reasoning as `Components.Posts.updatePost`'s
own fetch-then-update -- so a config change made elsewhere (another tab or
another admin) in between isn't clobbered by this one only
changing `serverInfo.name`.
-}
renameServer : RellmServer -> RellmAccount -> String -> Cmd Msg
renameServer server account newName =
    case RellmServers.connectionOf server of
        -- `server` is disconnected (see `RellmServer.connected`) -- callers only ever
        -- reach this for a server the account panel shows as connected, so
        -- this is unreachable in practice.
        Nothing ->
            Cmd.none

        Just connection ->
            RellmAccounts.performWithRellmAccount
                connection
                account
                (\accessToken ->
                    Grpc.new Rellm.getServerConfiguration {}
                        |> Grpc.setHost (RellmServers.connectionUrl connection)
                        |> RellmServers.withAccessToken (Just accessToken)
                        |> Grpc.toTask
                        |> Task.andThen
                            (\freshConfig ->
                                let
                                    info : ServerInfo
                                    info =
                                        Maybe.withDefault Proto.Rellm.defaultServerInfo freshConfig.serverInfo

                                    newConfig : ServerConfiguration
                                    newConfig =
                                        { freshConfig | serverInfo = Just { info | name = Just newName } }
                                in
                                Grpc.new Rellm.configureServer newConfig
                                    |> Grpc.setHost (RellmServers.connectionUrl connection)
                                    |> RellmServers.withAccessToken (Just accessToken)
                                    |> Grpc.toTask
                            )
                )
                |> Task.attempt GotRenameServerResult


{-| Sets `server`'s short name (`ServerInfo.short_name`) via `ConfigureServer`, authenticated as
`account` -- same fetch-then-overlay-then-write shape as `renameServer` just above (only `name`
vs. `shortName` differs), for the same reason: don't clobber a config change made elsewhere in
between. A blank `newShortName` clears the field back to unset rather than saving an empty string,
so `Components.Pages.ServerInformationPage.AboutTab`'s display falls back to "Not set." instead of
showing nothing.
-}
changeServerShortName : RellmServer -> RellmAccount -> String -> Cmd Msg
changeServerShortName server account newShortName =
    case RellmServers.connectionOf server of
        -- `server` is disconnected (see `RellmServer.connected`) -- callers only ever
        -- reach this for a server the account panel shows as connected, so
        -- this is unreachable in practice.
        Nothing ->
            Cmd.none

        Just connection ->
            RellmAccounts.performWithRellmAccount
                connection
                account
                (\accessToken ->
                    Grpc.new Rellm.getServerConfiguration {}
                        |> Grpc.setHost (RellmServers.connectionUrl connection)
                        |> RellmServers.withAccessToken (Just accessToken)
                        |> Grpc.toTask
                        |> Task.andThen
                            (\freshConfig ->
                                let
                                    info : ServerInfo
                                    info =
                                        Maybe.withDefault Proto.Rellm.defaultServerInfo freshConfig.serverInfo

                                    trimmedShortName : Maybe String
                                    trimmedShortName =
                                        case String.trim newShortName of
                                            "" ->
                                                Nothing

                                            trimmed ->
                                                Just trimmed

                                    newConfig : ServerConfiguration
                                    newConfig =
                                        { freshConfig | serverInfo = Just { info | shortName = trimmedShortName } }
                                in
                                Grpc.new Rellm.configureServer newConfig
                                    |> Grpc.setHost (RellmServers.connectionUrl connection)
                                    |> RellmServers.withAccessToken (Just accessToken)
                                    |> Grpc.toTask
                            )
                )
                |> Task.attempt GotChangeServerShortNameResult


{-| Re-fetches `maybeAccountServer`'s server configuration fresh
(`GetServerConfiguration`) and writes back whatever `updateFn` makes of it
(via `ConfigureServer`) -- the same "reload, then write" dance
`Components.Users.updateUser`/`Shared.MarkdownPanel.saveServerInfoField` use
for a `User`/`ServerInfo` field, generalized here to the whole
`ServerConfiguration` since callers like
`Components.Pages.ServerInformationPage`'s permissions editors change a
top-level field (`anonymousUserPermissions`/`defaultUserPermissions`/
`basicUserPermissions`), not one nested in `serverInfo`. Returns a `Msg` to
dispatch if a token refresh happened, alongside the newly written
`ServerConfiguration` -- callers should patch it into `model.servers`
themselves via `GotServerConfigSaveResult`, same as a rename or `serverInfo`
field save.
-}
updateServerConfig :
    Model
    -> MaybeAccountServer
    -> (ServerConfiguration -> ServerConfiguration)
    -> Task Grpc.Error ( Maybe Msg, ServerConfiguration )
updateServerConfig accountsPanelModel maybeAccountServer updateFn =
    performWithAccountServer
        accountsPanelModel
        maybeAccountServer
        (\server token ->
            Grpc.new Rellm.getServerConfiguration {}
                |> Grpc.setHost (RellmServers.rellmServerUrl server)
                |> RellmServers.withAccessToken (Just token)
                |> Grpc.toTask
                |> Task.andThen
                    (\freshConfig ->
                        Grpc.new Rellm.configureServer (updateFn freshConfig)
                            |> Grpc.setHost (RellmServers.rellmServerUrl server)
                            |> RellmServers.withAccessToken (Just token)
                            |> Grpc.toTask
                    )
        )



{-| `updateServerConfig` for a Rellm Subdomain, whose site settings are the owner's own (`SaveSubdomainSettings`), not
the server's (`ConfigureServer`): re-fetches the subdomain's `SubdomainSettings` fresh (its `GetServerConfiguration` carries
the *stored* values in `subdomainSettings`), writes back whatever `updateFn` makes of them -- sending only the parts it
changes (`onlyChangedSiteSettings`; each unset part of `SaveSubdomainSettings` is kept, the stylesheet and the domain are
never resent, and `keepSharingSettings` leaves the sharing toggles alone) -- and returns the subdomain's `ServerConfiguration` re-fetched
after the save, with the owner's new name, description and tabs in effect. Callers patch it into `model.servers` through
`GotServerConfigSaveResult`, same as a `ConfigureServer` save.
-}
updateSubdomainSettings :
    Model
    -> MaybeAccountServer
    -> (Proto.Rellm.SubdomainSettings -> Proto.Rellm.SubdomainSettings)
    -> Task Grpc.Error ( Maybe Msg, ServerConfiguration )
updateSubdomainSettings accountsPanelModel maybeAccountServer updateFn =
    performWithAccountServer
        accountsPanelModel
        maybeAccountServer
        (\server token ->
            let
                fetchConfiguration : Task Grpc.Error ServerConfiguration
                fetchConfiguration =
                    Grpc.new Rellm.getServerConfiguration {}
                        |> Grpc.setHost (RellmServers.rellmServerUrl server)
                        |> RellmServers.withAccessToken (Just token)
                        |> Grpc.toTask
            in
            fetchConfiguration
                |> Task.andThen
                    (\freshConfig ->
                        let
                            fresh : Proto.Rellm.SubdomainSettings
                            fresh =
                                Maybe.withDefault Proto.Rellm.defaultSubdomainSettings freshConfig.subdomainSettings
                        in
                        Grpc.new Rellm.saveSubdomainSettings
                            { subdomainSettings = Just (onlyChangedSiteSettings fresh (updateFn fresh))
                            , keepSharingSettings = True
                            }
                            |> Grpc.setHost (RellmServers.rellmServerUrl server)
                            |> RellmServers.withAccessToken (Just token)
                            |> Grpc.toTask
                    )
                |> Task.andThen (\_ -> fetchConfiguration)
        )



{-| The `SaveSubdomainSettings` payload for turning `before` into `after`: only the site settings that differ are set,
everything else is left unset, which the server keeps. So a save of one part (a rename, the tabs) can't write back a stale
copy of another edited meanwhile in a second tab, and an edit of one part isn't refused over another (a tab whose post
has since gone private blocking an unrelated rename). A part that became empty is sent as its empty value, which the
server clears (blank text, a logo/colors/tab set that customizes nothing). The stylesheet and the domain are never sent
(a domain's claim is its own flow on the profile page).
-}
onlyChangedSiteSettings : Proto.Rellm.SubdomainSettings -> Proto.Rellm.SubdomainSettings -> Proto.Rellm.SubdomainSettings
onlyChangedSiteSettings before after =
    let
        text : (Proto.Rellm.SubdomainSettings -> Maybe String) -> Maybe String
        text field =
            if field after /= field before then
                Just (Maybe.withDefault "" (field after))

            else
                Nothing

        changed : (Proto.Rellm.SubdomainSettings -> a) -> Bool
        changed field =
            field after /= field before

        empty : Proto.Rellm.SubdomainSettings
        empty =
            Proto.Rellm.defaultSubdomainSettings
    in
    { empty
        | siteName = text .siteName
        , siteShortName = text .siteShortName
        , siteDescription = text .siteDescription
        , sitePrivacyPolicy = text .sitePrivacyPolicy
        , siteMediaPolicy = text .siteMediaPolicy
        , customTabs =
            if changed .customTabs then
                Just (Maybe.withDefault Proto.Rellm.defaultCustomNavigationTabSet after.customTabs)

            else
                Nothing
        , siteLogo =
            if changed .siteLogo then
                Just (Maybe.withDefault Proto.Rellm.defaultServerLogo after.siteLogo)

            else
                Nothing
        , siteColors =
            if changed .siteColors then
                Just (Maybe.withDefault Proto.Rellm.defaultServerColors after.siteColors)

            else
                Nothing
        , disableCountabilibar =
            if changed .disableCountabilibar then
                after.disableCountabilibar

            else
                Nothing
    }


-- CONNECTING


grpcErrorToString : Grpc.Error -> String
grpcErrorToString err =
    case err of
        Grpc.BadUrl url ->
            "Invalid server address: " ++ url

        Grpc.Timeout ->
            "The request to the server timed out."

        Grpc.NetworkError ->
            "Couldn't reach the server. Check the address and your connection."

        Grpc.BadStatus { errMessage } ->
            case errMessage of
                "" ->
                    "The server rejected the request."

                "account_has_purchases" ->
                    "This account has purchases or subscriptions, so it can't be deleted here. Ask the server's admin to delete it."

                -- Facebook's "confirm your identity" checkpoint (`facebook_sync::graph_request`'s
                -- own doc) -- there's nothing Rellm can do server-side, only the Page admin,
                -- via the Facebook app/website.
                "facebook_identity_verification_required" ->
                    "Facebook needs you to verify your identity before this can be posted. Open the Facebook app or facebook.com, confirm the prompt, then try again."

                "facebook_token_expired" ->
                    "This destination's Facebook connection has expired. Reconnect it from your Sync Destinations settings, then try again."

                -- `reset_password`: changing your own password proves it's you first.
                "current_password_required" ->
                    "Enter your current password to change it."

                "incorrect_current_password" ->
                    "That isn't your current password."

                -- A first password also needs a code sent to a verified sign-in contact (`reset_password`).
                "incorrect_code" ->
                    "That code isn't right, or it has expired."

                -- `update_user`: a contact verified during this sign-in can't be switched on for signing in until you sign in again.
                "sign_in_contact_needs_fresh_session" ->
                    "To use this for signing in, sign out and back in first (this number or email was verified during your current sign-in)."

                -- "Sign in from <server>" (`redeem_sign_in_code`).
                "sign_in_code_invalid" ->
                    "That sign-in has expired or was already used. Start it again from the Accounts panel."

                "too_many_attempts" ->
                    "Too many wrong attempts. Wait a while and try again."

                "verification_could_not_be_sent" ->
                    "We couldn't send a confirmation code right now. Try again in a few minutes."

                "no_verified_contact_to_confirm" ->
                    "No verified phone number or email on this account can confirm it's you. (One added or verified during this sign-in doesn't count: sign out and back in first.)"

                "refresh_token_not_found" ->
                    "That session has already ended."

                -- `configure_server`: the Apple Push (APNs) keys (`web_push::apns_config`).
                "apns_team_id_invalid" ->
                    "A team ID is 10 letters or digits."

                "apns_key_id_invalid" ->
                    "A key ID is 10 letters or digits."

                "apns_team_id_required" ->
                    "Enter a team ID (here, or in the shared key) to go with that key."

                "apns_key_id_required" ->
                    "Enter the key's ID to go with its private key."

                "apns_private_key_required" ->
                    "Paste the private key (.p8) too: a key's IDs can only change together with its private key."

                "apns_key_required" ->
                    "Add a key ID and private key (.p8): a team ID alone can't sign pushes."

                "apns_private_key_invalid" ->
                    "That isn't a usable Apple private key. Paste the contents of the .p8 file."

                "failed_to_save_apns" ->
                    "The server couldn't save the Apple Push keys. Try again."

                -- `configure_server`: the Firebase Push (FCM) service account (`web_push::fcm_config`).
                "fcm_service_account_not_json" ->
                    "That isn't a JSON file. Paste the contents of the service account's .json key file."

                "fcm_service_account_invalid" ->
                    "That isn't a Firebase service account key: it needs a type of service_account, a project_id, a client_email and a private_key. (An app's google-services.json won't do.)"

                "fcm_private_key_invalid" ->
                    "The private key in that file can't be used to sign. Generate a new key in the Firebase console."

                "fcm_service_account_too_large" ->
                    "That's too large to be a service account key file."

                "failed_to_save_fcm" ->
                    "The server couldn't save the Firebase Push key. Try again."

                "client_domain_too_long" ->
                    "A frontend or backend host can be at most 253 characters."

                -- `save_subdomain_settings` / `logic::subdomain_site`: the owner's own site.
                "site_name_too_long" ->
                    "The site name can be at most 100 characters."

                "site_short_name_too_long" ->
                    "The short name can be at most 30 characters."

                "site_description_too_long" ->
                    "The description is too long (at most 10,000 characters)."

                "site_privacy_policy_too_long" ->
                    "The privacy policy is too long (at most 20,000 characters)."

                "site_media_policy_too_long" ->
                    "The media policy is too long (at most 20,000 characters)."

                "invalid_site_name" ->
                    "The site name can't contain line breaks or other control characters."

                "invalid_site_short_name" ->
                    "The short name can't contain line breaks or other control characters."

                "too_many_subdomain_tabs" ->
                    "A site can have at most 12 tabs."

                "subdomain_tab_target_not_allowed" ->
                    "A site's tabs can only show Events, Posts, Media, Video, Audio, Images, About or one of your own posts."

                "subdomain_tab_post_not_found" ->
                    "One of the tabs points at a post that doesn't exist."

                "subdomain_tab_post_not_owned" ->
                    "A tab can only show one of your own posts."

                "subdomain_tab_post_not_public" ->
                    "A tab can only show a post that everyone can see. Make that post public first (and approved, if it is moderated)."

                "subdomain_tab_media_not_found" ->
                    "One of the tab icons is an image that doesn't exist."

                "subdomain_tab_media_must_be_global_public" ->
                    "A tab's icon image must be public (visible to everyone), or visitors couldn't load it."

                "subdomain_logo_media_not_found" ->
                    "The site image doesn't exist."

                "subdomain_logo_media_must_be_global_public" ->
                    "The site image must be public (visible to everyone), or visitors couldn't load it."

                "subdomain_logo_media_must_be_image" ->
                    "The site image must be a picture."

                "subdomain_logo_media_must_not_be_svg" ->
                    "The site image can't be an SVG. Use a PNG, JPEG, WebP or GIF."

                "frontend_host_taken" ->
                    "Another site already uses that domain."

                "too_many_verification_checks" ->
                    "The server is busy checking other domains. Try again in a moment."

                "frontend_host_reserved" ->
                    "That domain belongs to this server itself."

                "invalid_frontend_host" ->
                    "That doesn't look like a domain name (for example, mysite.com)."

                -- `upsert_rsvp`'s `EventInfo`/`OccasionRsvpInfo.max_attendees` enforcement.
                "attendee_limit_reached" ->
                    "There aren't enough spots left for that many attendees."

                _ ->
                    errMessage

        Grpc.BadBody _ ->
            "Received an unreadable response from the server."

        Grpc.UnknownGrpcStatus status ->
            "Unknown server error: " ++ status



-- PERSISTENCE
-- Tokens are stored with their expiration (if any), so an access token that's
-- expired (or about to) while the app was closed is refreshed on next use
-- rather than trusted as-is -- see `Shared.MaybeAccountRequest`.
-- Servers are persisted as just their frontendHost + enabled flag: backendHost/
-- port/tls/configuration are all rediscovered by reconnecting each session
-- rather than trusted from a (possibly stale) previous one.


{-| No-ops until `init`'s startup sweep has fully settled (see
`accessTokenRefreshChecked`/`finishStartupUnit`) -- otherwise every
individual reconnect/account-refresh that happens to land before then would
each write (and broadcast to every other open tab) their own sliver of
still-converging state, rather than the one coherent snapshot this waits for.
Anything that changes in the meantime (a user actually doing something in the
brief window before the sweep settles, vs. the sweep's own churn) still shows
up on screen immediately either way -- `model` itself is never gated, only
writing it out -- and gets swept up into that same first `persist` once
`finishStartupUnit` fires it.
-}
persist : Model -> Cmd Msg
persist model =
    if model.accessTokenRefreshChecked then
        Ports.persistAccountsAndServers (encodeState model)

    else
        Cmd.none


{-| Same as `persist`, plus the two other account/server-list ports -- for a mutation that can touch
any of the five lists a `CombinedServerFeedItem`/`CombinedAccountItem` might belong to (a cross-list
reorder swaps `sortOrder` values that can land in any pairing within either combined space) and so
can't tell in general which one(s) actually changed. Simpler and just as correct to always write out
all three ports together (covering all five lists between them) than to track that -- used by both
`GotPreMoveServerFeedItemPositions`/`GotPreMoveAccountItemPositions`, since either one's swap can
touch any of the five.
-}
persistCombinedItemOrder : Model -> Cmd Msg
persistCombinedItemOrder model =
    Cmd.batch
        [ persist model
        , persistBluesky model
        , Ports.persistMastodonAccountsAndServers (encodeMastodonAccountsAndServers model)
        ]


{-| Marks one "unit" of `init`'s startup sweep as finished -- one server
either failing to reconnect at all, or fully reconnecting and having every
one of its accounts' access tokens checked/refreshed (see
`refreshPermissionsForServer`/`GotServerPermissionsRefresh`). Once every unit
from `pendingServerChecks` has finished, flips `accessTokenRefreshChecked`.
Doesn't persist itself -- see `settleStartupUnit`, every call site's actual
entry point, which pairs this with the one `persist` call that actually needs
to happen. No-ops (returns `model` unchanged) once already checked.
-}
finishStartupUnit : Model -> Model
finishStartupUnit model =
    if model.accessTokenRefreshChecked then
        model

    else
        let
            stillPending : Int
            stillPending =
                model.pendingServerChecks - 1
        in
        { model | pendingServerChecks = stillPending, accessTokenRefreshChecked = stillPending <= 0 }


{-| `finishStartupUnit`, then `persist`s -- but only when that'll actually
write anything: either this unit is the one that just finished the _whole_
sweep (flipping `accessTokenRefreshChecked` from `False` to `True`), so
`persist` now finally goes through, capturing every server/account change
accumulated during the sweep in one write (see `persist`'s own doc); or the
sweep was already long done (ordinary steady-state operation -- e.g. a server
added well after startup, via `AccountsAndServersBroadcastReceived` or the Add
Server form), where `persist` behaves exactly as it always has, once per
call. Only skips persisting in between those two: this unit finished, but
others are still pending, so `persist` would just no-op anyway (see
`persist`) -- no need to call it.
-}
settleStartupUnit : Model -> ( Model, Cmd Msg )
settleStartupUnit model =
    let
        newModel : Model
        newModel =
            finishStartupUnit model
    in
    if newModel.accessTokenRefreshChecked then
        ( newModel, persist newModel )

    else
        ( newModel, Cmd.none )


encodeState : Model -> Encode.Value
encodeState model =
    Encode.object
        [ ( "accounts", Encode.list RellmAccounts.encodeRellmAccount model.accounts )
        , ( "servers", Encode.list RellmServers.encodePersistedRellmServer model.servers )
        , ( "pushAccounts", Encode.list Encode.string model.pushEnabledAccounts )
        ]


emptyPersistedState : PersistedState
emptyPersistedState =
    { accounts = [], servers = [], pushAccounts = [] }


{-| Bundles `model.mastodonAccounts`/`model.browsedMastodonInstances` into
`Ports.persistMastodonAccountsAndServers`'s wire format -- see `MastodonAccountsAndServers`'s own
doc.
-}
encodeMastodonAccountsAndServers : Model -> Encode.Value
encodeMastodonAccountsAndServers model =
    Encode.object
        [ ( "accounts", Encode.list MastodonAccounts.encodeMastodonAccount model.mastodonAccounts )
        , ( "browsedInstances", Encode.list MastodonServers.encodeBrowsedMastodonInstance model.browsedMastodonInstances )
        ]


{-| Assigns fresh, sequential `sortOrder` values (see `assignMissingSortOrders`) to every server/
browsed-Mastodon-instance still carrying `missingSortOrderSentinel` -- i.e. essentially every one of
them, the first time a client loads a version of the app that has `sortOrder` at all. Doesn't touch
`blueskyAccounts` -- unlike a server or a browsed instance, a connected Bluesky account belongs to
the _account_ item space now (see `CombinedAccountItem`), migrated separately by
`migrateAccountItemSortOrders`.
-}
migrateServerFeedItemSortOrders :
    List PersistedRellmServer
    -> List BrowsedMastodonInstance
    -> List BlueskyAppView
    -> ( List PersistedRellmServer, List BrowsedMastodonInstance, List BlueskyAppView )
migrateServerFeedItemSortOrders servers instances appViews =
    let
        start : Int
        start =
            SortOrder.nextMigratedSortOrderStart [ List.map .sortOrder servers, List.map .sortOrder instances, List.map .sortOrder appViews ]

        ( afterServers, migratedServers ) =
            SortOrder.assignMissingSortOrders start servers

        ( afterInstances, migratedInstances ) =
            SortOrder.assignMissingSortOrders afterServers instances

        ( _, migratedAppViews ) =
            SortOrder.assignMissingSortOrders afterInstances appViews
    in
    ( migratedServers, migratedInstances, migratedAppViews )


{-| Same idea as `migrateServerFeedItemSortOrders`, one level down (see `CombinedAccountItem`'s own
doc): assigns fresh `sortOrder` values to every Rellm account/connected Mastodon account/connected
Bluesky account still carrying `missingSortOrderSentinel`. `accounts`/`mastodonAccounts` are brand
new fields, so this is essentially every one of them the first time a client loads a version of the
app that has account `sortOrder` at all; `blueskyAccounts`' own `sortOrder` already existed (from
when it briefly meant a position in the _server_ feed space instead -- see `CombinedServerFeedItem`'s
own doc) so real values there are left as-is, reinterpreted in this now-shared account item space,
and only ever backfilled here for the rare pre-`sortOrder` straggler.
-}
migrateAccountItemSortOrders : List RellmAccount -> List MastodonAccount -> List BlueskyAccount -> ( List RellmAccount, List MastodonAccount, List BlueskyAccount )
migrateAccountItemSortOrders accounts mastodonAccounts blueskyAccounts =
    let
        start : Int
        start =
            SortOrder.nextMigratedSortOrderStart [ List.map .sortOrder accounts, List.map .sortOrder mastodonAccounts, List.map .sortOrder blueskyAccounts ]

        ( afterAccounts, migratedAccounts ) =
            SortOrder.assignMissingSortOrders start accounts

        ( afterMastodonAccounts, migratedMastodonAccounts ) =
            SortOrder.assignMissingSortOrders afterAccounts mastodonAccounts

        ( _, migratedBlueskyAccounts ) =
            SortOrder.assignMissingSortOrders afterMastodonAccounts blueskyAccounts
    in
    ( migratedAccounts, migratedMastodonAccounts, migratedBlueskyAccounts )


{-| The `PushManager.subscribe()` result Ports.pushSubscribed's JS side hands back on success --
see `RegisterPushSubscriptionRequest`, which this maps directly onto.
-}
type alias PushSubscriptionKeys =
    { endpoint : String
    , p256dhKey : String
    , authKey : String
    }


{-| Decodes `Ports.pushSubscribed`'s payload: `{ rellmAccountId, ok, endpoint, p256dhKey, authKey }` on
success, or `{ rellmAccountId, ok, error }` (`ok = False`) on failure -- see that port's own doc
comment. `rellmAccountId` comes back either way, so `PushSubscriptionPortReceived` can always tell which
account's `subscribeToPush` call this answers.
-}
pushSubscriptionPortDecoder : Decoder ( String, Result String PushSubscriptionKeys )
pushSubscriptionPortDecoder =
    Decode.field "accountId" Decode.string
        |> Decode.andThen
            (\id ->
                Decode.field "ok" Decode.bool
                    |> Decode.andThen
                        (\ok ->
                            if ok then
                                Decode.map3 PushSubscriptionKeys
                                    (Decode.field "endpoint" Decode.string)
                                    (Decode.field "p256dhKey" Decode.string)
                                    (Decode.field "authKey" Decode.string)
                                    |> Decode.map (\keys -> ( id, Ok keys ))

                            else
                                Decode.field "error" Decode.string
                                    |> Decode.map (\error -> ( id, Err error ))
                        )
            )


{-| `Ports.pushSubscriptionChecked`'s payload when the browser has an active Web Push subscription
-- see that port's own doc comment for why `publicKey` (not an `rellmAccountId`, which the Push API has
no concept of) is what identifies which account it belongs to.
-}
type alias PushSubscriptionCheck =
    { endpoint : String
    , publicKey : String

    -- The subscription's own `p256dh`/`auth` keys (base64url), what `RegisterPushSubscription` takes
    -- -- blank when the browser wouldn't say, in which case it can't be registered again silently.
    , p256dhKey : String
    , authKey : String
    }


{-| Decodes `Ports.pushSubscriptionChecked`'s payload: `null`, or `{ endpoint, publicKey, p256dhKey, authKey }`.
-}
pushSubscriptionCheckDecoder : Decoder (Maybe PushSubscriptionCheck)
pushSubscriptionCheckDecoder =
    Decode.nullable
        (Decode.map4 PushSubscriptionCheck
            (Decode.field "endpoint" Decode.string)
            (Decode.field "publicKey" Decode.string)
            (Decode.oneOf [ Decode.field "p256dhKey" Decode.string, Decode.succeed "" ])
            (Decode.oneOf [ Decode.field "authKey" Decode.string, Decode.succeed "" ])
        )


{-| Decodes `Ports.broadcastPushSubscriptionChange`/`pushSubscriptionChangeReceived`'s payload:
`{ rellmAccountId, endpoint }`, `endpoint` being the account's new endpoint (just enabled) or `null`
(just disabled).
-}
pushSubscriptionChangeDecoder : Decoder ( String, Maybe String )
pushSubscriptionChangeDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "accountId" Decode.string)
        (Decode.field "endpoint" (Decode.nullable Decode.string))


{-| Tells every other open tab on this origin that `id`'s own `pushSubscriptions` entry just
changed -- `Just endpoint` for an Enable, `Nothing` for a Disable -- so they immediately reflect it
instead of only picking it up on their own next reload. See `Ports.broadcastPushSubscriptionChange`'s
own doc comment for why this doesn't also persist anything.
-}
broadcastPushSubscriptionChangeCmd : String -> Maybe String -> Cmd Msg
broadcastPushSubscriptionChangeCmd id endpoint =
    Ports.broadcastPushSubscriptionChange
        (Encode.object
            [ ( "accountId", Encode.string id )
            , ( "endpoint", endpoint |> Maybe.map Encode.string |> Maybe.withDefault Encode.null )
            ]
        )


persistedStateDecoder : Decoder PersistedState
persistedStateDecoder =
    Decode.map3 PersistedState
        (Decode.field "accounts" (Decode.list RellmAccounts.rellmAccountDecoder))
        (Decode.field "servers" (Decode.list RellmServers.persistedRellmServerDecoder))
        (Decode.oneOf [ Decode.field "pushAccounts" (Decode.list Decode.string), Decode.succeed [] ])


resolveAccountServer : Model -> MaybeAccountServer -> Maybe ( Maybe RellmAccount, RellmServer )
resolveAccountServer model ( maybeUserId, host ) =
    RellmServers.rellmServerForHost model.servers host
        |> Maybe.andThen
            (\server ->
                -- A known-but-disconnected server (see `RellmServer.connected`) can't
                -- actually be reached, so treat it the same as `host` not being a
                -- known server at all -- both end up failing with
                -- `Grpc.NetworkError` in `performWithAccountServer`/
                -- `performWithOptionalAccountServer`.
                if server.connected == Nothing then
                    Nothing

                else
                    Just
                        ( maybeUserId
                            |> Maybe.andThen (\userId -> model.accounts |> List.filter (\a -> a.userId == userId && a.server == host) |> List.head)
                        , server
                        )
            )


{-| The token-refresh `Msg` (if any) an RPC reply carries back -- every authenticated request here
resolves to `( Maybe AccountsPanel.Msg, response )`, the first part being the account's new tokens when
the request had to refresh them. A page that decides to *ignore* a reply (say, because the account that
made it is no longer the acting one) must still forward this: a refresh can rotate the account's refresh
token, leaving the old one valid only briefly, so dropping the new one can force a re-login.
-}
tokenRefreshOf : Result x ( Maybe Msg, a ) -> Maybe Msg
tokenRefreshOf result =
    case result of
        Ok ( maybeAccountsPanelMsg, _ ) ->
            maybeAccountsPanelMsg

        Err _ ->
            Nothing


{-| Like `RellmAccounts.performWithRellmAccount`, but takes a `MaybeAccountServer` (resolved
fresh against `model`) instead of a live `RellmAccount`, and requires that it
resolve to one -- fails with `Grpc.NetworkError` if `host` isn't a known
server, or if no matching account is found (both meaning the caller
shouldn't have gotten this far; see e.g. `Shared.MarkdownPanel.resolve`'s
own pre-flight, user-facing gating). `req` gets the resolved `RellmServer` (for
`Grpc.setHost`) and access token string. Returns an already-built `Msg` to
dispatch (via whatever out-msg/`Effect` mechanism the caller already uses
for e.g. `Shared.AccountsPanelMsg`) if a token refresh happened, `Nothing`
otherwise -- callers never see the raw `AccessTokenResponse`.
-}
performWithAccountServer :
    Model
    -> MaybeAccountServer
    -> (RellmServer -> String -> Task Grpc.Error b)
    -> Task Grpc.Error ( Maybe Msg, b )
performWithAccountServer model maybeAccountServer req =
    case resolveAccountServer model maybeAccountServer of
        Just ( Just account, server ) ->
            case RellmServers.connectionOf server of
                -- `resolveAccountServer` only ever resolves to a connected `RellmServer`
                -- (see `RellmServer.connected`), so this is unreachable in practice.
                Nothing ->
                    Task.fail Grpc.NetworkError

                Just connection ->
                    RellmAccounts.performWithRellmAccountNotifying connection account (req server)
                        |> Task.map
                            (\( refreshedAccount, maybeResponse, result ) ->
                                ( Maybe.map (AccessTokenResponseReceived refreshedAccount) maybeResponse, result )
                            )

        _ ->
            Task.fail Grpc.NetworkError


{-| Like `performWithAccountServer`, but the account is optional: with a
`MaybeAccountServer` that resolves to a known account, authenticates
(refreshing first if needed) exactly like `performWithAccountServer`; with
`( Nothing, host )` (or a `userId` that doesn't resolve to an account),
performs `req` anonymously (no authorization header). Fails with
`Grpc.NetworkError` only if `host` itself isn't a known server.
-}
performWithOptionalAccountServer :
    Model
    -> MaybeAccountServer
    -> (RellmServer -> Maybe String -> Task Grpc.Error b)
    -> Task Grpc.Error ( Maybe Msg, b )
performWithOptionalAccountServer model maybeAccountServer req =
    case resolveAccountServer model maybeAccountServer of
        Just ( Just account, server ) ->
            case RellmServers.connectionOf server of
                -- `resolveAccountServer` only ever resolves to a connected `RellmServer`
                -- (see `RellmServer.connected`), so this is unreachable in practice.
                Nothing ->
                    Task.fail Grpc.NetworkError

                Just connection ->
                    RellmAccounts.performWithRellmAccountNotifying connection account (Just >> req server)
                        |> Task.map
                            (\( refreshedAccount, maybeResponse, result ) ->
                                ( Maybe.map (AccessTokenResponseReceived refreshedAccount) maybeResponse, result )
                            )

        Just ( Nothing, server ) ->
            req server Nothing |> Task.map (Tuple.pair Nothing)

        Nothing ->
            Task.fail Grpc.NetworkError
