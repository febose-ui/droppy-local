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

# App icon. A personal official-artwork download may live in the ignored
# local-assets folder; otherwise use the repo-owned Droplet artwork. The icon
# is generated at build time so neither binary icon needs to be committed.
ICON_SOURCE="Sources/DroppyApp/Resources/DropletIcons/droppy-512.png"
if [ -f "local-assets/droppy-official-1024.png" ]; then
  ICON_SOURCE="local-assets/droppy-official-1024.png"
fi
ICONSET="build/Droppy.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for spec in "16x16:16" "16x16@2x:32" "32x32:32" "32x32@2x:64" "128x128:128" "128x128@2x:256" "256x256:256" "256x256@2x:512" "512x512:512" "512x512@2x:1024"; do
  name="${spec%%:*}"
  px="${spec##*:}"
  sips -z "$px" "$px" "$ICON_SOURCE" --out "$ICONSET/icon_${name}.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Droppy.icns"
rm -rf "$ICONSET"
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
