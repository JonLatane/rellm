# Rellm for iOS and macOS

A native iOS and macOS shell around a Rellm server's web app, with a **Liquid Glass** navigation bar, and **white-labelable**: one
codebase builds the Rellm app, or an app for any single Rellm server under that server's own name and icon.

* **The pages are the web app.** Each tab is a `WKWebView` showing the server's own site (`/events`, `/posts`, ...), all
  sharing one cookie jar, so you sign in once.
* **The chrome is native.** A Liquid Glass bar (iOS 26; a frosted material on iOS 17-18) with the server's tabs and a
  Login/Profiles button, a branded splash screen, and an offline screen.
* **The brand is read from the server at launch.** The app doesn't need rebuilding when a server's name, logo, colors
  or navigation change.
* **One app, iPhone, iPad and Mac.** The Mac version is the same target built as Mac Catalyst
  ([below](#macos)), under the same bundle ID, so it's one app (and one purchase) in App Store Connect.

CI builds with Xcode 27 (the iOS and macOS 27 SDKs). Liquid Glass needs at least Xcode 26 (the iOS 26 SDK); the deployment
target is still iOS 17 (macOS 14 for the Mac), so the app runs on older systems than it is built with.

## What comes from where

| | Source | Changes need |
|---|---|---|
| Name in the UI, logo (light/dark), primary + navigation colors, tabs (titles, emoji/uploaded icons, paths) | the server: `GetServerConfiguration` (`ServerInfo`, `ServerColors`, `CustomNavigationTabSet`) | nothing -- next launch (or return to the app after 15 min) |
| Pages | the server's web app | nothing |
| Name under the home-screen icon, app icon, bundle ID, the server's host, version | `Brands/<brand>/` | a new build (iOS requires these at build time) |
| The static launch screen (before the app can run code) | the brand's launch image (`LaunchImage.png`: the rounded icon) on a neutral background | a new build |

**Startup** (`AppModel`): paint at once from what the server said last time (cached on disk), falling back to the
brand's bundled logo and Rellm's default colors -> fetch the server's configuration in the background (`GET
/backend_host`, then gRPC-Web `GetServerConfiguration`, anonymously, over plain `URLSession`) -> apply it live and cache
it. On the very first launch the splash waits up to 4 seconds for the server so even the first screen is branded.

**Colors** (`BrandPalette`): the server's *primary* color is the splash background, what shows behind a page while it
loads and in the gap an overscroll (pulling down at the top of a page) opens; the splash's name and spinner on it are
always black or white, whichever contrasts better with it. The glass bar floats over page content rather than over the
primary color, so the selected-tab tint is whichever server color is readable on the page background, in light and
dark mode -- darkened/lightened toward the primary color if neither is. The splash shows the server's *short* name.

**Navigation** (`NativeNavigationBar`): a floating Liquid Glass bar at the bottom: Home (the server's logo), then the
server's tabs -- by default Events, Posts, People, About -- with its titles and emoji or uploaded icons, in a strip that
scrolls sideways when there are more tabs than fit; and, fixed beside it, a **Login/Profiles** button (it reads
"Profiles" once someone is signed in). Every tab's icon is drawn at one size, whatever was uploaded (photos are cropped to the same rounded square the emoji sit in).
**Every tab's page is loaded at launch** (they sit side by side, off screen), so
the first switch to a tab doesn't wait for it, and switching slides the pages left or right.

**The shell and the web app** share a small contract, so the page needs no sniffing of the `User-Agent`
(`NativeShell.swift`; the web app's side is `frontends/elm-spa/public/style/shared/native_app.css`):

* The page gets `html.rellm-ios-app` (the platform) and `window.rellmNative` (`{platform: 'ios', appVersion,
  inactive, toggleAccounts(), closeAccounts(), setActive(bool)}`) at document start, and `RellmApp/<version>` in the
  `User-Agent`. The shell adds **`html.rellm-native-nav`** -- the class `native_app.css` keys on -- only once the page
  has an Accounts button for the native one to press (`[data-rellm-accounts-toggle]`, else `.accounts-menu-toggle`,
  which every version of the web app has), so an older app build that has no bar of its own, or a page that hasn't
  rendered yet, keeps its navigation.
* With that class the web app hides its own Login button (only the button: the "wrong server" warning beside it stays)
  and keeps the rest of its top navigation: the Starred, Messages and New Post buttons, the breadcrumbs and the
  Countabilibar. Its Home link and tabs are hidden
  unless the app sets `html.rellm-native-mismatch`, which it does whenever the page doesn't say explicitly that it is
  showing the server the app is for (`data-rellm-host-mismatch="false"`): if the main server was switched in the
  Accounts panel the bar's tabs would be the wrong server's, and an older web app says nothing, so in both cases the
  page's own tabs stay. (This is the class every app build and stylesheet version has used, so they work in any pairing.)
* The native Login/Profiles button presses the web app's own (hidden) accounts button. The **Accounts panel** then
  comes up in the bottom-right, just above the button as if out of it (top-right corner rounded, the corner against the
  button square, fading in and *up*). The web app tells the shell whether the panel is open and whether anyone is signed
  in with `data-rellm-accounts-open` / `data-rellm-signed-in` on `.accounts-menu`; the shell asks a tab's page to close
  its panel when you move to another tab. The button works with an older web app too: it falls back to the page's own accounts button and reads
  its `is-open` / `has-avatars` classes for the state. The first launch of each app build (each local Xcode build too) clears the web views' HTTP
  cache (the server serves its scripts for hours, so a page could otherwise still run the previous build's web app).
* The shell tells each page where its bar is -- `--rellm-native-bottom`, `--rellm-native-panel-bottom`,
  `--rellm-native-panel-right` on `<html>`, in px -- so the page leaves room under its last line, the panel lines up
  with the button, and the surfaces docked to the bottom of the screen (the audio player, the Markdown / media panels, the Messages chat and Reply button, the floating video,
  the media viewer's toolbar) sit above the bar.
* Preloaded tabs that aren't on screen tell their page so (`setActive(false)`, also dropping the keyboard the page
  may hold): the page treats that like a hidden browser tab, so it lets go of its inbox stream after the usual
  minute instead of every tab holding a connection.

A server running an older web app than the app expects just keeps its own top navigation as well.

**Links**: the server's own hosts stay in the app; other sites open in Safari, and `mailto:`/`tel:`/`sms:` open the
system's mail/phone/messages. Every other scheme (another app's deep link, `itms-apps:`, `data:`, `blob:`, `javascript:`)
is dropped, since posts contain links written by ordinary users. A script's `window.open` (the web app's Mastodon/Bluesky
sign-in) gets a sheet, so the sign-in can report back.

**Downloads**: a download from the server's own site (the web app's media Download links -- `<a download>`, or a
response served as an attachment, like `/media/<id>?download=true`) is saved to a temporary file and offered in the share
sheet (Save to Files, AirDrop, another app, ...); the file is deleted when the sheet closes. One that finishes after the person has switched tabs is offered from the
frontmost window, and one that finishes while the app is in the background waits until it is active again. Sheets open one at a time, in the order the downloads finished.
`DownloadController`.

## Layout

```
Package.swift           SwiftPM package for the Foundation-only core, so it builds/tests anywhere (swift test)
Sources/RellmCore/      protobuf + gRPC-Web decoding, branding model, color math, cache, link + download policy  (no UIKit)
Sources/RellmApp/       the SwiftUI app: splash, glass navigation bar, web views, the page/shell bridge
Tests/RellmCoreTests/   unit tests (incl. a ServerConfiguration encoded by real protoc from protos/)
Brands/<brand>/         one white-label: brand.xcconfig, AppIcon.png; optional Logo.png, LaunchImage.png, AppIconMac.png
Resources/              the Mac version's entitlements (App Sandbox)
project.yml             XcodeGen spec; the .xcodeproj is generated, never committed
scripts/generate.sh     validates a brand, writes Generated/ (assets, xcconfig) and runs XcodeGen
```

`Sources/RellmCore` is compiled into the app target directly, so app code doesn't `import RellmCore`; `Package.swift`
exists for tests.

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

The Mac version is **Mac Catalyst**: the same SwiftUI app and `WKWebView`s, built for macOS by choosing *My Mac (Mac
Catalyst)* as the run destination (or `-destination 'generic/platform=macOS,variant=Mac Catalyst'`). There is no
separate Mac code to maintain -- the tab bar, branding, links and downloads all work as on the iPad -- and the Mac gets
Liquid Glass on macOS 26 and later and the regular look on macOS 14-15.

* **One App Store Connect app.** The Mac build keeps the iOS bundle ID (`DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER =
  NO`), so in App Store Connect you add the **macOS** platform to the same app record (*the app -> add macOS*): iOS and
  macOS builds then share one listing, and a purchase covers both. CI uploads both from `main` (below).
* **Sandboxed.** The Mac app runs in the App Sandbox with only what the web app needs (`Resources/Rellm.macOS.entitlements`:
  network, camera and microphone for recording posts, photos, and the files a person picks or saves to); it is signed
  with the hardened runtime. Change a capability there and in the web app's needs together.
* **Icons.** macOS draws app icons as they are, with a margin and rounded corners, so the Mac icons come from
  `AppIconMac.png` (`docs/branding`'s `icon-macos.png`), not the iOS icon. A Mac app has no launch screen.
* **Window.** It never gets narrower than 420 pt; a wider window simply gives the web app a wider page.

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
* **Build `<brand>`** (the `xcode-27` runner image: macOS 27, Xcode 27) -- generates the project, runs the tests, builds unsigned for the iOS
  Simulator and for the Mac (Catalyst). Needs no secrets; runs on PRs.
* **TestFlight `<brand>`** -- on pushes to `main` and manual runs (`Actions -> iOS -> Run workflow`, optionally one
  brand): archives for iOS and for the Mac, signs automatically, uploads both to TestFlight. **Skips itself with a
  notice until the secrets exist.** The Mac upload needs the macOS platform on the App Store Connect app (above); until
  it's there that step reports a warning (the iOS upload is unaffected).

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

## Not (yet) supported

* Push notifications (the web app's service-worker push doesn't exist in `WKWebView`; would need APNs support server-side).
* Mac-specific polish: a menu bar with real commands, multiple windows, keyboard shortcuts for the tabs.
* The server's "tab style" (icon-only / text-only / ...) -- the native tab bar always shows icon and title.
* Per-subdomain Rellm sites need no special handling: set `BRAND_SERVER_HOST` to the subdomain's host.
