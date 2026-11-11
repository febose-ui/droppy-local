#!/bin/bash
# Run a built executable in an isolated, offscreen app-shell fixture. No install.
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
seconds="${2:-60}"
[[ "$config" == release || "$config" == debug ]] || { echo 'Use release or debug' >&2; exit 2; }
[[ "$seconds" =~ ^[0-9]+$ && "$seconds" -ge 5 && "$seconds" -le 3600 ]] || { echo 'Use 5–3600 seconds' >&2; exit 2; }
executable=".build/$config/DroppyApp"
[[ -x "$executable" ]] || { echo "Build $config first" >&2; exit 1; }
review_root="$(getconf DARWIN_USER_TEMP_DIR)DroppyReview-$(uuidgen)"
mkdir -m 700 "$review_root"
clang -O2 scripts/idle-sample.c -o "$review_root/idle-sample"
# Avoid accidental activation of unrelated existing review modes.
env -u DROPPY_SNAPSHOT_DIR -u DROPPY_SETTINGS_REVIEW -u DROPPY_SHELF_REVIEW \
    -u DROPPY_BASKET_REVIEW -u DROPPY_ISLAND_REVIEW -u DROPPY_OPEN_SETTINGS \
    -u DROPPY_OPEN_SHELF -u DROPPY_VALIDATION_LOG -u DROPPY_WATCHDOG_PINGS \
    DROPPY_ISOLATED_REVIEW_ROOT="$review_root" "$executable" > "$review_root/app.log" 2>&1 &
review_pid=$!
trap 'kill "$review_pid" 2>/dev/null || true; wait "$review_pid" 2>/dev/null || true' EXIT
for ((attempt=0; attempt<100; attempt++)); do
    [[ ! -f "$review_root/ready.json" ]] || break
    kill -0 "$review_pid" 2>/dev/null || { cat "$review_root/app.log"; exit 1; }
    sleep 0.1
done
[[ -f "$review_root/ready.json" ]] || { echo "Startup timed out: $review_root" >&2; exit 1; }
sleep 5
"$review_root/idle-sample" "$review_pid" "$seconds" > "$review_root/idle.csv"
echo "$review_root"
