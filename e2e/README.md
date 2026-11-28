# Full-stack end-to-end tests

`make test_e2e` (repo root, or `make -C backend test_e2e`) boots **two real Rellm servers** and tests them -- and the
real Elm SPA -- against each other. Nothing is stubbed.

- **Isolation:** each server has its **own database** on the shared local Postgres (`rellm_e2e_a`, `rellm_e2e_b`) and its **own
  bucket** on the shared local Silo (`rellm-e2e-a`, `rellm-e2e-b`), separate from `rellm_dev`/`rellm_test`.
- **Addresses:** each server binds its own loopback address (`RELLM_BIND_ADDRESS`: `127.0.0.2`, `127.0.0.3`), so both keep the
  standard ports (gRPC 27707, HTTP 80/8000) and clients need no port configuration. `127.0.0.1` is left free: it is
  `localhost`, the Elm app's own origin.
- **`multi_server.cjs`** (backend, plain gRPC-web from Node): both servers answer, the same username can be created on each,
  each lists only its own posts, and a user created on one cannot log in on the other.
- **`browser_multi_server.cjs`** (Playwright): the Elm SPA is told about both servers (the state the Accounts panel persists),
  and the Posts page must show each server's post, with one Countabilibar entry per server.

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

In the Claude cloud sandbox, where Elm's package site is blocked, the Elm build needs more than the package sources:
Elm also wants its registry index (`registry.dat`), and a cache filled only by `elm-sandbox/setup.sh`'s `git clone`s has none,
so `elm make` fails with a 403 on `package.elm-lang.org/all-packages`. Fill the cache with the real tools instead:
run `.claude/skills/elm-sandbox/vendor.sh pack` once where the package site is reachable and commit the archive
(`setup.sh` then unpacks it), or run the whole test in an environment with that site allowed.

The browser half needs Playwright (`npm i playwright && npx playwright install chromium`; already present in the Claude
cloud sandbox). Server logs go to a temp directory and are tailed when a run fails.

Linux treats all of `127.0.0.0/8` as loopback. On macOS only `127.0.0.1` exists by default: add the aliases first
(`sudo ifconfig lo0 alias 127.0.0.2 up; sudo ifconfig lo0 alias 127.0.0.3 up`). Binding port 80 needs root on Linux
(as it already does for `make run`); without it the gRPC checks still work.

## Adding a server

Add its database and bucket to `E2E_DATABASES` / `E2E_BUCKETS` in `backend/Makefile` and run with `E2E_SERVERS=3`
(servers are lettered a, b, c...; addresses count up from `127.0.0.2`).
