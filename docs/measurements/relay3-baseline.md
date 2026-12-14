# Relay 3 baseline measurements — 2026-12-09

Branch `relay3/droppy-ui-perf-dec08`, head `f25c50578` before relay3 source changes. This is also relay2's real end state: no source changed between the two branches at baseline.

## Gates

- `swift build -c release`: passed in 382.15 s for the cold first build, **0 warnings** in the build log. Initial release binary SHA-256 `1503063d1305104462f55b67a23edd11865dbd97c9cb996c7d222bc98394158a`.
- `swift test` (debug): **1,310 tests, 11 skipped, 1 failure** in 144.0 s. The failure is `ClipboardScaleBenchmarkTests.testSearchOverFiveThousandClipsAndRepeatedReadsStayInsideBudget`: 30 distinct searches over 5,000 clips took **506.774 ms** against the 500 ms regression budget. A focused rerun took **525.847 ms**, so this is a real baseline performance target rather than a one-off compile-time artifact.
- `swift test -c release`: **1,310 tests, 11 skipped, 0 failures** in 145.8 s after a 446.9 s optimized test build.
- `scripts/bundle.sh release`: passed; `build/Droppy Local.app` created and ad-hoc signed. The optimized build needed for bundling completed in 208.30 s once the earlier timed-out parent process was rerun uninterrupted; the final incremental bundle invocation completed in 0.43 s.
- Offscreen snapshot baseline: **58 PNGs** in `docs/snapshots/relay3/before/`.

## Performance

- Controlled idle, isolated offscreen release app, island closed, two 600 s runs (first 12 samples discarded):
  - before-5: CPU mean **0.00204%**, max 0.02111%, wakeups/s mean 1.1019, package idle wakeups/s 0.0019, footprint drift -0.031 MiB.
  - before-6: CPU mean **0.00153%**, max 0.01687%, wakeups/s mean 1.0909, package idle wakeups/s 0.0129, footprint drift -0.906 MiB.
  - mean of runs: CPU **0.001785%**, wakeups/s **1.0964**. Files: `idle-controlled-before-5.json` and `idle-controlled-before-6.json`.
- Launch, isolated review copy: startup-ready mean **35.406 ms** (n=1). `startup-menu-ready` is not emitted by this path; see `launch-relay3-baseline-isolated.json`.
- Repeated island-open latency, scratch non-isolated release bundle `local.febose.droppy.relay3before` with temporary home, 50 opens at 0.25 s cadence through the real `toggleIsland` path:
  - trigger → `island-opened`: p50 **4.70 ms**, p95 **9.87 ms**, max 33.87 ms.
  - trigger → `island-open-committed`: p50 **11.67 ms**, p95 **18.96 ms**, max 22.59 ms.
  - artifact: `open-latency-relay3-baseline.json`.

## Interpretation

The optimized build and optimized test suite are green. The debug suite has one real performance-budget failure in clipboard search; fixing it must be proven by that exact test turning green, without weakening the budget. Idle wakeups are better than relay2's 1.2342/s baseline and CPU is in the same noise band (relay2 mean 0.00199%). Opened-side p50 is noisier than relay2's baseline (4.70 ms vs 0.58 ms) while p95 and committed latency are close; use repeated before/after measurements before claiming any improvement.
