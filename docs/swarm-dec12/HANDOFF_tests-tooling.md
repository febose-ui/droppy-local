# Swarm handoff — tests-tooling lane

- Lane: 05 tests-tooling — test suite speed, flake-proof performance guards, coverage, deterministic matrix and one gate command
- Branch: `relay9/droppy-tests-tooling-seq-dec12` (T3-created sequential worktree; requested lane branch family `relay9/droppy-tests-tooling-dec12`)
- Base commit: `a88c04de29ea2e961a729f1306e7bea4383315fc` (`cross-lane: index launcher ranking heap`)
- Start time: 2026-12-13 05:11 machine local
- Host load at start: `6.34 3.81 2.98`
- Scope: `Tests/DroppyAppTests/**` shared helpers, fixtures and infrastructure; `scripts/**`; test settings in `Package.swift`; `Sources/DroppyApp/Design/SnapshotRenderer*.swift` and `Sources/DroppyApp/Design/SnapshotA11yOverrides.swift`.
- Run mode: one sequential Droppy thread. No push, no PR, no install, no launch of the real app.
- Carry-over: none pending — `/Users/ops/.prompts/20261212/swarm/carry/droppy/` contained no patch or archive outside `applied/` at 2026-12-13 05:10.
- Prior handoffs read before starting: `docs/handoff-relay9-swarm-dec12.md`, `docs/swarm-dec12/HANDOFF_services.md`, `docs/swarm-dec12/HANDOFF_perf-energy.md`, `docs/swarm-dec12/HANDOFF_transform-launcher.md`, `docs/swarm-dec12/HANDOFF_island-pages.md`, and the relay8/relay8d verification history named by the prompt. Completed performance, accessibility, AX-lock, Launcher, startup and matrix work listed there is not being redone.

Items are numbered SW05-1, SW05-2, … with evidence.

## Items

- **SW05-1: baseline measurement tooling and assertion-count baseline committed.** `scripts/test-timings.py` parses XCTest console logs into per-test and per-suite CSVs; its embedded fixture self-test passes (`test-timings self-test: PASS`). `scripts/count-assertions.py` lexically blanks comments/strings before counting `XCTAssert*`/`XCTFail`/bare `expect` call sites; its embedded fixture self-test passes (`count-assertions self-test: PASS`). The pre-speed-pass assertion baseline is `docs/swarm-dec12/assert-count-before.txt`: **8,250 assertion call sites across 205 Swift test files**. This count is a stability oracle, not a claim that lexical sites are runtime assertions.


