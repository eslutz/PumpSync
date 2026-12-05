#!/bin/bash
# Print the UDID of a booted iPhone SE (3rd generation) on iOS 27.0.
# Reuse an available simulator; create one with the stock name only when the
# device type and runtime combination is missing (see AGENTS.md).
set -euo pipefail

runtime="com.apple.CoreSimulator.SimRuntime.iOS-27-0"
device_type="com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation"
device_name="iPhone SE (3rd generation)"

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
xcrun simctl bootstatus "$device_id" -b >&2
printf '%s\n' "$device_id"
