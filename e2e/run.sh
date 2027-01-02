#!/usr/bin/env bash
# Boots N real Rellm servers (default 2), each with its own database on the shared Postgres and its own bucket on the
# shared Silo, on its own loopback address (127.0.0.2, 127.0.0.3, ...; 127.0.0.1 stays free for the Elm origin, "localhost") so they all keep the standard ports, then runs
# e2e/multi_server.cjs, e2e/auth_session.cjs and e2e/inbox_stream.cjs against them and shuts everything down.
#
# Prerequisites (the `make -C backend test_e2e` target sets these up): Postgres and Silo running, backend/.env present,
# databases rellm_e2e_a/_b and buckets rellm-e2e-a/-b created (`make -C backend local_e2e_create`).
#
#   E2E_SERVERS=2        number of servers (letters a, b, c, ...; needs matching E2E_DATABASES/E2E_BUCKETS in the Makefile)
#   E2E_SKIP_BUILD=1     reuse backend/target/debug/rellm
#   E2E_HOST_BASE=2     last octet of the first server's loopback address (default 2; 1 puts a server on "localhost", the Elm origin)
#   E2E_BINARY=path      run this prebuilt rellm binary (implies no build; CI passes the release binary from build_rust_binaries)
#   E2E_VIDEO_SCENARIO=pure_ci|jonlineio_sim|rellmorg_sim   instead of the checks, record a video of that scenario (e2e/video/<scenario>.cjs)
#                        in a browser. Needs the Elm build; also E2E_VIDEO_VIEWPORT=phone|desktop|wide,
#                        E2E_VIDEO_THEME=light|dark and E2E_VIDEO_DIR (default e2e-videos).
#                        Everything else about booting is shared, so the video jobs run the very same servers as the test.
#   E2E_DATABASE_URL_BASE  Postgres URL prefix of the e2e databases (default postgres://localhost)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/backend"
[ -f .env ] || { echo "backend/.env is missing: cp backend/.env-example backend/.env" >&2; exit 1; }
set -a; . ./.env; set +a

SERVERS="${E2E_SERVERS:-2}"
LOGS="$(mktemp -d)"
PIDS=()
cleanup() {
  for pid in "${PIDS[@]:-}"; do [ -n "$pid" ] && kill "$pid" 2>/dev/null || true; done
  wait 2>/dev/null || true
}
trap cleanup EXIT

RELLM_BIN="${E2E_BINARY:-./target/debug/rellm}"
[ -n "${E2E_SKIP_BUILD:-}" ] || [ -n "${E2E_BINARY:-}" ] || cargo build --bin rellm

SERVER_HOSTS=()
DATABASE_URLS=()
for ((i = 0; i < SERVERS; i++)); do
  letter="$(printf "\\$(printf '%03o' $((97 + i)))")"
  host="127.0.0.$((i + ${E2E_HOST_BASE:-2}))"
  SERVER_HOSTS+=("$host")
  DATABASE_URLS+=("${E2E_DATABASE_URL_BASE:-postgres://localhost}/rellm_e2e_${letter}")
  # Per-server settings override whatever backend/.env says (dotenv never overrides the real environment).
  DATABASE_URL="${DATABASE_URLS[$i]}" \
  OBJECT_STORAGE_BUCKET="rellm-e2e-${letter}" \
  RELLM_BIND_ADDRESS="$host" \
    "$RELLM_BIN" --no-internal-server >"$LOGS/server_${letter}.log" 2>&1 &
  PIDS+=("$!")
  echo "server ${letter}: ${host} (db rellm_e2e_${letter}, bucket rellm-e2e-${letter}), log $LOGS/server_${letter}.log"
done

# Wait for every gRPC port (migrations run first, so allow a while).
for host in "${SERVER_HOSTS[@]}"; do
  for _ in $(seq 1 120); do
    (exec 3<>"/dev/tcp/$host/80") 2>/dev/null && break
    sleep 1
  done
  (exec 3<>"/dev/tcp/$host/80") 2>/dev/null || { echo "server on $host never came up; its log:" >&2; for f in "$LOGS"/server_*.log; do echo "== $f" >&2; tail -n 30 "$f" >&2; done; exit 1; }
done

# A separate scalar: `HOSTS` must not be the array above (bash does not export arrays, so the Node scripts would
# silently fall back to their default host list).
export HOSTS="$(IFS=,; echo "${SERVER_HOSTS[*]}")"
# The servers' databases, comma-separated in the same order (what auth_session.cjs and the videos use to make an admin).
export E2E_DATABASE_URLS="$(IFS=,; echo "${DATABASE_URLS[*]}")"
status=0

