# Branding

The artwork of Rellm and the Rellm servers we run, one directory per brand. Each brand's **SVG is the source**; every
PNG and ICO here is rendered from it by this directory's [`Makefile`](./Makefile), so an edit to the SVG is the whole
change: run `make -C docs/branding` (it needs `rsvg-convert` and ImageMagick; see the Makefile) and commit the results.
The PNGs carry no timestamps, so re-running it without an SVG change changes nothing (given the same versions of those
tools; another version may rasterize a few edge pixels differently).

| Brand | Site | Primary color | Icon |
|---|---|---|---|
| [`rellm`](./rellm) | [rellm.org](https://rellm.org) | `#5fb6d9` | <img src="./rellm/icon-rounded.png" width="64"> |
| [`bullcity`](./bullcity) | [bullcity.social](https://bullcity.social) | `#004882` | <img src="./bullcity/icon-rounded.png" width="64"> |
| [`oakcity`](./oakcity) | [oakcity.social](https://oakcity.social) | `#019c56` | <img src="./oakcity/icon-rounded.png" width="64"> |
| [`jonline`](./jonline) | [jonline.io](https://jonline.io) | `#988b6e` | <img src="./jonline/icon-rounded.png" width="64"> |

## Files, in every brand

| File | What it is | Use it for |
|---|---|---|
| `icon.svg` | The source: square, full bleed, no rounded corners. | Editing. |
| `icon.png` | 1024 px, square, opaque. | App icons (iOS and the App Store round the corners themselves; they reject transparency), a server's logo (the web app, favicons and link previews take it from there), anywhere that crops or masks a logo. |
| `icon-rounded.png` | 1024 px, with iOS's rounded corners, transparent outside them. | Places that show an image as-is and should show it as an app icon: READMEs, slides, store-like listings. |
| `icon-macos.png` | 1024 px, transparent: the icon scaled to a rounded 824 px body in the middle, as macOS app icons are drawn. | macOS apps (the iOS app's Mac version). |
| `favicon.ico` | 16-256 px, every size rendered from the SVG. | A site's `/favicon.ico` where it's served as a static file. (A Rellm server makes its own favicon from its logo.) |

Jonline's icon is a photograph, jonline.io's own favicon (`jonline/photo.jpg`, 320 px square): its `icon.svg` only
embeds the photo at full bleed, so the same Makefile renders its PNGs and favicon like any other brand's. The source is
small for a 1024 px icon, so it is a little soft; drop a larger original in as `photo.jpg` and re-run `make` to sharpen it.

Rellm also has an **emblem**, its shield without the night-sky backdrop (`emblem.svg`, `emblem.png`, transparent): for
light or dark backgrounds, and the source of Rellm's `favicon.ico`, which reads better at 16 px without the backdrop.

Corners are never part of the artwork: whoever shows a square icon rounds it (iOS, the iOS app's splash screen) or
uses `icon-rounded.png`, which is rendered with the same radius as iOS (22.37% of the width).

## Store listings

Each brand has a `store-listing.md`: draft text for its Google Play and App Store pages (name, short description, subtitle, promotional text, keywords,
the shared long description and the first release's "what's new"), within the stores' length limits, with a list of what to check before publishing.
Nothing reads them; they are there to paste from. Keep them in step with the apps when a headline feature is added or removed.

## Who uses these

- **The iOS app** (`frontends/ios`): each brand's `Brands/<brand>/AppIcon.png` is a symlink to `icon.png` here (Rellm's
  `Logo.png` to `emblem.png`), so the app's icons have no copy of their own.
- **The e2e videos** upload `rellm/emblem.png` as a profile picture.
- **The servers** use whatever logo an admin uploads in their configuration; upload `icon.png` to match the apps.

## The brand list (`brands.txt`)

`brands.txt` is the one list of the servers we run: `<brand> <host>`, one line each. The native apps read it so that **a login
saved for any of our servers is offered in any brand's sign-in form** (iCloud Keychain, 1Password...): the iOS and Mac apps take
every host as a `webcredentials:` entitlement (`frontends/ios/scripts/generate.sh` expands the template in `Resources/`, the
brand's own host first), and the Android app declares every host as an `asset_statements` entry with the `get_login_creds`
relation (`frontends/android/app/build.gradle.kts`). The platforms decide what to offer when a field gets focus, from what the app
declared at build time, so the offer can't follow what is typed into the Server field, and a server that isn't in this list
(someone else's Rellm server) can't be matched at all. Each listed server must name every brand's app in turn: **set the same
`APPLE_APP_IDS` and `ANDROID_APP_LINKS` on every server in the list** (`backend/.env-example`). Tests in both apps check the list against
each app's own brands.

## Adding a brand

Make `<brand>/icon.svg` (a square, full-bleed, 1024-unit `viewBox` is easiest), add the brand to `BRANDS` in the
Makefile, run `make`, and add a row to the table above and a line to `brands.txt` (then add its app IDs to every
server's `APPLE_APP_IDS` / `ANDROID_APP_LINKS`).
