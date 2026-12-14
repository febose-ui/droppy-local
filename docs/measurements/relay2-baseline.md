# Relay 2 baseline measurements — 2026-12-09

Branch `relay2/droppy-ui-perf-dec08`, head `294d29a54` before relay2 source changes.

## Gates

- `swift build -c release`: passed, 268.59 s for the first full build, **0 warnings**. Release binary SHA-256 `500be37288f4b52e3d01f4fadfb060a128cd7a3dba002dfbedad883cac102a70`.
- `swift test` (debug): **1,306 tests, 9 skipped, 12 failures**, 153.4 s. Every failure is in `FilePreviewLifecycleTests.testRealPreviewWindowPDFSequenceFromTodaysFiles` and comes from the real macOS fullscreen/activation dependency.
- `swift test -c release`: completed in the background. **1,306 tests, 9 skipped, 12 failures**, 188.1 s; same preview-window failure set.
- `scripts/bundle.sh release`: passed; `build/Droppy Local.app` was created and ad-hoc signed.
- Offscreen snapshot baseline: **58 PNGs** in `docs/snapshots/relay2/before-all/`.

## Performance

- Controlled idle, isolated offscreen release app, island closed, two 600 s runs (first 12 samples discarded):
  - before-3: CPU mean **0.00197%**, max 0.02291%, wakeups/s mean 1.2462, footprint drift -0.140 MiB.
  - before-4: CPU mean **0.00201%**, max 0.01947%, wakeups/s mean 1.2221, footprint drift +0.031 MiB.
  - mean of runs: CPU **0.00199%**, wakeups/s **1.2342**. Files: `idle-controlled-before-3.json` and `idle-controlled-before-4.json`.
- Launch, isolated review copy: startup-ready mean **38.694 ms** (n=1). `startup-menu-ready` is not emitted by this path; see `launch-relay2-baseline.json`.
- Repeated island-open latency, scratch non-isolated release bundle `local.febose.droppy.relay2before` with temporary home, 50 opens at 0.25 s cadence through the real `toggleIsland` path:
  - trigger → `island-opened`: p50 **0.58 ms**, p95 **7.11 ms**, max 33.63 ms.
  - trigger → `island-open-committed`: p50 **10.61 ms**, p95 **18.85 ms**, max 24.46 ms.
  - artifact: `open-latency-relay2-baseline.json`.

## Interpretation

Relay2 starts green for build and bundling but not for either test configuration. The controlled-idle CPU mean is slightly above relay1's final 0.00138% and is the number relay2 must not regress. Open latency is noisier than relay1's final run but far below the 100 ms target; only changes with repeated before/after evidence should be claimed as improvements.
