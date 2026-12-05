#!/usr/bin/env bash
# Captures App Store listing screenshots for both iPhone Duo displays.
#
# XCUITest and simctl have no fold control, so the script pauses before each
# display and asks you to set the simulator's fold state in Device Hub
# (Closed for the outer display, Open for the inner display). Each export is
# checked against App Store Connect's iPhone Duo sizes, so a capture taken in
# the wrong fold state fails instead of producing an unusable image.
#
# For non-interactive runs (for example an agent), set the fold state
# yourself and pass DUO_DISPLAY=outer or DUO_DISPLAY=inner: the script then
# captures only that display, without pausing.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEVICE_NAME="${DEVICE_NAME:-iPhone Duo}"
WORK_DIR="${WORK_DIR:-/tmp/PumpSync-iPhone-Duo-App-Store-Screenshots}"
DERIVED_DATA="${WORK_DIR}/DerivedData"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/Documentation/app-store/listing-screenshots}"
DUO_DISPLAY="${DUO_DISPLAY:-}"
SCREENSHOT_ORIENTATION="${SCREENSHOT_ORIENTATION:-portrait}"

# The iPhone screenshot test drives the same seven screens on any iPhone. Its
# attachment names keep the historical iphone-6-7 prefix; this script renames
# them per display.
TEST_ID="PumpSyncUITests/PumpSyncUITests/testIPhoneAppStoreScreenshots"
SOURCE_PREFIX="iphone-6-7"
SCREENS=(
  "app-store-listing-01-status-overview.png"
  "app-store-listing-02-sync-workflow.png"
  "app-store-listing-03-settings-pumpsync.png"
  "app-store-listing-06-tandem-account.png"
  "app-store-listing-07-apple-health.png"
  "app-store-listing-08-data-handling.png"
  "app-store-listing-09-developer.png"
)

ADDITIONAL_SCREENSHOTS=(
  "app-store-listing-00-connect-tandem.png"
  "app-store-listing-02a-sync-result-details.png"
  "app-store-listing-10-source-data.png"
)
SCREENSHOT_SET="${SCREENSHOT_SET:-all}"
case "${SCREENSHOT_SET}" in
  all) SCREENS+=("${ADDITIONAL_SCREENSHOTS[@]}") ;;
  additional) SCREENS=("${ADDITIONAL_SCREENSHOTS[@]}") ;;
  *) echo "SCREENSHOT_SET must be all or additional." >&2; exit 1 ;;
esac
export TEST_RUNNER_PUMPSYNC_LISTING_SCREENSHOT_SET="${SCREENSHOT_SET}"

# display|fold state to set|expected size|output prefix
DISPLAYS=(
  "outer|Closed|1398x2034|iphone-duo-outer"
  "inner|Open|2007x2853|iphone-duo-inner"
)

case "${SCREENSHOT_ORIENTATION}" in
  portrait) ;;
  landscape)
    if [[ "${DUO_DISPLAY}" == outer ]]; then
      echo "Landscape capture is available for the Duo inner display." >&2
      exit 1
    fi
    DISPLAYS[1]="inner|Open|2853x2007|iphone-duo-inner-landscape"
    ;;
  *) echo "SCREENSHOT_ORIENTATION must be portrait or landscape." >&2; exit 1 ;;
esac

case "${DUO_DISPLAY}" in
  "")
    if [[ ! -t 0 ]]; then
      echo "Run this script from an interactive terminal, or set the fold state and pass DUO_DISPLAY=outer or DUO_DISPLAY=inner." >&2
      exit 1
    fi
    if [[ "${SCREENSHOT_ORIENTATION}" == landscape ]]; then
      DISPLAYS=("${DISPLAYS[1]}")
    fi
    ;;
  outer) DISPLAYS=("${DISPLAYS[0]}") ;;
  inner) DISPLAYS=("${DISPLAYS[1]}") ;;
  *)
    echo "DUO_DISPLAY must be outer or inner." >&2
    exit 1
    ;;
esac

# Picks the newest installed iOS runtime that supports the iPhone Duo, then
# reuses a simulator of that device type and runtime: the stock name first,
# a renamed one second. It creates one with the stock name only when none
# exists (see "Local simulator selection" in AGENTS.md). Prints the UDID.
select_simulator() {
  local selection
  selection="$(xcrun simctl list -j devices devicetypes runtimes | ruby -rjson -e '
    name = ARGV[0]
    data = JSON.parse(STDIN.read)
    type = data.fetch("devicetypes").find { |entry| entry["name"] == name }
    abort "Xcode has no #{name} device type. Install Xcode 27.1 or later." unless type
    runtime = data.fetch("runtimes")
      .select { |entry| entry["platform"] == "iOS" && entry["isAvailable"] }
      .select { |entry| entry.fetch("supportedDeviceTypes", []).any? { |supported| supported["identifier"] == type["identifier"] } }
      .max_by { |entry| entry["version"].split(".").map(&:to_i) }
    abort "No installed iOS runtime supports #{name}. Install the iOS 27.1 or later simulator runtime." unless runtime
    STDERR.puts "Using #{name} on iOS #{runtime["version"]}"
    matches = data.fetch("devices").fetch(runtime["identifier"], [])
      .select { |device| device["isAvailable"] && device["deviceTypeIdentifier"] == type["identifier"] }
    device = matches.find { |entry| entry["name"] == name } || matches.first
    if device
      puts "reuse #{device["udid"]}"
    else
      puts "create #{type["identifier"]} #{runtime["identifier"]}"
    end
  ' "${DEVICE_NAME}")" || return 1

  local action first second
  read -r action first second <<<"${selection}"
  if [[ "${action}" == "reuse" ]]; then
    echo "${first}"
  else
    xcrun simctl create "${DEVICE_NAME}" "${first}" "${second}"
  fi
}

