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

# display|fold state to set|accepted portrait size (landscape is also accepted)
DISPLAYS=(
  "outer|Closed|1398x2034"
  "inner|Open|2007x2853"
)

case "${DUO_DISPLAY}" in
  "")
    if [[ ! -t 0 ]]; then
      echo "Run this script from an interactive terminal, or set the fold state and pass DUO_DISPLAY=outer or DUO_DISPLAY=inner." >&2
      exit 1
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

# Moves every existing iPhone Duo listing image for the displays being captured, including screens that are no
# longer captured, into a timestamped zip so the directory only holds the new set.
archive_existing_screenshots() {
  local existing=()
  local path

  local entry display
  shopt -s nullglob
  for entry in "${DISPLAYS[@]}"; do
    display="${entry%%|*}"
    for path in "${OUTPUT_DIR}"/iphone-duo-"${display}"-app-store-listing-*.png; do
      existing+=("$(basename "${path}")")
    done
  done
  shopt -u nullglob

  if (( ${#existing[@]} == 0 )); then
    echo "No existing iPhone Duo App Store screenshots to archive."
    return
  fi

  local archive_dir archive_name
  archive_dir="${OUTPUT_DIR}/archive"
  archive_name="iphone-duo-app-store-screenshots-$(date -u +%Y%m%dT%H%M%SZ).zip"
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

UDID="$(select_simulator)"
xcrun simctl boot "${UDID}" 2>/dev/null || true
xcrun simctl bootstatus "${UDID}" -b >/dev/null
xcrun simctl ui "${UDID}" appearance light
open -a Simulator --args -CurrentDeviceUDID "${UDID}"

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}" "${OUTPUT_DIR}"
archive_existing_screenshots

xcodebuild build-for-testing \
  -project "${ROOT_DIR}/PumpSync.xcodeproj" \
  -scheme PumpSync \
  -destination "id=${UDID}" \
  -derivedDataPath "${DERIVED_DATA}"

for entry in "${DISPLAYS[@]}"; do
  IFS='|' read -r display fold_state expected_size <<<"${entry}"
  expected_width="${expected_size%x*}"
  expected_height="${expected_size#*x}"
  result_bundle="${WORK_DIR}/${display}.xcresult"
  attachments_dir="${WORK_DIR}/${display}-attachments"

  if [[ -z "${DUO_DISPLAY}" ]]; then
    echo
    echo "Set the ${DEVICE_NAME} simulator to ${fold_state} in Device Hub (${display} display), wait for it to settle, then press Return."
    read -r
  fi

  xcodebuild test-without-building \
    -project "${ROOT_DIR}/PumpSync.xcodeproj" \
    -scheme PumpSync \
    -destination "id=${UDID}" \
    -derivedDataPath "${DERIVED_DATA}" \
    -only-testing:"${TEST_ID}" \
    -resultBundlePath "${result_bundle}"

  mkdir -p "${attachments_dir}"
  xcrun xcresulttool export attachments \
    --path "${result_bundle}" \
    --output-path "${attachments_dir}"

  for screen in "${SCREENS[@]}"; do
    source_name="${SOURCE_PREFIX}-${screen}"
    target_name="iphone-duo-${display}-${screen}"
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
    if [[ "${actual_size}" != "${expected_width}x${expected_height}" && "${actual_size}" != "${expected_height}x${expected_width}" ]]; then
      echo "${target_name} is ${actual_size}; the ${display} display needs ${expected_size} (or landscape). Check that the simulator is ${fold_state}." >&2
      exit 1
    fi

    # Preserve the simulator's native geometry; never crop or stretch app UI.
    cp "${attachments_dir}/${source_path}" "${OUTPUT_DIR}/${target_name}"
    echo "${target_name}: ${actual_size}"
  done
done

echo "iPhone Duo App Store screenshots exported to ${OUTPUT_DIR}"
