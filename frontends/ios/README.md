# Rellm for iOS and macOS

[![iOS](https://github.com/JonLatane/rellm/actions/workflows/ios.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/ios.yml) [![iOS App Store screenshots](https://github.com/JonLatane/rellm/actions/workflows/ios-store-screenshots.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/ios-store-screenshots.yml)

A **fully native** iOS and macOS app for a Rellm server -- no web views -- with a **Liquid Glass** navigation bar, and
**white-labelable**: one codebase builds the Rellm app, or an app for any single Rellm server under that server's own
name and icon. Its pages parallel the web app's (the Elm SPA in `frontends/elm-spa`).

* **Pages are SwiftUI**: Home (pinned posts that collapse, an Events strip in Row or a shortened Calendar, "maximize" buttons
  to the Events/Posts tabs), Posts, Events (List, Grid and Calendar views), Media, Video, Audio (a mini player and a
  full player with lock-screen controls, playing in the background), Market (products and your subscriptions, bought with the
  App Store), People, About, profiles, **My Media** (upload, edit details, delete) and the Accounts panel, with the
  server's colors run through the web app's contrast rules ([Theme](#theme)).
* **The server's federation is imported at launch.** The other Rellm servers, Mastodon instances and Bluesky feed in the
  server configuration are added once (one you remove stays removed; each can be switched off in the panel).
* **The Accounts panel is a card** above the Accounts button (bottom right), swiped down or right to close. As in the web
  app it has a horizontally scrolling strip of square-ish **server chips** on top -- each in its server's primary color
  with its logo and name, a switch, a link and a remove button in its navigation color; reorder with the arrows or by
  dragging one onto another (the app's own server stays first) -- then the **account rows** in their servers' colors
  (also reorderable; a Rellm account opens to media storage, subscriptions and AI models), then the "Add Account/Server"
  form (Rellm / Mastodon / Bluesky tabs; Rellm: Server first, "Add Server" for one the app doesn't know, then, for the
  app's own server, Username, Password, Log In / Create Account, and for any other "Sign in from <server>…"). Servers you aren't signed in to aren't labelled.
* **One feed from several networks.** Posts come from every Rellm server you've added, and from the Mastodon and Bluesky
  accounts you've connected, merged into one list (Recent / Popular / Following) with the **Countabilibar** over it: a
  chip per source (and person) with its post count and a checkbox to hide it. The chips scroll to the window's edges, under
  the sidebar and the Duo's control strip.
* **The brand is read from the server at launch.** The app doesn't need rebuilding when a server's name, logo, colors
  or navigation change.
* **One app, iPhone, iPad and Mac.** The Mac version is the same target built as Mac Catalyst
  ([below](#macos)), under the same bundle ID, so it's one app (and one purchase) in App Store Connect.

CI builds with Xcode 27 (the iOS and macOS 27 SDKs). Liquid Glass needs at least Xcode 26 (the iOS 26 SDK); the deployment
target is still iOS 17 (macOS 14 for the Mac), so the app runs on older systems than it is built with.

## What comes from where

| | Source | Changes need |
|---|---|---|
| Name in the UI, logo (light/dark), primary + navigation colors, tabs (titles, emoji/uploaded icons, targets) | the server: `GetServerConfiguration` (`ServerInfo`, `ServerColors`, `CustomNavigationTabSet`) | nothing -- next launch (or return to the app after 15 min) |
| Posts, events, people | the Rellm servers you use (gRPC-Web, `Sources/RellmCore/Feed`), plus your Mastodon/Bluesky accounts | nothing |
| Name under the home-screen icon, app icon, bundle ID, the server's host, version | `Brands/<brand>/` | a new build (iOS requires these at build time) |
| The static launch screen (before the app can run code) | the brand's launch image (`LaunchImage.png`: the rounded icon) on a neutral background | a new build |

**Startup** (`AppModel`): paint at once from what the server said last time (cached on disk), falling back to the
brand's bundled logo and Rellm's default colors -> fetch the server's configuration in the background (`GET
/backend_host`, then gRPC-Web `GetServerConfiguration`, anonymously, over plain `URLSession`) -> apply it live and cache
it. On the very first launch the splash waits up to 4 seconds for the server so even the first screen is branded. The
account book is read from the Keychain before the first page appears.

## Theme

`Sources/RellmCore/ServerTheme.swift` is a port of the web app's `ColorMeta`/`UI.ServerTheme`: from the server's primary and
navigation colors it derives the text color that contrasts with each, a link/accent color that is readable on the page in
light and dark, and a wash for cards -- with the same rounding and search steps, so the app and the web app agree.
`AppTheme` (app side) turns those into `Color`s: the navigation bar is the primary color with its contrasting text; links,
buttons and selection use the accent. `BrandPalette` (splash, tab-bar tint) predates it and stays for the splash.

## Navigation

`NativeNavigationBar`: a floating Liquid Glass bar at the bottom: Home (the server's logo), then the server's tabs -- by
default Events, Posts, People, About -- with its titles and emoji or uploaded icons, in a strip that scrolls sideways when
there are more tabs than fit; and, fixed beside it, a **Login/Accounts** button (it reads "Accounts" once any account is
connected) that opens the Accounts panel. The bar sits close to the bottom edge (`NavBarMetrics.bottomPadding`, following
the screen's corner as the system's tab bar does). Pages are created when their tab is first shown and then kept, so
switching tabs never loses your place; switching slides them left or right.

On an **iPhone Duo** -- closed, or open in landscape -- the tabs and the Login/Accounts button are a column in the strip the system keeps at the screen's side edge (`NativeSideNavigationBar`, chosen by the side safe-area inset): at the right in portrait, and at the right or the left in landscape depending on which way the phone is turned, with the Accounts card opening on the same side. Where the column sits is `NavBarMetrics.sideStripRoom`: held upright it is below the system's clock, battery and any Live Activities (room is left for two, or -- with "Detect Live Activities" on -- off by default, in the admin-only Debug tab of the Accounts panel -- as much as the status bar's frame and the system's reserved regions report, which is a guess that it grows with them; its "Live Activity Guides" switch, on by default, draws lines across the page to verify it); a page pushed over a tab gets a round **back button at the top of the strip** (the tabs slide down for it; it goes back through every level pushed, and the pushed page's bar shows the tab's icon at its left instead of a chevron), and the strip's Accounts button is only the avatars, its bubble showing just while pressed, hovered or open; on its side the *closed* screen hides the status bar but has its camera hole at one end of the strip (the bottom end with the strip at the right, the top end with it at the left), so the column stops short of that end and has the rest; the *open* display always draws its status at the top of the strip, so there the column starts below it (and below two Live Activities). The tabs sit at the top of that room and the Accounts button at the bottom. Settings -> iPhone Duo -> "Control Strip Navigation Style" (that section shows only on a Duo) is "Icon Only" by default -- no titles, and the tabs, the browser's, Messages' and Starred's buttons and Accounts are all 48 pt wide and lined up with the back button, Accounts growing only for more avatars than fit -- or "Text and Icon", the wider column with each tab's title. It never gets the sidebar by default; the open Duo in portrait keeps the bottom bar. In split screen on the open display each half has the strip on its outer edge (the left app's on its left, the right app's on its right; the half away from the system's strip makes the room itself, as wide as the strip was last seen, or 84 pt before that; the app knows it is on a Duo by a side inset it has seen or by an open screen 600-700 pt on its short side, never on a Mac), and Settings -> iPhone Duo -> "Open Non-Split Navigation Tabs" can switch the whole open display to the sidebar instead (it applies at once).

In a **wide window** (700 pt or more: a Mac window, an iPad, a phone on its side; `NavBarMetrics.sidebarMinWidth`) the
bar becomes a floating glass **sidebar** on the left (`NativeSidebar`): the tabs from the top (⌘1...⌘9), the
Login/Accounts button at the bottom (the browser's above it while that is on), and a round glass button at the left end
of every top bar, centered over the folded sidebar (⌃⌘S), folds it to just the icons, as a sideways swipe on the sidebar does, following the finger (`SidebarState.drag`) -- the sidebar is always there; the choice is remembered. On the open
Duo held upright and filling the screen -- with its usual bottom bar or "Sidebar Navigation" -- the system's strip is along
the top, so the top bar's row sits in it, short of
`NavBarMetrics.topStripStatusWidth` at its right end for the system's clock and battery (an estimate; not yet seen on a
device). Folding or opening the sidebar never moves a top bar: the sidebar starts below the bars' row, and only what
is under the row (the page, the Countabilibar, the browser's address field) makes room for it. The Accounts card
then opens at the bottom left, beside the button, and the mini player sits along the bottom of the page.

What each of the server's tabs shows:

| Tab | Page |
|---|---|
| Home | the server's name and description, its pinned posts (collapsible), an Events strip (Row or a short Calendar) and the Posts feed -- or whatever the server makes Home -- with "maximize" buttons to the Events and Posts tabs |
| Posts | the merged feed + Countabilibar |
| Events | List, Grid and Calendar views + Countabilibar |
| People | searchable list of a server's users; tapping one opens the profile |
| About | the server's description (Markdown) |
| a pinned post | that post |
| a profile | that user's profile |
| Media, Video, Audio, Images | the server's media (every enabled server, searchable), with the videos and pictures in Mastodon and Bluesky posts and the audio in Mastodon ones (`FederatedMedia`) and a Countabilibar; a video's card is the shape of the video, as far as the page has room (`VideoShape`); audio and video share one queue (reorder, remove, Play Next, Add to Queue) in a mini and a full player, a video plays in its card and grows to full screen, images in a gallery; signed in, a My Media section uploads (with a progress bar by bytes across the batch), renames and deletes |
| Market | products and the reader's subscriptions; buying goes through the App Store (StoreKit 2; see [Market purchases](#market-purchases)); hosting is set up on the web; admins add, edit and delist products and see how each stands in the App Store |
| anything else (Elm has no group pages either) | says so and offers "Open in browser" (Safari, never an in-app web view) |

Beyond the tabs, the **top bar** -- the server's primary color as seamless Liquid Glass, from the top of the screen
(under the status bar and camera island) down past the buttons, fading into the page (`TopBarBackdrop`) -- shows the
server's short name and, in the primary color's contrasting text color, **Messages** (envelope, with four counts in its
corners: unread messages, tags to approve, unread notes on your subscriptions and, for admins, on any subscription),
**Starred** (star, with how many you've starred) and a **+** menu (new post, event or message). Messages and Starred drop
down from their buttons as **popovers** over the app (`TopPanelCard`), each with a button that opens the same thing as a
full page: a screen of its own after the tabs, with a button beside Accounts only while it is shown. **Starred** lists
posts, events and media together, by when they were marked: what is starred on this device, every account's stars, and
**Saved**, what the accounts have saved (Mastodon bookmarks and Bluesky saved posts included). The Messages page has Messages, Tags and -- when you have subscriptions / are an admin with orders --
**Subscriptions** and **Fulfillment** tabs (a subscription's chat with the host admins; admins add notes and move hosting
orders along, as on the web). The reply box stays above the bottom bar, the mini player and the keyboard. Markdown renders
HTML tables, GFM pipe tables and inline `<a>`/`<b>`/`<i>`/`<code>`/`<br>`/`<img>` like the web app. Tapping a post or event opens its page (replies, edit/delete, moderation,
tags, star, save, who starred it, RSVP and occasions); a profile for a Rellm user shows follow state, counts (followers, following, friends,
follow requests), contacts, "Message" and, for yourself, **Edit Profile** (picture, name, username, bio, visibility,
email/phone with verification and sign-in switches, password, signed-in devices, delete account). On the About tab an
admin gets **Server Settings**: About, Theme (colors, logo, navigation tabs and home page), Features (People, Groups,
Posts, Events, Media), Search, Permissions, Sign-in and contact (with the SMS/email provider keys), Market (with Stripe and the App Store),
Federation, CDN and Cluster -- everything the web app's Server Information page edits except the custom CSS.

**Known limitation:** accounts signed in to the *old* (web-view) app live in that web view's storage, which a native
app can't read, so after updating you sign in to each account again (the Accounts panel opens on first launch for that).

Private media: models hold plain media URLs; the signed-in account's access token is added only when an image is drawn
(`MediaAuthorizer`, kept fresh by the session), so it never outlives itself in a stored model or leaks into a link
that is opened in Safari (a private image opened there asks you to sign in).

`@mentions` (Rellm `@user@host`, Mastodon, Bluesky) and tapped names push the person's profile onto the tab's own stack
(`ProfileRef` <-> a `rellm-profile:` URL that the tab's `openURL` handler recognizes); every other link opens in the
browser. Link schemes are checked when content is parsed: only `http`, `https` and `mailto` ever become links.

## Accounts

`AccountService` (an actor in `RellmCore`; the app's `NativeSession`/`AccountsModel` wrap it) keeps the **account book**
in the Keychain (`KeychainSecretStore`: after-first-unlock, this-device-only):

* **Rellm**: username + password sign-in (and sign-up) per server, any number of servers (the app's own first). The refresh
  token is stored; short-lived access tokens are minted from it, refreshed a minute before they expire, once per account at a
  time. A server returning a renewed refresh token has it stored; only `AccessToken` failing `not_authorized` marks the
  account as needing a password -- network errors never sign you out. Signing out also deletes the session on the server.
* **Mastodon**: OAuth with PKCE through `ASWebAuthenticationSession` (the app registers itself on the instance, callback
  `<bundle id>:/oauth/mastodon`). The app never sees the password. A refresh token, when the instance gives one, is used when a
  call is rejected; otherwise the account asks to be connected again.
* **Bluesky**: handle + **App Password** (never the account password). The handle's PDS is resolved from its DID document and
  must be HTTPS and a public hostname before any credential is sent to it; `refreshSession` rotates the refresh token.

Each account can be switched off without signing out; an account that needs attention says so in the panel.

## Content

Everything is turned into one model before it reaches a view (`RichBlock`/`RichInline`, `FeedPost`, `FeedEvent`): Rellm's
Markdown (`MarkdownParser`, `gfm` + `breaks` like the web app), Mastodon's sanitized HTML (`HTMLContentParser`) and Bluesky's
text with facets (byte ranges in UTF-8). Mastodon **custom emoji** are drawn inline in text (names, content warnings, bios);
**user tags** on Rellm posts show as chips (pending ones dimmed; rejected ones hidden); content warnings and sensitive media
hide behind a button; boosts, quoted posts, link cards and media are shown. Links and image URLs from other servers are
only ever fetched over HTTPS, and a Rellm access token goes only to its own server's media URLs.

**Feeds** (`FeedPager`, `FeedLoader`): each source is paged separately (Rellm pages of 200, Mastodon `max_id`/offset, Bluesky
cursor). The merged list only shows posts that no source still holding more pages could precede (the web app's
`PostsPage.Paging` "frontier"), so the list never reorders under your thumb; it grows by 25 as you scroll. Hiding a person
on a Rellm server sends their ID as `excluded_author_user_ids` and refetches. Pull to refresh starts over.

**Events** (`EventCalendar`): the month grid (whole weeks), multi-day events on every day they cover in *your* time zone, and
an agenda; the zone is shown when an event's own differs.

## Layout

```
Package.swift           SwiftPM package for the Foundation-only core, so it builds/tests anywhere (swift test)
Sources/RellmCore/      protobuf + gRPC-Web, accounts, Mastodon/Bluesky clients, content parsers, feed/calendar models,
                        branding, color math (no UIKit/SwiftUI). Protos/ is generated (scripts/generate-protos.sh).
Sources/RellmApp/       the SwiftUI app: splash, glass navigation bar, Native/ (pages, Accounts panel, Keychain store)
Tests/RellmCoreTests/   unit tests (incl. a ServerConfiguration encoded by real protoc from protos/)
Brands/<brand>/         one white-label: brand.xcconfig, AppIcon.png; optional Logo.png, LaunchImage.png, AppIconMac.png
Resources/              the entitlements: the iOS build's (Associated Domains for universal links, and `aps-environment` for push) and the Mac version's (App Sandbox, with the same two keys)
project.yml             XcodeGen spec; the .xcodeproj is generated, never committed
scripts/generate.sh     validates a brand, writes Generated/ (assets, xcconfig) and runs XcodeGen
scripts/generate-protos.sh   regenerates Sources/RellmCore/Protos from ../../protos (needs protoc at protos/PROTOC_VERSION)
```

`Sources/RellmCore` is compiled into the app target directly, so app code doesn't `import RellmCore`; `Package.swift`
exists for tests. Both depend on SwiftProtobuf (pinned to the version that generated `Protos/`). The app also uses
[SwiftDraw](https://github.com/swhitty/SwiftDraw) to draw the SVG images in posts. After editing anything under
`protos/`, run `scripts/generate-protos.sh` and commit the result. In a Claude cloud session: `export PATH=/opt/swift/usr/bin:$PATH` first (see `.claude/skills/ios-swift-protos`).



## Build and run

```sh
brew install xcodegen
cd frontends/ios
scripts/generate.sh            # or: scripts/generate.sh <brand>
open Rellm.xcodeproj           # pick a simulator, Run
```

To point a debug build at another server (a local one, say) without editing a brand, add an environment variable
`RELLM_SERVER_HOST` (e.g. `localhost:8443`) to the Run scheme; it is honored in Debug builds only. The app only speaks
HTTPS (App Transport Security is on).

To sign locally, set `DEVELOPMENT_TEAM` in your brand's `brand.xcconfig` (or in Xcode's Signing settings).

## macOS

The Mac version is **Mac Catalyst**: the same SwiftUI app, built for macOS by choosing *My Mac (Mac
Catalyst)* as the run destination (or `-destination 'generic/platform=macOS,variant=Mac Catalyst'`). There is no
separate Mac code to maintain -- the tab bar, branding, accounts and pages all work as on the iPad -- and the Mac gets
Liquid Glass on macOS 26 and later and the regular look on macOS 14-15.

* **One App Store Connect app.** The Mac build keeps the iOS bundle ID (`DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER =
  NO`), so in App Store Connect you add the **macOS** platform to the same app record (*the app -> add macOS*): iOS and
  macOS builds then share one listing, and a purchase covers both. CI uploads both from `main` (below).
* **Its own file name.** The bundle is named after the brand (`PRODUCT_NAME` = `BRAND_APP_NAME`: `Bull City Social.app`).
  Every app on a Mac lands in `/Applications`, so brands with one file name replace each other; `generate.sh` refuses a
  name another brand has. Builds from before this were all `Rellm.app`: a Mac that has one should have every copy
  deleted before installing the brands again from TestFlight.
* **Sandboxed.** The Mac app runs in the App Sandbox with only what it needs (`Resources/Rellm.macOS.entitlements`:
  outgoing network connections); it is signed with the hardened runtime. Add a capability there when a feature needs one
  (posting with photos will want the camera and photo-library entitlements back).
* **Icons.** macOS draws app icons as they are, with a margin and rounded corners, so the Mac icons come from
  `AppIconMac.png` (`docs/branding`'s `icon-macos.png`), not the iOS icon. A Mac app has no launch screen.
* **Window.** It never gets narrower than 420 pt; a wider window simply gives the pages more room.

Catalyst reuses UIKit; if the Mac version ever needs to differ a lot (menu bar commands, multiple windows), a native
macOS target sharing `Sources/RellmCore` would be the next step.

Tests (no Xcode needed -- Linux works too; `swift:6.2` in Docker is enough):

```sh
cd frontends/ios && swift test
```

## White-labeling

Brands in the repo: `Brands/rellm` (Rellm, `rellm.org`), `Brands/bullcity` (Bull City Social, `bullcity.social`),
`Brands/oakcity` (Oak City Social, `oakcity.social`) and `Brands/jonline` (Jonline, `jonline.io`, bundle ID
`org.rellm.jonline`). The other bundle IDs under `org.rellm.*` are placeholders -- change each to the identifier of the
app record you create in App Store Connect.

Their artwork has one source, [`docs/branding`](../../docs/branding/README.md): each brand's `AppIcon.png`,
`LaunchImage.png` and `AppIconMac.png` (and Rellm's `Logo.png`) are symlinks to PNGs rendered there from an SVG. To
change a brand's icon, edit its SVG and run `make -C docs/branding`; nothing in `frontends/ios` changes. Bull City,
Oak City and Jonline have no `Logo.png`, so their icon is their logo too (the splash rounds its corners).

| File | What | Default |
|---|---|---|
| `AppIcon.png` | 1024 px, **opaque**, square corners: the iOS app icon | required |
| `Logo.png` | square, 512 px or more, transparent is fine: the logo until the server's own is downloaded | `AppIcon.png` |
| `LaunchImage.png` | square, 512 px or more: the picture on the static launch screen (rounded, like the icon) | `Logo.png` |
| `AppIconMac.png` | 1024 px with transparency: the Mac icon, drawn the way macOS draws icons (rounded, with a margin) | `AppIcon.png`, scaled |

1. Copy `Brands/rellm` to `Brands/<yourbrand>` (lower-case letters, digits, `-`, `_`).
2. Edit `brand.xcconfig`: `BRAND_APP_NAME`, `BRAND_BUNDLE_ID`, `BRAND_SERVER_HOST` (e.g. `jon.bullcity.social`),
   `MARKETING_VERSION`. One setting per line, no trailing comments.
3. Replace `AppIcon.png`, and the optional images above that should differ from it (delete the ones that shouldn't
   exist). Each can be a file or a symlink (to `docs/branding`, say).
4. `scripts/generate.sh <yourbrand>` -- it checks all of the above and says what's wrong.
5. In App Store Connect, create an app record with that bundle ID (an upload can't create one), and add the macOS
   platform to it for the Mac version.

CI discovers brands from `Brands/*/`: a new directory is built on every PR and uploaded to TestFlight from `main`,
with no workflow changes.

Everything else about the app's look is the *server's* to decide; there is nothing more to configure per brand. Note
the server's logo must be visible to signed-out visitors (public), and a raster (or SVG that the server converts to
raster) -- the app asks for the server's `large` converted size and shows the bundled logo if it can't draw what it gets.

## CI and TestFlight

`.github/workflows/ios.yml` (only runs when `frontends/ios/**` or `docs/branding/**` changes):

* **Test core (Linux)** -- `swift test` in a `swift:6.2` container.
* **UI tests** -- opens the app in an iPhone simulator and goes through its tabs, the Accounts panel, Messages, Starred and the
  composer (`UITests/`, scheme `RellmUITests`). `SmokeTests` run on the made-up accounts and the Rellm brand's live server, so they
  check the app's own controls, never what the server has to show. `CannedUITests` go through the rest of the screens on a made-up
  world served inside the app (`-RellmCannedServer 1`, `RellmCore/CannedServer.swift`, Debug builds only): nothing leaves the
  device, so they can read fixed content and write freely. A new screen gets its data there. TestFlight uploads don't wait for it. On a Mac:
  `scripts/generate.sh && xcodebuild test -project Rellm.xcodeproj -scheme RellmUITests -destination 'platform=iOS Simulator,name=<an iPhone>'`.
* **Build `<brand>`** (the `xcode-27` runner image: macOS 27, Xcode 27) -- generates the project, runs the tests, builds unsigned for the iOS
  Simulator and for the Mac (Catalyst). Needs no secrets; runs on PRs.
* **TestFlight `<brand>`** -- on pushes to `main` and manual runs (`Actions -> iOS -> Run workflow`, optionally one
  brand): archives for iOS and for the Mac, signs automatically, uploads both to TestFlight. **Skips itself with a
  notice until the secrets exist.** The Mac upload needs the macOS platform on the App Store Connect app (above); until
  it's there that step reports a warning (the iOS upload is unaffected).
  Every archive and upload runs through `.github/workflows/scripts/xcodebuild_retry.sh`: up to three attempts, a minute
  and then two apart, when Apple's signing or upload service times out or answers 5xx (a timeout can read as "No
  profiles for ... were found"). Other failures stop at once.

Every brand has **its own secrets**, in its own GitHub environment named `ios-<brand>` -- `ios-rellm`, `ios-bullcity`,
`ios-oakcity`, `ios-jonline`, ... (*Settings -> Environments -> New environment*; the job creates the environment if it doesn't exist,
but it will be empty). Each holds the same four secrets, so each brand can use its own Apple team and App Store Connect
key, and a brand's job can't read another's:

| Secret | Value |
|---|---|
| `IOS_APPLE_TEAM_ID` | Apple Developer Team ID |
| `IOS_ASC_KEY_ID` | App Store Connect API key ID |
| `IOS_ASC_ISSUER_ID` | App Store Connect API issuer ID |
| `IOS_ASC_API_KEY` | the key's `.p8` file, as text or base64. Create it under *App Store Connect -> Users and Access -> Integrations* with the least privilege that works: the **App Manager** role, with *Access to Cloud Managed Distribution Certificates* enabled. Xcode then creates and manages the distribution certificate and provisioning profiles itself, so there's no certificate to export or renew. Use **Admin** only if the archive step reports it can't create a certificate -- an Admin key can also manage the team and delete apps, so a leak costs far more |

Two more secrets are **optional but strongly recommended** (without them the archive works until Apple's certificate
limit is reached, then every run fails with *"Choose a certificate to revoke. Your account has reached the maximum
number of certificates"*, see [Signing certificate](#signing-certificate)):

| Secret | Value |
|---|---|
| `IOS_DEVELOPMENT_CERT_P12` | one **Apple Development** certificate with its private key, exported as a `.p12` and base64-encoded |
| `IOS_DEVELOPMENT_CERT_PASSWORD` | the password you gave the `.p12` when exporting it |

Add them **only** to the environments. A repository- or organization-level secret with one of these names would be
inherited by every brand's environment as a fallback, silently sending a brand with no secrets of its own to someone
else's account. A brand whose environment lacks any of the four skips its upload with a notice. (An environment can
also require reviewers before its job runs, if a brand should need sign-off per upload. The workflow deliberately
doesn't look secrets up dynamically by name: that exposes every secret to the runner.)

The build number is the workflow run number (`CURRENT_PROJECT_VERSION`), the version is `MARKETING_VERSION`. If an app
already has higher build numbers in App Store Connect, bump `MARKETING_VERSION` or the upload is rejected. The Mac
build is signed with the same cloud-managed distribution certificate (Xcode makes the Mac profile itself).

### Signing certificate

Archiving signs with an *Apple Development* certificate (the distribution one is cloud-managed by Apple and only used
when exporting). A CI runner starts empty, so with just the API key Xcode would create a **new** development
certificate on every run; Apple caps those per team, and once the cap is reached the archive step fails. The workflow
therefore imports one stable certificate from `IOS_DEVELOPMENT_CERT_P12` into a throwaway keychain (deleted at the end
of the job), and Xcode reuses it for every run.

Before adding any signing secret (this one or the API key), **restrict each `ios-<brand>` environment to `main`**:
*Settings -> Environments -> `ios-<brand>` -> Deployment branches and tags -> Selected branches and tags -> `main`*.
Otherwise anyone who can push a branch and run the workflow from it (`workflow_dispatch` accepts any ref, and a branch
can change its own copy of the workflow) could print the secrets. Turn on *Required reviewers* there as well if you
want a sign-off before each upload.

To set it up, per Apple team (brands that share a team can use the same `.p12`, but each environment needs its own copy
of the secrets):

1. Revoke the certificates earlier runs piled up: *developer.apple.com -> Certificates, Identifiers & Profiles ->
   Certificates*, and revoke the old *Apple Development: Created via API* ones (and any you don't use).
2. On a Mac signed in to the team: *Xcode -> Settings -> Accounts -> (the team) -> Manage Certificates -> + -> Apple
   Development*.
3. *Keychain Access -> login -> My Certificates*: right-click that *Apple Development: ...* certificate (expanded, with
   its private key) -> *Export...* -> `.p12`, with a password.
4. `base64 -i Certificates.p12 | pbcopy` and paste as `IOS_DEVELOPMENT_CERT_P12`; the password is
   `IOS_DEVELOPMENT_CERT_PASSWORD`.

A development certificate lasts a year: when it expires the step fails ("no valid 'Apple Development' identity for
team ..."); repeat 2-4 (revoke the expired one first). It only signs the archive: it can't distribute the app.

## App Store screenshots

The App Store listing images are made by CI on demand, from a workflow you run by hand -- never on a push or a pull
request, since it takes ~10 minutes a brand on a macOS runner and reads each brand's live server. For each brand it opens
the app on an iPhone, an iPad and an iPhone Duo simulator and as a Mac window, on each screen in `Store/store.default.json`, and
renders the captures into listing images (a splash image, then one per screen, each under its headline and description
in a device frame) at every size App Store Connect asks for.

**To generate them**

1. On GitHub open **Actions** -> **iOS App Store screenshots** (`.github/workflows/ios-store-screenshots.yml`; it is
   listed only once the workflow is on `main`, and "Run workflow" needs write access to the repository).
2. Click **Run workflow**, pick the branch (normally `main`; use another branch to try changed text, colors or app UI
   before merging), and optionally type one brand's directory name from `Brands/` (`rellm`, `bullcity`, ...) in
   **brand** -- empty runs every brand. Click the green **Run workflow** button.
   With the GitHub CLI: `gh workflow run ios-store-screenshots.yml --ref main` (add `-f brand=bullcity` for one brand).
3. Wait ~10-15 minutes. Each brand has a **Capture** job (macOS) and, after it, a **Listing images** job. A brand's
   failure doesn't stop the others.
4. Open the run's page and find **Artifacts** at the bottom:
   - `app-store-screenshots-<brand>` -- the finished listing images, one folder per App Store Connect device section,
     named for it and the size (`iphone-dynamic-island-large-1320x2868`, `iphone-dynamic-island-medium-1206x2622`,
     `iphone-duo-<w>x<h>`, `ipad-13-2064x2752`, `mac-2880x1800`, plus `header-and-search-result/` with the app's header and search-result images, which aren't per device); the file names sort in display order.
   - `store-raw-<brand>` -- the unframed captures (`iphone/`, `ipad/`, `duo/`, `mac/`), for re-rendering or swapping an image.
5. Look at the images before using them: they show whatever the brand's server shows when the job runs, which can
   include real people's names and posts, and the Mac images come from a best-effort step (if a brand has no `mac-*`
   folder, read the Capture job's "Screenshots (Mac window)" log).
6. Upload them to the listing in App Store Connect by hand; nothing here talks to App Store Connect.

Artifacts are kept for the repository's retention period (90 days by default), so download what you need.

To change what the images say or show -- headlines, descriptions, a brand's color, which screens -- edit
`Store/store.default.json` or `Brands/<brand>/store.json` and run the workflow again on that branch. How it works, the
config format and how to try the scripts on a Mac: [`Store/README.md`](Store/README.md).

## Not (yet) supported

The native app reads and browses; it does **not yet**:

* Edit the server's **custom CSS** (web only, by design), or the other web-only admin tools: sync sources/destinations, AI
  providers, subdomain settings, "Generate Media", admin editing of
  *another* user's account.
* Hosting products on the Market are bought on the web; products without an App Store product ID aren't sold in the app.
* Sign in to Rellm with an SMS/email code (password only) or handle two-factor challenges.
* Receive push notifications. The inbox (Messages, tags) refreshes by polling every 30 s while the app is open instead of
  holding a `StreamInbox` stream.
* Mac-specific polish: a menu bar with real commands, multiple windows, keyboard shortcuts for the tabs.
* The server's "tab style" (icon-only / text-only / ...) -- the native tab bar always shows icon and title.
* Per-subdomain Rellm sites need no special handling: set `BRAND_SERVER_HOST` to the subdomain's host.

## Market purchases

Products are bought with the App Store (StoreKit 2) -- the app never sends anyone to a web checkout to buy.

* Each product has an **App Store product ID** and costs **18% more than on the web**, to cover Apple's 15% fee
  (`apple_amount`). With an App Store Connect API key on the server (`rellm deploy app_store_connect_key`, or the Market tab
  in Server Settings), an admin sets it all up, on the web or in the app: **Connect to App Store Connect** (bundle ID, server notifications),
  **Create In App Store** (the in-app purchase, its group, name, countries and prices) and **Set App Store Price** after a
  price change; see `deploys/README.md`. The Market page shows an admin each product's App Store state and price
  (`GetAppleProductStatuses`). Without a key it is done by hand in App Store Connect. What Apple actually
  charged is what the server records.
* Buying: the server prepares the purchase (`MakeMarketPurchase` with `payment_provider = APPLE` answers with the App Store
  product and a random token), the app buys it with that token as `appAccountToken`, then gives the signed transaction
  to the server (`RedeemAppleTransaction`). The server checks it against Apple's root certificate itself.
* One app serves every Rellm server, so `ApplePurchaseLedger` remembers on the device which server and account each token
  came from. Renewals, Ask-to-Buy approvals and purchases interrupted by a relaunch arrive in `Transaction.updates` /
  `Transaction.unfinished` and are given to the same server (a transaction nobody remembers is never sent anywhere: the signed receipt names the buyer's Apple account, so only the server that started the purchase gets it).
  A transaction is only `finish()`ed once a server has taken it.
* App Store subscriptions are billed and cancelled by Apple: the server refuses to cancel them (`manage_in_app_store`), and
  the app links to the App Store's subscription settings instead. Server admins set the App Store Server Notifications V2
  URL of the app to `https://<server>/webhooks/apple`, which keeps renewals, expiry and refunds current without the app. **Without that URL the server never
  hears that someone turned renewal off** (StoreKit doesn't report it to the app as a transaction), and only ends the
  subscription 30 days after its paid period.
* Give every subscription product a **subscription group of its own**: Apple lets one Apple Account hold one subscription per
  group, so a second product of the same group replaces the first. One Apple Account can also buy for several Rellm accounts,
  but not hold the same subscription twice: the App Store answers with the one it has.

## Universal links and saved passwords

A link to the brand's server -- `https://<BRAND_SERVER_HOST>/post/<id>`, `/event/<id>`, `/messages`, the home page or one of the app's
top-level pages (`/events`, `/posts`, `/people`, `/about`, `/market`, `/media`, `/video`, `/videos`, `/audio`, `/images`) -- opens in the app
instead of Safari, and the sign-in form is offered the logins saved for the server's host (iCloud Keychain, 1Password, ...). Both come from
the same pair of halves, and **both are needed, for every brand**:

* **The app** has the Associated Domains entitlement `applinks:$(BRAND_ASSOCIATED_DOMAIN)` (the server host without a port, which `generate.sh`
  derives: Apple associates a domain, never a host:port) *and* a `webcredentials:` entry for **every brand's host** (`docs/branding/brands.txt`;
  `generate.sh` expands the `@LOGIN_DOMAINS@` placeholder of `Resources/Rellm.iOS.entitlements` and the Mac version's into `Generated/`, the
  brand's own host first), so a password manager offers `bullcity.social`'s saved login in the Rellm app's sign-in form and the reverse -- *if*
  every one of those servers names this app in its association file (the same `APPLE_APP_IDS` on all of them). The system matches the form against
  the domains declared at build time, never the typed Server field: a server that isn't on the brand list gets no suggestion, which is what
  **"Sign in from <server>..."** (below) is for. The app routes what `.onOpenURL` hands it through `AppRoute` / `TabLink` (`AppModel.open`; a link that launches the
  app waits for the accounts to load). A link to a server the reader doesn't have goes to the browser. Every brand's App ID needs the **Associated
  Domains** capability in the Apple Developer portal (and its provisioning profile regenerated).
* **The server** must say which apps may claim its links and passwords: set `APPLE_APP_IDS` (comma-separated `<App ID prefix>.<bundle id>`, e.g.
  `DEF123GHIJ.org.rellm.app,DEF123GHIJ.org.rellm.bullcity`; the prefix is the *App ID Prefix* on the App ID's page in the developer portal -- the Team ID for current App IDs, but copy it from there) and it serves `/.well-known/apple-app-site-association` (404 while unset -- **with it unset
  nothing here works**: no link opens the app and no password manager is told the app belongs to the host). In Kubernetes that is the
  optional `rellm-ios-app` secret's `app-ids` key (`kubectl create secret generic rellm-ios-app --from-literal=app-ids='TEAM.org.rellm.bullcity'`,
  then restart the pods). Apple's CDN fetches the file once per install or update, so a change reaches
  devices slowly (delete and reinstall the TestFlight build, or update it, after the server starts serving the file); the app claims `/post/*`, `/event/*`, `/auth/app/*` (the end of a browser sign-in, below), and a plain `/messages`, the root and the top-level pages above -- the bare page: **a link with a query or fragment** (`/events?display=calendar`, `/posts?search_text=...`, `/messages?messaging_group=...`) **stays in the browser**, since a tab can't restore what it selects (the association file excludes them, and `TabLink` doesn't resolve them) -- except a link to one media item (`/#video-<id>`, `/#track-<id>`, `/#image-<id>`, `/#media-<id>`), which opens on a page of its own (`MediaLink`). A username or a server's custom tab path stays in Safari: the file is static and a pattern can't tell `/gigs` from a username.
  Check it with `curl -i https://<server>/.well-known/apple-app-site-association` (200, `application/json`, no redirect).

How iOS decides, which explains most "it didn't open the app": a universal link opens the app only when it is **tapped** in another app (Messages,
Mail, Notes...) or on a page of a *different* domain -- typing the address in Safari, or tapping a link on the same domain, stays in Safari
(long-pressing a link offers *Open in <app>*). The system reads the file when the app is installed or updated, so the server must be serving
it *before* the build is installed.

**Pages the server has no tab for** (`RellmCore/Content/TabLink.swift`, `AppModel.showTab`): a link to one of the top-level pages above that the
server's navigation has no tab for -- `/audio` on a site with no Audio tab -- adds a *dynamic tab* after the server's own, named after the
address (`/audio` is "Audio", `/videos` is "Videos"), and selects it. It stays for the session, at most three (the oldest goes first), and is
dropped once the server has a tab of its own for the page (`/video` and `/videos` are one page, so one tab). A link to the address of one of the server's tabs (a custom path, a pinned post or
profile tab, or the page by another name) and to the home page just selects that tab. Anything else on the server stays in the browser, and so does a
page of *another* server: the tabs are the app's own server's navigation, so only its links (`session.mainHost`) become tabs.

**Sign in from the server's own page** (`RellmCore/FederatedCrypto.swift`, `AccountService.beginBrowserSignIn`/`finishBrowserSignIn`,
`Native/BrowserSignIn.swift`; the web app's "Sign in from <server>" counterpart, documented under *Federated Authentication* in `protos/rellm.proto`):
in the add-account form's Rellm tab, a known server gets **"Sign in from <server>..."**. It makes a one-time secret (PKCE) and keeps it in
its own Keychain item (15 minutes), and opens `https://<server>/auth/to/<public key>@<this app's host>?app=1&code_challenge=<the secret's hash>` in the **system's default browser** --
never an in-app sheet -- so the password is typed into the browser at the server's real address (where a password manager matches it by host) and
never reaches the app. The page ends with an "Open the app" link to `https://<this app's host>/auth/app/<code>.<server>`, which `AppModel.open` takes (a
universal link; it needs a tap, which is why the page has a button): the app refuses it unless it names the server asked for, trades the one-time code and
its secret there for a session (`RedeemSignInCode`) and adds the account. A server from before those codes ignores the hash and hands over the session's
tokens encrypted to the link's one-time P-256 public key instead, which the app still reads (CryptoKit's crypto, swift-crypto on Linux, tested against a
payload made by the web app's own WebCrypto code, `BrowserSignInTests.swift`). **"Sign in Via Webview"**, a second button shown only while the
admin Debug tab's switch of that name is on (off by default, kept on the device), shows the same page in a small `WKWebView` in a globe tab of the
Accounts panel (just right of the first tab, only while a web sign-in is under way; non-persistent data store, only that server's https pages, the
return link intercepted) under the warning "Entering important passwords in WebViews is always a bad idea, in any app." in orange. None of this has been
run on a device or compiled here: CI's macOS jobs are the first compile.

**Saved passwords for other servers.** `webcredentials` ties the app to *its brand's* host, which is where the system offers saved logins from.
A person who signs in to another Rellm server from this app (the Server field in the Accounts panel) is offered what their password manager
matches for the app itself, and can pick the login by hand from its list; iOS has no API for the app to name another host for a field.
Mastodon and Bluesky sign-ins happen in the system browser sheet (Mastodon) or with an App Password (Bluesky), which is not a saved-login field.

None of this has been run on a device: CI only compiles the app.
