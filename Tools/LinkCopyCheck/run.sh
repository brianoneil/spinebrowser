#!/bin/sh
# Builds and runs the Copy Link self-check: Spinebrowser/Model/LinkCopy.swift on its own
# (tracking parameters taken out of an address, and the Markdown form of a link).
# Usage: Tools/LinkCopyCheck/run.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -O "$here/../../Spinebrowser/Model/LinkCopy.swift" "$here/main.swift" -o "$work/link-copy-check"
"$work/link-copy-check"