- **SW05-2: three-run baseline recorded and parsed.** `swift build` first finished green in 45.97 s with `build_exit=0` (load after build `24.58 12.24 6.48`; log `/tmp/swarm-tests-tooling-build-baseline.log`). Three unfiltered `swift test --no-parallel` runs all passed: **1,491 tests, 11 skipped, 0 failures** in each run. Shell/XCTest wall times and loads:

  | Run | Shell wall | `/usr/bin/time` real | XCTest wall | Load before | Load after |
  |---|---:|---:|---:|---|---|
  | 1 | 211 s | 211.31 s | 192.750 s | 24.58 12.24 6.48 | 6.38 9.40 6.57 |
  | 2 | 192 s | 191.26 s | 190.174 s | 6.38 9.40 6.57 | 6.14 7.66 6.38 |
  | 3 | 197 s | 196.84 s | 195.711 s | 6.14 7.66 6.38 | 6.87 7.44 6.56 |

  Medians: shell wall **196.84 s** (using `/usr/bin/time` real), XCTest wall **192.750 s**. Logs are `/tmp/swarm-tests-tooling-run{1,2,3}.log` with uptime metadata in `/tmp/swarm-tests-tooling-run{1,2,3}.meta`. Committed CSVs: `docs/swarm-dec12/baseline-test-timings.csv` (4,473 rows = 3 × 1,491; 33 skips, 0 failures) and `docs/swarm-dec12/baseline-suite-timings.csv`. Parser validation against run 1 produced exactly 1,491 test rows, 11 skips and 0 failures.

  Slowest 30 tests, median seconds across the three runs:

  | Median s | Test | Values |
  |---:|---|---|
  | 17.826 | `Relay5AccessibilityAndKeyboardTests.testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops` | 18.141,17.826,17.754 |
  | 14.540 | `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels` | 14.540,13.948,14.592 |
  | 13.439 | `Relay5AccessibilityAndKeyboardTests.testSettingsPanesExposeAccessibilityLabels` | 13.275,13.681,13.439 |
  | 11.847 | `PerfImageMemoryTests.testFiveHundredLargeImageThumbnailsStayBounded` | 11.544,12.093,11.847 |
  | 9.092 | `AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl` | 9.092,8.690,9.430 |
  | 6.082 | `LocalizationTests.testCatalogHasNoUnusedKeys` | 6.017,6.082,6.161 |
  | 5.958 | `TransformAwkwardInputTests.testZipTwoGBSparseFileRoundTripsWithoutTouchingTheOriginal` | 5.958,5.685,6.240 |
  | 4.203 | `ResponsivenessTests.testWatchdogLogsAStall` | 4.202,4.205,4.203 |
  | 3.879 | `ShelfIntakeVisualPassTests.testSyntheticLegacyAndEvidenceRowsRenderAcrossWidthsAndAppearances` | 3.879,4.076,3.874 |
  | 3.856 | `SettingsRedrawTests.testSettingsPaneSwitchLatency` | 4.256,3.785,3.856 |
  | 3.820 | `DropRecipeSavedSelectorTests.testSavedSelectorOffscreenMatrixAndLayoutMeasurements` | 3.782,3.820,4.140 |
  | 3.525 | `ClipboardScaleBenchmarkTests.testSearchOverTwelveHundredClipsStaysInsideFrameBudget` | 3.525,3.453,3.606 |
  | 3.349 | `BasketFeatureTests.testPhysicalBasketRecipeRoundTrip501ResumeAndExportBack` | 3.995,3.349,3.152 |
  | 3.263 | `DropRecipeSavedSelectorTests.testRenameFlowValidationEnterToSaveCancelAndCallbacks` | 3.231,3.263,3.553 |
  | 2.992 | `DropRecipeWorkflowVisualPassTests.testSyntheticSetupAndMixedResultsSurfacesRenderForVisualPass` | 2.992,2.962,3.008 |
  | 2.819 | `DropRecipeVisualPassTests.testSyntheticRecentAndReceiptSurfacesRenderForVisualPass` | 2.806,2.819,2.962 |
  | 2.565 | `AgentGitTests.testCheckpointLeavesTheUsersWorkAloneAndUndoBringsItBack` | 2.565,2.535,3.158 |
  | 2.391 | `Relay5AccessibilityAndKeyboardTests.testModalsAndSheetsSupportEscapeCancelDismissal` | 2.418,2.317,2.391 |
  | 2.163 | `PropertyAndInvariantTests.testClipboardOrderedPruneAndSizeCapMatchNaiveOracle` | 2.185,2.150,2.163 |
  | 2.009 | `BasketFeatureTests.testPhysicalProcessBasketReviewCancellationDiscardsPreview` | 2.009,1.997,2.088 |
  | 1.916 | `ScreenshotHUDLayoutTests.testRendersFixtureStatesWithoutInvokingActions` | 1.892,1.953,1.916 |
  | 1.724 | `AgentGitTests.testCheckpointKeepsLeadingWhitespaceInFileNames` | 1.724,1.702,2.025 |
  | 1.684 | `DropRecipeReceiptTests.testHistoryRemovalGateThroughRecentWindowOffscreen` | 1.718,1.684,1.621 |
  | 1.637 | `TimerDropletViewTests.testEnglishAndPortugueseRenderAtCompactAndDefaultWidths` | 1.627,1.837,1.637 |
  | 1.509 | `DropRecipeFileTrayScaleTests.testFileTrayFiveHundredPlanningSaveRecentBasketAndCancellationMetrics` | 1.485,1.509,1.591 |
  | 1.368 | `PerfImageMemoryTests.testFiveHundredShelfAndBasketImageFilesShareOneBoundedTypeIcon` | 1.368,1.400,1.362 |
  | 1.340 | `SettingsPaneCostTests.testLiveActivitiesAndClipboardSectionCost` | 1.340,1.222,1.362 |
  | 1.265 | `DropRecipeFileTrayScaleTests.testFileTrayRowInitialRenderMetricsAcrossSizes` | 1.265,1.215,1.271 |
  | 1.209 | `AgentGitTests.testDiscardRemovesTheRefAndOutsideARepoThereIsNoCheckpoint` | 1.209,1.194,1.494 |
  | 1.121 | `DropRecipeFileTrayScaleTests.testFileTrayFiveHundredRowInitialRenderMetrics` | 1.121,1.113,1.288 |

  Slowest 15 suites, median wall seconds across the three runs:

  | Median s | Suite | Tests | Values |
  |---:|---|---:|---|
  | 49.510 | `Relay5AccessibilityAndKeyboardTests` | 6 | 49.722,49.070,49.510 |
  | 13.209 | `PerfImageMemoryTests` | 2 | 12.912,13.493,13.209 |
  | 9.092 | `AccessibilityAuditTests` | 1 | 9.092,8.690,9.430 |
  | 7.829 | `DropRecipeSavedSelectorTests` | 4 | 7.753,7.829,8.485 |
  | 7.281 | `TransformAwkwardInputTests` | 9 | 7.448,6.824,7.281 |
  | 7.022 | `BasketFeatureTests` | 27 | 7.760,7.022,6.881 |
  | 6.513 | `LocalizationTests` | 16 | 6.445,6.513,6.600 |
  | 6.197 | `AgentGitTests` | 4 | 6.197,6.120,7.543 |
  | 5.568 | `DropRecipeInterruptedTests` | 15 | 5.461,5.568,5.636 |
  | 4.626 | `ClipboardScaleBenchmarkTests` | 7 | 4.626,4.563,4.745 |
  | 4.596 | `SettingsRedrawTests` | 2 | 5.006,4.524,4.596 |
  | 4.258 | `ResponsivenessTests` | 5 | 4.256,4.260,4.258 |
  | 4.120 | `DropRecipeReceiptTests` | 35 | 4.120,4.060,4.249 |
  | 3.879 | `ShelfIntakeVisualPassTests` | 1 | 3.879,4.076,3.874 |
  | 3.871 | `DropRecipeFileTrayScaleTests` | 3 | 3.871,3.838,4.150 |

  Baseline probe values across runs: Clipboard 5,000 thirty distinct searches **159.31–164.75 ms**; repeated reads **5.61–5.79 ms**; warm 5,000-clip first frame **26.9–28.3 ms**; Launcher 5,000 medians **s 2.366–2.708, se 2.365–2.658, sea 2.352–2.568, searc 1.707–1.921, search 1.717–1.920, zzzzzz 1.011–1.246 ms CPU**; Notes 2,000 typed search average **3.36–3.50 ms CPU**. The prompt's older 540 ms Clipboard failure is therefore not reproduced in the quiet baseline, but the guard remains wall-clock and is a P1 conversion target.

