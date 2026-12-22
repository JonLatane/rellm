#!/usr/bin/env bash
# Whether a GitHub release newer than this run's commit is out, so that a re-run of an older run doesn't publish or deploy
# over it. Used by server_ci_cd.yml, by each job itself: "Re-run failed jobs" keeps the outputs of the jobs it doesn't
# re-run, so an earlier job's answer can be out of date.
#
# Writes to GITHUB_OUTPUT: `superseded`, and with TAG (the release this run makes) `make_latest`.
# Being superseded is not a failure: it is a warning on the run (and in its summary), and the caller skips its own steps.
# Needs GH_TOKEN, GITHUB_REPOSITORY and GITHUB_SHA. A failed lookup fails rather than guesses.
set -euo pipefail

errors="$(mktemp)"
trap 'rm -f "$errors"' EXIT

# The tag of the release at releases/$1, or nothing when there is none.
release_tag() {
  local out
  if out="$(gh api "repos/${GITHUB_REPOSITORY}/releases/$1" --jq .tag_name 2>"$errors")"; then
    echo "$out"
  elif ! grep -q "HTTP 404" "$errors"; then
    cat "$errors" >&2
    return 1
  fi
}

latest="$(release_tag latest)"
superseded=false
if [ -n "$latest" ]; then
  status="$(gh api "repos/${GITHUB_REPOSITORY}/compare/${GITHUB_SHA}...${latest}" --jq .status)"
  if [ "$status" = ahead ]; then superseded=true; fi
fi
echo "superseded=${superseded}" >>"${GITHUB_OUTPUT:-/dev/null}"

if [ -n "${TAG:-}" ]; then
  # An existing release stays latest or not, as it is; a new one is latest unless a newer one is out.
  existing="$(release_tag "tags/${TAG}")"
  make_latest=true
  if [ "$superseded" = true ] || { [ -n "$existing" ] && [ "$latest" != "$TAG" ]; }; then
    make_latest=false
  fi
  echo "make_latest=${make_latest}" >>"${GITHUB_OUTPUT:-/dev/null}"
fi

if [ "$superseded" = true ]; then
  message="${latest} is newer than this run: ${GITHUB_JOB:-this job} is not publishing or deploying over it"
  echo "::warning title=Superseded by a newer release::${message}"
  echo "⚠️ ${message}" >>"${GITHUB_STEP_SUMMARY:-/dev/null}"
fi
