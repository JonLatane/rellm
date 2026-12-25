---
name: ios-crash-triage
description: Triage a crash report (.crash / App Store Connect / TestFlight) from the native iOS/macOS app in frontends/ios -- map the build number to a commit, read the log, decide what is knowable from the Linux sandbox, and ship a mitigation honestly labeled as one. Use whenever the user attaches a crash log or says the app crashes on a device.
---

The SwiftUI layer (`frontends/ios/Sources/RellmApp`) is only *compiled* by CI (macOS runners); nothing in the sandbox or in the checks on a PR ever launches it (a simulator run in CI can, section 3), so a crash first shows up in a TestFlight build on someone's phone. Linux can run `RellmCore` (`swift test`) and parse SwiftUI files (`swiftc -parse`), nothing more. Be plain in every report about what ran where: say what *you* could check in the sandbox (`swift test`, `swiftc -parse`, a scratch program) and that CI's macOS jobs are the only compile of the SwiftUI, and report any device result the user gives you separately, attributed to the build they tested -- "none of the SwiftUI has run on a device" is true only of changes nobody has installed yet, never of one the user has confirmed.

## 1. Pin down the build

- TestFlight builds upload from the workflow's `testflight` job, which runs on **pushes to `main` and on `workflow_dispatch` from any ref** (that one can also be limited to a single brand). The build number is the `GITHUB_RUN_NUMBER` of `.github/workflows/ios.yml`, so build N = the run with that `run_number`. Find it without a branch filter and page through (`per_page=100&page=N`) until the number turns up, then read **both** its `head_sha` and `head_branch`/`event`, and check that the brand's `TestFlight <brand>` job in that run actually uploaded (jobs skip without credentials): `gh api "repos/JonLatane/rellm/actions/workflows/ios.yml/runs?per_page=100&page=1" --jq '.workflow_runs[]|select(.run_number==N)|{head_sha,head_branch,event}'`.
- Ask "which build did it start in?" -- the regression window is what changed between the last good build and the first bad one, nothing before. Start from `git log --oneline <good>..<bad> -- frontends/ios docs/branding .github/workflows/ios.yml` (the app, the branding inputs and the build itself, all of which can change a binary), widen to the whole range if that explains nothing, and compare the two runs' Xcode versions and build settings when the source doesn't. Builds from a dispatched branch aren't ancestors of each other: diff their SHAs directly.
- The user may mention several builds and brands (Rellm, Jonline, ...). Check every log's `CFBundleVersion`/brand line; they are often the same crash.

## 2. Read the log

- Header: exception type (`EXC_CRASH (SIGABRT)`, `EXC_BAD_ACCESS`...), the crashed thread, and **whether any app frame (`Rellm`, `RellmCore`) is on its stack**. Compare registers and offsets across logs as *clues for grouping* reports: identical values in logs from different builds make one shared cause likely, but confirm it (symbolicate, compare the faulting addresses and the feature in use) before merging them into one bug.
- Crashed on a Swift concurrency worker with only runtime frames (`swift::AsyncTask::completeFuture`, `swift_task_*`, `__cxa_pure_virtual`): the observed fact is an abort inside the runtime as a task completed. A task finishing against freed or corrupted memory is the *hypothesis* it suggests, to be tested, not a finding. The stack names no culprit; the code that *started* the task must be found from the regression window and from what the user was doing (the tab they say they opened).
- Note what other threads show (parked relay/tunnel threads, URLSession) and how long after launch it happened; both narrow down which feature was live.
- A link to appstoreconnect.apple.com needs an Apple sign-in and can't be opened from here: ask for the `.crash`/`.ips` file attached.

## 3. Try to reproduce, but budget it

