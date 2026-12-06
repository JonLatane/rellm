# Rellm for iOS

A native iOS shell around a Rellm server's web app, with a **Liquid Glass** tab bar, and **white-labelable**: one
codebase builds the Rellm app, or an app for any single Rellm server under that server's own name and icon.

* **The pages are the web app.** Each tab is a `WKWebView` showing the server's own site (`/events`, `/posts`, ...), all
  sharing one cookie jar, so you sign in once.
* **The chrome is native.** A SwiftUI `TabView` -- Liquid Glass on iOS 26, the regular tab bar on iOS 17-18 -- a branded
  splash screen, and an offline screen.
* **The brand is read from the server at launch.** The app doesn't need rebuilding when a server's name, logo, colors
  or navigation change.

Requires Xcode 26 (the iOS 26 SDK) to build with Liquid Glass; the deployment target is iOS 17.

## What comes from where

| | Source | Changes need |
|---|---|---|
| Name in the UI, logo (light/dark), primary + navigation colors, tabs (titles, emoji/uploaded icons, paths) | the server: `GetServerConfiguration` (`ServerInfo`, `ServerColors`, `CustomNavigationTabSet`) | nothing -- next launch (or return to the app after 15 min) |
| Pages | the server's web app | nothing |
| Name under the home-screen icon, app icon, bundle ID, the server's host, version | `Brands/<brand>/` | a new build (iOS requires these at build time) |
| The static launch screen (before the app can run code) | the brand's logo (`Logo.png`, else `AppIcon.png`) on a neutral background | a new build |

**Startup** (`AppModel`): paint at once from what the server said last time (cached on disk), falling back to the
brand's bundled logo and Rellm's default colors -> fetch the server's configuration in the background (`GET
/backend_host`, then gRPC-Web `GetServerConfiguration`, anonymously, over plain `URLSession`) -> apply it live and cache
it. On the very first launch the splash waits up to 4 seconds for the server so even the first screen is branded.

**Colors** (`BrandPalette`): the server's *primary* color is the splash background and what shows behind the page
while it loads; its *navigation* color is the text/icon color on top of it (as in the web app's navbar). The glass
tab bar floats over page content rather than over the primary color, so the selected-tab tint is whichever server
color is readable on the page background, in light and dark mode -- darkened/lightened toward the primary color if
neither is.

**Navigation**: Home (the server's logo), then the server's tabs -- by default Events, Posts, People, About -- with
its titles and emoji or uploaded icons. The server's web app still has its own top bar (accounts, messages,
...) -- the native tab bar adds to it rather than replacing it. The page gets `html.rellm-ios-app` and
`window.rellmNative` (`{platform: 'ios', appVersion}`) at document start, and `RellmApp/<version>` in the
`User-Agent`, so the web app can hide whatever the native shell makes redundant.

**Links**: the server's own hosts stay in the app; other sites open in Safari, and `mailto:`/`tel:`/`sms:` open the
system's mail/phone/messages. Every other scheme (another app's deep link, `itms-apps:`, `data:`, `blob:`, `javascript:`)
is dropped, since posts contain links written by ordinary users. A script's `window.open` (the web app's Mastodon/Bluesky
sign-in) gets a sheet, so the sign-in can report back.

**Downloads**: a download from the server's own site (the web app's media Download links -- `<a download>`, or a
response served as an attachment, like `/media/<id>?download=true`) is saved to a temporary file and offered in the share
sheet (Save to Files, AirDrop, another app, ...); the file is deleted when the sheet closes. `DownloadController`.

## Layout

```
Package.swift           SwiftPM package for the Foundation-only core, so it builds/tests anywhere (swift test)
Sources/RellmCore/      protobuf + gRPC-Web decoding, branding model, color math, cache, link + download policy  (no UIKit)
Sources/RellmApp/       the SwiftUI app: splash, tab bar, web views
Tests/RellmCoreTests/   unit tests (incl. a ServerConfiguration encoded by real protoc from protos/)
Brands/<brand>/         one white-label: brand.xcconfig, AppIcon.png, optional Logo.png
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

Tests (no Xcode needed -- Linux works too; `swift:6.2` in Docker is enough):

```sh
cd frontends/ios && swift test
```

## White-labeling

Brands in the repo: `Brands/rellm` (Rellm, `rellm.org`), `Brands/bullcity` (Bull City Social, `bullcity.social`) and
`Brands/oakcity` (Oak City Social, `oakcity.social`). The bundle IDs under `org.rellm.*` are placeholders -- change each
to the identifier of the app record you create in App Store Connect.

