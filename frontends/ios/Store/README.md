# App Store screenshots

CI makes each brand's App Store listing images, from the brand's own live server, when you ask it to: the workflow
`.github/workflows/ios-store-screenshots.yml` ("iOS App Store screenshots") runs only by hand (`workflow_dispatch`, never on
a push or pull request; ~10 minutes a brand), and the steps to run it are in [`../README.md`](../README.md#app-store-screenshots).
Two jobs:

1. **Capture** (`screenshots`, macOS): builds the Release app, then for every screen in the config
   - `capture-ios.sh` boots the newest *iPhone N Pro Max* (6.9"), *iPad Pro 13-inch* and *iPhone Duo* simulators (the Duo
     only exists in its own device-specific runtime variant, which the script looks up across every installed iOS runtime;
     best effort, so a runner without it still gives the iPhone and iPad images and a warning), sets the 9:41 /
     full-battery status bar and light appearance, installs the app and launches it on that screen
     (`-RellmScreenshotTab events`, handled by `Sources/RellmApp/ScreenshotMode.swift`), waits for the content to load
     (`STORE_SETTLE_SECONDS`, 15), and takes `simctl io screenshot`. The Duo is captured on its **closed** display only (`--display=1`, 1398x2034; `STORE_DUO_CLOSED_DISPLAY` overrides the id `simctl` lists), which shows the side tab strip. Its open, inner display (`--display=3`, 2007x2853) cannot be captured in CI: the screenshot is a black image even after `simctl io screenConfig --display=3 power on`, that call now and then crashes the system shell, powering a display *off* always does, and `simctl` has no way to unfold the device. `STORE_DUO_OPEN=true` (not in the workflow) makes the 2nd, 4th... screens alternate to the open display, powering it on first, for trying again on a newer Xcode; the images then go to a second folder, `iphone-duo-2007x2853`. A display that fails, comes out the wrong size (checked in the script) or is saved as one flat color -- how a display the simulator has switched off looks (checked in `compose.mjs`) -- costs only that screen, with a warning;
   - `capture-mac.sh` runs an ad-hoc-signed Mac Catalyst build as a 1440x900 pt window (`-RellmScreenshotWindow`) and
     `screencapture`s that window (`window-id.swift` finds it). This step is best effort (`continue-on-error`): it needs
     the runner to allow screen recording -- if the Mac images are missing, read its log.
   Artifact `store-raw-<brand>`: `iphone/`, `ipad/`, `duo/`, `mac/`, files `NN-<screen>.png` at native resolution.
2. **Render** (`store_images`, Linux): `compose.mjs` (Playwright) puts each capture in a device frame under its headline
   and description, on the brand's color, and adds a first `01-splash.png` (the app's icon and name, the tagline, the first
   screen). Artifact `app-store-screenshots-<brand>`, one folder per size:

   | Folder | App Store Connect section | Made from |
   |---|---|---|
   | `iphone-dynamic-island-large-1320x2868` | iPhone with Dynamic Island, large display (6.9"/6.7"/6.5") -- the one App Store Connect requires; smaller iPhones scale from it | iPhone capture |
   | `iphone-dynamic-island-medium-1206x2622` | iPhone with Dynamic Island, medium display (6.3"/6.1") | iPhone capture |
   | `iphone-duo-<w>x<h>` | iPhone Duo | iPhone Duo simulator capture; at whichever of the section's sizes (2034x1398, 1398x2034, 2853x2007, 2007x2853) each shot is its own size, in practice only `iphone-duo-1398x2034` (closed), with its own splash first (a second folder, `iphone-duo-2007x2853`, appears only when `STORE_DUO_OPEN=true` produced real open-display captures) |
   | `ipad-13-2064x2752` | iPad 13" display | iPad capture |
   | `mac-2880x1800` | Mac | Mac window capture |

   Plus one folder that is not per device, `header-and-search-result/`, with the two static images App Store Connect asks
   for once per app, made from the iPhone capture (the app's icon, name and tagline beside the first screens) at every size
   it accepts, so upload whichever one you like: `header-5244x2950.png`, `header-3840x1646.png` (two phones),
   `search-result-5244x2950.png`, `search-result-3840x2560.png`, `search-result-1920x1280.png` (one phone). Their layout is
   `assetHtml` in `compose.mjs`.

   A missing Duo folder means the runner had no iPhone Duo simulator (or it failed to boot): the job warns, and no
   Duo image is ever made from another device's capture. Each size is one the section accepts (the section's other
   sizes are the same picture at another resolution). The Face ID and Home Button iPhone sections are not made: App Store Connect scales them from the sizes above.

   PNGs are flattened (no alpha channel) when ImageMagick is available. Upload them in App Store Connect by hand: the
   file names sort in display order.

## The Accounts panel and its demo accounts

The `accounts` screen ("Connect to any Rellm, Mastodon or Bluesky server") photographs the Accounts panel on every platform. The job
has no real account to sign in to (and none should be made on a live server), so that screen -- and only that one -- is captured with
**demo accounts**: `-RellmScreenshotDemo 1` starts the app on `RellmCore/DemoAccounts.swift`'s made-up book (a Rellm account on the
app's server and another, a Mastodon one, a Bluesky one, all "Demo Dana") instead of the Keychain, and `-RellmScreenshotPanel
accounts` opens the panel a few seconds after the tab has settled. Demo mode is safe by construction: the book lives in an
`InMemorySecretStore` (the Keychain is never read or written), the accounts hold placeholder credentials that `AccountService(demo:
true)` never sends (every token request reads as "no session" without marking anyone signed out, so no row flips to "sign in
again"), and the inbox, push, purchases and server-recommendation import don't start. The app **labels it**: an orange "DEMO" badge
in the panel's header and a "Demo accounts: made up for this picture" note at the top, so the finished image says what it is (and so
does its description). The launch argument is how the job turns it on; an admin can also turn it on by hand from the Accounts panel's Debug tab ("Demo Accounts", `UserPreferences.demoAccounts`, kept on the device, read once at launch so it applies the next time the app starts; the Debug tab stays while a launch is on it, since the made-up accounts are nobody's admin). A screen with `"panel": "accounts"` in
`store.default.json` (or a brand's override) gets demo accounts by default (`"demo": false` turns that off); `screens.sh` hands the
capture scripts `<name> <tab> <panel|-> <demo 0|1>`.

## What the screenshots say

`store.default.json` is the default for every brand: a `tagline` (the splash image's line), a `primary` color, and the
`screens` -- `id` (file name), `tab` (which tab to open: `home` or the tab's path, `events`, `posts`, `people`, `market`...),
`headline` and `description`, and optionally `panel` (`accounts`: open the Accounts panel over the tab, with demo accounts -- see above). A brand lays `Brands/<brand>/store.json` over it (a shallow merge: its `screens` *replace*
the list, its `primary`/`tagline` replace those). Set `primary` to the brand's color (`docs/branding/README.md`); text
turns black or white to suit.

A tab the server doesn't have leaves the app on Home, so the capture would be a copy of the Home one: `compose.mjs` leaves
out a screenshot that is byte-identical to an earlier one and warns. Only list a tab in a brand's `screens` if its server
has it.

The screenshots show whatever the server shows when CI runs. Look at the artifact before using it: live content can
include real people's names and posts, and a quiet server makes a sparse screen. To show specific content, change the
server's content, not the capture.

## Try it

```
frontends/ios/scripts/generate.sh bullcity
xcodebuild build -project frontends/ios/Rellm.xcodeproj -scheme Rellm -configuration Release \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/dd CODE_SIGNING_ALLOWED=NO
frontends/ios/Store/capture-ios.sh bullcity "/tmp/dd/Build/Products/Release-iphonesimulator/Bull City Social.app" /tmp/raw
cd frontends/ios/Store && npm install --no-save playwright && node compose.mjs --brand bullcity --raw /tmp/raw --out /tmp/listing
```

`compose.mjs` runs anywhere with Playwright, so the templates can be tuned on any machine from a downloaded
`store-raw-<brand>` artifact; the layout is `pageHtml` in it.
