#!/bin/bash
# Exhaustive actual simulator text settings; no launch-environment approximation.
set -euo pipefail
cd "$(dirname "$0")/../.."
if (( $# != 1 )); then
  echo "Usage: bash Scripts/ios/validate-design-accessibility.sh <booted-simulator-id>" >&2
  exit 2
fi
device_id="$1"
results_dir="${PUMPSYNC_DESIGN_RESULTS_DIR:-TestResults/design-type-$(date -u +%Y%m%dT%H%M%SZ)}"
source Scripts/ios/test-session.sh
prepare_test_results "$results_dir"
results_dir="$(cd "$results_dir" && pwd)"
derived_data_path="${PUMPSYNC_DESIGN_DERIVED_DATA:-$results_dir/DerivedData}"
preserve_simulator_text_size "$device_id"
xcodebuild -version > "$results_dir/environment.txt"
xcrun simctl list devices available --json > "$results_dir/devices.json"
git ls-files -z --cached --others --exclude-standard -- PumpSync PumpSyncTests PumpSyncUITests project.yml PumpSync.xcodeproj Scripts/ios/test-session.sh Scripts/ios/validate-design-accessibility.sh Scripts/ios/run-tests.sh Scripts/validate-swift.sh \
  | xargs -0 shasum -a 256 > "$results_dir/source-hashes.txt"
export PUMPSYNC_TEST_DESTINATION="platform=iOS Simulator,id=$device_id"
# A successful UI test under a stale simulator setting does not check the requested layout.
for setting in extra-small:XS small:S medium:M large:L extra-large:XL extra-extra-large:XXL extra-extra-extra-large:XXXL \
  accessibility-medium:AccessibilityM accessibility-large:AccessibilityL accessibility-extra-large:AccessibilityXL \
  accessibility-extra-extra-large:AccessibilityXXL accessibility-extra-extra-extra-large:AccessibilityXXXL; do
  size="${setting%:*}"
  category="UICTContentSizeCategory${setting#*:}"
  echo "Checking actual simulator content size: $size"
  xcrun simctl ui "$device_id" content_size "$size"
  xcrun simctl ui "$device_id" content_size > "$results_dir/$size-setting.txt"
  PUMPSYNC_TEST_LOG="$results_dir/$size.log" bash Scripts/ios/run-tests.sh \
    -jobs 1 -parallel-testing-enabled NO -derivedDataPath "$derived_data_path" \
    -only-testing:PumpSyncUITests/PumpSyncUITests/testDesignReviewAdaptiveReachability \
    -only-testing:PumpSyncUITests/PumpSyncUITests/testTandemSignInFieldsAndRegionalDisclosureAreReachable \
    -only-testing:PumpSyncUITests/NativeRefactorUITests/testHistoryAndSettingsTextFollowsSystemSize \
    -resultBundlePath "$results_dir/$size.xcresult" > "$results_dir/$size-console.log" 2>&1
  observed="$(sed -n 's/^DESIGN_ACCESSIBILITY category=//p' "$results_dir/$size.log" | sort -u)"
  core="$(sed -n 's/^CORE_TYPOGRAPHY category=\([^ ]*\) .*/\1/p' "$results_dir/$size.log" | sort -u)"
  signin="$(sed -n 's/^SIGNIN_TEST category=\([^ ]*\) .*/\1/p' "$results_dir/$size.log" | sort -u)"
  if [[ "$observed" != "$category" || "$core" != "$category" || "$signin" != "$category" ]]; then
    echo "Expected UIKit category $category for $size, observed ${observed:-none}, ${core:-none} and ${signin:-none}." >&2
    exit 1
  fi
  xcrun xcresulttool get test-results summary --path "$results_dir/$size.xcresult" > "$results_dir/$size-summary.json"
done
shasum -a 256 -c "$results_dir/source-hashes.txt" > "$results_dir/source-verification.txt"
restore_simulator_text_size
echo "All twelve text categories passed. Evidence: $results_dir"
