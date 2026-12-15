#!/bin/sh
# Builds and runs the history self-check: the pure part of Spinebrowser/Model/History.swift
# (everything above the file persistence), against the assertions in main.swift.
# Usage: Tools/HistoryCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
awk '/^\/\/\/ History lives in its own file/{exit} {print}' "$here/../../Spinebrowser/Model/History.swift" > "$work/core.swift"
swiftc -O "$work/core.swift" "$here/main.swift" -o "$work/history-check"
"$work/history-check"
