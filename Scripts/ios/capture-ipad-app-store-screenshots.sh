#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEVICE_NAME="${DEVICE_NAME:-iPad Pro 13-inch (M5)}"
RESULT_BUNDLE="${RESULT_BUNDLE:-/tmp/PumpSync-iPad-App-Store-Screenshots.xcresult}"
ATTACHMENTS_DIR="${ATTACHMENTS_DIR:-/tmp/PumpSync-iPad-App-Store-Screenshots-Attachments}"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/Documentation/app-store/listing-screenshots}"
SCREENSHOT_ORIENTATION="${SCREENSHOT_ORIENTATION:-portrait}"

case "${SCREENSHOT_ORIENTATION}" in
  portrait) output_prefix="ipad-pro-13" ;;
  landscape) output_prefix="ipad-pro-13-landscape" ;;
  *) echo "SCREENSHOT_ORIENTATION must be portrait or landscape." >&2; exit 1 ;;
esac

SCREENSHOTS=(
  "ipad-pro-13-app-store-listing-01-status-overview.png"
  "ipad-pro-13-app-store-listing-02-sync-workflow.png"
  "ipad-pro-13-app-store-listing-03-settings-pumpsync.png"
  "ipad-pro-13-app-store-listing-06-tandem-account.png"
  "ipad-pro-13-app-store-listing-07-apple-health.png"
  "ipad-pro-13-app-store-listing-08-data-handling.png"
  "ipad-pro-13-app-store-listing-09-developer.png"
)

ADDITIONAL_SCREENSHOTS=(
  "ipad-pro-13-app-store-listing-00-connect-tandem.png"
  "ipad-pro-13-app-store-listing-02a-sync-result-details.png"
  "ipad-pro-13-app-store-listing-10-source-data.png"
)
SCREENSHOT_SET="${SCREENSHOT_SET:-all}"
case "${SCREENSHOT_SET}" in
  all) SCREENSHOTS+=("${ADDITIONAL_SCREENSHOTS[@]}") ;;
  additional) SCREENSHOTS=("${ADDITIONAL_SCREENSHOTS[@]}") ;;
  *) echo "SCREENSHOT_SET must be all or additional." >&2; exit 1 ;;
esac
export TEST_RUNNER_PUMPSYNC_LISTING_SCREENSHOT_SET="${SCREENSHOT_SET}"

