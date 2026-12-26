#!/bin/bash
# Tests the protocol code against a simulated monitor. No monitor needed.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 Sources/DDCProtocol.swift Tests/main.swift -o "$out/tests"
"$out/tests"
