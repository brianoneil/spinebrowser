#!/bin/sh
# Builds and runs the self-check for the ZIP reader and the extension preparation
# (Spinebrowser/Extensions/ZipArchive.swift and ExtensionCompat.swift) against zips made here.
# Usage: Tools/ExtensionCompatCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
python3 -I "$here/make-zips.py" "$work/zips"
swiftc -O "$here/../../Spinebrowser/Extensions/ZipArchive.swift" "$here/../../Spinebrowser/Extensions/ExtensionCompat.swift" \
  "$here/main.swift" -o "$work/check"
"$work/check" "$work/zips"
