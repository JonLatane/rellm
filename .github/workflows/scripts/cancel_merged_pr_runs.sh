#!/usr/bin/env bash
# Cancels the still-running (or still-queued) pull_request runs of one workflow for the PR that a push to main just
# merged. Once the merge commit is on main, main's own run repeats everything the PR's run was checking, so a PR run
# that is still holding a runner -- above all a macOS one -- is wasted spend.
#
# Usage:   cancel_merged_pr_runs.sh <workflow file, e.g. ios.yml> <sha of the commit pushed to main>
# Env:     GITHUB_REPOSITORY, GH_TOKEN (needs `actions: write`, `contents: read`, `pull-requests: read`)
#
# A run can only be cancelled as a whole -- GitHub has no per-job cancel -- so the PR run's cheap Linux jobs go with
# its macOS ones. A push to main with no merged PR behind it (a direct push) finds nothing and does nothing; so does
# a PR run that has already finished or been cancelled.
set -euo pipefail

workflow="${1:?usage: cancel_merged_pr_runs.sh <workflow file> <sha>}"
sha="${2:?usage: cancel_merged_pr_runs.sh <workflow file> <sha>}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be set}"

# The merged PR(s) that brought this commit to main: "<number> <head sha>" per line.
prs="$(gh api "repos/${GITHUB_REPOSITORY}/commits/${sha}/pulls?per_page=100" \
  --jq '.[] | select(.merged_at != null) | "\(.number) \(.head.sha)"')"

if [ -z "$prs" ]; then
  echo "No merged pull request behind ${sha}; nothing to cancel."
  exit 0
fi

while read -r number head_sha; do
  [ -n "$number" ] || continue
  echo "PR #${number} (head ${head_sha}) was merged; looking for unfinished ${workflow} runs of it."
  for status in queued in_progress waiting pending requested; do
    # A run is the PR's by its pull_requests list, or -- for a fork's PR, whose list GitHub leaves empty -- by head SHA.
    gh api "repos/${GITHUB_REPOSITORY}/actions/workflows/${workflow}/runs?event=pull_request&status=${status}&per_page=100" \
      --jq ".workflow_runs[] | select(.head_sha == \"${head_sha}\" or any(.pull_requests[]?; .number == ${number})) | .id" |
      while read -r run_id; do
        [ -n "$run_id" ] || continue
        echo "Cancelling run ${run_id} (${status})."
        # Already finishing or finished by the time we ask: that is the outcome we wanted anyway.
        gh api -X POST "repos/${GITHUB_REPOSITORY}/actions/runs/${run_id}/cancel" >/dev/null ||
          echo "::notice::Run ${run_id} could not be cancelled (it probably just finished)."
      done
  done
done <<< "$prs"
