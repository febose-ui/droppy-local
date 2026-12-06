#!/bin/bash
# Real-app check of File Tray move recovery, fully isolated. No install.
#
# Copies build/Droppy Local.app to a temporary folder under a review bundle
# identifier (never local.febose.droppy), strips what would let it answer for
# the installed app (Services, URL scheme, exported types), and runs it twice
# against one disposable review root:
#   launch 1  seeds Basket slot 0 with a.txt ("ORIGINAL") and b.txt, then the
#             script renames a.txt into another folder on the same volume and
#             writes a different file ("REPLACEMENT") at its old path; the app
#             runs the tile's Quick Look chain on a.txt's row (TrayShare.resolve
#             → FilePreviewWindow)
#   launch 2  reopens the same root; launch pruning runs and the same Quick
#             Look chain runs again
# Modes (first argument):
#   pinned         a.txt pinned; both launches preview the moved ORIGINAL
#   unpinned       a.txt unpinned; the same, and it stays unpinned
#   unpinned-gone  a.txt unpinned and the moved original is then deleted:
#                  both launches must block without creating a preview
#                  window; launch 2 keeps the row, still marked missing (a
#                  launch never removes a row for an identity mismatch);
#                  REPLACEMENT is never previewed
# The preview window is the production one, ordered in off screen without
# activating the app. Nothing is shared and no Finder window is used: the move
# is rename(2), what Finder does for a same-volume move, not Finder's UI.
# Evidence stays in the printed review root; the app copy is removed.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-pinned}"
case "$mode" in pinned) seed_pin=true ;; unpinned|unpinned-gone) seed_pin=false ;;
    *) echo 'Use pinned, unpinned or unpinned-gone' >&2; exit 2 ;; esac
app="build/Droppy Local.app"
[[ -x "$app/Contents/MacOS/DroppyApp" ]] || { echo 'Run scripts/bundle.sh release first' >&2; exit 1; }
production_id="local.febose.droppy"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == "$production_id" ]] \
    || { echo 'Unexpected source bundle identifier' >&2; exit 1; }

