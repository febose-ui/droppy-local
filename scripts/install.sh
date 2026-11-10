#!/bin/bash
# Install only this clone. The official app and its preferences are never targeted.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/bundle.sh "${1:-release}"
source_app="build/Droppy Local.app"
target_app="/Applications/Droppy Local.app"
expected_id="local.febose.droppy"
source_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$source_app/Contents/Info.plist")
[[ "$source_id" == "$expected_id" ]] || { echo 'Refusing unexpected source bundle identity' >&2; exit 1; }
if [[ -e "$target_app" ]]; then
  target_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$target_app/Contents/Info.plist")
  [[ "$target_id" == "$expected_id" ]] || { echo 'Refusing to replace another app' >&2; exit 1; }
fi
pkill -f 'Droppy Local.app/Contents/MacOS/DroppyApp' 2>/dev/null || true
sleep 0.5
ditto "$source_app" "$target_app"
open "$target_app"
echo "installed $target_app"