Their artwork has one source, [`docs/branding`](../../docs/branding/README.md): each brand's `AppIcon.png` (and Rellm's
`Logo.png`) is a symlink to a PNG rendered there from an SVG. To change a brand's icon, edit its SVG and run
`make -C docs/branding`; nothing in `frontends/ios` changes. Bull City and Oak City have no `Logo.png`, so their icon is
their logo too (the splash rounds its corners).

1. Copy `Brands/rellm` to `Brands/<yourbrand>` (lower-case letters, digits, `-`, `_`).
2. Edit `brand.xcconfig`: `BRAND_APP_NAME`, `BRAND_BUNDLE_ID`, `BRAND_SERVER_HOST` (e.g. `jon.bullcity.social`),
   `MARKETING_VERSION`. One setting per line, no trailing comments.
3. Replace `AppIcon.png` (1024x1024, **opaque** -- no transparency, square corners; iOS rounds them) and, if the logo
   should differ from the icon, `Logo.png` (square, 512 px or more, transparent is fine) -- or delete `Logo.png` to use
   the icon as the logo. Either can be a file or a symlink (to `docs/branding`, say).
4. `scripts/generate.sh <yourbrand>` -- it checks all of the above and says what's wrong.
5. In App Store Connect, create an app record with that bundle ID (an upload can't create one).

CI discovers brands from `Brands/*/`: a new directory is built on every PR and uploaded to TestFlight from `main`,
with no workflow changes.

Everything else about the app's look is the *server's* to decide; there is nothing more to configure per brand. Note
the server's logo must be visible to signed-out visitors (public), and a raster (or SVG that the server converts to
raster) -- the app asks for the server's `large` converted size and shows the bundled logo if it can't draw what it gets.

## CI and TestFlight

`.github/workflows/ios.yml` (only runs when `frontends/ios/**` changes):

* **Test core (Linux)** -- `swift test` in a `swift:6.2` container.
* **Build `<brand>`** (macOS, Xcode 26) -- generates the project, runs the tests, builds unsigned for the simulator.
  Needs no secrets; runs on PRs.
* **TestFlight `<brand>`** -- on pushes to `main` and manual runs (`Actions -> iOS -> Run workflow`, optionally one
  brand): archives, signs automatically, uploads to TestFlight. **Skips itself with a notice until the secrets exist.**

Every brand has **its own secrets**, in its own GitHub environment named `ios-<brand>` -- `ios-rellm`, `ios-bullcity`,
`ios-oakcity`, ... (*Settings -> Environments -> New environment*; the job creates the environment if it doesn't exist,
but it will be empty). Each holds the same four secrets, so each brand can use its own Apple team and App Store Connect
key, and a brand's job can't read another's:

| Secret | Value |
|---|---|
| `IOS_APPLE_TEAM_ID` | Apple Developer Team ID |
| `IOS_ASC_KEY_ID` | App Store Connect API key ID |
| `IOS_ASC_ISSUER_ID` | App Store Connect API issuer ID |
| `IOS_ASC_API_KEY` | the key's `.p8` file, as text or base64. Create it under *App Store Connect -> Users and Access -> Integrations* with the least privilege that works: the **App Manager** role, with *Access to Cloud Managed Distribution Certificates* enabled. Xcode then creates and manages the distribution certificate and provisioning profiles itself, so there's no certificate to export or renew. Use **Admin** only if the archive step reports it can't create a certificate -- an Admin key can also manage the team and delete apps, so a leak costs far more |

Add them **only** to the environments. A repository- or organization-level secret with one of these names would be
inherited by every brand's environment as a fallback, silently sending a brand with no secrets of its own to someone
else's account. A brand whose environment lacks any of the four skips its upload with a notice. (An environment can
also require reviewers before its job runs, if a brand should need sign-off per upload. The workflow deliberately
doesn't look secrets up dynamically by name: that exposes every secret to the runner.)

The build number is the workflow run number (`CURRENT_PROJECT_VERSION`), the version is `MARKETING_VERSION`. If an app
already has higher build numbers in App Store Connect, bump `MARKETING_VERSION` or the upload is rejected.

## Not (yet) supported

* Push notifications (the web app's service-worker push doesn't exist in `WKWebView`; would need APNs support server-side).
* The server's "tab style" (icon-only / text-only / ...) -- the native tab bar always shows icon and title.
* Per-subdomain Rellm sites need no special handling: set `BRAND_SERVER_HOST` to the subdomain's host.
