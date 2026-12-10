#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEVICE_NAME="${DEVICE_NAME:-iPhone 18 Pro}"
RESULT_BUNDLE="${RESULT_BUNDLE:-/tmp/PumpSync-iPhone-App-Store-Screenshots.xcresult}"
ATTACHMENTS_DIR="${ATTACHMENTS_DIR:-/tmp/PumpSync-iPhone-App-Store-Screenshots-Attachments}"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/Documentation/app-store/listing-screenshots}"

SCREENSHOTS=(
  "iphone-app-store-listing-01-status-overview.png"
  "iphone-app-store-listing-02-sync-workflow.png"
  "iphone-app-store-listing-03-settings-pumpsync.png"
  "iphone-app-store-listing-06-tandem-account.png"
  "iphone-app-store-listing-07-apple-health.png"
  "iphone-app-store-listing-08-data-handling.png"
  "iphone-app-store-listing-09-developer.png"
)

ADDITIONAL_SCREENSHOTS=(
  "iphone-app-store-listing-00-connect-tandem.png"
  "iphone-app-store-listing-02a-sync-result-details.png"
  "iphone-app-store-listing-10-source-data.png"
)
SCREENSHOT_SET="${SCREENSHOT_SET:-all}"
case "${SCREENSHOT_SET}" in
  all) SCREENSHOTS+=("${ADDITIONAL_SCREENSHOTS[@]}") ;;
  additional) SCREENSHOTS=("${ADDITIONAL_SCREENSHOTS[@]}") ;;
  *) echo "SCREENSHOT_SET must be all or additional." >&2; exit 1 ;;
esac
export TEST_RUNNER_PUMPSYNC_LISTING_SCREENSHOT_SET="${SCREENSHOT_SET}"

# Replaces the previous iPhone with Dynamic Island (medium display) set while preserving other sizes.
archive_existing_screenshots() {
  local existing=()
  local path

  shopt -s nullglob
  for path in "${OUTPUT_DIR}"/iphone-dynamic-island-medium-app-store-listing-*.png; do
    existing+=("$(basename "${path}")")
  done
  shopt -u nullglob

  if (( ${#existing[@]} == 0 )); then
    echo "No existing iPhone App Store screenshots to archive."
    return
  fi

  local archive_dir archive_name
  archive_dir="${OUTPUT_DIR}/archive"
  archive_name="iphone-dynamic-island-medium-app-store-screenshots-$(date -u +%Y%m%dT%H%M%SZ).zip"
  mkdir -p "${archive_dir}"

  (
    cd "${OUTPUT_DIR}"
    zip -q "${archive_dir}/${archive_name}" "${existing[@]}"
    rm -f "${existing[@]}"
  )

  echo "Archived and removed ${#existing[@]} existing iPhone App Store screenshots to ${archive_dir}/${archive_name}"
}

# All listing capture scripts select, boot and style simulators the same way.
UDID="$(bash "${ROOT_DIR}/Scripts/ios/select-listing-simulator.sh" "${DEVICE_NAME}")"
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
xcodebuild test \
  -project "${ROOT_DIR}/PumpSync.xcodeproj" \
  -scheme PumpSync \
  -destination "id=${UDID}" \
  -only-testing:PumpSyncUITests/PumpSyncUITests/testIPhoneAppStoreScreenshots \
  -resultBundlePath "${RESULT_BUNDLE}"

xcrun xcresulttool export attachments \
  --path "${RESULT_BUNDLE}" \
  --output-path "${ATTACHMENTS_DIR}"

export_dir="${ATTACHMENTS_DIR}/verified"
mkdir -p "${export_dir}"
# The iPhone and Duo captures share the test's iphone-app-store-listing attachment names.
# Outputs use App Store Connect's display group: iPhone with Dynamic Island (medium display).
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

  target_name="iphone-dynamic-island-medium${screenshot#iphone}"
  pixel_size="$(sips -g pixelWidth -g pixelHeight "${ATTACHMENTS_DIR}/${source_path}" | awk '
    /pixelWidth/ { width = $2 }
    /pixelHeight/ { height = $2 }
    END { print width "x" height }
  ')"
  if [[ "${pixel_size}" != 1206x2622 ]]; then
    echo "${target_name} is ${pixel_size}; expected native 1206x2622 from an iPhone with Dynamic Island (medium display)." >&2
    exit 1
  fi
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
echo "iPhone App Store screenshots exported to ${OUTPUT_DIR}"
