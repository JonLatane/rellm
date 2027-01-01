# Test coverage

Written by CI on every merge to `main` (`.github/workflows/scripts/coverage.py`); don't edit it. Each language is measured by its own workflow, which runs only when something it builds changes, so each says which commit it was last measured at. This branch's history is the history of these numbers. Generated code isn't counted; the user interfaces are.

| | Coverage | Lines run | Lines | Measured |
|---|---:|---:|---:|---|
| Android/Kotlin | 57.5% | 8,998 | 15,634 | 2027-01-01, [`bb02205`](https://github.com/JonLatane/rellm/commit/bb02205c26ac046e1bd02e07541c0858a983f323) |
| **Overall** | 57.5% | 8,998 | 15,634 | |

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