- A scratch Swift program in the scratchpad (never the repo) that copies the suspect's concurrency shape (task group + `Result` children, cancellation mid-flight, overlapping triggers) is cheap on Linux. Say clearly what it did and did not show: **Linux Swift 6.x is not the iOS runtime**, so a clean run clears nothing about a device.
- **A crash or freeze in the UI: run the app in CI's simulator before a second guess.** `#384` shipped two mitigations for a freeze, both aimed at the wrong code; one simulator run then named the cause in an hour. How it was done (the code is in `main`'s history, never in its tree):
  1. On your own branch, replace the body of `.github/workflows/ios-store-screenshots.yml` with a job that builds the app for the simulator and runs a script: `workflow_dispatch` only accepts a workflow file that exists on `main`, but runs the branch's version of it (`gh api -X POST repos/JonLatane/rellm/actions/workflows/ios-store-screenshots.yml/dispatches -f ref=<branch>`). Start from `git show 60990bc:.github/workflows/ios-store-screenshots.yml`, `60990bc:frontends/ios/Store/repro.sh` and `60990bc:frontends/ios/Sources/RellmApp/Native/Repro.swift`.
  2. Use the **device in the report** (`iPhone19,4` is the iPhone Duo, whose runtime CI has): an iPhone 11 Pro simulator never froze.
  3. Open the page with made-up data from launch arguments, on `-RellmScreenshotDemo 1`'s accounts. Leave the app with `simctl launch <udid> com.apple.Preferences`, which makes the system take its sideways snapshot.
  4. Give each suspect a launch argument that switches it off, and count what each measurement does per second. Process CPU that keeps climbing after leaving is the freeze; `sample <pid>` shows where. The suspects whose absence stops it, *and* a counter that runs away, name the cause.
  5. Put the fix behind an argument too, and run old and fixed in turn. Then revert all of it before the PR.
  - For slowness rather than a freeze, the runner is slow and noisy: time the variants shuffled within one launch, several rounds, and compare the main thread's CPU time as well as the gaps between frames. Variants timed one launch after another only showed how busy the runner was. Leave each one several seconds: opening *any* page stalls the simulator for over a second, so short windows run into each other, and a stutter of a few frames on a device may not show at all.
- **A watchdog kill (`0x8badf00d`) with the main thread in layout is a layout loop**: look for a measurement stored in state that lays out what it measures (`SettledMeasurement`), and suspect a rounding error (635.0 / 635.0000000000001) before anything subtler. iOS may stop saving reports of a repeated termination, so none appearing doesn't mean it stopped.
- Don't churn: another model in the app using the *same* shape that never crashed (e.g. `PostsModel`'s group of `Result`s vs People's) is evidence against blaming the shape. Change only the path the user's trigger goes through.

## 4. Ship a mitigation, labeled as one

- Smallest change on the path the user hits that removes the suspect machinery (as `UsersModel.load` did: one detached task per server instead of a task group). Comment it in the code and in the owning `CLAUDE.md` paragraph as "a mitigation, not a proven fix; the cause was not reproduced outside the app".
- Open the PR with a Test plan that asks for a device check: install the next TestFlight build from `main` and repeat the user's steps several times. Never claim the crash is fixed before they say so.
- Cancellation belongs to the *question* (search, servers, accounts -- the model's generation), not to the view that triggered the work: a row's `.task` is cancelled by scrolling, which must not turn an in-flight page into a recorded failure. Requests are kept per ticket and cancelled when their feed is dropped (`UsersModel.cancelUnwanted`).
- Don't add a Debug-tab switch for a mitigation by default -- the Debug tab already carries enough switches, and each one is code that must be kept and later removed. Ship the fix as the plain behavior; reserve a switch for something risky enough that the user would need to turn it off on a device *without waiting for another build* (a change to what a crash path does, a detection that may misread), and then say in the PR which switch it is.
- If the mitigation doesn't hold, the next step is a diagnostic build (e.g. an in-process feature switched off) -- ask the user first when it weakens a protection (the address-checking relay does, for DNS rebinding).

## 5. Afterwards

Once the user confirms on a device, ask which build they tested, then update the code comment and `CLAUDE.md` to say it was confirmed on that build (if they can't say, write that the build wasn't recorded -- don't infer one), and that the cause is still the likely-but-unproven one.
