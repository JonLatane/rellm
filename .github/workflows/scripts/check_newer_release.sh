#!/usr/bin/env bash
# Whether a GitHub release newer than this run's commit is out, so that a re-run of an older run doesn't publish or deploy
# over it. Used by server_ci_cd.yml, by each job itself: "Re-run failed jobs" keeps the outputs of the jobs it doesn't
# re-run, so an earlier job's answer can be out of date.
#
# Writes to GITHUB_OUTPUT: `superseded`, and with TAG (the release this run makes) `make_latest` and `held_marker`
# (for its description).
# Being superseded is not a failure: it is a warning on the run (and in its summary), and the caller skips its own steps.
# With DEPLOY_NAMESPACES (space-separated), being superseded
# also prints the `rellm deploy` commands that would deploy this run's version. Needs GH_TOKEN, GITHUB_REPOSITORY and GITHUB_SHA. A failed lookup fails rather than guesses.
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
# HELD_BACK=true: an earlier job of this run was superseded. For the release job that is the Jonline.io canary,
# which skips when a newer build is already running there -- even one with no release yet -- so this run's build
# was never verified on it.
held_back=false
if [ "$superseded" = false ] && [ "${HELD_BACK:-}" = true ]; then superseded=true held_back=true; fi
echo "superseded=${superseded}" >>"${GITHUB_OUTPUT:-/dev/null}"

if [ -n "${TAG:-}" ]; then
  # An existing release stays latest or not, as it is -- unless it was only left non-latest by a hold, which its
  # description records (`held_marker`), so a later run that passes can promote it. A new one is latest unless
  # superseded.
  marker="<!-- held back: canary not verified -->"
  existing="$(release_tag "tags/${TAG}")"
  held_before=false
  if [ -n "$existing" ]; then
    held_before="$(gh api "repos/${GITHUB_REPOSITORY}/releases/tags/${TAG}" --jq "(.body // \"\") | contains(\"${marker}\")")"
  fi
  make_latest=true
  held_marker=""
  if [ "$latest" != "$TAG" ]; then
    if [ "$superseded" = true ] || { [ -n "$existing" ] && [ "$held_before" != true ]; }; then make_latest=false; fi
    if [ "$held_back" = true ] || { [ "$held_before" = true ] && [ "$superseded" = true ]; }; then held_marker="$marker"; fi
  fi
  echo "make_latest=${make_latest}" >>"${GITHUB_OUTPUT:-/dev/null}"
  echo "held_marker=${held_marker}" >>"${GITHUB_OUTPUT:-/dev/null}"
fi

if [ "$superseded" = true ]; then
  newer="${latest} is newer than this run"
  if [ "$held_back" = true ]; then newer="An earlier job of this run found a newer build already deployed"; fi
  message="${newer}: ${GITHUB_JOB:-this job} is not publishing or deploying over it"
  echo "::warning title=Superseded by a newer build::${message}"
  echo "⚠️ ${message}" >>"${GITHUB_STEP_SUMMARY:-/dev/null}"
  if [ -n "${DEPLOY_NAMESPACES:-}" ]; then
    # This run's version, as its release tag and images are named.
    version="$(sed -nE 's/^version = "(.*)"/\1/p' backend/Cargo.toml | sed -n 1p)-$(TZ=UTC0 git show -s --format=%cd --date=format-local:%Y%m%d%H%M%S HEAD)-$(git rev-parse --short=7 HEAD)"
    commands=""
    for namespace in $DEPLOY_NAMESPACES; do
      commands="${commands}rellm deploy set_backend_version ${version} -n ${namespace}"$'\n'
    done
    commands="${commands%$'\n'}"
    echo "::warning title=To deploy ${version} anyway::Update rellm (rellm update, or brew upgrade rellm), then run:%0A${commands//$'\n'/%0A}"
    printf '\nTo deploy this older version anyway, update `rellm` (`rellm update`, or `brew upgrade rellm`), then run:\n\n```bash\n%s\n```\n' "$commands" >>"${GITHUB_STEP_SUMMARY:-/dev/null}"
  fi
fi
