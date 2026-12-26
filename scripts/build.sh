#!/bin/bash
# Builds build/DellBar.app. Needs Apple's free Command Line Tools; with Xcode 26 the logo becomes live Liquid Glass.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "DellBar needs a Mac with Apple silicon (M1 or later)." >&2; exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "First install Apple's Command Line Tools (xcode-select --install), then run this again." >&2; exit 1
fi

version="$(tr -d '[:space:]' < VERSION)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION must look like 1.2.3" >&2; exit 1; }

app=build/DellBar.app
resources="$app/Contents/Resources"
rm -rf "$app" build/icon.plist
mkdir -p "$app/Contents/MacOS" "$resources"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.dellbar</string>
  <key>CFBundleName</key><string>DellBar</string>
  <key>CFBundleExecutable</key><string>DellBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>NSAudioCaptureUsageDescription</key><string>DellBar turns the sound down before it goes to the monitor. It records nothing.</string>
  <key>NSHumanReadableCopyright</key><string>Built by samjum. MIT License.</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

echo "Building DellBar ${version}…"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.4 Sources/*.swift -o "$app/Contents/MacOS/DellBar"

# Real Liquid Glass, drawn live by macOS 26 and later, has to be prepared by Xcode 26.
# Without that the app gets the same logo as finished pictures.
developer="$(xcode-select -p 2>/dev/null || true)"
if ! DEVELOPER_DIR="$developer" xcrun --find actool >/dev/null 2>&1; then
    developer=/Applications/Xcode.app/Contents/Developer
fi
if [[ -d "$developer" ]] && DEVELOPER_DIR="$developer" xcrun actool Icon/AppIcon.icon --compile "$resources" --app-icon AppIcon \
        --platform macosx --target-device mac --minimum-deployment-target 14.4 \
        --output-partial-info-plist build/icon.plist >build/icon.log 2>&1 \
        && plutil -extract CFBundleIconName raw build/icon.plist >/dev/null 2>&1 && [[ -f "$resources/Assets.car" ]]; then
    plutil -insert CFBundleIconName -string AppIcon "$app/Contents/Info.plist"
    echo "Logo: live Liquid Glass"
else
    rm -f "$resources/Assets.car"
    echo "Logo: pre-rendered"
fi
[[ -f "$resources/AppIcon.icns" ]] || iconutil -c icns Icon/AppIcon.iconset -o "$resources/AppIcon.icns"

codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
