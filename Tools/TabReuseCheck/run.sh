#!/bin/sh
# Builds and runs the tab-reuse self-check: the rules in Spinebrowser/Model/TabReuse.swift
# against a stand-in for the one model type they use (stubs.swift).
# Usage: Tools/TabReuseCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -O "$here/../../Spinebrowser/Model/TabReuse.swift" "$here/stubs.swift" "$here/main.swift" -o "$work/tab-reuse-check"
"$work/tab-reuse-check"
