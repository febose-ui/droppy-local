#!/bin/bash
# Droppy's local gate: one PASS/FAIL table for build, tests, bundle and optional matrix.
set -u
cd "$(dirname "$0")/.."

QUICK=0
MATRIX=0
JSON=0
for arg in "$@"; do
    case "$arg" in
        --quick) QUICK=1 ;;
        --matrix) MATRIX=1 ;;
        --json) JSON=1 ;;
        --help|-h)
            echo "usage: scripts/gate.sh [--quick] [--matrix] [--json]"
            echo "  full: swift build, full swift test --no-parallel, scripts/bundle.sh"
            echo "  --quick: swift build plus focused suites from scripts/gate-quick-suites.txt"
            echo "  --matrix: also render the full accessibility matrix"
            exit 0
            ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

start_total=$(date +%s)
load_start=$(uptime | sed 's/.*load averages: //')
log_root="build/gate-logs"
mkdir -p "$log_root"
tmpdir="$log_root/$(date +%Y%m%d-%H%M%S).$$"
mkdir -p "$tmpdir"
ln -sfn "$(basename "$tmpdir")" "$log_root/latest"
: > "$tmpdir/steps.tsv"

step_status=()
step_detail=()
step_log=()
add_step() {
    local name="$1" status="$2" detail="$3" log="$4"
    step_status+=("$status")
    step_detail+=("$detail")
    step_log+=("$log")
    printf '%s\t%s\t%s\t%s\n' "$name" "$status" "$detail" "$log" >> "$tmpdir/steps.tsv"
}
run_step() {
    local name="$1"; shift
    local log="$tmpdir/$name.log"
    local started=$(date +%s)
    "$@" >"$log" 2>&1
    local ec=$?
    local elapsed=$(( $(date +%s) - started ))
    if [[ $ec -eq 0 ]]; then
        add_step "$name" PASS "${elapsed}s" "$log"
    else
        add_step "$name" FAIL "${elapsed}s exit=$ec" "$log"
    fi
    return $ec
}

failed=0

# BUILD
build_log="$tmpdir/build.log"
build_started=$(date +%s)
swift build >"$build_log" 2>&1
build_ec=$?
build_elapsed=$(( $(date +%s) - build_started ))
warnings=$(awk '/warning:/{n++} END{print n+0}' "$build_log")
if [[ $build_ec -eq 0 && $warnings -eq 0 ]]; then
    add_step build PASS "${build_elapsed}s warnings=0" "$build_log"
elif [[ $build_ec -eq 0 ]]; then
    add_step build FAIL "${build_elapsed}s warnings=$warnings" "$build_log"; failed=1
else
    add_step build FAIL "${build_elapsed}s exit=$build_ec warnings=$warnings" "$build_log"; failed=1
fi

# TESTS
if [[ $build_ec -eq 0 ]]; then
    if [[ $QUICK -eq 1 ]]; then
        filter=$(awk '!/^#/ && NF {printf "%s%s", sep, $0; sep="|"}' scripts/gate-quick-suites.txt)
        test_log="$tmpdir/test-quick.log"
        test_started=$(date +%s)
        swift test --no-parallel --filter "$filter" >"$test_log" 2>&1
        test_ec=$?
    else
        test_log="$tmpdir/test-full.log"
        test_started=$(date +%s)
        swift test --no-parallel >"$test_log" 2>&1
        test_ec=$?
    fi
    test_elapsed=$(( $(date +%s) - test_started ))
    parsed_summary=$(scripts/parse-test-summary.py "$test_log" 2>/dev/null || true)
    if [[ -n "$parsed_summary" ]]; then
        IFS=$'\t' read -r whole_tests skips whole_failures whole_seconds summary <<< "$parsed_summary"
    else
        whole_tests=0; skips=0; whole_failures=1; whole_seconds=0; summary="no XCTest summary parsed"
    fi
    if [[ $test_ec -eq 0 ]]; then
        add_step tests PASS "${test_elapsed}s skips=$skips ${summary}" "$test_log"
    else
        add_step tests FAIL "${test_elapsed}s exit=$test_ec skips=$skips ${summary}" "$test_log"; failed=1
    fi
else
    add_step tests FAIL "not run: build failed" "$tmpdir/none.log"; failed=1
fi


