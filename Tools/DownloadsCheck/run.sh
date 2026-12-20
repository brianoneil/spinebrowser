#!/bin/sh
# Builds and runs the downloads self-check: Spinebrowser/Model/Downloads.swift is Foundation only,
# so it compiles as it stands. Covers numbered names, state transitions, the saved list's round
# trip and grouping by day.
# Usage: Tools/DownloadsCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -O "$here/../../Spinebrowser/Model/Downloads.swift" "$here/main.swift" -o "$work/downloads-check"
"$work/downloads-check"
