#!/bin/sh
# Builds and runs the media self-check: Spinebrowser/Model/MediaState.swift, which is pure, against
# the rules for the speaker mark, for Picture in Picture on leaving a tab, and for reading a page's report.
# Usage: Tools/MediaCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -O "$here/../../Spinebrowser/Model/MediaState.swift" "$here/main.swift" -o "$work/media-check"
"$work/media-check"
