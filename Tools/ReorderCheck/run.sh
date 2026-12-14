#!/bin/sh
# Builds and runs the reorder self-check: the pure part of Spinebrowser/Model/Reorder.swift against
# stand-ins for the model types and a copy of Library.pinnedEntries (stubs.swift).
# Usage: Tools/ReorderCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
awk '/MARK: Reading the Library as lines/{exit} {print}' "$here/../../Spinebrowser/Model/Reorder.swift" > "$work/core.swift"
swiftc -O "$work/core.swift" "$here/stubs.swift" "$here/main.swift" -o "$work/reorder-check"
"$work/reorder-check"