# Replaces only the listing images for the selected orientation.
archive_existing_screenshots() {
  local existing=()
  local path

  shopt -s nullglob
  for path in "${OUTPUT_DIR}"/"${output_prefix}"-app-store-listing-*.png; do
    existing+=("$(basename "${path}")")
  done
  shopt -u nullglob

  if (( ${#existing[@]} == 0 )); then
    echo "No existing iPad App Store screenshots to archive."
    return
  fi

  local archive_dir archive_name
  archive_dir="${OUTPUT_DIR}/archive"
  archive_name="ipad-${SCREENSHOT_ORIENTATION}-app-store-screenshots-$(date -u +%Y%m%dT%H%M%SZ).zip"
  mkdir -p "${archive_dir}"

  (
    cd "${OUTPUT_DIR}"
    zip -q "${archive_dir}/${archive_name}" "${existing[@]}"
    rm -f "${existing[@]}"
  )

  echo "Archived and removed ${#existing[@]} existing iPad App Store screenshots to ${archive_dir}/${archive_name}"
}

# All listing capture scripts select, boot and style simulators the same way.
UDID="$(bash "${ROOT_DIR}/Scripts/ios/select-listing-simulator.sh" "${DEVICE_NAME}")"
# Listing images need Full Screen Apps. Windowed Apps, the iPadOS default, draws a
# resize corner on the app. SpringBoard reads the setting at boot, so reboot when it changes.
springboard_flag() {
  xcrun simctl spawn "${UDID}" defaults read com.apple.springboard "$1" 2>/dev/null || echo unset
}
if [[ "$(springboard_flag SBMedusaMultitaskingEnabled)" != 0 || "$(springboard_flag SBChamoisWindowingEnabled)" != 0 ]]; then
  xcrun simctl spawn "${UDID}" defaults write com.apple.springboard SBMedusaMultitaskingEnabled -bool false
  xcrun simctl spawn "${UDID}" defaults write com.apple.springboard SBChamoisWindowingEnabled -bool false
  xcrun simctl shutdown "${UDID}"
  xcrun simctl bootstatus "${UDID}" -b >&2
  echo "Switched ${DEVICE_NAME} to Full Screen Apps."
fi
xcrun simctl ui "${UDID}" appearance light
# A fixed status bar keeps every listing image at 9:41 with full indicators.
# An ISO time also fixes the date that iPad shows beside the clock. simctl takes it in
# UTC and shows it in the Mac's time zone, so convert local 9:41 to UTC.
status_time="$(date -u -r "$(date -j -f "%Y-%m-%d %H:%M:%S" "2007-01-09 09:41:00" +%s)" +"%Y-%m-%dT%H:%M:%S.000Z")"
xcrun simctl status_bar "${UDID}" override --time "${status_time}" --batteryState charged --batteryLevel 100 \
  --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4
trap 'xcrun simctl status_bar "${UDID}" clear >/dev/null 2>&1 || true' EXIT

rm -rf "${RESULT_BUNDLE}" "${ATTACHMENTS_DIR}"
mkdir -p "${ATTACHMENTS_DIR}" "${OUTPUT_DIR}"
test_command=(
  xcodebuild test
  -project "${ROOT_DIR}/PumpSync.xcodeproj"
  -scheme PumpSync
  -destination "id=${UDID}"
  -only-testing:PumpSyncUITests/PumpSyncUITests/testIPadAppStoreScreenshots
  -resultBundlePath "${RESULT_BUNDLE}"
)
if [[ "${SCREENSHOT_ORIENTATION}" == landscape ]]; then
  TEST_RUNNER_PUMPSYNC_LISTING_ORIENTATION=landscape \
    python3 "${ROOT_DIR}/Scripts/ios/capture-listing-framebuffer.py" "${UDID}" primary "${test_command[@]}"
else
  "${test_command[@]}"
fi

xcrun xcresulttool export attachments \
  --path "${RESULT_BUNDLE}" \
  --output-path "${ATTACHMENTS_DIR}"

export_dir="${ATTACHMENTS_DIR}/verified"
mkdir -p "${export_dir}"
for screenshot in "${SCREENSHOTS[@]}"; do
  source_path="$(
    ruby -rjson -e '
      manifest = JSON.parse(File.read(ARGV[0]))
      expected = ARGV[1]
      stem = expected.sub(/\.png\z/, "")
      attachment = manifest.flat_map { |test| test.fetch("attachments", []) }.find do |entry|
        suggested = entry.fetch("suggestedHumanReadableName", "")
        suggested == expected || suggested.start_with?("#{stem}_")
      end
      puts attachment.fetch("exportedFileName", "") if attachment
    ' "${ATTACHMENTS_DIR}/manifest.json" "${screenshot}"
  )"

  if [[ -z "${source_path}" ]]; then
    echo "Missing exported attachment for ${screenshot}" >&2
    exit 1
  fi

  pixel_size="$(sips -g pixelWidth -g pixelHeight "${ATTACHMENTS_DIR}/${source_path}" | awk '
    /pixelWidth/ { width = $2 }
    /pixelHeight/ { height = $2 }
    END { print width "x" height }
  ')"
  target_name="${output_prefix}${screenshot#ipad-pro-13}"
  case "${SCREENSHOT_ORIENTATION}:${pixel_size}" in
    portrait:2064x2752|portrait:2048x2732|landscape:2752x2064|landscape:2732x2048) ;;
    *) echo "${target_name} is ${pixel_size}; expected a full-screen 13-inch iPad in ${SCREENSHOT_ORIENTATION}." >&2; exit 1 ;;
  esac
  if [[ "$(sips -g hasAlpha "${ATTACHMENTS_DIR}/${source_path}" | awk '/hasAlpha/ { print $2 }')" != no ]]; then
    echo "${target_name} has an alpha channel, which App Store Connect rejects." >&2
    exit 1
  fi
  cp "${ATTACHMENTS_DIR}/${source_path}" "${export_dir}/${target_name}"
  echo "${target_name}: ${pixel_size}"
done

if [[ "${SCREENSHOT_SET}" == all ]]; then
  archive_existing_screenshots
fi
mv "${export_dir}"/*.png "${OUTPUT_DIR}/"
echo "iPad App Store screenshots exported to ${OUTPUT_DIR}"
