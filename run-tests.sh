#!/bin/bash
# Self-check for the placement logic (pure maths and settings parsing). Does not touch Finder.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
command -v swiftc >/dev/null 2>&1 || { echo "No Swift compiler found. Run: xcode-select --install"; exit 1; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
swiftc -swift-version 5 -o "$TMP/tests" "$HERE/Sources/Placement.swift" "$HERE/Tests/main.swift"
"$TMP/tests"
