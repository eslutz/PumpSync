#!/bin/bash
# Post a local test result as the "UI Tests (local)" commit status, so it shows
# as a check on the GitHub PR. Reporting never fails the test run.
#
#   report-test-status.sh --eligible
#     Print HEAD's SHA when it can carry a status: reporting is on
#     (PUMPSYNC_REPORT_STATUS is not 0), gh is installed, the tree is clean and
#     HEAD is pushed. Otherwise print nothing and say why on stderr. Callers
#     capture this before testing and report on that SHA only.
#   report-test-status.sh <sha> pending|success|failure|error "<description>"
#     Post the status on <sha>. A success is posted as an error instead when
#     HEAD or the working tree no longer matches <sha>, because the tested
#     sources changed during the run.
set -uo pipefail
cd "$(dirname "$0")/../.."

context="UI Tests (local)"

if [[ "${1:-}" == "--eligible" ]]; then
  skip() {
    echo "PR status not reported: $1" >&2
    exit 0
  }
  [[ "${PUMPSYNC_REPORT_STATUS:-1}" != "0" ]] || exit 0
  git rev-parse --git-dir >/dev/null 2>&1 || skip "not a git checkout."
  command -v gh >/dev/null 2>&1 || skip "install and sign in to the GitHub CLI (gh)."
  [[ -z "$(git status --porcelain)" ]] || skip "uncommitted changes; commit and push, then rerun."
  sha="$(git rev-parse HEAD)"
  [[ -n "$(git branch -r --contains "$sha" 2>/dev/null)" ]] || skip "push $sha first."
  printf '%s\n' "$sha"
  exit 0
fi

sha="${1:?sha}"
state="${2:?state}"
description="${3:?description}"
if [[ "$state" == "success" ]] && \
   [[ "$(git rev-parse HEAD 2>/dev/null)" != "$sha" || -n "$(git status --porcelain 2>/dev/null)" ]]; then
  state="error"
  description="Sources changed during the run; rerun on a clean checkout of this commit"
fi

# GitHub limits status descriptions to 140 characters.
if gh api --method POST "repos/{owner}/{repo}/statuses/$sha" \
    -f state="$state" -f context="$context" -f description="${description:0:140}" >/dev/null; then
  echo "PR status reported: $context = $state on $sha"
else
  echo "PR status not reported: GitHub rejected the request." >&2
fi
exit 0
