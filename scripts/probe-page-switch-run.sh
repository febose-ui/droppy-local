#!/bin/bash
# End-to-end isolated page-switch measurement: launch a built executable in an
# offscreen isolated root with the fail-closed page probe, drive every ordered
# page pair, and write the JSON artifact. No input devices, no real prefs.
#
#   scripts/probe-page-switch-run.sh [release|debug] [repetitions] [out.json]
#
# Requires a prior `swift build -c <config>`. Prints the artifact path.
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
reps="${2:-3}"
out="${3:-docs/measurements/page-switch-$(date +%Y%m%d-%H%M%S).json}"
[[ "$config" == release || "$config" == debug ]] || { echo 'Use release or debug' >&2; exit 2; }
executable=".build/$config/DroppyApp"
[[ -x "$executable" ]] || { echo "Build $config first" >&2; exit 1; }
review_root="$(getconf DARWIN_USER_TEMP_DIR)DroppyPageProbe-$(uuidgen)"
mkdir -m 700 "$review_root"
clang -O2 scripts/probe-open-latency-post.c -o "$review_root/poster"
# Avoid accidental activation of unrelated existing review modes; enable only
# the page probe, which additionally refuses to arm outside an isolated root.
env -u DROPPY_SNAPSHOT_DIR -u DROPPY_SETTINGS_REVIEW -u DROPPY_SHELF_REVIEW \
    -u DROPPY_BASKET_REVIEW -u DROPPY_ISLAND_REVIEW -u DROPPY_OPEN_SETTINGS \
    -u DROPPY_OPEN_SHELF -u DROPPY_WATCHDOG_PINGS \
    DROPPY_ISOLATED_REVIEW_ROOT="$review_root" \
    DROPPY_PAGE_PROBE=1 DROPPY_PAGE_PROBE_ISOLATED=1 \
    DROPPY_VALIDATION_LOG="$review_root/validation" \
    "$executable" > "$review_root/app.log" 2>&1 &
review_pid=$!
trap 'kill "$review_pid" 2>/dev/null || true; wait "$review_pid" 2>/dev/null || true' EXIT
for ((attempt=0; attempt<100; attempt++)); do
    [[ ! -f "$review_root/ready.json" ]] || break
    kill -0 "$review_pid" 2>/dev/null || { cat "$review_root/app.log"; exit 1; }
    sleep 0.1
done
[[ -f "$review_root/ready.json" ]] || { echo "Startup timed out: $review_root" >&2; exit 1; }
# Let the island finish its first open and settle before measuring.
sleep 4
python3 -I scripts/probe-page-switch.py "$review_root/validation" \
    --review-root "$review_root" --repetitions "$reps" \
    --poster "$review_root/poster"
# The probe writes <base>.page-switch.json itself; copy it out as the artifact.
cp "$review_root/validation.page-switch.json" "$out"
echo "$out"
