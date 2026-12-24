#!/bin/bash
# Static self-test for probe/measure/review tooling: syntax, executability and docs references.
set -u
cd "$(dirname "$0")/.."
failures=0
fail(){ echo "FAIL: $*"; failures=$((failures+1)); }

if [[ "${1:-}" == "--help" || "${1:-}" == "--dry-run" ]]; then
    echo "usage: scripts/check-scripts.sh (static checks only; never launches Droppy)"
    exit 0
fi

for script in scripts/*.sh; do
    bash -n "$script" || fail "bash syntax: $script"
done
for script in scripts/*.py; do
    python3 -m py_compile "$script" || fail "python syntax: $script"
done
for script in scripts/*.c; do
    cc -fsyntax-only "$script" >/dev/null 2>&1 || fail "C syntax: $script"
done
for script in scripts/*.swift; do
    swiftc -typecheck "$script" >/dev/null 2>&1 || fail "Swift syntax: $script"
done

for path in scripts/*.sh scripts/*.py scripts/*.c scripts/*.swift; do
    [[ -f "$path" ]] || continue
    base=$(basename "$path")
    [[ -x "$path" ]] || fail "not executable: $path"
    if ! grep -R -F -q "scripts/$base" AGENTS.md docs/*.md docs/swarm-dec12/*.md docs/relay10/*.md 2>/dev/null; then
        fail "not referenced in docs: scripts/$base"
    fi
done

scripts/test-timings.py --self-test >/dev/null || fail "test-timings self-test"
scripts/count-assertions.py --self-test >/dev/null || fail "count-assertions self-test"
scripts/parse-test-summary.py --self-test >/dev/null || fail "parse-test-summary self-test"
scripts/probe-runtime-energy.py --self-test >/dev/null || fail "probe-runtime-energy self-test"
scripts/probe-runtime-cycles.py --self-test >/dev/null || fail "probe-runtime-cycles self-test"
python3 -B scripts/test-probe-runtime-cycles.py >/dev/null 2>&1 || fail "test-probe-runtime-cycles"
python3 -B scripts/test-agent-hook.py >/dev/null 2>&1 || fail "test-agent-hook"
scripts/compare-a11y-matrix.py --self-test >/dev/null || fail "compare-a11y-matrix self-test"
scripts/settings-literal-scan.py --self-test >/dev/null || fail "settings-literal-scan self-test"
scripts/strict-diagnostics.py --self-test >/dev/null || fail "strict-diagnostics self-test"
scripts/code-inventory.py --self-test >/dev/null || fail "code-inventory self-test"
scripts/async-inventory.py --self-test >/dev/null || fail "async-inventory self-test"
scripts/async-inventory.py Sources/DroppyApp --check >/dev/null || fail "async-inventory owner-close audit"
scripts/coverage-summary.py --self-test >/dev/null || fail "coverage-summary self-test"

if [[ $failures -eq 0 ]]; then
    echo "check-scripts: PASS"
else
    echo "check-scripts: FAIL ($failures failures)"
fi
exit "$failures"
