# Full-stack end-to-end tests

`make test_e2e` (repo root, or `make -C backend test_e2e`) boots **two real Rellm servers** and tests them -- and the
real Elm SPA -- against each other. Nothing is stubbed.

- **Isolation:** each server has its **own database** on the shared local Postgres (`rellm_e2e_a`, `rellm_e2e_b`) and its **own
  bucket** on the shared local Silo (`rellm-e2e-a`, `rellm-e2e-b`), separate from `rellm_dev`/`rellm_test`.
- **Addresses:** each server binds its own loopback address (`RELLM_BIND_ADDRESS`: `127.0.0.2`, `127.0.0.3`), so both keep the
  standard ports (80 and 8000, which the website and gRPC share) and clients need no port configuration. `127.0.0.1` is left free: it is
  `localhost`, the Elm app's own origin.
- **`multi_server.cjs`** (backend, plain gRPC-web from Node): both servers answer, the same username can be created on each,
  each lists only its own posts, and a user created on one cannot log in on the other.
- **`browser_multi_server.cjs`** (Playwright): the Elm SPA is told about both servers (the state the Accounts panel persists),
  and the Posts page must show each server's post, with one Countabilibar entry per server.
- **`auth_session.cjs`** (backend, gRPC-web): the access/refresh token lifecycle as a client lives it -- a non-expiring refresh token
  is never rotated or shortened however often it is used; one with a requested expiry works until then, is renewed in
  place when used near its end (same token, expiry pushed out: one token per device), and once expired is refused for good along with its access tokens; a bad access token
  fails `invalid_auth_token` and a bad refresh token `not_authorized`; changing your own password needs the current one and signs out every other session but not
  the one that made the change; the sessions list marks the caller's device, and signing out (one session, every other, or this one) ends
  exactly those and only the caller's own; each session is named for its device (what the client sent, else described from the request's
  `User-Agent`, plus " via <host>" when the browser's `Origin` is another frontend than the server's own; a refresh from another frontend moves it) and can be renamed (the current one by default, another by id, never someone else's, at most 100 characters); every session
  has a last active time that advances when an access token is minted for it, and an admin (made with `E2E_DATABASE_URLS`, which `run.sh`
  exports) can list every account's sessions most recently active first -- no one else can.
- (`auth_session.cjs` also checks that five wrong passwords lock password login for an account -- even against the right one -- and that a name nobody has is answered and limited the same way. So does the one-time code of a federated sign-in: no
  tokens with it, one session, only for the right verifier, once.)
- `browser_auth_session.cjs` also signs in from one server's own page (`/auth/to`) to the other's site, with that code and with the encrypted
  tokens of the flow before it. Playwright answers the browser's `https://<host>` requests from the servers, since that flow demands https.
- **`browser_auth_session.cjs`** (Playwright): the Elm SPA signed in with stored tokens in various states -- an access token the
  server rejects is refreshed without asking for the password; only a rejected *refresh* token flags the account as needing it;
  an unreachable server leaves the account alone; an idle app renews tokens before they run out; removing an account in the app ends its session on
  the server; the profile page lists the owner's devices and signs them out, and Reset Password asks for the current password; the `/sessions` page lists each
  device by name with this one marked first, renames a device (checked on the server), and signs out one other device or all of them, also for a *disabled* account (under its avatar, username and real name); the Accounts panel's "Manage Sessions..." link is there with any account, even only a disabled one, and absent with none; an admin's Admin tab lists every account by last activity, folded and read-only, follows the server as accounts
  become active (the account *slides* to its new place, checked by sampling its position frame by frame); the tab and server are in the URL
  (`?tab=admin`, `&server=host`, kept over a reload, ignored when the reader isn't an admin there) with a server selector for an admin on two servers, and the refresh spinner never shifts the controls beside it; and the Pure CI video has a
  session-navigation section (My Sessions and Admin tabs, renaming, polling controls, devices signing in while the page is open).

- **`inbox_stream.cjs`** (backend, gRPC-web streaming): `GetInbox` and `StreamInbox` -- a new stream starts with a snapshot (and a cursor) and then stays quiet; a message sent to a user arrives on their stream (and the sender's, not a stranger's) within a few seconds as an unread MESSAGE event, and marking it read arrives as another for the same message; `GetInbox` agrees; a stream resumed from the last cursor gets only what changed since, with no snapshot; a permission change (promotion to Admin) arrives on the open stream as a fresh snapshot, and resuming across one starts with a snapshot; a session signed out while its stream is open ends the stream `Unauthenticated` with nothing more delivered; a bad access token ends it `Unauthenticated`, a ninth stream for one user `ResourceExhausted`. (New accounts can't read personal messages, so both inbox scripts grant `READ_PERSONAL_MESSAGES` in the first server's database via `E2E_DATABASE_URLS`, which `run.sh` sets.)
- **`stars.cjs`** (backend, gRPC-web): stars and saves of a post and a media item of another server, and what each server counts, lists and refuses. `stars_lib.cjs` is what it shares with `browser_stars.cjs`.
- **`browser_inbox_stream.cjs`** (Playwright): the Elm SPA's Messages panel is fed by one inbox stream and never polls -- one `StreamInbox` call and no `GetMessages`/`GetTags`/`GetMarketSubscriptions` after startup; a message sent to the user lifts the nav button's unread count (top-right) with no request from the page, and the panel shows it; page changes fetch nothing; a tab hidden for over a minute lets go of its stream (a message sent meanwhile doesn't show) and catches up through a new stream when shown again.
- **`browser_stars.cjs`** (Playwright): in the Elm SPA, an account of the first server stars and saves a post and an image of the second: the count goes up at once, each tap is one request to the account's own server, the media viewer has the same buttons, and after a reload the Starred panel (posts and media in one list, last starred first), its Saved tab and My Media's Starred and Saved tabs list them; a visitor sees the star only while the first server is switched on.
- **`media_upload.cjs`** (backend, HTTP): a file uploaded in chunks -- in any order, one sent twice, finished twice -- comes back whole, and what is refused: a wrong chunk, someone else's upload, a file over the storage limit, one request over 250 MB.
- **`browser_media_upload.cjs`** (Playwright): a 40 MB file in the Elm SPA goes in chunks, a chunk whose connection drops is sent again, leaving the page doesn't stop it, canceling does, a server from before chunks gets it whole, and a refusal is shown in the server's words.

## Running it

Prerequisites: Postgres and Docker (Silo runs as `pgsty/silo`, the same container as `make local_object_storage_create`),
`backend/.env` (`cp backend/.env-example backend/.env`), and `protoc`. The target creates the e2e databases and buckets
itself (`local_e2e_db_create`, `local_e2e_object_storage_create`, also runnable alone as `make local_e2e_create`).

```
make test_e2e                       # backend checks; the browser half too if frontends/elm-spa/public/dist exists
E2E_BUILD_ELM=1 make test_e2e       # build the Elm SPA first (`make -C frontends/elm-spa build`)
```

| Variable | Effect |
|---|---|
| `E2E_BUILD_ELM=1` | build the Elm SPA first. `E2E_ELM_BUILD_CMD` overrides the command: in the Claude cloud sandbox use `.claude/skills/elm-sandbox/check.sh build` |
| `E2E_SKIP_BROWSER=1` | backend checks only (no Elm build or Playwright needed) |
| `E2E_SKIP_BUILD=1` | reuse `backend/target/debug/rellm` |
| `E2E_ELM_PORT` | port for the static Elm server (default 1234) |
| `E2E_SCREENSHOT=path.png` | save a screenshot of the Posts page |

In the Claude cloud sandbox, build the Elm SPA with `.claude/skills/elm-sandbox/check.sh build`:
`E2E_BUILD_ELM=1 E2E_ELM_BUILD_CMD=".claude/skills/elm-sandbox/check.sh build" make test_e2e`.

The browser half needs Playwright (`npm i playwright && npx playwright install chromium`; already present in the Claude
cloud sandbox). Server logs go to a temp directory and are tailed when a run fails.

Linux treats all of `127.0.0.0/8` as loopback. On macOS only `127.0.0.1` exists by default: add the aliases first
(`sudo ifconfig lo0 alias 127.0.0.2 up; sudo ifconfig lo0 alias 127.0.0.3 up`). Binding port 80 needs root on Linux
(as it already does for `make run`); without it the gRPC checks still work.

## Videos

CI also *records* browser sessions of the same stack: 14 videos in three scenarios, each at a phone (390x844) and a small
desktop (1024x640) size (the Rellm.org one also at a wide 1440x810), each in light and dark mode. They live in `e2e/video/` and run through the same `run.sh` (same servers, same Elm build), which
serves the SPA from the first server's address so that server is the page's own ("main") server:

| Scenario | Servers | What it shows |
|---|---|---|
| `pure_ci` -- **Pure CI** | 2 | Both servers branded (colors, "🥇CI Server 1" / "🥈CI Server 2"); on CI Server 1 only: the demo admin logs in, edits their profile (picture `docs/branding/rellm/emblem.png`, real name, bio), creates/finds/opens/edits a post and an event, a regular user is created and comments, then the admin (switched back to via the Accounts panel) tags that user in the post and the event; then the live **inbox stream**: another device messages the admin and the ✉️ badge rises by itself, the panel already has the message (no fetch), a second message follows live, reading the thread clears the badge, and moving around the app opens no further stream; then the Sessions page. A *test*: a failing step fails the run. |
| `jonlineio_sim` -- **Jonline.io Simulation** | 1 CI server + the real Jonline.io | The CI admin turns on the debug option "Switch main server by tapping servers", adds Jonline.io's *backend* server (`jonline.io.getj.online`), taps it to make it the main server, tours its top nav and some posts, creates two throwaway users *at Jonline.io* (primary author, tagee) and repeats the post/event/comment/tag flow. **Cleans up after itself:** the last step (which runs even after a failure) deletes the two throwaway users from the live server -- deleting a user deletes their posts, events, replies and tags with them (an event's container posts are soft-deleted like a post: no author, title, text or tags). A run that is cancelled or crashes can't clean up, so the server binary `ci_cleanup` (`backend/src/bin/ci_cleanup.rs`, shipped in the server image as `/opt/ci_cleanup` and as `rellm ci_cleanup`) sweeps leftovers on the live server: it deletes only `ci_author_<id>`/`ci_tagee_<id>` users that sign in with the CI password and are over 30 minutes old (`--dry-run`; `--all` ignores the age, `--older-than-minutes N` changes it). It also runs as a background job every 30 minutes (random offset, `backend/background_jobs.sh`), so cancelled runs clean up after themselves within the hour. The live servers are added by their *backend* hosts because the frontend hosts sit behind Cloudflare, which can block a GitHub runner's gRPC-web calls. Jonline.io is live and runs another protocol version, so a step can fail for that reason alone (it is logged and shown in the video); nothing waits for this video. |
| `rellmorg_sim` -- **Rellm.org Simulation** | 1 CI server + the real rellm.org | The same as the Jonline.io one against Rellm.org (added by its backend server, `backend.rellm.org`), which runs the "Standard Side Navigation" custom CSS theme: from 1000px wide its top bar becomes a side navigation, which the extra **wide** (1440x810) video shows off while touring the tabs. |

```
E2E_VIDEO_SCENARIO=pure_ci E2E_VIDEO_VIEWPORT=phone E2E_VIDEO_THEME=dark E2E_VIDEO_DIR=$PWD/e2e-videos E2E_BUILD_ELM=1 ./e2e/run.sh
```

`E2E_VIDEO_PACE=0.3` shortens every deliberate pause for a quick local run, `E2E_SIM_REMOTE_HOST=127.0.0.3` (with
`E2E_SERVERS=2`) rehearses a simulation scenario against the second local server instead of the live one. Videos land in
`E2E_VIDEO_DIR` as `<scenario>-<viewport>-<theme>.webm` (`pure-ci-phone-light.webm`, ..., `rellmorg-sim-wide-dark.webm`), next to a
`failed-N.png` screenshot for every step that failed.

In CI each video is its own parallel job (recorded via `.github/actions/record-e2e-video`), uploading an
`e2e-video-<scenario>-<viewport>-<theme>` build artifact that is linked in the job summary. Two workflows record them:

- **`server_ci_cd.yml`: the four Pure CI videos**, on `main` (and the `claude/awesome-maxwell-5wc7z5`, `claude/charming-keller-fh3cu9`
  and `claude/messaging-panel-streaming-uxwhor` branches). Its `e2e_videos` jobs only need the build artifacts, so `test_e2e` --
  what deploys wait for -- is not slowed down. The GitHub release waits for them, attaches the `.webm` files as release assets and
  lists them with links. Re-running a video job re-runs the release job, which keeps the tag and updates the existing release.
- **`server_e2e_videos.yml` ("Server E2E Videos"): the ten simulation videos**, run by hand only (Actions -> Run workflow, for both
  simulations or one). They are not attached to releases.

On a pull request from one of those branches, every Pure CI leg also updates a "🎥 End-to-end videos" block in the **PR description**
with a link to its artifact (`.github/workflows/scripts/e2e_video_report.cjs`, which rebuilds the whole table from the run's jobs and
artifacts each time, so racing legs just correct each other). When all legs are done, `e2e_video_report` also makes time-lapse GIF
previews, publishes them on the `e2e-video-previews` branch (artifacts can't be embedded) and embeds them in the table.

`lib.cjs` is the recorder (caption bar and visible cursor drawn into the page, paced `click`/`type`/`say`, the step runner),
`flows.cjs` the UI flows (selectors are taken from `frontends/elm-spa/src` -- follow UI changes there). Servers are
prepared outside the recording: the demo admin is created over gRPC-web, granted Admin in the database, and each server is
branded with `brandServer` (`grpc_web.cjs`).

## Adding a server

Add its database and bucket to `E2E_DATABASES` / `E2E_BUCKETS` in `backend/Makefile` and run with `E2E_SERVERS=3`
(servers are lettered a, b, c...; addresses count up from `127.0.0.2`).
