#!/bin/bash
# Renders the full snapshot scene set once per display variant into
# build/a11y-matrix/<variant>/ — the item-17 display-variant matrix.
# Variants: baseline/dark, reduce-transparency, increase-contrast,
# xlarge-type, light, xlarge-light and no-notch. The harness reads the DROPPY_SNAPSHOT_* overrides injected in
# SnapshotRenderer+Core.render and NotchDetector.geometry; production never
# sees them. Usage: scripts/render-a11y-matrix.sh [output-root]
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="${1:-build/a11y-matrix}"
BIN=".build/debug/DroppyApp"

swift build 2>/dev/null

run_variant() {
    local name="$1"; shift
    local dir="$ROOT/$name"
    rm -rf "$dir"; mkdir -p "$dir"
    env "$@" DROPPY_SNAPSHOT_DIR="$dir" "$BIN" >/dev/null 2>&1 || true
    echo "$name: $(ls "$dir" | grep -c png || echo 0) scenes"
}

run_variant baseline
run_variant reduce-transparency DROPPY_SNAPSHOT_REDUCE_TRANSPARENCY=1
run_variant increase-contrast DROPPY_SNAPSHOT_INCREASE_CONTRAST=1
run_variant xlarge-type DROPPY_SNAPSHOT_XLARGE_TYPE=1
run_variant light DROPPY_SNAPSHOT_COLOR_SCHEME=light
run_variant xlarge-light DROPPY_SNAPSHOT_COLOR_SCHEME=light DROPPY_SNAPSHOT_XLARGE_TYPE=1
run_variant no-notch DROPPY_SNAPSHOT_NO_NOTCH=1
echo "matrix in $ROOT"