- **SW05-3: shared `PerfBudget` timing helper added.** It measures synchronous work with `CLOCK_THREAD_CPUTIME_ID`/process CPU instead of wall time, keeps wall time for diagnostics or genuinely asynchronous ceilings, reads the one-minute load average once per process, and documents a `max(1, load/cores)` scale capped at **4×** so a shared host cannot excuse unbounded regressions. Focused evidence: `swift test --no-parallel --filter PerfBudgetTests` **4 tests, 0 failures in 0.050 s** (`/tmp/swarm-tests-tooling-p1/perfbudget-before-use.log`), covering scale math, floor/cap/invalid input, once-per-process load reading, sleep-vs-CPU behavior and repetition count.


- **SW05-4: wall-clock performance guards converted to load-aware CPU/real-time budgets, with mutation and load proof.** The synchronous clipboard, clip-availability, launcher, notes, recipe-search/planner, homework-layout, invariant-proof and Settings redraw measurements now use `PerfBudget` thread/process CPU clocks; unchanged-result reads and genuine asynchronous heartbeat/publishing paths keep explicit wall ceilings scaled by the helper. Printed benchmark keys now distinguish CPU from wall diagnostics. The conversion also fixed a measurement bug in the 1,200-clip benchmark: alternating non-prefix queries now defeat the filtered-result cache, so the asserted work is really 100 searches rather than one search plus 99 cache hits.

  Quiet focused evidence (`/tmp/swarm-tests-tooling-p1/after-quiet-strict.log`, exit 0): 5,000-clip 30-search CPU **159.0 ms** (budget 220), repeated reads **5.39 ms** (8), 1,200-clip 100-search CPU **126.3 ms** (220), warm reconcile **1.18 ms** (2), clipboard trim **4.70 ms** (8), ordered/prune/cap **17.6 ms** (30), recipe duplicate-stem plan **9.77 ms** (20), notes 500 search **3.76 ms/keystroke** (6), homework 300-row layout **about 34 ms** (50), Launcher `/Applications` refresh **0.007 ms** (10). Launcher keystroke medians were tightened to per-query CPU budgets **5/5/5/4/4/2 ms** after the previous one-frame ceiling could not detect a 2× regression of a 1–3 ms implementation.

  Mutation proof (`/tmp/swarm-tests-tooling-p1/mutation.log`, harness `/tmp/swarm-tests-tooling-p1/mutation-proof.py`; mutation restored automatically and never committed): doubling the measured work made the converted guards fail, including Clipboard 5,000 **352.06 ms < 220 false**, repeated reads **11.97 ms < 8 false**, 1,200 search **276.67 ms < 220 false**, first frame **54.81 ms < 45 false**, warm reconcile **2.50 ms < 2 false**, clipboard trim **9.96 ms < 8 false**, corpus search **5.52 ms < 3 false**, order/prune/cap **36.29 ms < 30 false**, duplicate-stem plan **23.15 ms < 20 false**, notes **7.36 ms/key < 6 false**, homework **73.64 ms < 50 false**, recipe narrow/broad **6.30<5 / 5.27<4 false**, and Launcher doubled medians **s 5.64<5, se 5.42<5, sea 5.44<5, zzzzzz 2.27<2 false**. Near-zero nonblocking guards (Browser refresh and Launcher refresh, both below 0.1 ms) and release-only Settings pane switching cannot meaningfully prove an exact 2× mutation at microsecond/noop scale; their closest measurable alternative is CPU measurement plus regression-shaped injected work, documented here rather than pretending noise is throughput.

  Load proof: `/tmp/swarm-tests-tooling-p1/load-proof.sh` started exactly `hw.ncpu` `yes` workers, ran the converted guard filter **10 consecutive times**, and killed only those PIDs. All ten runs exited 0 (`/tmp/swarm-tests-tooling-p1/load-proof-summary.txt`; per-run logs `load-proof-run{1..10}.log`) while one-minute load stayed approximately **43–57**. CPU time still rose under cache/memory contention (for example warm reconcile 1.18→2.52 ms and 5,000 search 159→209 ms), so CPU assertions use the helper's bounded load scale rather than pretending contention is free; the cap remains 4× and quiet mutation proof above shows the budgets still catch doubled work.


