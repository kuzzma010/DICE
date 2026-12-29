#!/bin/bash
# Run from any directory with Swift and Node.js installed. No network or DB.
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -O -swift-version 5 ../DICE/Core/*.swift Parity.swift -o "$tmp/parity"
node parity.mjs > "$tmp/reference.bin"
"$tmp/parity" "$tmp/reference.bin"
