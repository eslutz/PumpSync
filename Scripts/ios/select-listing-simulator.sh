#!/bin/bash
# Print the UDID of a booted simulator for App Store listing captures.
#
# Usage: select-listing-simulator.sh "<device type name>"
#
# SIMULATOR_UDID, when set, selects that simulator. Otherwise this picks the
# newest installed iOS runtime that supports the device type and reuses a
# simulator of that type and runtime: the stock name first, a renamed one
# second. The dedicated multitasking preview iPad requires an explicit UDID.
# It creates a stock simulator only when no eligible match exists.
set -euo pipefail

device_name="${1:?Usage: select-listing-simulator.sh \"<device type name>\"}"

if [[ -n "${SIMULATOR_UDID:-}" ]]; then
  device_id="${SIMULATOR_UDID}"
else
  selection="$(xcrun simctl list --json devices devicetypes runtimes | python3 -c '
import json, sys
name = sys.argv[1]
data = json.load(sys.stdin)
preview_ipad_name = "iPad Pro 13-inch (M5) App Previews"
device_type = next((t for t in data["devicetypes"] if t["name"] == name), None)
if device_type is None:
    sys.exit(f"Xcode has no {name} device type. Install the Xcode version that adds it.")
runtimes = [r for r in data["runtimes"]
            if r.get("platform") == "iOS" and r.get("isAvailable")
            and any(s["identifier"] == device_type["identifier"] for s in r.get("supportedDeviceTypes", []))]
if not runtimes:
    sys.exit(f"No installed iOS runtime supports {name}. Install a simulator runtime that does.")
runtime = max(runtimes, key=lambda r: [int(part) for part in r["version"].split(".")])
print("Using " + name + " on iOS " + runtime["version"], file=sys.stderr)
matches = [d for d in data["devices"].get(runtime["identifier"], [])
           if d.get("isAvailable") and d.get("deviceTypeIdentifier") == device_type["identifier"]
           and d["name"] != preview_ipad_name]
matches.sort(key=lambda d: (d["name"] != name, d["state"] != "Booted", d["udid"]))
if matches:
    print("reuse", matches[0]["udid"])
else:
    print("create", device_type["identifier"], runtime["identifier"])
' "${device_name}")"
  read -r action first second <<<"${selection}"
  if [[ "${action}" == reuse ]]; then
    device_id="${first}"
  else
    device_id="$(xcrun simctl create "${device_name}" "${first}" "${second}")"
    echo "Created ${device_name} simulator ${device_id}" >&2
  fi
fi

xcrun simctl bootstatus "${device_id}" -b >&2
printf '%s\n' "${device_id}"
