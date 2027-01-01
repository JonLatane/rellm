# Rellm for Android

[![Android](https://github.com/JonLatane/rellm/actions/workflows/android.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/android.yml) [![Android Play Store images](https://github.com/JonLatane/rellm/actions/workflows/android-store-images.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/android-store-images.yml)

A **fully native** Android app for a Rellm server -- Kotlin and Jetpack Compose (Material 3), no web views for the app's own
pages -- and **white-labelable**: one codebase builds the Rellm app, or an app for any single Rellm server under that server's own
name and icon. It parallels the iOS app in `frontends/ios` feature for feature where Android allows, using Android's own
components: a top app bar in the server's primary color, a Material navigation bar (a rail on wide screens), bottom sheets for the
Accounts / Messages / Starred / Create panels, Custom Tabs for links that leave the app, Media3 for audio and video (Picture in
Picture included), Coil for images.

* **Pages**: Home (the server's configuration: Events strip over the Posts feed, just one of them, or a single post), Posts,
  Events (List, Grid and Calendar -- month, week, day), Media / Video / Audio / Images, Market (browse; admins manage the products), People, About,
  profiles (Rellm, Mastodon, Bluesky), post / event / federated-post pages, My Media (edit details, delete), Sessions, Edit Profile, Settings.
* **One feed from several networks**: every Rellm server you've added plus your Mastodon and Bluesky accounts, merged
  (Recent / Popular / Following) with the **Countabilibar**; paging uses the web app's frontier rule (`FeedPager`).
* **The brand is read from the server at launch** (`GetServerConfiguration`, cached on disk): name, logo, primary/navigation
  colors, tabs, Home. Colors go through a port of the web app's contrast rules (`ServerTheme`); **every card wears the theme of the
  server its content is from**.
* **Accounts**: Rellm (refresh/access tokens following the server's auth rules), Mastodon (OAuth + PKCE through a Custom Tab,
  redirect back to `<applicationId>:/oauth/mastodon`) and Bluesky (App Password). The account book is encrypted with a key in the
  Android Keystore.
* Links to posts, events and profiles of Rellm servers open inside the app; Facebook / Instagram / LinkedIn / Pinterest / TikTok /
  X / YouTube links embed as sandboxed iframes (per-network switches in Settings).

## Layout

```
frontends/android
  core/    pure-JVM Kotlin: gRPC-Web client (protobuf-lite generated from ../../protos at build time -- nothing generated
           is committed), branding + theme, account service, content parsers, feed adapters/pager/calendar. `./gradlew :core:test`
  app/     Android + Compose: everything on screen, playback service, keystore secret store
  brands/  one directory per white-label brand (brand.properties + icon links into docs/branding)
  scripts/ play_upload.py (used by CI)
```

## Build and run

Needs JDK 21 and the Android SDK (`sdk.dir` in `local.properties`, or `ANDROID_HOME`). `protoc` is **not** needed: Gradle
downloads the pinned compiler (kept at the version in `protos/PROTOC_VERSION`).

```bash
cd frontends/android
./gradlew :core:test                       # unit tests
./gradlew :app:testDebugUnitTest           # the app's screens, on the JVM (see below)
./gradlew :app:installDebug                # the Rellm brand on a connected device/emulator
./gradlew :app:installDebug -Pbrand=bullcity
./gradlew :app:lintDebug :app:bundleRelease -Pbrand=oakcity
```

The brand is `-Pbrand=<directory under brands/>` (or the `ANDROID_BRAND` environment variable; default `rellm`). `-PversionCode=N`
(or `ANDROID_VERSION_CODE`) sets the version code. The launcher icon (adaptive + monochrome + legacy) and splash are generated at build
time from the brand's `icon-rounded.png` (`generateBrandResources` in `app/build.gradle.kts`).

## White-labeling

Add `brands/<name>/` with:

* `brand.properties` -- `appName`, `applicationId` (must match the Play Console app), `serverHost`, `versionName`;
* `icon.png`, `icon-rounded.png` (links into `docs/branding/<name>/`) and optionally `logo.png` (a brand logo shown until the server's own loads).

The CI discovers brands from this directory, so a new one is built (and uploaded, once its secrets exist) with no workflow change.

**Shipping a new brand's app** (every future brand/app follows this order):

1. Add the directory above and merge it; PRs build it (lint + unsigned bundle) with no secrets.
2. Do the *One-time Play Console setup* and *GitHub setup* below: create the app in Play Console, make the upload key, create the GitHub environment `android-<brand>` with its secrets, and invite the service account.
3. Merge to `main` (or *Actions -> Android -> Run workflow* on `main` with the brand). CI builds and signs the bundle and uploads it to Internal testing through the Publishing API, **with no upload made by hand** -- Play accepted a brand-new app's first bundle this way.
4. While the app's setup in Play Console is unfinished (store listing, content rating, data safety, target audience...), Play accepts only `draft` releases: the upload script notices that Play refused a `completed` release and sends it again as a `draft` (the run shows a notice). Finish the setup and roll that draft out to Internal testing once in Play Console (*Review release -> Start rollout*).
5. From then on every push to `main` uploads as `completed` (the default) and the release goes out to the track's testers by itself. Store text for each brand is drafted in `docs/branding/<brand>/store-listing.md`.

### UI tests

`app/src/test/.../ui/` starts the real app on the JVM (Robolectric; no emulator) and uses it as a reader would: every tab, a post and its
replies, an event, Messages, the composer, the Accounts panel and the pages it opens, signed in and signed out. The server is `FakeServer`, which
answers from memory and records what it was asked; `AppTest` has the helpers (`openTab`, `openLink`, `tap`, `type`, `see`, `waitForCall`). What
only a device has (video, Picture in Picture, pushes, how anything looks) isn't tested.

## CI and Google Play

`.github/workflows/android.yml` runs only when `frontends/android/**`, `docs/branding/**`, `protos/**` (the client is generated from them) or the
workflow changes: core + app tests (the UI's included), lint and a debug build and an unsigned release bundle for **every brand** on each PR; on `main` (a
push, or a manual run of `main`) it also signs each brand's bundle with that brand's **upload key** and uploads it to Google Play (track
`internal`, or `alpha`/`beta` from a manual run; production is promoted by hand in Play Console). Other branches and PRs never reach the secrets.
The **version code** is `1000 + 10 x run number + (attempt - 1)`: it only goes up, a re-run of a run gets a code of its own (Play refuses a
code it has seen; a run has room for 10 attempts, and an 11th stops rather than reuse a code -- start a new run then), and codes below 1000
stay free for a bundle built by hand. A brand whose secrets aren't set logs a notice and skips
the upload. (The server's own CI/CD ignores changes that are only under `frontends/android/**` and this workflow.)

### One-time Play Console setup (per brand)

1. **Create the app** in the [Play Console](https://play.google.com/console) with the brand's package name (`applicationId`, e.g.
   `org.rellm.bullcity`). Complete the store listing and content declarations enough for an internal-testing release.
2. **Create the upload key** (keep the file and its password(s) somewhere safe; Play can reset a lost upload key, but not without a support step):
   ```bash
   keytool -genkeypair -v -keystore upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000
   base64 -w0 upload.jks     # the value of ANDROID_UPLOAD_KEYSTORE_BASE64 (macOS: base64 -i upload.jks)
   ```
   Never commit it (`*.jks`/`*.keystore` are git-ignored). `keytool` asks for a **keystore password** and then, last, `Enter key password for
   <upload> (RETURN if same as keystore password)`: pressing Return there (the usual choice) means the key has **no separate password** -- then
   you only set `ANDROID_KEYSTORE_PASSWORD` and leave `ANDROID_KEY_PASSWORD` out. If you typed a different key password, set it as `ANDROID_KEY_PASSWORD`.
3. **Create a service account for the upload**: in Google Cloud, enable the *Google Play Android Developer API* for a project, create a
   service account and download a JSON key. In Play Console -> *Users and permissions* invite the account's email and grant, for this
   app, **Release to testing tracks** (add *Release to production* only if you will upload to the production track). Allow up to a day
   for the permission to apply. (CI's uploads need it.)
4. **Add testers**: *Testing -> Internal testing -> Testers*: create an email list with the people who should get the build. Opt in to **Play App
   Signing** if Play asks when the first bundle arrives: the key CI signs with is then only an *upload* key. (You do not upload the first bundle yourself:
   the first push to `main` after the GitHub setup below does it, as a draft while the app's setup is unfinished.)

### GitHub setup (per brand)

Create the environment `android-<brand>` (Settings -> Environments; e.g. `android-rellm`, `android-bullcity`, `android-oakcity`,
`android-jonline`), restrict it to the `main` branch, and add these **environment secrets** (five, or four without `ANDROID_KEY_PASSWORD`):

| Secret | Value |
|---|---|
| `ANDROID_UPLOAD_KEYSTORE_BASE64` | the upload keystore, base64 |
| `ANDROID_KEYSTORE_PASSWORD` | the keystore password |
| `ANDROID_KEY_ALIAS` | the key alias (`upload` above) |
| `ANDROID_KEY_PASSWORD` | the key's password -- **leave it out** if you pressed Return at keytool's key-password prompt (the key then has the keystore's password); only set it if the key has a password of its own |
| `PLAY_SERVICE_ACCOUNT_JSON` | the whole service-account JSON key file |

Set them *only* on the environment: a repository- or organization-level secret of the same name is inherited by every brand's
environment as a fallback, so one brand's job could sign with (and upload to) another brand's app. The workflow can't tell where a value
comes from, so after setting up check *Settings -> Secrets and variables -> Actions* (and the organization's) for secrets named like these
and delete them. The next push to `main` (or *Actions -> Android -> Run workflow*, which can pick one brand and a track) uploads the brand.
The upload job runs nothing it downloads while holding signing material: no third-party action and no `pip install` -- `scripts/play_upload.py`
uses only the Python standard library (and `openssl` to sign the service account's OAuth assertion) to call the Play Developer API.
A temporary failure from Play (HTTP 429 or 5xx, a dropped or timed-out connection) is waited out and tried again, up to four more times
(30, 60, 120 and 240 seconds apart). If the failed step was the commit, the script first checks whether the release reached the track anyway.
A new release is uploaded as `completed` (rolled out to the track's testers) unless you ask for `draft`: a manual run's `status` input, or the
repository variable `ANDROID_PLAY_STATUS` (*Settings -> Secrets and variables -> Actions -> Variables*; no PR needed), which applies to every brand.
While an app's setup in Play Console is unfinished Play accepts only `draft` releases; the upload script then sends the release again as a `draft` (and
says so in the run), so nothing has to be set beforehand. Roll that draft out from *Review release -> Start rollout* once the setup is done. The very first
upload needs no manual step: the Publishing API accepted a new app's first bundle as a draft (observed for all four brands on the run that merged the Android app).

### Release notes ("What's new")

Every upload carries release notes (en-US; Play shows 500 characters at most, and the script cuts a longer text at a line). By default they are the
last eight commits to `frontends/android` or `protos` on `main`, one per line, a PR's number dropped. To say it better for a release, commit
`frontends/android/release-notes/en-US.txt`: while that file exists it is sent instead (delete or rewrite it for the next release). For one other
language, Play wants one more `releaseNotes` entry; `scripts/play_upload.py` sends en-US only.

## Play Store images

CI makes each brand's Play Console listing images, so none are drawn by hand. They are made **on request, not on every push** (three emulator boots a
brand, reading live servers, is far more than a code change needs): the `store_assets` job of `.github/workflows/android-store-images.yml`,
"Android Play Store images", runs only when started by hand. Start it from the Actions tab (*Android Play Store images -> Run workflow*; GitHub lists a
manual workflow only once its file is on the default branch), or

```
gh workflow run android-store-images.yml --ref main            # every brand
gh workflow run android-store-images.yml --ref main -f brand=bullcity
```

and wait for the run (one job per brand, no secrets, the brands side by side). Each job builds the brand's debug APK, installs it on three Android
emulators -- a phone, a 7" and a 10" tablet -- opens the tabs of **the brand's own live server**, screenshots them, and frames each screenshot in a
template. The artifact `android-<brand>-store-images` holds exactly what Play Console's listing asks for:

```
phone/NN-<shot>.png  tablet-7/...  tablet-10/...   1080x1920, 1200x1920, 1600x2560: headline + text + the framed screen
feature-graphic.png                                  1024x500: logo, name, tagline, the Home screen peeking in (the "top splash")
icon-512.png                                         the 512x512 high-res icon, from brands/<brand>/icon.png
```

(`android-<brand>-store-raw` has the unframed screenshots and the per-step UI dumps -- read it first when a tab wasn't found. Download the images from the run's *Artifacts* list, check them against the live server's content, and upload them to Play Console's listing by hand.)

* **What is shot, and what it says** -- `store/listing.json` (a list of `shots`: the `page` whose tab to open, a headline, a line of text; `{app}` is
  the brand's `appName`; `tagline` is for the feature graphic). A brand overrides any key in `store/<brand>.json` (a brand's `shots` replaces the
  list). **Tabs are found by the page they open, never by title** -- the iOS app finds its tabs by `target`, and so does this: the tab bar and rail
  publish each tab's target as a resource ID (`tab-events`, `tab-posts`, ... from `AppTab.pageKey` in `Root.kt`), which `capture.py` reads from
  `uiautomator dump`, so a server that renames its tabs ("Happenings" for Events) changes nothing. A shot whose page the server's tab set doesn't
  have is skipped with a warning when it is `optional`. (`tab`, a list of titles, is only the fallback for an app build that doesn't publish its
  tabs' pages.) The first shot is Home. The brand color is read from the app's top bar in the first screenshot (override with `"primary": "#rrggbb"`).
* **The Accounts panel and its demo accounts** -- the second shot, "Connect to any Rellm, Mastodon or Bluesky server" (`"panel": "accounts"`), shows the Accounts
  panel. The job has no real account to sign in to (and none should be made on a live server), so that shot is taken with **demo accounts**: made-up ones
  (`core/.../accounts/DemoAccounts.kt`: a Rellm account on the app's server and another, a Mastodon one, a Bluesky one, all "Demo Dana"). They are turned on
  by a marker file (`rellm-screenshot-demo`) that `capture.py` creates in the app's private files directory with `run-as` -- possible only on a **debug**
  build, and `DemoMode` checks `BuildConfig.DEBUG` too, so a release build never has the job's mode (an admin can still turn demo accounts on by hand from the Accounts panel's Debug tab, "Demo Accounts", `Prefs.demoAccounts`: kept on the device, read when the app starts, so it applies at the next start; the tab stays while a run is on it, since the made-up accounts are nobody's admin) -- after the other shots, with the app restarted. In demo mode the
  accounts live in an `InMemorySecretStore` (the Keystore is never read or written), hold placeholder credentials that `AccountService(isDemo = true)` never
  sends (every token request reads as "no session" without marking anyone signed out, so no row flips to "sign in again"), and push, the inbox, media tokens
  and the server-recommendation import don't start. The app **labels it**: an orange "DEMO" badge in the panel's header and a "Demo accounts: made up for
  this picture" note at the top; `capture.py` reads the panel's UI dump and drops the shot if neither is on screen, so an unlabeled one is never kept. The
  Accounts button is found by its resource ID (`accounts-button`, `ACCOUNTS_BUTTON_TAG` in `Root.kt`). The iOS app's twin is `RellmCore/DemoAccounts.swift`.
* **The look** -- `store/screenshot.html` and `store/feature-graphic.html`: plain HTML/CSS, sized in `rem` (1rem = 1% of the image's width) so one template
  serves every size. Sizes, emulator profiles and rotation are in `scripts/store/storelib.py` (`DEVICES`; `android-store-images.yml`'s `profile:` lines must match -- a
  unit test checks).
* **How** -- `scripts/store/capture.py` drives `adb` (demo-mode status bar, `uiautomator dump` to find a tab, `input tap`, `screencap`);
  `scripts/store/compose.py` renders the templates with headless Chrome and flattens to the opaque RGB Play wants, failing on any image outside
  Play's limits (320-3840 px a side, long side at most twice the short, under 8 MB). Standard library plus Pillow. Run them locally the same way
  against any device or emulator: `capture.py --brand bullcity --device phone --apk app-debug.apk --out build/store`, then `compose.py --brand bullcity --out build/store`.
  `python3 -m unittest discover -s scripts/store` tests the logic (against a fake `adb`) and runs in the `test_core` job.
* **Because the shots are of live servers**, they show whatever is on the server that day -- including real people's posts and names. Look at the
  artifact before uploading it to Play; nothing uploads the images for you.
* **When a run fails**, the `android-<brand>-store-raw` artifact has `debug/<device>/`: `launch.txt` (what starting the app printed, and whether it was ever the
  focused window -- `capture.py` checks that rather than trusting `am start`, which exits 0 even when it fails), `logcat.txt` (the device log -- on a busy emulator only its last seconds) and `events.txt` (the events buffer, which keeps process starts, ANRs and
  crashes much longer), the UI dump of each step and a screenshot of the failure; the fatal lines of the log are also printed in the job log.
* **The first real runs** (on `main`, after #307) failed on all brands: the emulator booted and the APK installed, but the app never stayed in front. The
  first failure screenshot showed *"Pixel Launcher isn't responding"* (the settings `capture.py` applies right after boot reconfigure the launcher and a slow
  CI emulator can't keep up), so the device is now told not to show error dialogs (`hide_error_dialogs`), `settle_system` waits for a calm focus before
  launching, and a dialog that still shows is tapped away. **That was not the cause.** The next run's `events.txt` showed the app itself crashing about a second
  after every start -- `NullPointerException ... MutableStateFlow.setValue ... AppModel.kt:281` -- on a fresh install (no account signed in), which
  is also what a new user of the real app would have hit: `AppModel`'s startup `init` block ran `refreshAdminState()` inline, before `adminHosts` was
  initialized. The block now sits at the end of the class. The first runs may still need their waits (`settle_seconds`) or tab lookup adjusted.

## Push notifications (Firebase Cloud Messaging)

A new message or subscription note reaches the phone while the app is closed, like the web app's Web Push and the iOS app's APNs pushes. The
app registers its Firebase token with the server of every signed-in, switched-on Rellm account (`RegisterFcmDevice`; `UnregisterFcmDevice` for the
rest, on sign-out and when the Settings switch is off), and each server sends a *data* message through the FCM HTTP v1 API, which the app turns into a
notification (silent while the app is open -- the inbox stream has already updated the screen). A tap opens Messages. A build with no Firebase app
(the default: the four `firebase*` values in `brand.properties` are blank) has no push and works exactly as before.

**Per brand (the app side)**

1. In the [Firebase console](https://console.firebase.google.com/) create (or pick) a project -- one project can hold every brand's app -- and
   **Add app -> Android** with the brand's package name (`applicationId`, e.g. `org.rellm.app`). Skip the `google-services.json` download and the
   "add the SDK" steps: the app is configured from `brand.properties`, with no Google Services plugin.
2. From *Project settings -> General -> Your apps* (or the `google-services.json` you may download for reference) copy four values into the brand's
   `brand.properties`: `firebaseProjectId` (`project_id`), `firebaseAppId` (`mobilesdk_app_id`, `1:123456789:android:abc...`), `firebaseApiKey`
   (`current_key`, `AIza...`) and `firebaseSenderId` (`project_number`). They identify the app and ship in every APK; they are not secrets.
   (The `FIREBASE_PROJECT_ID`, `FIREBASE_APP_ID`, `FIREBASE_API_KEY` and `FIREBASE_SENDER_ID` environment variables override them for a build, e.g.
   a fork's own project.) Commit them and the next build has push. Optionally restrict the API key to the *Firebase Cloud Messaging* /
   *Firebase Installations* APIs and the app's package + signing certificate in Google Cloud.
3. Android 13+ asks for the *Notifications* permission the first time a signed-in account could use pushes (and the "Push Notifications" switch in
   the Accounts panel's Settings tab asks again, or points to the system settings, when it was refused). Before 13 pushes just work.

**Per server (the backend side)**

1. In Google Cloud (the Firebase project's own project), make sure the **Firebase Cloud Messaging API** is enabled, then in Firebase console ->
   *Project settings -> Service accounts* **Generate new private key**: a JSON file for a service account that may send messages (the default
   *firebase-adminsdk* account can).
2. Give the server that file's contents as `FCM_SERVICE_ACCOUNT_JSON` -- on Kubernetes, the optional secret `rellm-fcm` (the server deployments
   already read it; no change to them is needed):
   ```bash
   kubectl create secret generic rellm-fcm --from-file=service-account-json=./firebase-service-account.json
   ```
   and restart the server pods -- or let `rellm deploy native_push_keys -n <ns> --fcm-key <file>` do both (see
   [`deploys/README.md`](../../deploys/README.md#push-notifications-to-the-native-apps); it sets the Apple key too). Locally, put it in `backend/.env` (see `.env-example`). Unset, the server accepts registrations but sends nothing.
   **Or skip the secret and paste the file in the apps**: an admin can save it under *Sign In & Contact -> Firebase Push (FCM)* in the web app, the
   iOS app's server settings or this app's (*Accounts -> a server -> Server Settings -> Sign-in and contact -> Push notifications*, next to the Apple Push keys). It is
   write-only (the server only says one is saved, and its project/email), is checked to be able to sign before it is stored, takes effect within
   30 s on every replica without a restart, and replaces `FCM_SERVICE_ACCOUNT_JSON` entirely while it exists ("Remove saved key" falls back to
   the variable). It is kept in the database in plain text, like the other provider secrets.
   One project's key serves every brand's app in it; if the project also holds apps whose devices must not register here, list the allowed package
   names (comma-separated) in `FCM_ALLOWED_PACKAGE_NAMES`. **A server only notifies the apps registered in the Firebase project of its own
   key**, so a brand served by its own server (Bull City Social, Oak City Social) needs that server given the key of the project holding that
   brand's app -- the same project for all of them is simplest.
3. Never commit the JSON; the server reads it only from the environment, signs a short-lived OAuth token with it, and logs nothing but status and
   error codes (never tokens, payloads or message text). A device FCM reports as unregistered is dropped from the server's list on its own.

Try it: sign in, accept the permission, close the app and send yourself a message from another account (or have a fulfillment note added); the
notification arrives within seconds, and tapping it opens Messages.

## App Links (opening the server's links in the app)

The manifest claims `https://<serverHost>/post/*`, `/event/*`, `/auth/app/*` (the end of a browser sign-in, below), `/messages`, the home page and the app's top-level pages (`/events`, `/posts`, `/people`, `/about`, `/market`, `/media`, `/video`, `/videos`, `/audio`, `/images`) with `android:autoVerify="true"`. (An intent filter can't exclude a query, so the app lets a link to one of those pages that carries a query or fragment -- `/events?display=calendar` -- go on to the browser itself: `TabLinks.resolve` doesn't take it. A link to one media item -- `/#video-<id>`, `/#track-<id>`, `/#image-<id>`, `/#media-<id>` -- is the exception: `MediaLink` opens it on a page of its own.) For Android to make the app the
default handler (and so skip the "Open with" chooser) the **server** must prove the app is its own: it serves `/.well-known/assetlinks.json` built
from the `ANDROID_APP_LINKS` environment variable -- comma-separated `<package name>:<SHA-256 signing certificate fingerprint>` entries (repeat a
package to list several certificates), on Kubernetes the optional secret `rellm-android-app`, key `app-links`:

```bash
kubectl create secret generic rellm-android-app --from-literal=app-links='org.rellm.app:14:6D:E9:...:E5:71'
```

The fingerprint is the one of the key Google Play **signs the installed app with**: Play Console -> the app -> *Test and release -> Setup -> App
signing* -> "App signing key certificate" **SHA-256** (list the *upload* key's too if you sideload builds signed with it, and a debug key's for
local testing). Unset, the file is a 404 and links just open in the browser (and no password manager is told the app belongs to the server's
host). The same file carries the `get_login_creds` relation, which is what lets Android's autofill services (Google, 1Password, ...) offer the
logins saved for the server's host in the app's sign-in form -- and for **every brand's host** (`docs/branding/brands.txt`): the build writes an `asset_statements` resource, declared in the manifest, with a `get_login_creds` statement per brand host, so Google/1Password can offer `bullcity.social`'s login in the Rellm app, *if* each of those servers' `assetlinks.json` names this app (the same `ANDROID_APP_LINKS` on all of them). The match is on the hosts declared at build time, not the typed Server field: a server that isn't on the brand list gets no suggestion, which is what "Sign in from <server>..." is for. A new brand is one line in `brands.txt` (the username and password fields declare `ContentType.Username`/`Password`, and a
successful sign-in commits the form so the manager offers to save it). Check it with
`curl https://<serverHost>/.well-known/assetlinks.json` and `adb shell pm get-app-links <package name>` (state `verified` for the server's host).

**Pages the server has no tab for.** A link to one of those pages -- `/audio` on a site with no Audio tab -- shows a *dynamic tab* for it, named after
the address (`/audio` is "Audio", `/videos` is "Videos"; `TabLinks` in `:core`, `AppModel.openTabLink`): it stays for the session, at most three
(the oldest goes first), and is dropped once the server has a tab of its own for the page. A link to a server tab's own address (a custom path,
a pinned post or profile tab) or to the home page selects that tab; any other address stays in the browser, as does a page of *another* server (the tabs are the app's own server's navigation). `/video` and `/videos` are one page, so one tab; tabs keep their pushed pages and the selection by id when the bar changes (`Nav.tabsChanged`, `TabLinks.carryOver`).

**Sign in from the server's own page** (`core/.../accounts/FederatedCrypto.kt`, `AccountService.beginBrowserSignIn`/`finishBrowserSignIn`, `AccountsPanel.kt`;
the web app's "Sign in from <server>" counterpart, documented under *Federated Authentication* in `protos/rellm.proto`): in the add-account form's Rellm tab a
known server gets **"Sign in from <server>..."**. It makes a one-time secret (PKCE), keeps it in a Keystore-encrypted store (15 minutes), and opens
`https://<server>/auth/to/<public key>@<this app's host>?app=1&code_challenge=<the secret's hash>` in the **default browser app itself** (not a Custom Tab), so the password is typed there at the
server's real address, where the password manager matches it by host, and never reaches the app. The page ends with an "Open the app" link to
`https://<this app's host>/auth/app/<code>.<server>`, which the manifest's verified link filter delivers to `MainActivity`: the app refuses it unless it
names the server asked for, trades the one-time code and its secret there for a session (`RedeemSignInCode`) and adds the account. A server from before those
codes ignores the hash and hands over the session's tokens encrypted to the link's one-time P-256 public key instead, which the app still reads (tested against
a payload made by the web app's own WebCrypto code, `FederatedCryptoTests`). **"Sign in Via Webview"**, a second button shown only while the admin Debug tab's switch of that name is on
(off by default, kept on the device), shows the same page in a small `WebView` in a globe tab of the Accounts panel (just right of the first tab, only while a web
sign-in is under way; only that server's https pages, the return link intercepted, cookies and storage cleared on close) under the warning "Entering important
passwords in WebViews is always a bad idea, in any app." in the error color. The UI has only been compiled by eye (no Android SDK in the cloud sandbox).

## Parity with the iOS app

What the Android UI shares with iOS (each part follows the iOS app's rules, which follow the web app's):

* **Accounts panel**: horizontally scrolling server chips and a vertical, reorderable list of account chips in each server's colors
  (switch, up/down arrows and drag, sign out), expandable rows with *View Profile*, *Edit Profile*, *Server Settings* (admins), storage,
  subscriptions and AI models; Rellm / Mastodon / Bluesky add forms in sliding tabs; Settings and (admin) Debug tabs.
* **Messages panel**: unread counts and dots, messages marked read after 3 s on screen (long-press for *Mark as unread*), tags
  to approve, Subscriptions and Fulfillment threads with notes, a new-message composer, and the nav button's four corner badges.
* **Shell** (the iOS app's look, with Android parts): the Countabilibar is pinned under the app bar (`TopBarAccessory`; its chips take the iOS app's colors: a checkbox in the server's navigation color, the chip filled with that color while its people are listed), which eases its color and
  lifts once the page under it is scrolled; Accounts / Messages / Starred / Create drop from under the bar as a springy card over a dimmed page
  (back, a tap outside -- not for the composer, which has its own close button -- or a drag on the handle closes it); a sideways swipe on a
  tab's page moves to the next/previous tab (the page follows the finger, rubber-bands past the ends, and whatever scrolls sideways itself --
  the calendar, photo pager, chip rows -- takes the drag first); the bottom navigation is a floating pill holding every tab in one sideways-scrolling strip (as iOS's `TabStrip`: centered
  when they fit, the ends fade when they don't, and the selected tab scrolls to the middle -- no "More" overflow); scrolling chip rows fade at their
  edges. Links to this server's `/post/`, `/event/` and `/messages` open in the app (the filter claims `autoVerify`; Android 12+ makes the app the links'
  default handler once the server publishes `/.well-known/assetlinks.json` naming the app's signing certificate -- see
  [App Links](#app-links-opening-the-servers-links-in-the-app) -- and until then opens them in the browser unless the reader turns on "Open
  supported links" for the app), and text, links, pictures and videos shared to the app start a post.
  Each tab's first page shows the tab's icon at the left of the bar (Home: the server's logo). From 700 dp wide the bottom pill becomes a
  sidebar (a navigation rail) whose tabs scroll when there are more than fit, with Accounts at its foot and a button at its top that folds it
  to just the icons, as a sideways swipe on it does, following the finger (remembered; it is always there, so the top bar carries none of its buttons); with a keyboard, Ctrl+1...Ctrl+9 open the first nine tabs and
  Ctrl+Shift+S opens or folds the sidebar (the iOS app's Cmd+1...9 and Ctrl+Cmd+S).
* **Media**: the Video, Audio and Images tabs read every server that is on (`MediaFeedState`: per-server paging, a failed server named, a search
  merged by rank), Video and Images also the videos and pictures in Mastodon and Bluesky posts and Audio the tracks in Mastodon ones (`FederatedMedia`), under a
  Countabilibar; a video's card is the shape of the video, as far as the page has room (`VideoShape`); the Media tab has Video / Audio / Images / My Media sections; image tiles are captioned (title, author, server); the photo
  gallery has a details panel and loads more as the end nears; a file is fetched by the app and handed to the share sheet -- the account's
  token never goes into a link given to the browser; My Media has upload, kind filter and per-item *Play Next* / *Add to Queue* / *Edit Details* / *Copy Link* / *Delete*.
* **Calendar preview**: tapping an event in the calendar opens its card between its neighbors' (`EventCalendar.previewWindow`), with
  previous / next and a slider.
  A swipe down from a card scrolled to its top pulls the preview down and closes it past 110 dp or a flick.
  **Group Crowded Events** (the layers button right of the calendar's filter, on by default, `Prefs.groupsCrowdedEvents`; the iOS rules, `EventCalendar.timeGridDay(date, events, groupingAbove)`):
  in the week (2 lanes) and day (4) a block stands for events at about the same time (starting within 10 minutes of the first, ending within
  30) or, on a crowded day, for those starting in the same 30 / 60 / 120 / 240-minute stretch; it reads "N events" and opens the preview with
  just those events, the first at the left edge. The all-day strip shows three chips and "+N more" (which opens the rest). Tapping beside or
  between the preview's cards closes it. Only midnight-to-midnight events are all-day; an event that runs past midnight (7 PM to 7 PM the next day) is a timed block on each day it
  is on, clipped to the day and grouped per day, and the hours open at the earliest event that starts in the days shown (`TimeGridDay.firstStart`). `:core:test` covers the layout (`CrowdedEventGroupingTests`); the Compose side has only been compiled-by-eye.
* **My Media choosers**: the profile picture, server logos and a navigation tab's icon are picked from the account's images in one single-select
  dialog (`MediaChooserDialog`, rules in `MediaChoice`: logos and tab icons must be public); several photos can be picked to upload at once, all go to My Media and the reader taps the one to use (one photo picked is chosen by itself). A tab holds an emoji *or* an image.
* **Tab scrub**: press and hold the bottom bar for ~0.16 s, slide to preview a tab (the page follows) and lift to open it.
* **Playback**: one `VideoCenter` / `PlaybackCenter` for the whole app -- inline players (in posts, on event cards and on the Video page) that grow to full screen and move to a mini player when scrolled away and
  to system Picture in Picture when the app is left, one queue for audio and video (reorder, remove, Play Next, Add to Queue) with notification and lock-screen controls for the audio, and silent looping
  `gifv` clips.
* **Home** is one page: a single search, one merged Countabilibar (mixed event / post / person counts), pinned posts, the events strip
  and the posts feed. **Events** have List / Grid / Calendar (month, week, day) with the started-or-long filter.
* **Profiles**: follow states (Follow, Follow Back, Requested, Following / Friends), follower / following / friends lists, follow-request
  approval, contact details, federated Rellm profiles (linked Mastodon / Bluesky accounts, cross-checked, with unverified warnings),
  Posts / Events sections, Share and Open in Browser. **Edit Profile** covers picture, username, bio, privacy, email / phone with
  verification and sign-in use, password change, signed-in devices and account deletion.
* **Composer** for posts, events and messages: post as any account (Rellm, Mastodon, Bluesky), visibility, attachments (photo picker, file
  picker or your library, uploaded with progress), tags, event dates and time zone; **My Media** uploads and manages the library.
* **Event pages**: occasion picker, RSVP form (guests, private note, approval state, attendee lists) and, for the owner, the *Manage*
  tools: edit, time and place, RSVP settings, recurring occasions, delete occasion / event. **Post pages** have edit (with visibility), tags,
  moderation and delete.
* **Sign-in by text or email code** (when the server offers it): the Rellm add form has Password / Text / Email method chips, a consent line, a
  resend countdown and the code step, over the same two-phase `Login` (`ContactAuth`/`signIn` in the core); a non-expiring refresh token is stored as
  for a password.
* **Signed-in devices**: the Sessions page lists every account's sessions; an admin also gets an **Admin** tab (`GetAccountSessions`, polling every
  10 s, folded accounts, "more" note).
* **Stars and saves**: the star and bookmark on every post, event date and media item go to one place -- the account on its own server or
  network (a favourite/bookmark on Mastodon, a like/saved post on Bluesky), else the first Rellm account, else (a post's star only) this
  device -- shown at once, taken back with a message if refused. Counts add up every server that is switched on, and a post's page lists who
  starred it. The rules are `StarsAndSaves.kt` in `:core`; My Media has *Starred* and *Saved* lists.
* **Starred**: this device's stars, a *Server* tab (every account's stars) and *Saved* (every account's saves), posts, events and media mixed.
* **Messages stream**: one `StreamInbox` gRPC-Web stream per signed-in account (a snapshot, then an event per change), reduced into the panel's
  data -- nothing polls while it is live, and opening the panel reads nothing. It reconnects the way the web app's does: a stream that
  delivered is reopened at once, resuming from its cursor; one that didn't backs off 1 s ... 30 s; `too_many_streams` waits a minute; an
  `Unauthenticated` end checks the token first; a connection silent for 75 s is dropped. Streams close after a minute in the background and
  resume when the app is back. A server without `StreamInbox` (and pulling the panel down) uses the `GetInbox` snapshot instead.
* **Server settings** (admins): everything the web app's Server Information page edits except the custom CSS -- About; Theme (colors, the four
  logo slots, the navigation-tab editor with reordering and the Home page choice); each feature's defaults; Search; default permission sets;
  Sign-in and contact (ways to sign up/in, private accounts, contact methods, text-message and email providers with their keys); Market and
  payments (Stripe, the App Store and connecting to App Store Connect); Federation (Rellm, Mastodon and Bluesky servers, Facebook, X); CDN; Cluster.
* **Profiles by identity**: the Accounts panel's *View Profile* opens a Rellm account by its user id (read as that account while it is on and
  signed in, else without it -- also if its session turns out to be over), a Bluesky one by its DID; a rename can't open someone else. A
  profile with several linked accounts on one server pages each account on its own (`m:2,-,0`: a timeout retries the same page, a private
  or missing account is dropped), and every refresh re-reads each link's backlink (a link whose host isn't a server address is never asked).
  Such a merged page is only safe down to the *newest-reaching* account that still has pages (`SourceFeed.unfinishedAuthors`), and a post at
  the frontier itself waits for the next page (a tie could sort above it).
* **Private destinations** (`DestinationPolicy`, as on iOS): a host that arrives in someone else's data -- a profile's linked profiles, the
  backend a server names at `/backend_host`, a redirect -- is contacted only when it is a public name (no IP literals, single-label or
  reserved names such as `localhost`, `*.local`, `*.internal`; a check on the name, not DNS). The app's own server and the servers the
  reader added or signed in to that are switched on (`AccountBook.approvedRellmServers`; a server only the recommendations added,
  `autoAddedServers`, doesn't count until signed in to) are always allowed, at their port. An unapproved private address is sent nothing at
  all (its chip says "Private address: add it to read it"). Where the connection is made, every address on the reader's network -- a
  public-looking name that resolves there (DNS rebinding included: the very address the socket connects to is judged), or an IP literal --
  is refused unless the reader approved that exact authority, `host:port` (`PrivateAddressGuard`, checked in each socket's `connect` by
  `GuardedSocketFactory`; `NameKeepingDns` keeps the name on each address; refusals are `PrivateAddressRefusedException`, a name that doesn't
  resolve is not one). Approved: the servers above, the reader's Mastodon accounts' instances and the instances they added to read (not one
  only the recommendations added, `autoAddedMastodon`), their Bluesky accounts' PDS (`AccountBook.approvedNetworkHosts`) -- and, per request
  (`HttpRequest.privateApproved`, that URL's authority only, never a redirect elsewhere), an approved server's gRPC ports and the sibling backend
  an approved *private* frontend names (`RellmServerClient.mayUsePrivateAddresses`), and the server or Mastodon instance the reader is signing
  in to. A Bluesky PDS found through a DID is no approval. A connection a standing approval allowed is closed when it is withdrawn. The
  device's own HTTP proxy is allowed (`SystemProxies`). Images, video, audio, sharing and uploads use the same client. A public server can't
  name a private backend nor redirect there (`PublicRedirectsInterceptor`); signing in, creating an account and signing out approve the
  account's server for that call only (`approving`). What `RellmRpc` learned about backends and ports is dropped whenever the approvals
  change (`DestinationTrust.generation`); Events and People say why a server failed.
* **Read state**: a history read that began before a read/unread was written never puts its older state over it, and a failed *Mark as
  unread* shows its error. (A conversation is open in only one place on Android -- the Messages panel -- so the iOS app's covered-thread and
  shared-ledger handling for a popover plus its maximized page has no counterpart here.)

## Differences from the iOS app

* **Market** lists the server's products (server picker, your subscriptions, stock) and sends you to the web to buy: the server has no
  Google Play Billing (and the iOS app's Apple purchases are an App Store mechanism); nothing is sold in-app. An admin manages the products here as on the web and iOS: add, edit, delist, and create, price and
  check them in the App Store.
* **Glass**: the iOS bars are Liquid Glass (blurred, translucent); Android's are solid bars in the server's colors, since Compose has no backdrop blur
  without a library. The panels are top-anchored cards rather than Android's usual bottom sheets, to match iOS.
* **Year view**: neither app has one yet (the web app does).
* **Server settings** leave the custom CSS to the web app, as the iOS app does.
* **Not ported yet**: Android's system Picture in Picture can't browse the app while a video floats, so scrolling a
  playing video away uses the in-app mini player and PiP starts when the app is left.
* **Never run on a device in the build environment**: the code is compiled, linted (`lintDebug`), built as release bundles for several
  brands and unit-tested (core) but UI behavior is untested -- expect polish fixes after the first run.
