#!/bin/bash
# Rerun only named tests after a failed full preflight, on the same compact
# simulator (iPhone SE (3rd generation), iOS 27.0) and at one text size.
# This never replaces the first unfiltered run of run-full-tests.sh.
set -euo pipefail
cd "$(dirname "$0")/../.."

usage() {
  echo "Usage: bash Scripts/ios/run-focused-tests.sh [--text-size large|accessibility-extra-extra-extra-large] -only-testing:<Target/Class[/test]>..." >&2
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

device_id=""
original_content_size=""
# Capture the reportable commit before testing, so results never land on a later HEAD.
report_sha="$(bash Scripts/ios/report-test-status.sh --eligible)"
report() {
  if [[ -n "$report_sha" ]]; then
    bash Scripts/ios/report-test-status.sh "$report_sha" "$@"
  fi
}
finish() {
  local status=$?
  if [[ -n "$device_id" && -n "$original_content_size" ]]; then
    xcrun simctl ui "$device_id" content_size "$original_content_size" >/dev/null 2>&1 || true
  fi
  if (( status == 0 )); then
    report success "Focused rerun passed: ${#tests[@]} filter(s) at $text_size"
  else
    report failure "Focused rerun failed (exit $status) at $text_size"
  fi
}
trap finish EXIT
report pending "Focused rerun running locally at $text_size"

device_id="$(bash Scripts/ios/select-compact-simulator.sh)"
original_content_size="$(xcrun simctl ui "$device_id" content_size)"
xcrun simctl ui "$device_id" content_size "$text_size"

{
  xcodebuild -version
  echo "Device: iPhone SE (3rd generation), iOS 27.0, $device_id, text size $text_size"
  echo "Commit: $(git rev-parse HEAD)"
  printf 'Test: %s\n' "${tests[@]}"
} | tee "$results_dir/environment.txt"

PUMPSYNC_TEST_DESTINATION="platform=iOS Simulator,id=$device_id" \
PUMPSYNC_TEST_LOG="$results_dir/focused.log" \
  bash Scripts/ios/run-tests.sh -jobs 1 -parallel-testing-enabled NO \
  "${tests[@]}" -resultBundlePath "$results_dir/focused.xcresult"
xcrun xcresulttool get test-results summary --path "$results_dir/focused.xcresult" > "$results_dir/focused-summary.json"

# As in run-full-tests.sh, a typography test only counts when UIKit
# observed the requested text category; a pass at the wrong size proves nothing.
case "$text_size" in
  large) expected_category="UICTContentSizeCategoryL" ;;
  accessibility-extra-extra-extra-large) expected_category="UICTContentSizeCategoryAccessibilityXXXL" ;;
esac
python3 - "$results_dir/focused.log" "$expected_category" "${tests[@]}" <<'PYCODE'
import re, sys
log_path, expected, *filters = sys.argv[1:]
with open(log_path) as log:
    contents = log.read()
def selected(test):
    return any(test == f or test.startswith(f + "/") for f in (f.split(":", 1)[1] for f in filters))
native = re.findall(r'NATIVE_TYPOGRAPHY category=(\S+) bodyLineHeight=', contents)
feedback = re.findall(r'SYNC_FEEDBACK_TYPOGRAPHY category=(\S+) appCategory=(\S+)', contents)
feedback_tests = sum(selected(t) for t in (
    "PumpSyncUITests/PumpSyncUITests/testFeedbackTransitionsKeepOnePrimaryAction",
    "PumpSyncUITests/PumpSyncUITests/testFeedbackTextAndActionsRemainReachableAtSystemTextSize"))
if selected("PumpSyncUITests/NativeRefactorUITests/testNativeTypographyAndFinalContentFollowSystemTextSize") and not native:
    raise SystemExit("Native typography test selected but no NATIVE_TYPOGRAPHY evidence was logged")
if len(feedback) < feedback_tests:
    raise SystemExit(f"Expected {feedback_tests} SYNC_FEEDBACK_TYPOGRAPHY records, observed {len(feedback)}")
if any(c != expected for c in native) or any(pair != (expected, expected) for pair in feedback):
    raise SystemExit(f"Dynamic Type category mismatch: expected {expected}, observed {native} {feedback}")
if native or feedback:
    print(f"Verified actual UIKit Dynamic Type category: {expected}")
PYCODE
echo "Focused rerun passed. Evidence: $results_dir"
