#!/bin/sh
# Check the compiler selected by Xcode for app builds and tests.
set -eu

version="$(xcrun swiftc --version)"
printf '%s\n' "$version"
if ! printf '%s\n' "$version" | grep -Eq 'Swift version 6\.4(\.[0-9]+)?[[:space:]]'; then
  echo "PumpSync requires the Swift 6.4 compiler. Select an Xcode toolchain that provides Swift 6.4.x." >&2
  exit 1
fi
