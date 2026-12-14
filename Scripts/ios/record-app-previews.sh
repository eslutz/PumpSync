#!/usr/bin/env bash
# Records the raw simulator footage for the App Store previews.
#
#   bash Scripts/ios/record-app-previews.sh <iphone|duo-outer|duo-inner|duo-inner-portrait|ipad|ipad-multitask>...
#
# For each display it boots a stock simulator (see "Local simulator selection" in
# AGENTS.md), records the screen with `simctl io recordVideo` while
# AppPreviewRecordingTests drives the preview story with demo data, and writes
#   <OUTPUT_DIR>/<display>.mov          raw recording at the display's native size
#   <OUTPUT_DIR>/<display>.events.json  beats, taps and element frames, in seconds
#                                       from the start of the recording
# Documentation/app-store/app-previews/source/compose.js turns these into the
# finished previews.
#
# ipad-multitask records the multitasking story in Windowed Apps and turns the iPad to
# portrait partway through. It also writes ipad-multitask-portrait.events.json, linked to the
# same movie, so the compositor can show the portrait part upright. A resized or Slide Over
# window shows the Home Screen and Dock, so this take uses its own simulator,
# "iPad Pro 13-inch (M5) App Previews", created when missing. Before each take the script
# reinstalls PumpSync and leaves only PumpSync on its Home Screen and in its Dock; the other
# apps stay in the App Library. This is the one exception to the stock-simulator rule.
#
# The Duo has no fold API. Set the simulator to Closed (outer) or Open (inner) in
# Device Hub before its take; the script pauses for that in an interactive
# terminal, or set DUO_FOLD_READY=1 when the fold is already right.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK_DIR="${WORK_DIR:-/tmp/PumpSync-App-Previews}"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/TestResults/app-previews/raw}"
TEST_CLASS="PumpSyncPreviewRecording/AppPreviewRecordingTests"
PREVIEW_IPAD="iPad Pro 13-inch (M5) App Previews"
# shellcheck source=Scripts/ios/capture-session.sh
source "${ROOT_DIR}/Scripts/ios/capture-session.sh"
recorder=""
take=""

# Prints the UDID of the dedicated multitasking simulator, creating it on the newest runtime.
preview_ipad_udid() {
  xcrun simctl list --json devices devicetypes runtimes | python3 -c '
import json, subprocess, sys
name, device_name = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)
device_type = next(t for t in data["devicetypes"] if t["name"] == device_name)
for devices in data["devices"].values():
    for d in devices:
        if d["name"] == name and d.get("isAvailable"):
            if d["deviceTypeIdentifier"] != device_type["identifier"]:
                sys.exit("Dedicated App Previews simulator has the wrong device type.")
            print(d["udid"])
            sys.exit()
runtimes = [r for r in data["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")
            and any(s["identifier"] == device_type["identifier"] for s in r.get("supportedDeviceTypes", []))]
runtime = max(runtimes, key=lambda r: [int(p) for p in r["version"].split(".")])
print(subprocess.check_output(["xcrun", "simctl", "create", name, device_type["identifier"], runtime["identifier"]], text=True).strip())
' "${PREVIEW_IPAD}" "$1"
}

# Reinstalls PumpSync, which also clears its saved window size and Slide Over state, and leaves
# only PumpSync on the Home Screen and in the Dock. SpringBoard reads its icon layout at boot.
arrange_preview_ipad() {
  local udid="$1" products="${DERIVED_DATA}/Build/Products/Debug-iphonesimulator"
  local folder="${HOME}/Library/Developer/CoreSimulator/Devices/${udid}/data/Library/SpringBoard"
  if [[ ! -f "${folder}/IconState.plist" && ! -f "${folder}/DesiredIconState.plist" ]]; then
    echo "No SpringBoard icon state on ${PREVIEW_IPAD} (${udid}); cannot prepare the Home Screen and Dock." >&2
    return 1
  fi
  xcrun simctl uninstall "${udid}" dev.ericslutz.PumpSync >/dev/null 2>&1 || true
  xcrun simctl install "${udid}" "${products}/PumpSync.app"
  xcrun simctl install "${udid}" "${products}/PumpSyncPreviewRecording-Runner.app"
  xcrun simctl shutdown "${udid}"
  for state in IconState DesiredIconState; do
    [[ -f "${folder}/${state}.plist" ]] || continue
    plutil -replace iconLists -json '[["dev.ericslutz.PumpSync"]]' "${folder}/${state}.plist"
    plutil -replace buttonBar -json '["dev.ericslutz.PumpSync"]' "${folder}/${state}.plist"
  done
  rm -f "${folder}/RecentAppLayouts.pb.lzfse"
  xcrun simctl bootstatus "${udid}" -b >&2
}

finish_recording() {
  local status=$?
  if [[ -n "${recorder}" ]]; then
    kill -TERM "${recorder}" 2>/dev/null || true
    wait "${recorder}" 2>/dev/null || true
  fi
  if [[ -n "${take}" && -d "${take}" ]]; then
    echo "Incomplete preview recording kept in ${take}." >&2
  fi
  if ! restore_capture_display && (( status == 0 )); then status=1; fi
  exit "${status}"
}

# display|device type|orientation|simctl display|fold state|screen rotated against the device|story
config_for() {
  case "$1" in
    iphone)    echo "iPhone 18 Pro|portrait|internal|" ;;
    duo-outer) echo "iPhone Duo|portrait|primary|Closed" ;;
    duo-inner) echo "iPhone Duo|landscape|primary-1|Open|1" ;;
    duo-inner-portrait) echo "iPhone Duo|portrait|primary-1|Open|1" ;;
    ipad)      echo "iPad Pro 13-inch (M5)|landscape|internal|" ;;
    ipad-multitask) echo "iPad Pro 13-inch (M5)|landscape|internal||0|multitasking" ;;
    *) echo "Unknown display $1. Use iphone, duo-outer, duo-inner, duo-inner-portrait, ipad or ipad-multitask." >&2; return 1 ;;
  esac
}