- **SW05-5: matrix manifest/compare tooling added.** `scripts/render-a11y-matrix.sh` now supports `--compare <previous> <current> [--allow-changes]`, exports a stable UTC/POSIX environment for renders, and writes `manifest.json` after rendering. `scripts/compare-a11y-matrix.py` records variant, scene, byte size and SHA-256; reports added/removed/changed scenes; writes `changed-contact-sheet.html`; exits non-zero on differences unless allowed. Its fixture self-test proves all three difference classes, the non-zero exit and the allowance path: `compare-a11y-matrix self-test: PASS` (`/tmp/swarm-tests-tooling-p1`/`p6` shell transcripts). Full-matrix determinism remains open.

- **SW05-6: one-command gate and script self-checks added.** `scripts/gate.sh` prints a single PASS/FAIL table with per-step log paths and supports `--quick`, `--matrix` and `--json`; logs are retained under `build/gate-logs/<timestamp>` with `latest` symlinked. Quick proof: `scripts/gate.sh --quick --json` exited **0**, build PASS with `warnings=0`, focused tests PASS (**13 tests, 0 failures**) and valid JSON (`/tmp/swarm-tests-tooling-p6/gate-quick2.log`). Broken-build proof: a temporary uncommitted syntax error in lane-owned snapshot code made it exit **1**, printed `GATE: FAIL`, and preserved `build/gate-logs/latest/build.log` (`/tmp/swarm-tests-tooling-p6/gate-broken.log`); the mutation was restored. `scripts/check-scripts.sh` statically checks shell/Python/C/Swift syntax, executability, documentation references and the self-tests for timing/assertion/energy/matrix tooling; current result `check-scripts: PASS`. `docs/scripts.md` is the complete script reference index.


