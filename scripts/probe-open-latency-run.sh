#!/bin/bash
# End-to-end isolated open-latency measurement: launch a built executable in
# an offscreen isolated root with the fail-closed open probe, drive the real
# toggleIsland path through Darwin notifications, and write the JSON artifact.
# No input devices, no real preferences, no install and no visible launch.
#
#   scripts/probe-open-latency-run.sh [release|debug] [count] [out.json]
#
# Requires a prior `swift build -c <config>`. Prints the artifact path.
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
count="${2:-50}"
out="${3:-docs/measurements/open-latency-$(date +%Y%m%d-%H%M%S).json}"
[[ "$config" == release || "$config" == debug ]] || { echo 'Use release or debug' >&2; exit 2; }
[[ "$count" =~ ^[0-9]+$ ]] && [[ "$count" -ge 1 ]] || { echo 'count must be a positive integer' >&2; exit 2; }
executable=".build/$config/DroppyApp"
[[ -x "$executable" ]] || { echo "Build $config first" >&2; exit 1; }
review_root="$(getconf DARWIN_USER_TEMP_DIR)DroppyReview-$(uuidgen)"
mkdir -m 700 "$review_root"
poster_dir="$(getconf DARWIN_USER_TEMP_DIR)DroppyPoster-$(uuidgen)"
mkdir -m 700 "$poster_dir"
clang -O2 scripts/probe-open-latency-post.c -o "$poster_dir/poster"
base="$review_root/validation"
env -u DROPPY_SNAPSHOT_DIR -u DROPPY_SETTINGS_REVIEW -u DROPPY_SHELF_REVIEW \
    -u DROPPY_BASKET_REVIEW -u DROPPY_ISLAND_REVIEW -u DROPPY_OPEN_SETTINGS \
    -u DROPPY_OPEN_SHELF -u DROPPY_WATCHDOG_PINGS -u DROPPY_PAGE_PROBE \
    -u DROPPY_PAGE_PROBE_ISOLATED -u DROPPY_PERF_PROBE -u DROPPY_PERF_PROBE_ISOLATED \
    DROPPY_ISOLATED_REVIEW_ROOT="$review_root" \
    DROPPY_VALIDATION_LOG="$base" \
    DROPPY_OPEN_PROBE=1 \
    DROPPY_OPEN_PROBE_ISOLATED=1 \
    "$executable" > "$review_root/app.log" 2>&1 &
pid=$!
cleanup() {
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}
trap cleanup EXIT
ready=0
for ((attempt=0; attempt<240; attempt++)); do
    [[ -f "$review_root/ready.json" ]] && { ready=1; break; }
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.05
done
[[ "$ready" == 1 ]] || { echo "isolated app did not become ready; log: $review_root/app.log" >&2; exit 1; }
python3 -I scripts/probe-open-latency.py "$base" --count "$count" --poster "$poster_dir/poster"
artifact="$base.open-latency.json"
[[ -s "$artifact" ]] || { echo "probe did not write $artifact" >&2; exit 1; }
mkdir -p "$(dirname "$out")"
cp "$artifact" "$out"
echo "$out"
