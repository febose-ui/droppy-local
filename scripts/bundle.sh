#!/bin/bash
# Builds the Swift package and wraps it in "build/Droppy Local.app" so macOS treats it as a real app
# (status item, LaunchServices registration, Info.plist usage strings).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"

APP="build/Droppy Local.app"
rm -rf "$APP" build/Droppy.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/$CONFIG/DroppyApp" "$APP/Contents/MacOS/DroppyApp"
cp "Sources/DroppyApp/Resources/Info.plist" "$APP/Contents/Info.plist"
# SwiftPM resource bundles (droplet icons) must sit next to the executable.
for bundle in ".build/$CONFIG"/*.bundle; do
  [ -e "$bundle" ] || continue
  cp -R "$bundle" "$APP/Contents/Resources/"
done
# Also expose the droplet artwork directly so Bundle.main lookups are trivial.
cp -R "Sources/DroppyApp/Resources/DropletIcons" "$APP/Contents/Resources/DropletIcons"
cp -R "Sources/DroppyApp/Resources/Fonts" "$APP/Contents/Resources/Fonts"
# The agent hook ships inside the app, so Settings can connect or repair it
# without the repo (it installs a stable copy at ~/.notchagent/bin/agent-hook).
install -m 755 bin/agent-hook "$APP/Contents/Resources/agent-hook"
codesign --force --sign - "$APP" >/dev/null
echo "built $APP ($CONFIG)"
