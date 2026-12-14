#!/bin/bash
# Renders the full snapshot scene set once per display variant into
# build/a11y-matrix/<variant>/ — the item-17 display-variant matrix.
# Variants: baseline/dark, reduce-transparency, increase-contrast,
# xlarge-type, light, xlarge-light and no-notch. The harness reads the DROPPY_SNAPSHOT_* overrides injected in
# SnapshotRenderer+Core.render and NotchDetector.geometry; production never
# sees them. Usage: scripts/render-a11y-matrix.sh [output-root]
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == "--compare" ]]; then
    if [[ $# -lt 3 ]]; then
        echo "usage: $0 --compare <previous-folder> <current-folder> [--allow-changes]" >&2
        exit 2
    fi
    exec scripts/compare-a11y-matrix.py --compare "$2" "$3" "${@:4}"
fi
ROOT="${1:-build/a11y-matrix}"
export TZ=UTC
export LC_ALL=en_US_POSIX
swift build
# Pin one build for the entire sweep, even if a test rebuilds the executable.
mkdir -p "$ROOT"
bin_dir="$(mktemp -d "$ROOT/.renderer.XXXXXXXX")"
BIN="$bin_dir/DroppyApp"
cp .build/debug/DroppyApp "$BIN"
trap 'rm -f "$BIN"; rmdir "$bin_dir"' EXIT

run_variant() {
    local name="$1"; shift
    local dir="$ROOT/$name"
    rm -rf "$dir"; mkdir -p "$dir"
    local review_root
    review_root="$(getconf DARWIN_USER_TEMP_DIR)DroppyReview-$(uuidgen)"
    mkdir -m 700 "$review_root"
    env "$@" DROPPY_ISOLATED_REVIEW_ROOT="$review_root" DROPPY_SNAPSHOT_DIR="$dir" "$BIN" >"$ROOT/$name.log" 2>&1 || {
        echo "$name failed, see $ROOT/$name.log" >&2
        return 1
    }
    (cd "$dir" && find . -type f -name '*.png' -size +0c | LC_ALL=C sort) >"$ROOT/$name.txt"
    test -s "$ROOT/$name.txt"
    for required in notch-homework notch-homework-done schedule-loading schedule-permission notch-usage-accounts settings-usage transform-sheet launcher menu-system menu-system-list menu-system-focus player; do
        if [[ ! -s "$dir/$required.png" ]]; then
            echo "$name missing $required.png" >&2
            return 1
        fi
    done
    if [[ "$name" != baseline ]]; then
        diff -u "$ROOT/baseline.txt" "$ROOT/$name.txt"
    fi
    echo "$name: $(wc -l <"$ROOT/$name.txt" | tr -d ' ') scenes"
}

run_variant baseline
run_variant reduce-transparency DROPPY_SNAPSHOT_REDUCE_TRANSPARENCY=1
run_variant increase-contrast DROPPY_SNAPSHOT_INCREASE_CONTRAST=1
run_variant xlarge-type DROPPY_SNAPSHOT_XLARGE_TYPE=1
run_variant light DROPPY_SNAPSHOT_COLOR_SCHEME=light
run_variant xlarge-light DROPPY_SNAPSHOT_COLOR_SCHEME=light DROPPY_SNAPSHOT_XLARGE_TYPE=1
run_variant no-notch DROPPY_SNAPSHOT_NO_NOTCH=1
scripts/compare-a11y-matrix.py --write "$ROOT"
echo "matrix in $ROOT"
