#!/usr/bin/env bash
# Vendor the Elm package cache, for sandboxes where Elm's package site is blocked (see SKILL.md).
#
#   vendor.sh pack     run where package.elm-lang.org IS reachable. Downloads every package the app, elm-review
#                      and elm-test-rs need into a throwaway ELM_HOME with the *real* tools, then writes
#                      frontends/elm-spa/vendor/elm-home.tar.gz (+ elm-home.manifest). Commit both.
#   vendor.sh unpack   run in the sandbox (setup.sh does this for you). Extracts the archive into ~/.elm without
#                      overwriting anything already there. Warns if elm.json changed since `pack`.
#   vendor.sh status   says whether the archive exists and matches the current elm.json files.
#
# Because the archive is produced by Elm itself it holds the package sources *and* Elm's registry/index files, so
# `elm make`, `elm-review` and `elm-test-rs --offline` work from it with no network at all.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
ELM_SPA="$ROOT/frontends/elm-spa"
VENDOR="$ELM_SPA/vendor"
ARCHIVE="$VENDOR/elm-home.tar.gz"
MANIFEST="$VENDOR/elm-home.manifest"

pinned() { sed -n 's/.*"elm": *"\([0-9.]*\)\(-[0-9]*\)\?".*/\1/p' "$ELM_SPA/package.json" | head -1; }
# Everything that decides which packages are needed.
inputs_hash() { cat "$ELM_SPA/elm.json" "$ELM_SPA/review/elm.json" "$ELM_SPA/tests/elm.json" 2>/dev/null | sha256sum | cut -d' ' -f1; }

case "${1:-}" in
pack)
  command -v node >/dev/null || { echo "node is required" >&2; exit 1; }
  curl -fsS -m 15 -o /dev/null https://package.elm-lang.org/all-packages \
    || { echo "package.elm-lang.org is not reachable from here -- run 'pack' somewhere it is." >&2; exit 1; }

  cd "$ELM_SPA"
  want="$(pinned)"
  if [ "$(node_modules/.bin/elm --version 2>/dev/null || true)" != "$want" ]; then
    echo "== npm ci (installs Elm $want)"
    lock="$(mktemp)"; cp yarn.lock "$lock"
    rm -rf node_modules; npm ci --silent
    cp "$lock" yarn.lock; rm -f "$lock"
  fi
  export PATH="$PWD/node_modules/.bin:$PATH"

  # Fresh cache, so the archive holds exactly what these tools need -- nothing left over from other projects.
  export ELM_HOME="$(mktemp -d)"
  trap 'rm -rf "$ELM_HOME"' EXIT

  echo "== app dependencies (elm make)"
  elm-spa gen >/dev/null 2>&1
  elm make src/Main.elm --output=/dev/null

  echo "== elm-review dependencies"
  # Compiles review/ (downloading its packages) and, with the app's, runs the rules.
  elm-review --no-color >/dev/null 2>&1 || true
  [ -d "$ELM_HOME/$want/packages" ] || { echo "no packages downloaded?" >&2; exit 1; }

  echo "== test dependencies and elm-test-rs's runner package"
  # Online on purpose: this is what fetches mpizenberg/elm-test-runner.
  elm-test-rs >/dev/null 2>&1 || true

  mkdir -p "$VENDOR"
  tar -C "$ELM_HOME" -czf "$ARCHIVE" .
  { echo "elm=$want"; echo "inputs_sha256=$(inputs_hash)"; echo "packages=$(find "$ELM_HOME/$want/packages" -mindepth 3 -maxdepth 3 -type d | wc -l)"; } >"$MANIFEST"
  echo "wrote $ARCHIVE ($(du -h "$ARCHIVE" | cut -f1)), $(sed -n 's/^packages=//p' "$MANIFEST") packages"
  echo "Next: git add frontends/elm-spa/vendor && commit. In the sandbox, setup.sh will unpack it."
  ;;

unpack)
  [ -f "$ARCHIVE" ] || { echo "no $ARCHIVE (run 'vendor.sh pack' where Elm's package site is reachable)" >&2; exit 2; }
  if [ -f "$MANIFEST" ] && ! grep -qx "inputs_sha256=$(inputs_hash)" "$MANIFEST"; then
    echo "warning: elm.json files changed since the archive was packed; re-run 'vendor.sh pack' (setup.sh will clone any missing packages)" >&2
  fi
  mkdir -p "$HOME/.elm"
  # -k: keep what is already cached.
  tar -C "$HOME/.elm" -xzkf "$ARCHIVE" 2>/dev/null || tar -C "$HOME/.elm" -xzf "$ARCHIVE" --skip-old-files
  echo "unpacked $(sed -n 's/^packages=//p' "$MANIFEST" 2>/dev/null) packages into ~/.elm"
  ;;

status)
  if [ ! -f "$ARCHIVE" ]; then echo "no archive"; exit 2; fi
  if grep -qx "inputs_sha256=$(inputs_hash)" "$MANIFEST" 2>/dev/null; then echo "archive up to date ($(du -h "$ARCHIVE" | cut -f1))"; else echo "archive STALE: elm.json changed since pack"; exit 3; fi
  ;;

*) sed -n '2,13p' "${BASH_SOURCE[0]}"; exit 1 ;;
esac
