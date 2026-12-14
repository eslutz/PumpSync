#!/bin/bash
# Shared by the local test runners. Source after changing to the repository root.

prepare_test_results() {
  local directory="$1" previous
  mkdir -p "$directory"
  for previous in "$directory"/*.xcresult "$directory/environment.txt"; do
    if [[ -e "$previous" || -L "$previous" ]]; then
      echo "Test results already exist in $directory. Choose a new results directory." >&2
      return 1
    fi
  done
  # Reserve the path before starting a simulator, including simultaneous invocations.
  (set -C; : > "$directory/environment.txt")
}

preserve_simulator_text_size() {
  test_device_id="$1"
  if ! original_text_size="$(xcrun simctl ui "$test_device_id" content_size)" || [[ -z "$original_text_size" ]]; then
    echo "Could not read the original text size on $test_device_id." >&2
    return 1
  fi
  trap 'restore_simulator_text_size "$?"' EXIT
}

restore_simulator_text_size() {
  local status="${1:-0}" observed
  trap - EXIT
  if ! xcrun simctl ui "$test_device_id" content_size "$original_text_size" >/dev/null ||
     ! observed="$(xcrun simctl ui "$test_device_id" content_size)" ||
     [[ "$observed" != "$original_text_size" ]]; then
    echo "Could not verify restoration of simulator text size $original_text_size on $test_device_id." >&2
    if (( status == 0 )); then return 1; fi
  fi
  return "$status"
}
