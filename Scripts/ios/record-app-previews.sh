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
DERIVED_DATA="${WORK_DIR}/DerivedData"
TEST_CLASS="PumpSyncPreviewRecording/AppPreviewRecordingTests"
PREVIEW_IPAD="iPad Pro 13-inch (M5) App Previews"
IPAD_WINDOWING_KEYS=(SBMedusaMultitaskingEnabled SBChamoisWindowingEnabled)
restore_ipad_udid=""
restore_ipad_settings=""
recorder=""

# Prints the UDID of the dedicated multitasking simulator, creating it on the newest runtime.
preview_ipad_udid() {
  xcrun simctl list --json devices devicetypes runtimes | python3 -c '
import json, subprocess, sys
name, device_name = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)
for devices in data["devices"].values():
    for d in devices:
        if d["name"] == name and d.get("isAvailable"):
            print(d["udid"]); sys.exit()
device_type = next(t for t in data["devicetypes"] if t["name"] == device_name)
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

# Read both preferences together so a simctl error cannot be mistaken for an unset key.
read_ipad_windowing() {
  xcrun simctl spawn "$1" defaults export com.apple.springboard - | python3 -c '
import plistlib, sys

prefs = plistlib.loads(sys.stdin.buffer.read())
values = []
for key in sys.argv[1:]:
    if key not in prefs:
        values.append("unset")
    elif isinstance(prefs[key], bool):
        values.append(str(int(prefs[key])))
    else:
        sys.exit(f"Unexpected value type for SpringBoard setting {key}; expected a Boolean.")
print(" ".join(values))
' "${IPAD_WINDOWING_KEYS[@]}"
}

apply_ipad_windowing() {
  local udid="$1" key index value status=0
  local -a current desired
  [[ "$2" != "$3" ]] || return 0
  read -r -a current <<<"$2"
  read -r -a desired <<<"$3"
  for index in "${!IPAD_WINDOWING_KEYS[@]}"; do
    [[ "${current[index]}" != "${desired[index]}" ]] || continue
    key="${IPAD_WINDOWING_KEYS[index]}"
    if [[ "${desired[index]}" == unset ]]; then
      xcrun simctl spawn "${udid}" defaults delete com.apple.springboard "${key}" || status=1
    else
      value=false
      [[ "${desired[index]}" == 0 ]] || value=true
      xcrun simctl spawn "${udid}" defaults write com.apple.springboard "${key}" -bool "${value}" || status=1
    fi
  done
  # SpringBoard reads the settings at boot.
  xcrun simctl shutdown "${udid}" && xcrun simctl bootstatus "${udid}" -b >&2 || status=1
  return "${status}"
}

restore_ipad_windowing() {
  local current
  [[ -n "${restore_ipad_udid}" ]] || return 0
  if xcrun simctl bootstatus "${restore_ipad_udid}" -b >&2 &&
    current="$(read_ipad_windowing "${restore_ipad_udid}")" &&
    apply_ipad_windowing "${restore_ipad_udid}" "${current}" "${restore_ipad_settings}"; then
    restore_ipad_udid=""
  else
    echo "Could not restore the original windowing settings on ${restore_ipad_udid}." >&2
    return 1
  fi
}

finish_recording() {
  local status=$?
  if [[ -n "${recorder}" ]]; then
    kill -TERM "${recorder}" 2>/dev/null || true
    wait "${recorder}" 2>/dev/null || true
  fi
  if ! restore_ipad_windowing && (( status == 0 )); then status=1; fi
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
trap finish_recording EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "${OUTPUT_DIR}" "${WORK_DIR}"
built_for=""

for display in "$@"; do
  IFS='|' read -r device orientation sim_display fold rotated_screen story <<<"$(config_for "${display}")"
  if [[ "${story}" == multitasking ]]; then
    udid="$(SIMULATOR_UDID="$(preview_ipad_udid "${device}")" bash "${ROOT_DIR}/Scripts/ios/select-listing-simulator.sh" "${device}")"
  else
    udid="$(bash "${ROOT_DIR}/Scripts/ios/select-listing-simulator.sh" "${device}")"
  fi
  if [[ "${device}" == iPad* ]]; then
    # The dedicated simulator uses the Windowed Apps defaults. Full Screen Apps hides the
    # resize corner for the regular take, then its shared simulator gets its settings back.
    current="$(read_ipad_windowing "${udid}")"
    if [[ "${story}" == multitasking ]]; then
      apply_ipad_windowing "${udid}" "${current}" "unset unset"
    elif [[ "${current}" != "0 0" ]]; then
      restore_ipad_settings="${current}"
      restore_ipad_udid="${udid}"
      apply_ipad_windowing "${udid}" "${current}" "0 0"
    fi
  fi
  xcrun simctl ui "${udid}" appearance light
  xcrun simctl status_bar "${udid}" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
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
    xcrun simctl status_bar "${udid}" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
      --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  fi

  movie="${OUTPUT_DIR}/${display}.mov"
  events="${OUTPUT_DIR}/${display}.events.json"
  rm -f "${movie}" "${events}"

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
  TEST_RUNNER_PUMPSYNC_APP_PREVIEW_EVENTS="${events}.tmp" \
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
  xcrun simctl status_bar "${udid}" clear

  (( status == 0 )) || { echo "The preview story failed on ${display}; see the result bundle in ${WORK_DIR}." >&2; exit "${status}"; }
  restore_ipad_windowing
  [[ -s "${events}.tmp" ]] || { echo "The test wrote no events for ${display}" >&2; exit 1; }
  python3 - "${events}.tmp" "${events}" "${started_at}" "${display}" "${device}" "${rotated_screen:-0}" <<'PY'
import json, sys
src, dst, started, display, device = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4], sys.argv[5]
rotated_screen = sys.argv[6] == "1"
data = json.load(open(src))
for event in data["events"]:
    event["t"] = round(event["t"] - started, 3)
data.update(display=display, device=device, rotatedScreen=rotated_screen)
json.dump(data, open(dst, "w"), indent=2, sort_keys=True)
PY
  rm -f "${events}.tmp"
  if [[ "${story}" == multitasking ]]; then
    # The same movie, read as portrait footage for the shots after the iPad turns.
    ln -sf "${display}.mov" "${OUTPUT_DIR}/${display}-portrait.mov"
    python3 - "${events}" "${OUTPUT_DIR}/${display}-portrait.events.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
w, h = data["window"]
data.update(orientation="portrait", window=[min(w, h), max(w, h)], display=data["display"] + "-portrait")
json.dump(data, open(sys.argv[2], "w"), indent=2, sort_keys=True)
PY
  fi
  size="$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0:s=x "${movie}" 2>/dev/null || echo unknown)"
  echo "Recorded ${display}: ${movie} (${size})"
done
