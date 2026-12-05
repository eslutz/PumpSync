#!/bin/bash
# Run the full suite, then the Dynamic Type checks, on the compact simulator with the latest
# stable Xcode (minimum 27.2). Records the toolchain, source hashes and results as evidence.
set -euo pipefail
cd "$(dirname "$0")/../.."

if (( $# != 0 )); then
  echo "Usage: bash Scripts/ios/run-full-tests.sh (no test filters allowed)" >&2
  exit 2
fi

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
    report success "Full suite and Dynamic Type checks passed (iPhone SE 3rd gen, iOS 27.0)"
  else
    report failure "Full suite or Dynamic Type checks failed (exit $status)"
  fi
}
trap finish EXIT
report pending "Full suite running locally (iPhone SE 3rd gen, iOS 27.0)"

minimum_xcode_version="27.2"
runtime="com.apple.CoreSimulator.SimRuntime.iOS-27-0"
results_dir="${PUMPSYNC_FULL_RESULTS_DIR:-TestResults/full-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$results_dir"
results_dir="$(cd "$results_dir" && pwd)"

xcodebuild -version | tee "$results_dir/environment.txt"
python3 - "$minimum_xcode_version" "$results_dir/environment.txt" <<'PYCODE'
import re, sys
minimum = tuple(map(int, sys.argv[1].split('.')))
actual = re.search(r'^Xcode ([0-9.]+)$', open(sys.argv[2]).read(), re.M)
if not actual or tuple(map(int, actual[1].split('.'))) < minimum:
    raise SystemExit(f"Select the latest stable Xcode, version {sys.argv[1]} or newer.")
PYCODE

sh Scripts/validate-swift.sh | tee -a "$results_dir/environment.txt"

xcrun simctl list runtimes available --json | python3 -c '
import json, sys
runtime = next((r for r in json.load(sys.stdin)["runtimes"] if r["identifier"] == sys.argv[1] and r.get("isAvailable")), None)
if runtime is None:
    raise SystemExit("The full test run requires the iOS 27.0 runtime. Install it in Xcode Settings > Components.")
print("Runtime:", runtime["name"], "build", runtime["buildversion"])
' "$runtime" | tee -a "$results_dir/environment.txt"

device_id="$(bash Scripts/ios/select-compact-simulator.sh)"
xcodegen generate
original_content_size="$(xcrun simctl ui "$device_id" content_size)"
xcrun simctl ui "$device_id" content_size large

{
  echo "Device: iPhone SE (3rd generation), iOS 27.0, $device_id"
  echo "Commit: $(git rev-parse HEAD)"
  git status --short
} | tee -a "$results_dir/environment.txt"
git ls-files -z --cached --others --exclude-standard -- PumpSync PumpSyncTests PumpSyncUITests project.yml PumpSync.xcodeproj Scripts/ios/run-full-tests.sh Scripts/ios/report-test-status.sh Scripts/ios/select-compact-simulator.sh Scripts/ios/run-tests.sh Scripts/validate-swift.sh \
  | xargs -0 shasum -a 256 > "$results_dir/source-hashes.txt"
export PUMPSYNC_TEST_DESTINATION="platform=iOS Simulator,id=$device_id"

# One complete run; never turn failures into success with retry-until-pass.
PUMPSYNC_TEST_LOG="$results_dir/full.log" bash Scripts/ios/run-tests.sh \
  -jobs 1 -parallel-testing-enabled NO -resultBundlePath "$results_dir/full.xcresult"
xcrun xcresulttool get test-results summary --path "$results_dir/full.xcresult" > "$results_dir/full-summary.json"

# Use actual simulator text settings, rather than a launch environment variable
# that does not reliably change SwiftUI's text size. Recovery, native typography,
# final-content reachability, and message layout must pass at both sizes. Verify UIKit observed
# the requested setting; a passing test under the wrong text size is insufficient.
for text_size in large accessibility-extra-extra-extra-large; do
  xcrun simctl ui "$device_id" content_size "$text_size"
  case "$text_size" in
    large) expected_category="UICTContentSizeCategoryL" ;;
    accessibility-extra-extra-extra-large) expected_category="UICTContentSizeCategoryAccessibilityXXXL" ;;
  esac
  PUMPSYNC_TEST_LOG="$results_dir/recovery-$text_size.log" bash Scripts/ios/run-tests.sh \
    -jobs 1 -parallel-testing-enabled NO \
    -only-testing:PumpSyncUITests/PumpSyncUITests/testConnectionRecoveryOpensTandemAccount \
    -only-testing:PumpSyncUITests/PumpSyncUITests/testFeedbackTransitionsKeepOnePrimaryAction \
    -only-testing:PumpSyncUITests/PumpSyncUITests/testFeedbackTextAndActionsRemainReachableAtSystemTextSize \
    -only-testing:PumpSyncUITests/NativeRefactorUITests/testNativeTypographyAndFinalContentFollowSystemTextSize \
    -resultBundlePath "$results_dir/recovery-$text_size.xcresult"
  python3 - "$results_dir/recovery-$text_size.log" "$expected_category" <<'PYCODE'
import re, sys
log_path, expected = sys.argv[1:]
with open(log_path) as log:
    contents = log.read()
    categories = re.findall(r'NATIVE_TYPOGRAPHY category=(\S+) bodyLineHeight=', contents)
if not categories or any(category != expected for category in categories):
    raise SystemExit(f"Actual Dynamic Type category mismatch: expected {expected}, observed {categories}")
feedback_categories = re.findall(r'SYNC_FEEDBACK_TYPOGRAPHY category=(\S+) appCategory=(\S+)', contents)
if len(feedback_categories) != 2 or any(pair != (expected, expected) for pair in feedback_categories):
    raise SystemExit(f"Feedback Dynamic Type category mismatch: expected {expected}, observed {feedback_categories}")
print(f"Verified actual UIKit Dynamic Type category: {expected}")
PYCODE
  xcrun xcresulttool get test-results summary --path "$results_dir/recovery-$text_size.xcresult" > "$results_dir/recovery-$text_size-summary.json"
done
shasum -a 256 -c "$results_dir/source-hashes.txt" > "$results_dir/source-verification.txt"
echo "Full test run passed. Evidence: $results_dir"
