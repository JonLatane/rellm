# Rellm GitHub Workflows
## Server CI
The `server_ci_cd.yml` workflow a multi-phase CI/CD process:

1. Built the Tamagui Web (React), Flutter Web, and Rust server binaries concurrently in different jobs and cache their outputs.
   * Also, start tests here. But do not block step 2.
   * The `e2e_videos` matrix (parallel jobs, grouped by scenario: Pure CI, Jonline.io Simulation, Rellm.org Simulation) (main, the `claude/awesome-maxwell-5wc7z5`, `claude/charming-keller-fh3cu9` and `claude/messaging-panel-streaming-uxwhor` branches only) records 14 videos of the end-to-end run (Pure CI, Jonline.io Simulation and Rellm.org Simulation at phone/desktop (+wide) size, each in light and dark mode; see `e2e/README.md`), and keeps a video table with embedded previews up to date in the PR description (`e2e_video_report`). Nothing deploys on them; only the GitHub release (step 7) waits for them, attaches the videos and links them. The Jonline.io and Rellm.org legs are best-effort (`continue-on-error`).
2. Assemble the Docker image from the cached build products and push to DockerHub.
3. Wait for any tests to complete.
4. Deploy to Jonline.io in a canary run.
5. Deploy to BullCity.Social and OakCity.Social.
6. Deploy the Preview Generator everywhere.
7. After the GitHub release is created, build a macOS (Apple Silicon) binary release and push an updated `Formula/rellm.rb` to the [jonlatane/homebrew-rellm](https://github.com/jonlatane/homebrew-rellm) tap (`create_homebrew_release`), so `brew install jonlatane/rellm/rellm` stays up to date.
8. Also build amd64 and arm64 Linux binaries (statically linked against libpq) and assemble/upload a self-updating `rellm-<version>-linux.tar.bz2` release asset (`create_linux_release`), extractable on any Linux machine - see `docs/rellm_linux.sh` for the bundled `bin/rellm` launcher (`update`/`show_latest`/`cleanup_updates` commands).

## iOS App
`ios.yml` builds the native iOS app in `frontends/ios` (only when it, or the workflow, changes): the Foundation-only core is tested on Linux, then every white-label brand under `frontends/ios/Brands` is generated and built unsigned for the iOS Simulator on macOS. On `main` (and manual runs) a `testflight` job per brand archives, signs automatically with an App Store Connect API key and uploads to TestFlight -- it logs a notice and skips itself until the `IOS_*` secrets are set. See `frontends/ios/README.md` for the secrets and App Store Connect setup.

## Flutter Apps
Rellm also provides a single workflow for each Flutter native app (`flutter_android.yml`, `flutter_ios.yml`, `flutter_macos.yml`, and `flutter_wndws.yml`).


## Protobuf Consistency Check
Ideally, this check should build all the protos and docs (i.e. `make` from the root of the repo), and error if any files changed A general protobuf consistency check `proto_consistency.yml` that could use more test coverage.

