# Test coverage

Written by CI on every merge to `main` (`.github/workflows/scripts/coverage.py`); don't edit it. Each language is measured by its own workflow, which runs only when something it builds changes, so each says which commit it was last measured at. This branch's history is the history of these numbers. Generated code isn't counted; the user interfaces are.

| | Coverage | Lines run | Lines | Measured |
|---|---:|---:|---:|---|
| Elm | 17.1% | 12,394 | 72,117 | 2027-01-02, [`6f36f83`](https://github.com/JonLatane/rellm/commit/6f36f8396b6e77aa5d13d7811259ffd79e8c3025) |
| Rust | 68.5% | 24,938 | 36,398 | 2027-01-02, [`6f36f83`](https://github.com/JonLatane/rellm/commit/6f36f8396b6e77aa5d13d7811259ffd79e8c3025) |
| iOS/Swift | 54.3% | 14,947 | 27,501 | 2027-01-01, [`a90660f`](https://github.com/JonLatane/rellm/commit/a90660f79336fa0dde36773ad76566e9a38c4d46) |
| Android/Kotlin | 57.6% | 9,072 | 15,738 | 2027-01-02, [`6f36f83`](https://github.com/JonLatane/rellm/commit/6f36f8396b6e77aa5d13d7811259ffd79e8c3025) |
| **Overall** | 40.4% | 61,351 | 151,754 | |

## Elm

| | Coverage | Lines run | Lines |
|---|---:|---:|---:|
| **`frontends/elm-spa/src`** | 17.1% | 12,394 | 72,117 |
| `.` | 0.9% | 58 | 5,858 |
| `Components` | 15.7% | 6,358 | 40,490 |
| `Pages` | 0.0% | 0 | 2,830 |
| `Shared` | 22.7% | 4,704 | 20,660 |
| `SocialMediaEmbed` | 97.5% | 439 | 450 |
| `UI` | 45.6% | 835 | 1,829 |

## Rust

| | Coverage | Lines run | Lines |
|---|---:|---:|---:|
| **`backend/src`** | 68.5% | 24,938 | 36,398 |
| `.` | 36.8% | 265 | 720 |
| `auth` | 74.1% | 103 | 139 |
| `bin` | 8.0% | 89 | 1,106 |
| `logic` | 73.1% | 10,493 | 14,353 |
| `marshaling` | 85.7% | 1,964 | 2,290 |
| `models` | 79.0% | 1,506 | 1,905 |
| `rpcs` | 72.6% | 7,385 | 10,163 |
| `servers` | 93.7% | 720 | 768 |
| `web` | 39.6% | 1,471 | 3,706 |
| `web_push` | 75.4% | 942 | 1,248 |

## iOS/Swift

| | Coverage | Lines run | Lines |
|---|---:|---:|---:|
| **`frontends/ios/Sources/RellmCore`** | 89.6% | 9,176 | 10,237 |
| `.` | 91.6% | 2,580 | 2,815 |
| `Browser` | 91.8% | 90 | 98 |
| `Content` | 94.8% | 1,598 | 1,685 |
| `Federation` | 94.3% | 640 | 678 |
| `Feed` | 86.0% | 4,268 | 4,961 |
| **`frontends/ios/Sources/RellmApp`** | 33.4% | 5,771 | 17,264 |
| `.` | 52.5% | 714 | 1,359 |
| `Native` | 31.7% | 5,057 | 15,905 |

## Android/Kotlin

| | Coverage | Lines run | Lines |
|---|---:|---:|---:|
| **`frontends/android/core/src/main/kotlin/org/rellm/core`** | 72.2% | 4,730 | 6,543 |
| `.` | 81.8% | 691 | 844 |
| `accounts` | 79.3% | 760 | 958 |
| `browser` | 95.7% | 68 | 71 |
| `content` | 54.1% | 308 | 569 |
| `federation` | 58.1% | 260 | 447 |
| `feed` | 72.3% | 2,643 | 3,654 |
| **`frontends/android/app/src/main/java/org/rellm/app`** | 47.2% | 4,342 | 9,195 |
| `.` | 56.9% | 214 | 376 |
| `media` | 19.3% | 79 | 408 |
| `push` | 14.8% | 14 | 94 |
| `ui` | 48.5% | 4,035 | 8,317 |