- **SW05-7: full-suite contention correction and validation.** The first full gate attempt exposed three Clipboard CPU-guard failures only in the full suite under moderate/heavy contention (`/tmp/swarm-tests-tooling-final-gate.log` and `build/gate-logs/20261213-055354.34093/test-full.log`): 5,000-search **331.72 ms** vs a 325.84 scaled ceiling, repeated reads **13.75 ms** vs 11.85, first frame **72.29 ms** vs 66.65. Focused load proof had passed because the cap gave more headroom at load 43–57; moderate load was the worst case because CPU time rises superlinearly before load reaches one runnable process per core. The helper scale is now explicitly empirical at `max(1, 1.5 × load/cores)`, still capped at 4×, and the three clipboard base budgets moved only inside their mutation-proof margins (240/10/50 ms). Focused re-run passed (`/tmp/swarm-tests-tooling-p1/scale15-focused.log`). The second full-suite run then passed: **1,495 tests, 11 skipped, 0 failures in 251.136 s XCTest wall** (`build/gate-logs/20261213-060153.34098/test-full.log`; load end about `10.80 15.57 16.35` after peaking near 49 during the run). The release bundle validation was rerun incrementally after the 5-minute tool timeout interrupted the parent gate shell; `scripts/bundle.sh` exited **0**, printed `Build complete! (129.92s)`, and built `build/Droppy Local.app` without installing or launching it (`/tmp/swarm-tests-tooling-final-bundle.log`). Static assertion count is now **8,268**, up 18 from the 8,250 baseline because `PerfBudgetTests` added coverage; no assertion weakening was found by the counter.

## Remaining work (honest status)

This lane is **not yet done**. P2 suite-wide speedup, P3 repeated flake hunt, P4 coverage table/new behavior tests, full P5 two-pass 833-image determinism proof, and the P7 sweep remain incomplete. The committed work above is real and validated, but the final line is intentionally not `STATUS: DONE` yet.


## Notes for the integrator

- Lane in progress; do not fast-forward as a finished lane. The next thread should continue from this branch tip and first finish P2–P7 as enumerated above.

