#!/bin/bash
# Observe an already-running Droppy Local process for a fixed time (default 600 s).
# Read-only: uses proc_pid_rusage through scripts/idle-sample.c, so no root and no
# change to the app. It never launches, quits, installs or relaunches anything.
# The operator sets the state first (island closed or open, Spotify/Music state)
# and records it in the note the script writes. Output: docs/measurements/idle-<label>-<stamp>.{csv,json}
set -euo pipefail
cd "$(dirname "$0")/.."
usage() { echo 'usage: scripts/measure-idle.sh <label> [--seconds 600] [--settle 60] [--pid PID]' >&2; exit 2; }
label="${1:-}"; [[ "$label" =~ ^[a-z0-9-]+$ ]] || usage; shift
seconds=600; settle=60; pid=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --seconds) seconds="${2:-}"; shift 2 ;;
    --settle) settle="${2:-}"; shift 2 ;;
    --pid) pid="${2:-}"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$seconds" =~ ^[0-9]+$ && "$seconds" -ge 60 && "$seconds" -le 3600 ]] || { echo 'Use 60–3600 seconds' >&2; exit 2; }
[[ "$settle" =~ ^[0-9]+$ && "$settle" -le 600 ]] || { echo 'Use 0–600 settle seconds' >&2; exit 2; }

if [[ -z "$pid" ]]; then
  found="$(pgrep -x DroppyApp || true)"
  count="$(printf '%s' "$found" | grep -c . || true)"
  [[ "$count" == 1 ]] || { echo "Expected one DroppyApp process, found $count; pass --pid" >&2; exit 1; }
  pid="$found"
fi
command_line="$(ps -o command= -p "$pid" || true)"
[[ -n "$command_line" ]] || { echo "No process $pid" >&2; exit 1; }
case "$command_line" in
  */Applications/Droppy\ Local.app/*) build_kind=installed ;;
  *) build_kind=other ;;
esac

compiled="$(mktemp -d "$(getconf DARWIN_USER_TEMP_DIR)droppy-idle.XXXXXX")"
trap 'rm -rf "$compiled"' EXIT
clang -O2 scripts/idle-sample.c -o "$compiled/idle-sample"

stamp="$(date "+%Y%m%d-%H%M%S")"
csv="docs/measurements/idle-$label-$stamp.csv"
json="docs/measurements/idle-$label-$stamp.json"
[[ ! -e "$csv" ]] || { echo "$csv exists" >&2; exit 1; }
spotify=$(pgrep -x Spotify >/dev/null && echo true || echo false)
music=$(pgrep -x Music >/dev/null && echo true || echo false)
macos="$(sw_vers -productVersion)"
model="$(sysctl -n hw.model)"

sleep "$settle"
started="$(date "+%Y-%m-%dT%H:%M:%S%z")"
# Samples are written as they arrive; a partial file is kept if the app exits.
"$compiled/idle-sample" "$pid" "$seconds" > "$csv"
finished="$(date "+%Y-%m-%dT%H:%M:%S%z")"

# Five-second samples are equally spaced, so the sample mean is the time-weighted mean.
awk -F, -v label="$label" -v pid="$pid" -v kind="$build_kind" -v settle="$settle" \
    -v requested="$seconds" -v started="$started" -v finished="$finished" \
    -v spotify="$spotify" -v music="$music" -v macos="$macos" -v model="$model" '
  NR == 1 { next }
  {
    n++; cpu += $2; if ($2 > cpu_max) cpu_max = $2
    intr += $3; if ($3 > intr_max) intr_max = $3
    pkg += $4
    if (n == 1) { fp_first = $5; fp_min = $5; fp_max = $5 }
    if ($5 < fp_min) fp_min = $5
    if ($5 > fp_max) fp_max = $5
    fp_last = $5; fp += $5; res += $6; elapsed = $1
  }
  END {
    if (n == 0) { print "{}"; exit 1 }
    printf "{\n"
    printf "  \"label\": \"%s\",\n  \"pid\": %s,\n  \"build\": \"%s\",\n", label, pid, kind
    printf "  \"host\": {\"macos\": \"%s\", \"model\": \"%s\"},\n", macos, model
    printf "  \"other_players_running\": {\"Spotify\": %s, \"Music\": %s},\n", spotify, music
    printf "  \"settle_s\": %s, \"requested_s\": %s, \"started\": \"%s\", \"finished\": \"%s\",\n", settle, requested, started, finished
    printf "  \"samples\": %d, \"elapsed_s\": %.3f,\n", n, elapsed
    printf "  \"mean\": {\"cpu_percent\": %.5f, \"interrupt_wakeups_s\": %.4f, \"package_idle_wakeups_s\": %.4f, \"footprint_mib\": %.3f, \"resident_mib\": %.3f},\n", cpu/n, intr/n, pkg/n, fp/n, res/n
    printf "  \"max\": {\"cpu_percent\": %.5f, \"interrupt_wakeups_s\": %.4f},\n", cpu_max, intr_max
    printf "  \"footprint\": {\"first_mib\": %.3f, \"last_mib\": %.3f, \"min_mib\": %.3f, \"max_mib\": %.3f, \"drift_mib\": %.3f},\n", fp_first, fp_last, fp_min, fp_max, fp_last - fp_first
    printf "  \"scope\": \"Per-process counters for this one process. Island state is operator-set and not recorded by the script. Ordinary host input and other apps are not suppressed. Observational, not a controlled benchmark.\"\n"
    printf "}\n"
  }' "$csv" > "$json"

echo "wrote $csv"
echo "wrote $json"
cat "$json"
