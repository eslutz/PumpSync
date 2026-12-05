#!/bin/bash
# Post a local test result as the "UI Tests (local)" commit status on HEAD, so
# it shows as a check on the GitHub PR. Reporting never fails the test run:
# it is skipped with a notice when PUMPSYNC_REPORT_STATUS=0, gh is missing or
# not signed in, the tree has uncommitted changes (the result would not match
# a pushed commit), or HEAD has not been pushed.
# Usage: report-test-status.sh pending|success|failure|error "<description>"
set -uo pipefail
cd "$(dirname "$0")/../.."

state="${1:?state}"
description="${2:?description}"
context="UI Tests (local)"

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

# GitHub limits status descriptions to 140 characters.
if gh api --method POST "repos/{owner}/{repo}/statuses/$sha" \
    -f state="$state" -f context="$context" -f description="${description:0:140}" >/dev/null; then
  echo "PR status reported: $context = $state on $sha"
else
  echo "PR status not reported: GitHub rejected the request." >&2
fi
exit 0
