#!/bin/bash
# Rerun only named tests after a failed full preflight, on the same compact
# simulator (iPhone SE (3rd generation), iOS 27.0) and at one text size.
# This never replaces the first unfiltered run of validate-cloud-tests.sh.
set -euo pipefail
cd "$(dirname "$0")/../.."

usage() {
  echo "Usage: bash Scripts/ios/validate-focused-tests.sh [--text-size large|accessibility-extra-extra-extra-large] -only-testing:<Target/Class[/test]>..." >&2
  exit 2
}

text_size="large"
tests=()
while (( $# > 0 )); do
  case "$1" in
    --text-size)
      (( $# >= 2 )) || usage
      text_size="$2"
      shift 2
      ;;
    -only-testing:?*)
      tests+=("$1")
      shift
      ;;
    *)
      usage
      ;;
  esac
done
case "$text_size" in
  large|accessibility-extra-extra-extra-large) ;;
  *) usage ;;
esac
# Checked before expanding the array: macOS Bash 3.2 rejects an empty array under nounset.
(( ${#tests[@]} > 0 )) || usage

results_dir="${PUMPSYNC_FOCUSED_RESULTS_DIR:-TestResults/focused-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$results_dir"
results_dir="$(cd "$results_dir" && pwd)"

device_id="$(bash Scripts/ios/select-compact-simulator.sh)"
original_content_size="$(xcrun simctl ui "$device_id" content_size)"
cleanup() {
  xcrun simctl ui "$device_id" content_size "$original_content_size" >/dev/null 2>&1 || true
}
trap cleanup EXIT
xcrun simctl ui "$device_id" content_size "$text_size"

{
  xcodebuild -version
  echo "Device: iPhone SE (3rd generation), iOS 27.0, $device_id, text size $text_size"
  echo "Commit: $(git rev-parse HEAD)"
  printf 'Test: %s\n' "${tests[@]}"
} | tee "$results_dir/environment.txt"

PUMPSYNC_TEST_DESTINATION="platform=iOS Simulator,id=$device_id" \
PUMPSYNC_TEST_LOG="$results_dir/focused.log" \
  bash Scripts/ios/validate-tests.sh -jobs 1 -parallel-testing-enabled NO \
  "${tests[@]}" -resultBundlePath "$results_dir/focused.xcresult"
xcrun xcresulttool get test-results summary --path "$results_dir/focused.xcresult" > "$results_dir/focused-summary.json"
echo "Focused rerun passed. Evidence: $results_dir"