# Replaces only the listing images for the selected display and orientation.
archive_existing_screenshots() {
  local output_prefix="$1"
  local existing=()
  local path

  shopt -s nullglob
  for path in "${OUTPUT_DIR}"/"${output_prefix}"-app-store-listing-*.png; do
    existing+=("$(basename "${path}")")
  done
  shopt -u nullglob

  if (( ${#existing[@]} == 0 )); then
    echo "No existing iPhone Duo App Store screenshots to archive."
    return
  fi

  local archive_dir archive_name
  archive_dir="${OUTPUT_DIR}/archive"
  archive_name="${output_prefix}-app-store-screenshots-$(date -u +%Y%m%dT%H%M%SZ).zip"
  mkdir -p "${archive_dir}"

  (
    cd "${OUTPUT_DIR}"
    zip -q "${archive_dir}/${archive_name}" "${existing[@]}"
    rm -f "${existing[@]}"
  )

  echo "Archived and removed ${#existing[@]} existing iPhone Duo App Store screenshots to ${archive_dir}/${archive_name}"
}

pixel_size() {
  sips -g pixelWidth -g pixelHeight "$1" | awk '
    /pixelWidth/ { width = $2 }
    /pixelHeight/ { height = $2 }
    END { print width "x" height }
  '
}

UDID="${SIMULATOR_UDID:-}"
if [[ -z "${UDID}" ]]; then
  UDID="$(select_simulator)"
fi
xcrun simctl boot "${UDID}" 2>/dev/null || true
xcrun simctl bootstatus "${UDID}" -b >/dev/null
xcrun simctl ui "${UDID}" appearance light
xcode_developer_dir="$(xcode-select -p)"
device_hub_app="${xcode_developer_dir}/../Applications/DeviceHub.app"
open -a "${device_hub_app}" --args -CurrentDeviceUDID "${UDID}"

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}" "${OUTPUT_DIR}"
xcodebuild build-for-testing \
  -project "${ROOT_DIR}/PumpSync.xcodeproj" \
  -scheme PumpSync \
  -destination "id=${UDID}" \
  -derivedDataPath "${DERIVED_DATA}"

for entry in "${DISPLAYS[@]}"; do
  IFS='|' read -r display fold_state expected_size output_prefix <<<"${entry}"
  result_bundle="${WORK_DIR}/${display}.xcresult"
  attachments_dir="${WORK_DIR}/${display}-attachments"

  if [[ -z "${DUO_DISPLAY}" ]]; then
    echo
    echo "Set the ${DEVICE_NAME} simulator to ${fold_state} in Device Hub (${display} display), wait for it to settle, then press Return."
    read -r
  fi

  test_command=(
    xcodebuild test-without-building
    -project "${ROOT_DIR}/PumpSync.xcodeproj"
    -scheme PumpSync
    -destination "id=${UDID}"
    -derivedDataPath "${DERIVED_DATA}"
    -only-testing:"${TEST_ID}"
    -resultBundlePath "${result_bundle}"
  )
  if [[ "${display}" == inner ]]; then
    # XCTest rounds the inner display down. Capture the native framebuffer instead.
    TEST_RUNNER_PUMPSYNC_LISTING_ORIENTATION="${SCREENSHOT_ORIENTATION}" \
      python3 "${ROOT_DIR}/Scripts/ios/capture-listing-framebuffer.py" "${UDID}" primary-1 "${test_command[@]}"
  else
    "${test_command[@]}"
  fi

  mkdir -p "${attachments_dir}"
  xcrun xcresulttool export attachments \
    --path "${result_bundle}" \
    --output-path "${attachments_dir}"

  export_dir="${attachments_dir}/verified"
  mkdir -p "${export_dir}"
  for screen in "${SCREENS[@]}"; do
    source_name="${SOURCE_PREFIX}-${screen}"
    target_name="${output_prefix}-${screen}"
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
      ' "${attachments_dir}/manifest.json" "${source_name}"
    )"

    if [[ -z "${source_path}" ]]; then
      echo "Missing exported attachment for ${source_name}" >&2
      exit 1
    fi

    actual_size="$(pixel_size "${attachments_dir}/${source_path}")"
    if [[ "${actual_size}" != "${expected_size}" ]]; then
      echo "${target_name} is ${actual_size}; the ${display} display needs ${expected_size} in ${SCREENSHOT_ORIENTATION}. Check that the simulator is ${fold_state}." >&2
      exit 1
    fi

    # Preserve the simulator's native geometry; never crop or stretch app UI.
    cp "${attachments_dir}/${source_path}" "${export_dir}/${target_name}"
    echo "${target_name}: ${actual_size}"
  done
  if [[ "${SCREENSHOT_SET}" == all ]]; then
    archive_existing_screenshots "${output_prefix}"
  fi
  mv "${export_dir}"/*.png "${OUTPUT_DIR}/"
done

echo "iPhone Duo App Store screenshots exported to ${OUTPUT_DIR}"
