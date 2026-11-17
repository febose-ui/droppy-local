#!/bin/bash
# Controlled, repeatable idle probe for Droppy Local.
#
# This script NEVER launches, quits, installs or relaunches an app. It samples an
# already-running DroppyApp process with scripts/idle-sample.c (read-only,
# proc_pid_rusage, no root). It starts no media app, so it quits no media app:
# if Spotify was running when the lead planned this, it is left running.
#
# Fixed design (see docs/measurements/METHOD-perf-probes.md):
#   * 600 s of CLOCK_MONOTONIC time -> exactly 120 five-second samples per run.
#   * the first 12 samples (60 s) are DISCARDED from every statistic so the
#     footprint baseline is settled and comparable across phases (--warmup).
#   * four runs on one host / one build: before-1, before-2, after-1, after-2.
#   * each run writes idle-controlled-<tag>.{csv,json}; `summarize` writes
#     idle-controlled-comparison.json with the min/max-across-repeats range.
#
# Subcommands:
#   run <before-1|before-2|after-1|after-2> [--pid N] [--warmup N] [--note "..."] [--force]
#   summarize [--warmup N] [--force]
#   help
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"
shopt -s nullglob
INVOCATION="scripts/measure-idle-controlled.sh $*"

MEASURE_DIR="docs/measurements"
REQUESTED_SAMPLES=120   # 600 s / 5 s
SAMPLE_SECONDS=5
REQUESTED_SECONDS=600
DEFAULT_WARMUP=12       # discard first 60 s (12 x 5 s)

usage() {
  cat >&2 <<'EOF'
usage:
  scripts/measure-idle-controlled.sh run <before-1|before-2|after-1|after-2> [options]
      --pid N          DroppyApp PID (default: require exactly one via pgrep -x)
      --warmup N       samples discarded from the summary, default 12 (=60 s)
      --note "..."     operator context (island state, media state, host activity)
      --force          overwrite this tag's existing csv/json
  scripts/measure-idle-controlled.sh summarize [--warmup N] [--force]
  scripts/measure-idle-controlled.sh help
EOF
  exit 2
}

# The single metric computation shared by `run` and `summarize`. Emits one
# "key<TAB>value" line per metric. warm-up samples (first N data rows) are
# excluded; total_samples/elapsed_s still describe the whole raw capture.
AWK_STATS='
NR == 1 { next }
{
  n++
  elapsed = $1
  if (n <= warm) next
  k++
  cpu += $2; cpu_sq += $2 * $2; if ($2 > cpu_max) cpu_max = $2
  intr += $3; if ($3 > intr_max) intr_max = $3
  pkg += $4
  if (k == 1) { fp_first = $5; fp_min = $5; fp_max = $5 }
  if ($5 < fp_min) fp_min = $5
  if ($5 > fp_max) fp_max = $5
  fp_last = $5; fp += $5
  res += $6
}
END {
  if (k == 0) { print "error\tno retained samples" > "/dev/stderr"; exit 1 }
  cmean = cpu / k
  cvar = (cpu_sq - k * cmean * cmean) / (k > 1 ? k - 1 : 1)
  if (cvar < 0) cvar = 0
  csd = sqrt(cvar)
  printf "total_samples\t%d\n", n
  printf "warmup_discarded\t%d\n", warm
  printf "samples_used\t%d\n", k
  printf "elapsed_s\t%.3f\n", elapsed
  printf "cpu_mean_percent\t%.5f\n", cmean
  printf "cpu_max_percent\t%.5f\n", cpu_max
  printf "wakeup_mean_s\t%.4f\n", intr / k
  printf "wakeup_max_s\t%.4f\n", intr_max
  printf "package_idle_wakeup_mean_s\t%.4f\n", pkg / k
  printf "footprint_first_mib\t%.3f\n", fp_first
  printf "footprint_last_mib\t%.3f\n", fp_last
  printf "footprint_min_mib\t%.3f\n", fp_min
  printf "footprint_max_mib\t%.3f\n", fp_max
  printf "footprint_drift_mib\t%.3f\n", fp_last - fp_first
  printf "resident_mean_mib\t%.3f\n", res / k
  printf "cpu_ci95_low_percent\t%.5f\n", cmean - 1.96 * csd / sqrt(k)
  printf "cpu_ci95_high_percent\t%.5f\n", cmean + 1.96 * csd / sqrt(k)
}
'

