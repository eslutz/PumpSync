#!/usr/bin/env bash
# Shared by the screenshot and preview scripts. Restore only settings we change.

IPAD_WINDOWING_KEYS=(SBMedusaMultitaskingEnabled SBChamoisWindowingEnabled)
restore_ipad_udid=""
restore_ipad_settings=""
capture_device=""
capture_appearance=""
capture_status=0

# Use private defaults. Explicit destinations may contain unrelated data.
prepare_listing_outputs() {
  local work contents
  if [[ -z "${RESULT_BUNDLE:-}" || -z "${ATTACHMENTS_DIR:-}" ]]; then
    work="$(mktemp -d "${TMPDIR:-/tmp}/PumpSync-Listing-XXXXXXXX")"
    RESULT_BUNDLE="${RESULT_BUNDLE:-${work}/Screenshots.xcresult}"
    ATTACHMENTS_DIR="${ATTACHMENTS_DIR:-${work}/attachments}"
  fi
  if [[ -e "${RESULT_BUNDLE}" || -L "${RESULT_BUNDLE}" ]]; then
    echo "Choose an unused RESULT_BUNDLE path. Preserved ${RESULT_BUNDLE}." >&2
    return 1
  fi
  mkdir -p -- "${ATTACHMENTS_DIR}"
  contents="$(ls -A -- "${ATTACHMENTS_DIR}")"
  if [[ -L "${ATTACHMENTS_DIR}" || -n "${contents}" ]]; then
    echo "Choose an empty ATTACHMENTS_DIR. Preserved ${ATTACHMENTS_DIR}." >&2
    return 1
  fi
  echo "Screenshot results in ${RESULT_BUNDLE} and ${ATTACHMENTS_DIR}"
}

begin_capture_display() {
  local device="$1" time="$2" status
  status="$(xcrun simctl status_bar "${device}" list)"
  capture_appearance="$(xcrun simctl ui "${device}" appearance)"
  capture_device="${device}"
  xcrun simctl ui "${device}" appearance light
  # simctl can clear the whole bar but cannot remove one override. Keep a
  # caller's custom status bar exactly as it is.
  if grep -Ev '^[[:space:]]*(Current Status Bar Overrides:?|=+)?[[:space:]]*$' <<<"${status}" >/dev/null; then
    echo "Preserving the simulator’s existing status bar overrides." >&2
  else
    capture_status=1
    xcrun simctl status_bar "${device}" override --time "${time}" --dataNetwork wifi \
      --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  fi
}

restore_capture_display() {
  local failed=0
  if [[ -n "${capture_device}" ]]; then
    if (( capture_status )); then
      xcrun simctl status_bar "${capture_device}" clear || failed=1
    fi
    xcrun simctl ui "${capture_device}" appearance "${capture_appearance}" || failed=1
    if (( ! failed )); then
      capture_device=""
      capture_status=0
    else
      echo "Could not restore all display settings on ${capture_device}." >&2
    fi
  fi
  restore_ipad_windowing || failed=1
  return "${failed}"
}

use_full_screen_ipad() {
  local current
  current="$(read_ipad_windowing "$1")"
  if [[ "${current}" != "0 0" ]]; then
    restore_ipad_settings="${current}"
    restore_ipad_udid="$1"
    apply_ipad_windowing "$1" "${current}" "0 0"
  fi
}

finish_listing() {
  local code=$?
  if ! restore_capture_display && (( code == 0 )); then code=1; fi
  exit "${code}"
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