fail() { echo "FAIL: $*" >&2; exit 1; }
json() { /usr/bin/python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."): d = None if d is None else d[int(k)] if isinstance(d, list) else d.get(k)
print(json.dumps(d) if isinstance(d,(dict,list,bool)) or d is None else d)' "$1" "$2"; }

realp() { /usr/bin/python3 -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }

temp="$(getconf DARWIN_USER_TEMP_DIR)"
uuid="$(uuidgen)"
lower="$(tr 'A-Z' 'a-z' <<<"$uuid")"
review_id="$production_id.review.$lower"
root="${temp}DroppyReview-$uuid"
copy_dir="$(mktemp -d "${temp}DroppyReviewApp-XXXXXX")"
copy="$copy_dir/Droppy Review.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
pid=""
cleanup() {
    [[ -z "${sampler:-}" ]] || kill "$sampler" 2>/dev/null || true
    [[ -z "$pid" ]] || { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; }
    [[ ! -d "$copy" ]] || "$lsregister" -u "$copy" 2>/dev/null || true
    rm -rf "$copy_dir"
}
trap cleanup EXIT

# --- Disposable root and fixtures -----------------------------------------
mkdir -m 700 "$root" "$root/Fixtures" "$root/CFHome"
fixtures="$root/Fixtures"
printf 'ORIGINAL\n' > "$fixtures/a.txt"
printf 'second file\n' > "$fixtures/b.txt"
printf '[{"path":"%s","pinned":%s},{"path":"%s","pinned":false}]\n' \
    "$fixtures/a.txt" "$seed_pin" "$fixtures/b.txt" > "$root/tray-seed.json"
inode_before="$(stat -f %i "$fixtures/a.txt")"

# --- Review copy under its own identity -----------------------------------
ditto "$app" "$copy"
plist="$copy/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $review_id" \
    -c 'Set :CFBundleName Droppy Review' -c 'Set :CFBundleDisplayName Droppy Review' "$plist"
for key in NSServices CFBundleURLTypes UTExportedTypeDeclarations; do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$plist" 2>/dev/null || true
done
codesign --force --sign - "$copy" 2>/dev/null
codesign --verify --strict "$copy" || fail 'review copy signature'
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" == "$review_id" ]] || fail 'identity not set'
for key in NSServices CFBundleURLTypes UTExportedTypeDeclarations; do
    ! /usr/libexec/PlistBuddy -c "Print :$key" "$plist" >/dev/null 2>&1 || fail "$key still declared"
done

# --- What must not change --------------------------------------------------
real_prefs="$HOME/Library/Preferences/$production_id.plist"
prefs_before="$(stat -f '%m %z' "$real_prefs" 2>/dev/null || echo absent)"
installed_before="$(pgrep -f '/Applications/Droppy Local.app/' | sort | tr '\n' ' ' || true)"
front() { lsappinfo info -only bundleid "$(lsappinfo front)" 2>/dev/null | sed 's/.*="//;s/"$//' || true; }
front_before="$(front)"
fronts=""
sampler=""
start_sampler() { # the system's frontmost app every 0.1s while the copy runs
    ( while :; do front >> "$copy_dir/front-samples"; sleep 0.1; done ) &
    sampler=$!
}

launch() { # label, resume
    rm -f "$root/ready.json"
    env -u DROPPY_SNAPSHOT_DIR -u DROPPY_SETTINGS_REVIEW -u DROPPY_SHELF_REVIEW \
        -u DROPPY_BASKET_REVIEW -u DROPPY_ISLAND_REVIEW -u DROPPY_OPEN_SETTINGS \
        -u DROPPY_OPEN_SHELF -u DROPPY_VALIDATION_LOG -u DROPPY_WATCHDOG_PINGS \
        -u DROPPY_MCP_STDIO -u DROPPY_NOTES_KEYS_REVIEW \
        DROPPY_ISOLATED_REVIEW_ROOT="$root" DROPPY_REVIEW_TRAY=1 \
        DROPPY_REVIEW_TRAY_LABEL="$1" DROPPY_ISOLATED_REVIEW_RESUME="$2" DROPPY_REVIEW_TRAY_TARGET=a.txt \
        CFFIXED_USER_HOME="$root/CFHome" \
        "$copy/Contents/MacOS/DroppyApp" > "$root/$([[ $2 == 1 ]] && echo "$1.log" || echo app.log)" 2>&1 &
    pid=$!
    for ((i=0; i<300; i++)); do
        [[ ! -f "$root/ready.json" ]] || break
        kill -0 "$pid" 2>/dev/null || { cat "$root"/*.log >&2; pid=""; fail "$1 exited before ready"; }
        sleep 0.1
    done
    [[ -f "$root/ready.json" ]] || fail "$1 startup timed out"
    # Prove isolation from the running process before anything is moved.
    [[ "$(json "$root/ready.json" bundleIdentifier)" == "$review_id" ]] || fail "$1 bundle identifier"
    [[ "$(json "$root/ready.json" cfFixedUserHome)" == "$root/CFHome" ]] || fail "$1 CF home"
    [[ "$(realp "$(json "$root/ready.json" preferencesDomain)")" == "$(realp "$root")/Preferences" ]] || fail "$1 preferences domain"
    fronts="$fronts $1-ready:$(front)"
    [[ "$(json "$root/ready.json" appIsActive)" == false ]] || fail "$1 activated"
    for ((i=0; i<100; i++)); do [[ ! -f "$root/$1-before.json" ]] || break; sleep 0.1; done
    [[ -f "$root/$1-before.json" ]] || fail "$1 wrote no tray report"
}

finish() { # label
    touch "$root/go-$1"
    for ((i=0; i<300; i++)); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    kill -0 "$pid" 2>/dev/null && fail "$1 did not quit"
    fronts="$fronts $1-quit:$(front)"
    wait "$pid" || true
    pid=""
    [[ -f "$root/$1-after.json" ]] || { cat "$root"/*.log >&2; fail "$1 wrote no result"; }
}

# --- Fail closed: the same copy against a root it isn't bound to -------------
other="${temp}DroppyReview-$(uuidgen)"
mkdir -m 700 "$other" "$other/Fixtures" "$other/CFHome"
cp "$root/tray-seed.json" "$other/tray-seed.json"
status=0
env DROPPY_ISOLATED_REVIEW_ROOT="$other" DROPPY_REVIEW_TRAY=1 DROPPY_REVIEW_TRAY_LABEL=refused \
    CFFIXED_USER_HOME="$other/CFHome" "$copy/Contents/MacOS/DroppyApp" > "$copy_dir/refused.log" 2>&1 || status=$?
[[ "$status" == 3 && ! -e "$other/ready.json" && ! -e "$other/review-owner" ]] || fail "unbound root was not refused (status $status)"
echo "refusal check:      exit $status, $(tr -d '\n' < "$copy_dir/refused.log")"
rm -rf "$other"

start_sampler

# --- Launch 1: seed, move with an impostor, Quick Look ---------------------
launch launch1 0
mkdir "$fixtures/Moved"
mv "$fixtures/a.txt" "$fixtures/Moved/a.txt"          # rename(2), same volume
printf 'REPLACEMENT\n' > "$fixtures/a.txt"
[[ "$(stat -f %i "$fixtures/Moved/a.txt")" == "$inode_before" ]] || fail 'move changed the inode'
[[ "$(stat -f %d "$fixtures/Moved/a.txt")" == "$(stat -f %d "$fixtures/b.txt")" ]] || fail 'not one volume'
[[ "$mode" != unpinned-gone ]] || rm "$fixtures/Moved/a.txt"   # the original is gone for good
finish launch1

# --- Launch 2: relaunch on the same root ------------------------------------
launch launch2 1
finish launch2

# --- Results -----------------------------------------------------------------
# Every path is compared after realpath: the kernel's inode lookup can report
# /private/var where the seed said /var.
evidence=0
/usr/bin/python3 -I - "$root" "$mode" <<'PY' || evidence=1
import json, os, sys
root, mode = sys.argv[1], sys.argv[2]; real = os.path.realpath
load = lambda name: json.load(open(os.path.join(root, name)))
old = real(os.path.join(root, "Fixtures/a.txt"))
moved = real(os.path.join(root, "Fixtures/Moved/a.txt"))
first = load("launch1-before.json")["items"]
row = next(i for i in first if real(i["path"]) == old)
assert row["pinned"] == (mode == "pinned"), first
tid, pinned = row["id"], row["pinned"]
order = [i["id"] for i in first]
results = []
def report(label, ok):
    for name, passed in ok.items(): print(f"{label}: {'ok  ' if passed else 'FAIL'} {name}")
    results.extend(ok.values())
def common(after):
    # NSApp.isActive can read true in a .prohibited process that was never
    # activated, so focus is proven by no activation event here and by the
    # system's frontmost-app samples in the script.
    return {"no activation event": not after["activations"],
            "activation prohibited": after["activationPolicy"] == 2}
def previewed(label):
    after = load(f"{label}-after.json")
    item = next(i for i in after["items"] if i["id"] == tid)
    p = after["preview"]
    report(label, {"resolved the moved original": real(after["resolved"]) == moved,
          "read ORIGINAL": after["resolvedText"] == "ORIGINAL\n",
          "preview shows the moved original": real(p["item"]) == moved and p["title"] == "a.txt",
          "preview window visible, off screen, not key": p["visible"] and not p["onScreen"] and not p["key"],
          **common(after),
          f"pin state kept ({pinned}) at the moved path": item["pinned"] == pinned and real(item["path"]) == moved and not item["missing"],
          "order and ids kept": [i["id"] for i in after["items"]] == order,
          "preview image": os.path.getsize(os.path.join(root, f"{label}-preview.png")) > 0})
if mode == "unpinned-gone":
    one = load("launch1-after.json")
    item = next(i for i in one["items"] if i["id"] == tid)
    report("launch1", {"blocked as missing, no Locate": one.get("blocked") == "missing(canRelink: false)",
          "nothing resolved": "resolved" not in one,
          "no preview window created": one.get("previewWindow") is None,
          "no preview image": not os.path.exists(os.path.join(root, "launch1-preview.png")),
          "row marked missing": item["missing"], **common(one)})
    two_before = load("launch2-before.json")["items"]
    two = load("launch2-after.json")
    kept = next((i for i in two_before if i["id"] == tid), None)
    report("launch2", {"unpinned row kept, still missing": kept is not None and kept["missing"] and not kept["pinned"],
          "order and ids kept": [i["id"] for i in two_before] == order,
          "blocked again, nothing resolved": two.get("target") == tid
              and two.get("blocked") == "missing(canRelink: false)" and "resolved" not in two,
          "no preview window": two.get("previewWindow") is None,
          "no preview image": not os.path.exists(os.path.join(root, "launch2-preview.png")),
          **common(two)})
else:
    previewed("launch1")
    previewed("launch2")
    second = load("launch2-before.json")["items"]
    report("launch2", {"launch pruning followed the move before any action":
                       real(next(i for i in second if i["id"] == tid)["path"]) == moved})
replacement = open(os.path.join(root, "Fixtures/a.txt")).read() == "REPLACEMENT\n"
report("fixtures", {"REPLACEMENT left as written": replacement})
sys.exit(0 if all(results) else 1)
PY

kill "$sampler" 2>/dev/null || true; wait "$sampler" 2>/dev/null || true; sampler=""
samples="$(wc -l < "$copy_dir/front-samples" | tr -d ' ')"
review_front="$(grep -c "$review_id" "$copy_dir/front-samples" || true)"
prefs_after="$(stat -f '%m %z' "$real_prefs" 2>/dev/null || echo absent)"
installed_after="$(pgrep -f '/Applications/Droppy Local.app/' | sort | tr '\n' ' ' || true)"
leaks="$(find "$HOME/Library/Preferences" "$HOME/Library/Saved Application State" "$HOME/Library/HTTPStorages" \
    "$HOME/Library/Application Support" "$HOME/Library/Caches" -maxdepth 1 -iname "*$lower*" 2>/dev/null || true)"
echo "mode:               $mode"
echo "review root:        $root"
echo "review identifier:  $review_id"
for label in launch1 launch2; do
    echo "$label:            resolved $(json "$root/$label-after.json" resolved), blocked $(json "$root/$label-after.json" blocked), preview $(json "$root/$label-after.json" previewWindow.frame)"
done
echo "frontmost (system): before ${front_before:-unknown};$fronts"
echo "frontmost samples:  $samples taken, $review_front were the review copy ($(sort "$copy_dir/front-samples" | uniq -c | tr -s ' ' | tr '\n' ';'))"
echo "real preferences:   before [$prefs_before] after [$prefs_after]"
echo "installed app pids: before [$installed_before] after [$installed_after]"
echo "CF home contents:   $(cd "$root/CFHome" && find . -mindepth 1 -maxdepth 3 | tr '\n' ' ')"
echo "review-id files in ~/Library: ${leaks:-none}"
# The sampler starts before launch 1 and stops after launch 2 quits; ten
# samples (about a second) is the least a run takes, even with no preview.
[[ "$samples" -ge 10 && "$review_front" == 0 ]] || fail 'frontmost samples'
[[ "$fronts" != *"$review_id"* ]] || fail 'the review copy became the frontmost app'
[[ "$evidence" == 0 ]] || fail 'tray evidence'
[[ -z "$leaks" ]] || fail 'review identifier left files in ~/Library'
[[ "$installed_before" == "$installed_after" ]] || fail 'installed app processes changed'
echo PASS
