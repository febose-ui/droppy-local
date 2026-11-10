#!/bin/bash
# Rebuilds the app bundle, replaces a running copy, and opens the new build.
# `open "build/Droppy Local.app"` on its own can just re-activate an older running copy.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/bundle.sh "${1:-release}"
# Only this build: the pattern is its own bundle path, never another app.
pkill -f "Droppy Local.app/Contents/MacOS/DroppyApp" 2>/dev/null || true
sleep 0.6
open "build/Droppy Local.app"