# Video mode (see the header): record a scenario instead of running the checks below.
if [ -n "${E2E_VIDEO_SCENARIO:-}" ]; then
  # Same Elm build option as the checks below (E2E_BUILD_ELM=1 builds first; E2E_ELM_BUILD_CMD overrides the command).
  if [ -n "${E2E_BUILD_ELM:-}" ]; then
    (cd "$ROOT" && eval "${E2E_ELM_BUILD_CMD:-make -C frontends/elm-spa build}") || { echo "the Elm build failed" >&2; exit 1; }
  fi
  [ -f "$ROOT/frontends/elm-spa/public/dist/elm.js" ] || { echo "no Elm build at frontends/elm-spa/public/dist (set E2E_BUILD_ELM=1)" >&2; exit 1; }
  # The SPA is served from the *first server's* address, so that server is the page's own ("main") server -- the way a
  # real server serves its frontend -- and the scenario starts on it.
  ELM_PORT="${E2E_ELM_PORT:-1234}"
  SERVE_HOST="${SERVER_HOSTS[0]}" node "$ROOT/e2e/serve_spa.cjs" "$ELM_PORT" >"$LOGS/elm_static.log" 2>&1 &
  PIDS+=("$!")
  sleep 1
  echo "== video: ${E2E_VIDEO_SCENARIO} (${E2E_VIDEO_VIEWPORT:-desktop}), SPA at http://${SERVER_HOSTS[0]}:$ELM_PORT"
  ELM_URL="http://${SERVER_HOSTS[0]}:$ELM_PORT" E2E_DATABASE_URLS="$(IFS=,; echo "${DATABASE_URLS[*]}")" \
    node "$ROOT/e2e/video/${E2E_VIDEO_SCENARIO}.cjs" || status=$?
  [ "$status" -eq 0 ] || { echo "--- server logs (tail, backtraces left out) ---" >&2; for f in "$LOGS"/server_*.log; do echo "== $f" >&2; grep -v "^ *[0-9]*: \|^ *at " "$f" | tail -n 15 >&2; done; }
  exit "$status"
fi

echo "== backend: independent servers over gRPC-web"
node "$ROOT/e2e/multi_server.cjs" || status=$?

echo "== backend: auth sessions (access/refresh token lifecycle) over gRPC-web"
node "$ROOT/e2e/auth_session.cjs" || status=$?

echo "== backend: inbox stream (GetInbox / StreamInbox) over gRPC-web"
node "$ROOT/e2e/inbox_stream.cjs" || status=$?

echo "== backend: stars and saves across servers over gRPC-web"
node "$ROOT/e2e/stars.cjs" || status=$?

echo "== backend: a file uploaded in chunks"
node "$ROOT/e2e/media_upload.cjs" || status=$?

# Browser half: the real Elm SPA against both servers. Uses the production build in frontends/elm-spa/public/dist
# (E2E_BUILD_ELM=1 builds it first; in the Claude cloud sandbox set E2E_ELM_BUILD_CMD=".claude/skills/elm-sandbox/check.sh build").
ELM_DIST="$ROOT/frontends/elm-spa/public/dist/elm.js"
if [ -n "${E2E_SKIP_BROWSER:-}" ]; then
  echo "== browser: skipped (E2E_SKIP_BROWSER)"
else
  if [ -n "${E2E_BUILD_ELM:-}" ]; then
    (cd "$ROOT" && eval "${E2E_ELM_BUILD_CMD:-make -C frontends/elm-spa build}") || status=$?
  fi
  if [ -f "$ELM_DIST" ]; then
    ELM_PORT="${E2E_ELM_PORT:-1234}"
    node "$ROOT/e2e/serve_spa.cjs" "$ELM_PORT" >"$LOGS/elm_static.log" 2>&1 &
    PIDS+=("$!")
    sleep 1
    echo "== browser: Elm SPA (http://localhost:$ELM_PORT) against ${HOSTS}"
    ELM_URL="http://localhost:$ELM_PORT" node "$ROOT/e2e/browser_multi_server.cjs" || status=$?
    echo "== browser: Elm SPA sign-in/session handling (needs-password only when the refresh token is rejected)"
    ELM_URL="http://localhost:$ELM_PORT" node "$ROOT/e2e/browser_auth_session.cjs" || status=$?
    echo "== browser: Elm SPA Messages panel fed by the inbox stream (no polling; counts, indicator, hidden tab)"
    ELM_URL="http://localhost:$ELM_PORT" node "$ROOT/e2e/browser_inbox_stream.cjs" || status=$?
    echo "== browser: Elm SPA stars and saves of another server's posts and media"
    ELM_URL="http://localhost:$ELM_PORT" node "$ROOT/e2e/browser_stars.cjs" || status=$?
    echo "== browser: Elm SPA uploading a large file in chunks"
    ELM_URL="http://localhost:$ELM_PORT" node "$ROOT/e2e/browser_media_upload.cjs" || status=$?
  else
    echo "== browser: skipped, no Elm build at frontends/elm-spa/public/dist (set E2E_BUILD_ELM=1)"
  fi
fi

[ "$status" -eq 0 ] || { echo "--- server logs (tail, backtraces left out) ---" >&2; for f in "$LOGS"/server_*.log; do echo "== $f" >&2; grep -v "^ *[0-9]*: \|^ *at " "$f" | tail -n 15 >&2; done; }
exit "$status"
