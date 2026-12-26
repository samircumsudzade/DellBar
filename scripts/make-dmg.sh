#!/bin/bash
# Builds the app and packs it as build/DellBar-<version>.dmg, with a checksum beside it.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build.sh
name="DellBar-$(tr -d '[:space:]' < VERSION).dmg"
folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
cp -R build/DellBar.app "$folder/"
ln -s /Applications "$folder/Applications"
hdiutil create -volname DellBar -srcfolder "$folder" -format UDZO -ov "build/$name"
hdiutil verify "build/$name"
(cd build && shasum -a 256 "$name" | tee "$name.sha256")
