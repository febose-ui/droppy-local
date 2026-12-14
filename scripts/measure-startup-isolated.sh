#!/bin/bash
# Measure isolated startup latency of a built executable, n times, honestly:
# each round is a fresh cold process in a fresh isolated root. Numbers come
# from the app's own startup-ready event. No input devices, no real prefs.
#
#   scripts/measure-startup-isolated.sh [release|debug] [rounds]
#
# Requires a prior `swift build -c <config>`. Prints one line per round plus
# the aggregate JSON path under docs/measurements/.
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
rounds="${2:-5}"
[[ "$config" == release || "$config" == debug ]] || { echo 'Use release or debug' >&2; exit 2; }
executable=".build/$config/DroppyApp"
[[ -x "$executable" ]] || { echo "Build $config first" >&2; exit 1; }
# IsolatedReviewConfiguration only accepts a fresh direct child of the system
# temp folder named DroppyReview-<UUID>, so each round gets its own.
results=()
for ((round=1; round<=rounds; round++)); do
    review_root="$(getconf DARWIN_USER_TEMP_DIR)DroppyReview-$(uuidgen)"
    mkdir -m 700 "$review_root"
    env -u DROPPY_SNAPSHOT_DIR -u DROPPY_SETTINGS_REVIEW -u DROPPY_SHELF_REVIEW \
        -u DROPPY_BASKET_REVIEW -u DROPPY_ISLAND_REVIEW -u DROPPY_OPEN_SETTINGS \
        -u DROPPY_OPEN_SHELF -u DROPPY_WATCHDOG_PINGS \
        DROPPY_ISOLATED_REVIEW_ROOT="$review_root" \
        DROPPY_VALIDATION_LOG="$review_root/validation" \
        "$executable" > "$review_root/app.log" 2>&1 &
    pid=$!
    ok=""
    for ((attempt=0; attempt<200; attempt++)); do
        [[ ! -f "$review_root/ready.json" ]] || { ok=1; break; }
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.05
    done
    # Validation writes are queued on a utility queue; grace before the kill.
    sleep 0.6
    kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
    if [[ -n "$ok" ]]; then
        ms=$(python3 -c "
import json
events=[json.loads(l) for l in open('$review_root/validation.events.jsonl') if l.strip()]
ready=[e for e in events if e.get('event')=='startup-ready']
print(round(float(ready[0]['fields']['milliseconds']),2) if ready else 'missing')" 2>/dev/null || echo missing)
        echo "round $round: startup-ready ${ms} ms"
        results+=("$ms")
    else
        echo "round $round: FAILED to reach ready" >&2
    fi
    sleep 1
done
python3 - ${results[@]+"${results[@]}"} <<'PY'
import json,sys,statistics
from datetime import datetime
vals=[float(v) for v in sys.argv[1:] if v not in ('missing','')]
out={'generated':datetime.now().astimezone().isoformat(timespec='seconds'),
     'rounds':len(vals),'startup_ready_ms':vals,
     'scope':'Isolated offscreen launch, process start to startup-ready event. Excludes WindowServer compositing; includes whatever a real launch does before the island is ready.'}
if vals:
    out.update(mean_ms=round(statistics.mean(vals),2),
               p50_ms=round(statistics.median(vals),2),
               min_ms=min(vals),max_ms=max(vals))
path='docs/measurements/startup-isolated-%s.json'%datetime.now().strftime('%Y%m%d-%H%M%S')
with open(path,'w') as f: json.dump(out,f,indent=2)
print(path)
PY
