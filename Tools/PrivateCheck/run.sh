#!/bin/sh
# Builds and runs the private-window self-check: the rules in Spinebrowser/Model/PrivateRules.swift
# against a stand-in for the one model type they use (stubs.swift).
# Usage: Tools/PrivateCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -O "$here/../../Spinebrowser/Model/PrivateRules.swift" "$here/stubs.swift" "$here/main.swift" -o "$work/private-check"
"$work/private-check"
