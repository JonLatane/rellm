# Test coverage

Written by CI on every merge to `main` (`.github/workflows/scripts/coverage.py`); don't edit it. Each language is measured by its own workflow, which runs only when something it builds changes, so each says which commit it was last measured at. This branch's history is the history of these numbers. Generated code isn't counted; the user interfaces are.

| | Coverage | Lines run | Lines | Measured |
|---|---:|---:|---:|---|
| Elm | 17.1% | 12,378 | 72,101 | 2027-01-01, [`a90660f`](https://github.com/JonLatane/rellm/commit/a90660f79336fa0dde36773ad76566e9a38c4d46) |
| Rust | 68.4% | 24,886 | 36,352 | 2027-01-01, [`a90660f`](https://github.com/JonLatane/rellm/commit/a90660f79336fa0dde36773ad76566e9a38c4d46) |
| Android/Kotlin | 57.5% | 8,998 | 15,634 | 2027-01-01, [`bb02205`](https://github.com/JonLatane/rellm/commit/bb02205c26ac046e1bd02e07541c0858a983f323) |
| **Overall** | 37.2% | 46,262 | 124,087 | |

## Elm

| | Coverage | Lines run | Lines |
|---|---:|---:|---:|
| **`frontends/elm-spa/src`** | 17.1% | 12,378 | 72,101 |
| `.` | 0.9% | 58 | 5,858 |
| `Components` | 15.6% | 6,343 | 40,475 |
| `Pages` | 0.0% | 0 | 2,830 |
| `Shared` | 22.7% | 4,703 | 20,659 |
| `SocialMediaEmbed` | 97.5% | 439 | 450 |
| `UI` | 45.6% | 835 | 1,829 |

## Rust

| | Coverage | Lines run | Lines |
|---|---:|---:|---:|
| **`backend/src`** | 68.4% | 24,886 | 36,352 |
| `.` | 36.8% | 265 | 720 |
| `auth` | 74.1% | 103 | 139 |
| `bin` | 8.0% | 89 | 1,106 |
| `logic` | 73.1% | 10,493 | 14,352 |
| `marshaling` | 85.7% | 1,963 | 2,289 |
| `models` | 79.0% | 1,506 | 1,905 |
| `rpcs` | 72.6% | 7,385 | 10,163 |
| `servers` | 93.8% | 721 | 768 |
| `web` | 38.7% | 1,419 | 3,662 |
| `web_push` | 75.4% | 942 | 1,248 |

## Android/Kotlin

| | Coverage | Lines run | Lines |
|---|---:|---:|---:|
| **`frontends/android/core/src/main/kotlin/org/rellm/core`** | 72.0% | 4,659 | 6,470 |
| `.` | 81.8% | 691 | 844 |
| `accounts` | 79.4% | 760 | 957 |
| `browser` | 95.7% | 68 | 71 |
| `content` | 54.1% | 308 | 569 |
| `federation` | 58.1% | 260 | 447 |
| `feed` | 71.8% | 2,572 | 3,582 |
| **`frontends/android/app/src/main/java/org/rellm/app`** | 47.3% | 4,339 | 9,164 |
| `.` | 56.9% | 214 | 376 |
| `media` | 19.3% | 79 | 408 |
| `push` | 14.8% | 14 | 94 |
| `ui` | 48.6% | 4,032 | 8,286 |
