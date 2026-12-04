#!/bin/sh

set -eu

cd "${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"

sh Scripts/validate-swift.sh

if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi

xcodegen generate
git diff --exit-code -- PumpSync.xcodeproj
