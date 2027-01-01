# Rellm GitHub Workflows
## Server CI
The `server_ci_cd.yml` workflow a multi-phase CI/CD process:

It is skipped when a push/PR changes only `frontends/ios/**`/`.github/workflows/ios.yml` and/or `frontends/android/**`/`.github/workflows/android.yml` (each native app has its own workflow), or only Claude Code configuration (`CLAUDE.md` files and everything under `.claude/`). `docs/branding/**` is not ignored, since the e2e videos use it. Nothing CI runs may live under `.claude/` (the e2e job's static server for the SPA is `e2e/serve_spa.cjs` for that reason). Nothing requires this workflow as a status check, so a skipped run blocks no merge (if a required check is ever added, switch to a path-filter job instead of `paths-ignore`).

1. Built the Elm web UI and Rust server binaries concurrently in different jobs and cache their outputs.
   * Also, start tests here. But do not block step 2.
   * The `e2e_videos` matrix (main, the `claude/awesome-maxwell-5wc7z5`, `claude/charming-keller-fh3cu9` and `claude/messaging-panel-streaming-uxwhor` branches only) records the four "Pure CI" videos of the end-to-end run (phone/desktop, light/dark; see `e2e/README.md`), and keeps a video table with embedded previews up to date in the PR description (`e2e_video_report`). Nothing deploys on them; only the GitHub release (step 7) waits for them, attaches the videos and links them. Re-running the release job keeps the tag it pushed and updates the existing release. If a newer release is already out (a re-run of an older run), it isn't marked latest, the Homebrew formula push is skipped, and no deploy runs over it (the job passes without deploying, with a warning on the run): each deploy and Homebrew job checks for itself (`scripts/check_newer_release.sh`), so re-running just one of them is covered too. The apply script also never puts an older build over a newer one that's running (`scripts/apply_backend_manifests.sh`), which covers the deploys that happen before a release exists. If the Jonline.io server deploy skips that way, the release isn't marked latest and nothing goes to Homebrew or production. To roll back on purpose, run `rellm deploy set_backend_version <version> -n <namespace>` rather than re-running an old run; the warning (and the run summary) spells out those commands.
2. Assemble the Docker image from the cached build products and push to DockerHub.
3. Wait for any tests to complete.
4. Deploy to Jonline.io in a canary run.
5. Deploy to BullCity.Social and OakCity.Social.
6. Deploy the Preview Generator everywhere.
7. After the GitHub release is created, build a macOS (Apple Silicon) binary release and push an updated `Formula/rellm.rb` to the [jonlatane/homebrew-rellm](https://github.com/jonlatane/homebrew-rellm) tap (`create_homebrew_release`), so `brew install jonlatane/rellm/rellm` stays up to date.
8. Point the `latest` tag of the three Docker images at the release's build (`tag_latest_images`) and update their Docker Hub pages from `docs/dockerhub` (`update_dockerhub_descriptions`), unless a newer release is already out.
9. Also build amd64 and arm64 Linux binaries (statically linked against libpq) and assemble/upload a self-updating `rellm-<version>-linux.tar.bz2` release asset (`create_linux_release`), extractable on any Linux machine - see `docs/rellm_linux.sh` for the bundled `bin/rellm` launcher (`update`/`show_latest`/`cleanup_updates` commands).

## Server E2E Videos
`server_e2e_videos.yml` records the Jonline.io and Rellm.org Simulation videos (10, against the live servers). It is run by hand only (Actions -> "Server E2E Videos" -> Run workflow, for both or one); the videos are artifacts of the run and aren't attached to releases.

## iOS and macOS App
`ios.yml` builds the native iOS app in `frontends/ios` -- which is also a Mac app (Mac Catalyst) -- (only when it, `docs/branding` or the workflow changes): the Foundation-only core is tested on Linux, then every white-label brand under `frontends/ios/Brands` is generated and built unsigned for the iOS Simulator and for macOS on macOS. On `main` (and manual runs) a `testflight` job per brand archives both, signs automatically with an App Store Connect API key and uploads them to TestFlight -- it logs a notice and skips itself until the `IOS_*` secrets of the brand's `ios-<brand>` environment are set. See `frontends/ios/README.md` for the secrets and App Store Connect setup.

**Merging a PR cancels its own run.** A merge to `main` starts `ios.yml` on `main`, which repeats everything the merged PR's run was checking, so the `cancel_merged_pr_runs` job (Linux, first thing on a push to `main`; `scripts/cancel_merged_pr_runs.sh`, needs `actions: write`) looks up the PR(s) the pushed commit merged and cancels that PR's still-queued/running `ios.yml` runs -- sparing the `xcode-27` macOS runners. A run can only be cancelled whole, so the job first waits (polling every 20 s, up to 15 min) for the run's `Test core (Linux)` job to complete, pass or fail, and then cancels the rest; a run that finishes by itself meanwhile, or whose Linux job outlasts the wait, is left alone. A direct push to `main`, or a PR run that already finished, finds nothing to cancel. (Superseded pushes to an open PR were already cancelled by the workflow's `concurrency` group.) `android.yml` has no macOS jobs and is left alone.

## Android App
`android.yml` builds the native Android app in `frontends/android` (only when it, `docs/branding`, `protos` or the workflow changes): the pure-JVM core and the app's unit tests run, then every white-label brand under `frontends/android/brands` is linted and built (debug APK + unsigned release bundle). On `main` (pushes and manual runs of `main` only) a `play` job per brand signs the release bundle with that brand's upload key and uploads it to a Google Play track with `scripts/play_upload.py` (standard library only) -- it logs a notice and skips itself until the `ANDROID_*`/`PLAY_SERVICE_ACCOUNT_JSON` secrets of the brand's `android-<brand>` environment are set (set them only there). See `frontends/android/README.md` for the Play Console and GitHub setup.

## Test coverage
The README's "Test Coverage" badges are line coverage of each language's tests -- for the native apps, of the core and the UI apart -- measured by the workflow that runs them anyway and counted the same way for all (`scripts/coverage.py`; `LANGUAGES` there says which directories count). No outside service or GitHub App is involved: the numbers live on this repository's `coverage-reports` branch, and shields.io only draws the badges from it.

| Language | Where | With |
|---|---|---|
| Elm | `server_ci_cd.yml`, `elm_coverage` | `make coverage` in `frontends/elm-spa`: elm-test-rs on a copy of the code instrumented by `elm-instrument` (`coverage/run.cjs`) |
| Rust | `server_ci_cd.yml`, `test_rust_binaries` (embedding features), summarized by `rust_coverage` | `cargo llvm-cov` |
| iOS/Swift | `ios.yml`, `test_core` and `ui_tests`, put together by `coverage` | `swift test --enable-code-coverage` on Linux, and Xcode's coverage of the UI tests (`frontends/ios/UITests`) in a simulator |
| Android/Kotlin | `android.yml`, `test_core`, summarized by `coverage` | Kover, for `:core` and `:app` (whose UI tests run on the JVM with Robolectric) |

- **On every PR and push**, each measuring job prints its numbers, by directory, on the run's summary page.
- **On `main`**, each workflow's `publish_coverage` job pushes *its own* languages to the `coverage-reports` branch and remakes the "overall" badge and the branch's README from everything there. So a merge that only runs `ios.yml` changes only the Swift number, and the others stay at their last run (the branch's README says which commit each is from). No build, release or deploy waits for any of it: in a test job that one does wait for, the steps that write a report can't fail the job, and the job that reads the report fails instead. An older run that finishes late doesn't replace a newer one's numbers.
- **What counts**: lines of our own code with something on them besides punctuation or comments. Left out: generated code (the protos' bindings) and tests. A line that ran in any of a language's test runs ran. The iOS UI tests count for `RellmCore` too; they read a live server, so what they cover can move a little between runs.
- The end-to-end tests (`make test_e2e`) aren't counted: they run the release builds, which aren't instrumented.
- shields.io and GitHub cache badges, so a new number can take some minutes to show.

## Protobuf Consistency Check
Ideally, this check should build all the protos and docs (i.e. `make` from the root of the repo), and error if any files changed A general protobuf consistency check `proto_consistency.yml` that could use more test coverage.