(( $# > 0 )) || set -- iphone duo-outer duo-inner duo-inner-portrait ipad ipad-multitask
for display in "$@"; do config_for "${display}" >/dev/null; done
command -v python3 >/dev/null
command -v ffprobe >/dev/null
trap finish_recording EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p -- "${OUTPUT_DIR}" "${WORK_DIR}"
OUTPUT_DIR="$(cd "${OUTPUT_DIR}" && pwd)"
WORK_DIR="$(cd "${WORK_DIR}" && pwd)"
DERIVED_DATA="${WORK_DIR}/DerivedData"
built_for=""

for display in "$@"; do
  IFS='|' read -r device orientation sim_display fold rotated_screen story <<<"$(config_for "${display}")"
  if [[ "${story}" == multitasking ]]; then
    # A failed lookup must never fall back to rearranging a shared iPad.
    dedicated="$(preview_ipad_udid "${device}")"
    [[ -n "${dedicated}" ]] || { echo "No dedicated preview iPad." >&2; exit 1; }
    udid="$(SIMULATOR_UDID="${dedicated}" bash "${ROOT_DIR}/Scripts/ios/select-listing-simulator.sh" "${device}")"
    [[ "${udid}" == "${dedicated}" ]] || { echo "Unexpected preview iPad." >&2; exit 1; }
  else
    udid="$(bash "${ROOT_DIR}/Scripts/ios/select-listing-simulator.sh" "${device}")"
  fi
  if [[ "${device}" == iPad* ]]; then
    # The dedicated simulator uses the Windowed Apps defaults. Full Screen Apps hides the
    # resize corner for the regular take, then its shared simulator gets its settings back.
    if [[ "${story}" == multitasking ]]; then
      current="$(read_ipad_windowing "${udid}")"
      apply_ipad_windowing "${udid}" "${current}" "unset unset"
    else
      use_full_screen_ipad "${udid}"
    fi
  fi
  if [[ -n "${fold}" && "${DUO_FOLD_READY:-0}" != 1 ]]; then
    open -a "$(xcode-select -p)/../Applications/DeviceHub.app" --args -CurrentDeviceUDID "${udid}"
    if [[ -t 0 ]]; then
      echo "Set ${device} to ${fold} in Device Hub, wait for it to settle, then press Return."
      read -r
    else
      echo "Set ${device} to ${fold} in Device Hub, then rerun with DUO_FOLD_READY=1." >&2
      exit 1
    fi
  fi

  if [[ "${built_for}" != "${device}:${udid}" ]]; then
    xcodebuild build-for-testing -quiet \
      -project "${ROOT_DIR}/PumpSync.xcodeproj" -scheme "PumpSync App Previews" \
      -destination "id=${udid}" -derivedDataPath "${DERIVED_DATA}"
    built_for="${device}:${udid}"
  fi

  if [[ "${story}" == multitasking ]]; then
    arrange_preview_ipad "${udid}"
  fi
  begin_capture_display "${udid}" 9:41

  take="$(mktemp -d "${OUTPUT_DIR}/.take-${display}-XXXXXXXX")"
  movie="${take}/${display}.mov"
  events="${take}/${display}.events.json"

  # Start the recording first, and note when simctl reports it started; the test's
  # event times are converted to seconds from that moment.
  record_log="${WORK_DIR}/${display}.record.log"
  display_args=()
  [[ "${sim_display}" != internal ]] && display_args=(--display="${sim_display}")
  xcrun simctl io "${udid}" recordVideo --codec=h264 ${display_args[@]+"${display_args[@]}"} --force "${movie}" \
    >"${record_log}" 2>&1 &
  recorder=$!
  started_at=""
  for _ in $(seq 1 100); do
    if grep -q "Recording started" "${record_log}" 2>/dev/null; then
      started_at="$(python3 -c 'import time; print(time.time())')"
      break
    fi
    sleep 0.05
  done
  [[ -n "${started_at}" ]] || { echo "simctl did not start recording" >&2; kill "${recorder}" 2>/dev/null; exit 1; }

  set +e
  TEST_RUNNER_PUMPSYNC_APP_PREVIEW_EVENTS="${events}" \
  TEST_RUNNER_PUMPSYNC_APP_PREVIEW_ORIENTATION="${orientation}" \
  TEST_RUNNER_PUMPSYNC_APP_PREVIEW_ROTATED_SCREEN="${rotated_screen:-0}" \
    xcodebuild test-without-building -quiet \
      -project "${ROOT_DIR}/PumpSync.xcodeproj" -scheme "PumpSync App Previews" \
      -destination "id=${udid}" -derivedDataPath "${DERIVED_DATA}" \
      -only-testing:"${TEST_CLASS}/$([[ "${story}" == multitasking ]] && echo testRecordMultitaskingStory || echo testRecordAppPreviewStory)" \
      -resultBundlePath "${WORK_DIR}/${display}-$(date +%s).xcresult"
  status=$?
  set -e
  sleep 0.5
  kill -INT "${recorder}"
  wait "${recorder}" || true
  recorder=""
  restore_capture_display

  (( status == 0 )) || { echo "The preview story failed on ${display}; see the result bundle in ${WORK_DIR}." >&2; exit "${status}"; }
  python3 "${ROOT_DIR}/Scripts/ios/finish-preview-recording.py" \
    "${take}" "${display}" "${device}" "${orientation}" "${rotated_screen:-0}" "${started_at}"
  take=""
done
