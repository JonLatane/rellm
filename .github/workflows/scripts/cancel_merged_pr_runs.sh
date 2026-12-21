#!/usr/bin/env bash
# Cancels the still-running (or still-queued) pull_request runs of one workflow for the PR that a push to main just
# merged. Once the merge commit is on main, main's own run repeats everything the PR's run was checking, so a PR run
# that is still holding a runner -- above all a macOS one -- is wasted spend.
#
# Usage:   cancel_merged_pr_runs.sh <workflow file, e.g. ios.yml> <sha of the commit pushed to main> [<job name>]
#
# With a <job name> (the cheap Linux job, "Test core (Linux)"), a run is cancelled only once that job has completed
# (whatever its result), so the PR's own Linux result is never thrown away half-way: the script waits for it, polling
# every POLL_SECONDS (default 20) for at most WAIT_SECONDS (default 900) in all, then cancels the run. A run that
# finishes on its own meanwhile is left alone; one whose job hasn't completed when the time is up is left to finish.
#
# A run can only be cancelled as a whole -- GitHub has no per-job cancel -- so the PR run's cheap Linux jobs go with
# its macOS ones. A push to main with no merged PR behind it (a direct push) finds nothing and does nothing; so does
# a PR run that has already finished or been cancelled.
set -euo pipefail

workflow="${1:?usage: cancel_merged_pr_runs.sh <workflow file> <sha> [<job name>]}"
sha="${2:?usage: cancel_merged_pr_runs.sh <workflow file> <sha> [<job name>]}"
required_job="${3:-}"
poll_seconds="${POLL_SECONDS:-20}"
wait_seconds="${WAIT_SECONDS:-900}"
started=$SECONDS

# Waits (within the shared deadline) for <run id>'s required job to complete. Returns 1 if the run ended on its own or
# the time ran out, 0 if it is ready to cancel. No required job: ready at once.
wait_for_required_job() {
  local run_id="$1" run_status job_status
  [ -n "$required_job" ] || return 0
  while true; do
    run_status="$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${run_id}" --jq .status)"
    if [ "$run_status" = "completed" ]; then
      echo "Run ${run_id} finished on its own; nothing to cancel."
      return 1
    fi
    job_status="$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${run_id}/jobs?filter=latest&per_page=100" \
      --jq "[.jobs[] | select(.name == \"${required_job}\") | .status] | first // \"missing\"")"
    [ "$job_status" = "completed" ] && return 0
    if [ $((SECONDS - started + poll_seconds)) -gt "$wait_seconds" ]; then
      echo "::notice::Leaving run ${run_id} to finish: '${required_job}' was still ${job_status} after ${wait_seconds}s."
      return 1
    fi
    echo "Run ${run_id}: '${required_job}' is ${job_status}; checking again in ${poll_seconds}s."
    sleep "$poll_seconds"
  done
}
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
        wait_for_required_job "$run_id" || continue
        echo "Cancelling run ${run_id} (${status})."
        # Already finishing or finished by the time we ask: that is the outcome we wanted anyway.
        gh api -X POST "repos/${GITHUB_REPOSITORY}/actions/runs/${run_id}/cancel" >/dev/null ||
          echo "::notice::Run ${run_id} could not be cancelled (it probably just finished)."
      done
  done
done <<< "$prs"
