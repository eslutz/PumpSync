#!/bin/bash
# Latest stable Xcode preflight (minimum 27.2). Hosted Cloud acceptance is verified separately.
# Record the selected toolchain and preserve compact-device runtime coverage.
set -euo pipefail
cd "$(dirname "$0")/../.."

if (( $# != 0 )); then
  echo "Usage: bash Scripts/ios/validate-cloud-tests.sh (no test filters allowed)" >&2
  exit 2
fi

minimum_xcode_version="27.2"
runtime="com.apple.CoreSimulator.SimRuntime.iOS-27-0"
device_type="com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation"
device_name="iPhone SE (3rd generation)"
results_dir="${PUMPSYNC_CLOUD_RESULTS_DIR:-TestResults/cloud-$(date -u +%Y%m%dT%H%M%SZ)}"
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
    raise SystemExit("Cloud preflight requires the iOS 27.0 runtime. Install it in Xcode Settings > Components.")
print("Runtime:", runtime["name"], "build", runtime["buildversion"])
' "$runtime" | tee -a "$results_dir/environment.txt"

device_id="$(xcrun simctl list devices available --json | python3 -c '
import json, sys
runtime, stock_name, device_type = sys.argv[1:]
matches = [d for d in json.load(sys.stdin)["devices"].get(runtime, [])
           if d.get("isAvailable") and d.get("deviceTypeIdentifier") == device_type]
# Prefer the reusable stock device. A renamed simulator is equally capable
# of exercising the required model and runtime when it is the only match.
matches.sort(key=lambda d: (d["name"] != stock_name, d["state"] != "Booted", d["udid"]))
print(matches[0]["udid"] if matches else "")
' "$runtime" "$device_name" "$device_type")"
if [[ -z "$device_id" ]]; then
  device_id="$(xcrun simctl create "$device_name" "$device_type" "$runtime")"
fi
xcrun simctl bootstatus "$device_id" -b
xcodegen generate
cleanup() {
  xcrun simctl ui "$device_id" content_size "$original_content_size" >/dev/null 2>&1 || true
}
original_content_size="$(xcrun simctl ui "$device_id" content_size)"
trap cleanup EXIT
xcrun simctl ui "$device_id" content_size large

{
  echo "Device: iPhone SE (3rd generation), iOS 27.0, $device_id"
  echo "Commit: $(git rev-parse HEAD)"
  git status --short
} | tee -a "$results_dir/environment.txt"
git ls-files -z --cached --others --exclude-standard -- PumpSync PumpSyncTests PumpSyncUITests project.yml PumpSync.xcodeproj Scripts/ios/validate-cloud-tests.sh Scripts/ios/validate-tests.sh Scripts/validate-swift.sh \
  | xargs -0 shasum -a 256 > "$results_dir/source-hashes.txt"
export PUMPSYNC_TEST_DESTINATION="platform=iOS Simulator,id=$device_id"

# One complete run; never turn failures into success with retry-until-pass.
PUMPSYNC_TEST_LOG="$results_dir/full.log" bash Scripts/ios/validate-tests.sh \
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
  PUMPSYNC_TEST_LOG="$results_dir/recovery-$text_size.log" bash Scripts/ios/validate-tests.sh \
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
echo "Cloud device preflight passed. Evidence: $results_dir"