# STRICT CONCURRENCY RATCHET
strict_log="$tmpdir/strict-concurrency.log"
strict_json="$tmpdir/strict-concurrency.json"
strict_started=$(date +%s)
swift build -Xswiftc -strict-concurrency=complete --scratch-path build/strict-scratch >"$strict_log" 2>&1
strict_ec=$?
scripts/strict-diagnostics.py "$strict_log" --json "$strict_json" >/dev/null 2>&1 || true
strict_unique=$(python3 - "$strict_json" <<'PYSTRICT'
import json, sys
try: print(json.load(open(sys.argv[1]))["uniqueDiagnostics"])
except Exception: print(999999)
PYSTRICT
)
strict_elapsed=$(( $(date +%s) - strict_started ))
if [[ $strict_ec -eq 0 && "$strict_unique" -eq 0 ]]; then
    add_step strict PASS "${strict_elapsed}s unique=0" "$strict_log"
else
    add_step strict FAIL "${strict_elapsed}s exit=$strict_ec unique=$strict_unique" "$strict_log"; failed=1
fi

# BUNDLE (full gate only)
if [[ $QUICK -eq 0 ]]; then
    bundle_log="$tmpdir/bundle.log"
    bundle_started=$(date +%s)
    scripts/bundle.sh >"$bundle_log" 2>&1
    bundle_ec=$?
    bundle_elapsed=$(( $(date +%s) - bundle_started ))
    if [[ $bundle_ec -eq 0 ]] && grep -q 'Build complete!' "$bundle_log"; then
        add_step bundle PASS "${bundle_elapsed}s Build complete" "$bundle_log"
    else
        add_step bundle FAIL "${bundle_elapsed}s exit=$bundle_ec missing Build complete" "$bundle_log"; failed=1
    fi
else
    add_step bundle PASS "not run in --quick" "$tmpdir/none.log"
fi

# MATRIX (opt-in)
if [[ $MATRIX -eq 1 && $build_ec -eq 0 ]]; then
    matrix_log="$tmpdir/matrix.log"
    matrix_started=$(date +%s)
    scripts/render-a11y-matrix.sh build/a11y-matrix >"$matrix_log" 2>&1
    matrix_ec=$?
    matrix_elapsed=$(( $(date +%s) - matrix_started ))
    if [[ $matrix_ec -eq 0 && -s build/a11y-matrix/manifest.json ]]; then
        entries=$(python3 -c 'import json; print(len(json.load(open("build/a11y-matrix/manifest.json"))["entries"]))' 2>/dev/null || echo 0)
        add_step matrix PASS "${matrix_elapsed}s entries=$entries" "$matrix_log"
    else
        add_step matrix FAIL "${matrix_elapsed}s exit=$matrix_ec" "$matrix_log"; failed=1
    fi
elif [[ $MATRIX -eq 1 ]]; then
    add_step matrix FAIL "not run: build failed" "$tmpdir/none.log"; failed=1
else
    add_step matrix PASS "not requested" "$tmpdir/none.log"
fi

load_end=$(uptime | sed 's/.*load averages: //')
total=$(( $(date +%s) - start_total ))

echo
echo 'STEP      STATUS  DETAIL                                    LOG'
printf '%s\n'   '----      ------  ------                                    ---'
# Shell arrays above are parallel; names are fixed in invocation order.
names=(build tests strict bundle matrix)
for i in "${!names[@]}"; do
    printf '%-9s %-6s %-41s %s\n' "${names[$i]}" "${step_status[$i]:-FAIL}" "${step_detail[$i]:-missing}" "${step_log[$i]:-}"
done
echo "load start: $load_start"
echo "load end:   $load_end"
echo "total:      ${total}s"

if [[ $JSON -eq 1 ]]; then
    python3 - "$tmpdir/steps.tsv" "$failed" "$total" "$load_start" "$load_end" <<'PYJSON'
import json, sys
rows=[]
for line in open(sys.argv[1]):
    name,status,detail,log=line.rstrip('\n').split('\t',3)
    rows.append({'name':name,'status':status,'detail':detail,'log':log})
print(json.dumps({'ok':not int(sys.argv[2]),'seconds':int(sys.argv[3]),'loadStart':sys.argv[4],'loadEnd':sys.argv[5],'steps':rows},indent=2))
PYJSON
fi

if [[ $failed -ne 0 ]]; then
    echo 'GATE: FAIL'
    exit 1
fi
echo 'GATE: PASS'
exit 0
