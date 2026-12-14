#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

xcodegen generate
git diff --exit-code -- PumpSync.xcodeproj

# git diff omits files that have never been added to the index.
untracked="$(git ls-files --others --exclude-standard -- PumpSync.xcodeproj)"
if [ -n "$untracked" ]; then
  printf '%s\n' 'Commit the missing generated project files.' "$untracked" >&2
  exit 1
fi
