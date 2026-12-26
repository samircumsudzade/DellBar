#!/bin/bash
# Builds DellBar on this Mac, checks the monitor and installs the app to /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build.sh
echo
echo "Checking the monitor…"
build/DellBar.app/Contents/MacOS/DellBar diagnose || true
echo

pkill -x DellBar || true
for _ in {1..25}; do pgrep -x DellBar >/dev/null || break; sleep 0.2; done
# Permissions belong to one exact build, so macOS has to ask again for the new one.
for permission in Accessibility AudioCapture; do tccutil reset "$permission" local.dellbar >/dev/null 2>&1 || true; done
for setting in askedForKeys volumeWorks; do defaults delete local.dellbar "$setting" >/dev/null 2>&1 || true; done

rm -rf /Applications/DellBar.app
cp -R build/DellBar.app /Applications/
open /Applications/DellBar.app
echo "Installed and started. Look for the half-filled capsule in the menu bar."
if [[ -d "$HOME/Applications/DellBar.app" ]]; then
    echo "There is an older copy in $HOME/Applications. Move it to the Trash."
fi
