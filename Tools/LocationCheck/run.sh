#!/bin/sh
# Builds and runs the Mac location self-check: the page script and permission rules in
# Spinebrowser/Web/ against real WebKit pages, with a made-up location and made-up answers.
# Usage: Tools/LocationCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -D LOCATION_CHECK "$here/../../Spinebrowser/Web/GeolocationScript.swift" \
  "$here/../../Spinebrowser/Web/WebGeolocation.swift" "$here/main.swift" -o "$work/location-check"
"$work/location-check"
