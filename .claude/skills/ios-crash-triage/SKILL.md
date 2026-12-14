---
name: ios-crash-triage
description: Triage a crash report (.crash / App Store Connect / TestFlight) from the native iOS/macOS app in frontends/ios -- map the build number to a commit, read the log, decide what is knowable from the Linux sandbox, and ship a mitigation honestly labeled as one. Use whenever the user attaches a crash log or says the app crashes on a device.
---

The SwiftUI layer (`frontends/ios/Sources/RellmApp`) is only *compiled* by CI (macOS runners); nothing in the sandbox or CI ever launches it, so a crash first shows up in a TestFlight build on someone's phone. Linux can run `RellmCore` (`swift test`) and parse SwiftUI files (`swiftc -parse`), nothing more. Be plain about that in every report: "none of the SwiftUI has run on a device".

## 1. Pin down the build

- TestFlight builds upload **only on pushes to `main`**. The build number is the `GITHUB_RUN_NUMBER` of `.github/workflows/ios.yml`, so build N = the commit that run built. Find it: `gh api "repos/JonLatane/rellm/actions/workflows/ios.yml/runs?branch=main&per_page=100" --jq '.workflow_runs[]|select(.run_number==N)|.head_sha'`.
- Ask "which build did it start in?" -- the regression window is the PRs merged between the last good build and the first bad one, nothing before. Diff exactly that window (`git log --oneline <good>..<bad> -- frontends/ios`), not the whole recent history.
- The user may mention several builds and brands (Rellm, Jonline, ...). Check every log's `CFBundleVersion`/brand line; they are often the same crash.

## 2. Read the log

- Header: exception type (`EXC_CRASH (SIGABRT)`, `EXC_BAD_ACCESS`...), the crashed thread, and **whether any app frame (`Rellm`, `RellmCore`) is on its stack**. Compare registers and offsets across logs: identical values in logs from different builds mean one bug, not several.
- Crashed on a Swift concurrency worker with only runtime frames (`swift::AsyncTask::completeFuture`, `swift_task_*`, `__cxa_pure_virtual`) = a task finished against freed or corrupted memory. The stack names no culprit; the code that *started* the task must be found from the regression window and from what the user was doing (the tab they say they opened).
- Note what other threads show (parked relay/tunnel threads, URLSession) and how long after launch it happened; both narrow down which feature was live.
- A link to appstoreconnect.apple.com needs an Apple sign-in and can't be opened from here: ask for the `.crash`/`.ips` file attached.

## 3. Try to reproduce, but budget it

- A scratch Swift program in the scratchpad (never the repo) that copies the suspect's concurrency shape (task group + `Result` children, cancellation mid-flight, overlapping triggers) is cheap on Linux. Say clearly what it did and did not show: **Linux Swift 6.x is not the iOS runtime**, so a clean run clears nothing about a device.
- Don't churn: another model in the app using the *same* shape that never crashed (e.g. `PostsModel`'s group of `Result`s vs People's) is evidence against blaming the shape. Change only the path the user's trigger goes through.

## 4. Ship a mitigation, labeled as one

- Smallest change on the path the user hits that removes the suspect machinery (as `UsersModel.load` did: one detached task per server instead of a task group). Comment it in the code and in the owning `CLAUDE.md` paragraph as "a mitigation, not a proven fix; the cause was not reproduced outside the app".
- Open the PR with a Test plan that asks for a device check: install the next TestFlight build from `main` and repeat the user's steps several times. Never claim the crash is fixed before they say so.
- Cancellation belongs to the *question* (search, servers, accounts -- the model's generation), not to the view that triggered the work: a row's `.task` is cancelled by scrolling, which must not turn an in-flight page into a recorded failure. Requests are kept per ticket and cancelled when their feed is dropped (`UsersModel.cancelUnwanted`).
- If the mitigation doesn't hold, the next step is a diagnostic build (e.g. an in-process feature switched off) -- ask the user first when it weakens a protection (the address-checking relay does, for DNS rebinding).

## 5. Afterwards

Once the user confirms on a device, update the code comment and `CLAUDE.md` to say it was confirmed (build number), and that the cause is still the likely-but-unproven one.