json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n' ' '
}

stats_of() { awk -F, -v warm="$2" "$AWK_STATS" "$1"; }

# Ten headline metrics, fixed order, for the comparison matrix.
stats_matrix_row() {
  awk -F, -v warm="$2" "$AWK_STATS" "$1" | awk -F'\t' '
    BEGIN { split("cpu_mean_percent cpu_max_percent wakeup_mean_s wakeup_max_s package_idle_wakeup_mean_s footprint_first_mib footprint_last_mib footprint_min_mib footprint_max_mib footprint_drift_mib", k, " ") }
    { v[$1] = $2 }
    END { for (i = 1; i <= 10; i++) printf "%s%s", (v[k[i]] == "" ? "null" : v[k[i]]), (i < 10 ? " " : "\n") }
  '
}

validate_warmup() {
  [[ "$1" =~ ^[0-9]+$ ]] && [[ "$1" -ge 0 ]] && [[ "$1" -lt "$REQUESTED_SAMPLES" ]] || {
    echo "warmup must be an integer 0..$((REQUESTED_SAMPLES - 1))" >&2; exit 2
  }
}

# ---------------------------------------------------------------------------
cmd_run() {
  local tag="${1:-}"; [[ "$tag" =~ ^(before|after)-[0-9]+$ ]] || { echo "tag must be before-N or after-N" >&2; usage; }
  shift
  local pid="" warmup="$DEFAULT_WARMUP" note="" force=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --pid) pid="${2:-}"; shift 2 ;;
      --warmup) warmup="${2:-}"; shift 2 ;;
      --note) note="${2:-}"; shift 2 ;;
      --force) force=1; shift ;;
      *) echo "unknown option: $1" >&2; usage ;;
    esac
  done
  validate_warmup "$warmup"

  local csv="$MEASURE_DIR/idle-controlled-$tag.csv"
  local json="$MEASURE_DIR/idle-controlled-$tag.json"
  if [[ "$force" -eq 0 ]] && { [[ -e "$csv" ]] || [[ -e "$json" ]]; }; then
    echo "$csv or $json exists; pass --force to overwrite" >&2; exit 1
  fi

  if [[ -z "$pid" ]]; then
    local found count
    found="$(pgrep -x DroppyApp || true)"
    count="$(printf '%s' "$found" | grep -c . || true)"
    [[ "$count" == 1 ]] || { echo "Expected one DroppyApp process, found $count; pass --pid" >&2; exit 1; }
    pid="$found"
  fi
  local command_line
  command_line="$(ps -o command= -p "$pid" 2>/dev/null | sed 's/^ *//' || true)"
  [[ -n "$command_line" ]] || { echo "No process $pid" >&2; exit 1; }

  # Context before the sample. Read-only process checks only.
  local spotify_before music_before c_claude_before c_codex_before c_node_before
  spotify_before=$(pgrep -x Spotify >/dev/null && echo true || echo false)
  music_before=$(pgrep -x Music >/dev/null && echo true || echo false)
  c_claude_before=$(pgrep -x claude 2>/dev/null | grep -c . || true)
  c_codex_before=$(pgrep -x codex 2>/dev/null | grep -c . || true)
  c_node_before=$(pgrep -x node 2>/dev/null | grep -c . || true)

  # Build identity (best effort, all read-only).
  local app_path="" build_kind=other bundle_id="" version="" git_commit="" binary_sha=""
  if [[ "$command_line" =~ (.*\.app)/Contents/MacOS/ ]]; then app_path="${BASH_REMATCH[1]}"; fi
  [[ "$command_line" == */Applications/* ]] && build_kind=installed
  if [[ -n "$app_path" && -f "$app_path/Contents/Info.plist" ]]; then
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Contents/Info.plist" 2>/dev/null || true)"
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Contents/Info.plist" 2>/dev/null || true)"
  fi
  git_commit="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || true)"
  if [[ -n "$app_path" && -f "$app_path/Contents/MacOS/DroppyApp" ]]; then
    binary_sha="$(shasum -a 256 "$app_path/Contents/MacOS/DroppyApp" 2>/dev/null | awk '{print $1}' || true)"
  fi

  local macos osbuild model arch chip
  macos="$(sw_vers -productVersion)"; osbuild="$(sw_vers -buildVersion)"
  model="$(sysctl -n hw.model 2>/dev/null || true)"; arch="$(uname -m)"
  chip="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || true)"

  local compiled
  compiled="$(mktemp -d "${TMPDIR:-/tmp}droppy-controlled-idle.XXXXXX")"
  # Expand at trap setup: under `set -u`, a function-local variable is unbound
  # by the time an EXIT trap runs at top level.
  trap "rm -rf '$compiled'" EXIT
  clang -O2 scripts/idle-sample.c -o "$compiled/idle-sample"

  local started finished sample_rc=0
  started="$(date "+%Y-%m-%dT%H:%M:%S%z")"
  set +e
  "$compiled/idle-sample" "$pid" "$REQUESTED_SECONDS" > "$csv"
  sample_rc=$?
  set -e
  finished="$(date "+%Y-%m-%dT%H:%M:%S%z")"

  # Context after the sample; a change is a confound we record, never cause.
  local spotify_after music_after c_claude_after c_codex_after c_node_after
  spotify_after=$(pgrep -x Spotify >/dev/null && echo true || echo false)
  music_after=$(pgrep -x Music >/dev/null && echo true || echo false)
  c_claude_after=$(pgrep -x claude 2>/dev/null | grep -c . || true)
  c_codex_after=$(pgrep -x codex 2>/dev/null | grep -c . || true)
  c_node_after=$(pgrep -x node 2>/dev/null | grep -c . || true)

  local stats_tsv="" summary_json=""
  if [[ -s "$csv" ]]; then
    stats_tsv="$(stats_of "$csv" "$warmup" || true)"
    if [[ -n "$stats_tsv" ]]; then
      summary_json="$(printf '%s\n' "$stats_tsv" | awk -F'\t' 'NR>1{printf ",\n"}{printf "    \"%s\": %s", $1, $2}')"
    fi
  fi

  local total="" elapsed="" ci_low="" ci_high=""
  total="$(printf '%s\n' "$stats_tsv" | awk -F'\t' '$1=="total_samples"{print $2}')"
  elapsed="$(printf '%s\n' "$stats_tsv" | awk -F'\t' '$1=="elapsed_s"{print $2}')"
  ci_low="$(printf '%s\n' "$stats_tsv" | awk -F'\t' '$1=="cpu_ci95_low_percent"{print $2}')"; ci_low="${ci_low:-null}"
  ci_high="$(printf '%s\n' "$stats_tsv" | awk -F'\t' '$1=="cpu_ci95_high_percent"{print $2}')"; ci_high="${ci_high:-null}"
  local valid=true reasons=""
  [[ "$total" == "$REQUESTED_SAMPLES" ]] || { valid=false; reasons="expected ${REQUESTED_SAMPLES} samples, got ${total:-0}"; }
  if [[ -n "$elapsed" ]] && ! awk -v e="$elapsed" 'BEGIN{exit !(e>=595 && e<=605)}'; then
    valid=false; reasons="${reasons:+$reasons; }elapsed_s ${elapsed} outside 595..605"
  fi
  [[ "$sample_rc" -eq 0 ]] || { valid=false; reasons="${reasons:+$reasons; }sampler exit ${sample_rc}"; }
  [[ "$spotify_before" == "$spotify_after" && "$music_before" == "$music_after" ]] || \
    reasons="${reasons:+$reasons; }media player state changed during the run (confound)"
  [[ -z "$reasons" ]] || reasons="not a clean 600 s / ${REQUESTED_SAMPLES}-sample window: ${reasons}"

  cat > "$json" <<EOF
{
  "tag": "$tag",
  "invocation": "$(json_escape "$INVOCATION")",
  "sampler": "scripts/idle-sample.c (proc_pid_rusage, CLOCK_MONOTONIC, 5 s cadence, read-only)",
  "sampler_exit_code": $sample_rc,
  "pid": $pid,
  "droppy_command": "$(json_escape "$command_line")",
  "build": {
    "kind": "$build_kind",
    "app_path": "$(json_escape "$app_path")",
    "bundle_id": "$(json_escape "$bundle_id")",
    "version": "$(json_escape "$version")",
    "git_commit": "$(json_escape "$git_commit")",
    "binary_sha256": "$(json_escape "$binary_sha")"
  },
  "host": {
    "macos": "$(json_escape "$macos")", "build": "$(json_escape "$osbuild")",
    "arch": "$(json_escape "$arch")", "model": "$(json_escape "$model")",
    "chip": "$(json_escape "$chip")"
  },
  "context": {
    "other_players_running_before": {"Spotify": $spotify_before, "Music": $music_before},
    "other_players_running_after": {"Spotify": $spotify_after, "Music": $music_after},
    "notable_process_counts_before": {"claude": $c_claude_before, "codex": $c_codex_before, "node": $c_node_before},
    "notable_process_counts_after": {"claude": $c_claude_after, "codex": $c_codex_after, "node": $c_node_after},
    "apps_started_by_probe": [],
    "apps_quit_by_probe": [],
    "operator_note": "$(json_escape "$note")"
  },
  "protocol": {
    "requested_samples": $REQUESTED_SAMPLES,
    "sample_seconds": $SAMPLE_SECONDS,
    "requested_monotonic_seconds": $REQUESTED_SECONDS,
    "warmup_samples_discarded": $warmup,
    "warmup_seconds_discarded": $((warmup * SAMPLE_SECONDS)),
    "warmup_reason": "The first N samples absorb launch/settle effects, first-touch page faults and sampler startup; discarding them makes footprint_first a settled, comparable baseline across phases. Raw CSV keeps all samples.",
    "started": "$(json_escape "$started")", "finished": "$(json_escape "$finished")"
  },
  "valid": $valid,
  "validity_notes": "$(json_escape "$reasons")",
  "summary": {
$summary_json
  },
  "confidence_interval_95": {
    "cpu_percent": {
      "low": $ci_low,
      "high": $ci_high
    },
    "method": "mean +/- 1.96 * SEM over retained samples (sample SD / sqrt(n))",
    "caveat": "Five-second samples are autocorrelated, so this interval overstates precision. The primary confidence statement is the min/max across the two repeated runs in idle-controlled-comparison.json."
  },
  "scope": "Per-process counters for one DroppyApp process on one host. Island state is operator-set and recorded only in operator_note. Ordinary host input and other apps are not suppressed. Observational, not a controlled benchmark of the whole app. Do not compare footprint_first across builds with different warm-up or settle."
}
EOF

  echo "wrote $csv"
  echo "wrote $json  (valid=$valid)"
  cat "$json"
}

# ---------------------------------------------------------------------------
cmd_summarize() {
  local warmup="$DEFAULT_WARMUP" force=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --warmup) warmup="${2:-}"; shift 2 ;;
      --force) force=1; shift ;;
      *) echo "unknown option: $1" >&2; usage ;;
    esac
  done
  validate_warmup "$warmup"

  local out="$MEASURE_DIR/idle-controlled-comparison.json"
  if [[ "$force" -eq 0 && -e "$out" ]]; then echo "$out exists; pass --force to overwrite" >&2; exit 1; fi

  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}droppy-compare.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT

  local phase csv tag names warnings=""
  for phase in before after; do
    : > "$tmp/$phase.matrix"
    names=""
    for csv in "$MEASURE_DIR"/idle-controlled-$phase-*.csv; do
      [[ -e "$csv" ]] || continue
      tag="$(basename "$csv" .csv)"
      local row
      row="$(stats_matrix_row "$csv" "$warmup" || true)"
      [[ -n "$row" ]] || continue
      echo "$row" >> "$tmp/$phase.matrix"
      names+="${names:+,}\"$tag\""

      local rows elapsed
      rows=$(( $(wc -l < "$csv") - 1 ))
      elapsed="$(tail -n 1 "$csv" | awk -F, '{print $1}')"
      [[ "$rows" -eq "$REQUESTED_SAMPLES" ]] || warnings+="$tag: $rows rows; "
      if ! awk -v e="$elapsed" 'BEGIN{exit !(e>=595 && e<=605)}'; then warnings+="$tag: elapsed $elapsed; "; fi
    done
    printf '[%s]' "$names" > "$tmp/$phase.names"
    local count
    count="$(wc -l < "$tmp/$phase.matrix" | tr -d ' ')"
    [[ "$count" -ge 2 ]] || warnings+="$phase phase has $count run(s); a confidence range needs 2; "
  done

  local generated
  generated="$(date "+%Y-%m-%dT%H:%M:%S%z")"

  awk -v gen="$generated" -v warm="$warmup" \
      -v bnames="$(cat "$tmp/before.names")" -v anames="$(cat "$tmp/after.names")" \
      -v notes="$(json_escape "$warnings")" '
  FNR == 1 && NR == 1 { phase = "before" }
  FNR == 1 && NR > 1  { phase = "after" }
  NF {
    cnt[phase]++
    for (i = 1; i <= 10; i++) {
      x = $i + 0
      key = phase SUBSEP i
      if (!(key in lo) || x < lo[key]) lo[key] = x
      if (!(key in hi) || x > hi[key]) hi[key] = x
      sum[key] += x
    }
  }
  END {
    split("cpu_mean_percent cpu_max_percent wakeup_mean_s wakeup_max_s package_idle_wakeup_mean_s footprint_first_mib footprint_last_mib footprint_min_mib footprint_max_mib footprint_drift_mib", name, " ")
    printf "{\n"
    printf "  \"generated\": \"%s\",\n", gen
    printf "  \"warmup_samples\": %d, \"samples_per_run\": 120, \"seconds_per_run\": 600,\n", warm
    printf "  \"primary_confidence\": \"min/max across repeated runs of the same phase; per-run 95%% CIs overstate precision because 5 s samples are autocorrelated\",\n"
    printf "  \"warnings\": \"%s\",\n", notes
    emit_phase("before", bnames)
    printf ",\n"
    emit_phase("after", anames)
    printf ",\n"
    printf "  \"delta_after_minus_before_mean\": {\n"
    for (i = 1; i <= 10; i++) {
      k1 = "before" SUBSEP i; k2 = "after" SUBSEP i
      if ((k1 in sum) && (k2 in sum))
        printf "    \"%s\": %.5f%s\n", name[i], sum[k2]/cnt["after"] - sum[k1]/cnt["before"], (i<10?",":"")
      else
        printf "    \"%s\": null%s\n", name[i], (i<10?",":"")
    }
    printf "  },\n"
    printf "  \"interpretation\": \"Observational per-process data on one host; ordinary desktop activity is not suppressed. Footprint_first is measured after the warm-up discard so both phases share a settled baseline. These ranges describe repeatability of this probe, not a whole-app performance claim or a demonstrated cause.\"\n"
    printf "}\n"
  }
  function emit_phase(ph, names,    i, key) {
    printf "  \"%s\": {\n    \"runs\": %s, \"run_count\": %d,\n", ph, names, cnt[ph]+0
    printf "    \"confidence_range_min_max\": {\n"
    for (i = 1; i <= 10; i++) {
      key = ph SUBSEP i
      if (key in lo) printf "      \"%s\": {\"min\": %.5f, \"max\": %.5f}%s\n", name[i], lo[key], hi[key], (i<10?",":"")
      else printf "      \"%s\": null%s\n", name[i], (i<10?",":"")
    }
    printf "    },\n    \"mean_of_runs\": {\n"
    for (i = 1; i <= 10; i++) {
      key = ph SUBSEP i
      if (key in sum) printf "      \"%s\": %.5f%s\n", name[i], sum[key]/cnt[ph], (i<10?",":"")
      else printf "      \"%s\": null%s\n", name[i], (i<10?",":"")
    }
    printf "    }\n  }"
  }
  ' "$tmp/before.matrix" "$tmp/after.matrix" > "$out"

  echo "wrote $out"
  cat "$out"
}

main() {
  local sub="${1:-}"
  if [[ $# -gt 0 ]]; then shift; fi
  case "$sub" in
    run) cmd_run "$@" ;;
    summarize) cmd_summarize "$@" ;;
    help|-h|--help|"") usage ;;
    *) echo "unknown subcommand: $sub" >&2; usage ;;
  esac
}
main "$@"
