# R1 suite-speed review

Reference before/after inputs:

- Baseline green flake-hunt run: `/tmp/relay10-droppy-r1/run2.log`, 1,507 tests / 11 skips / 0 failures in 287.071 s XCTest time at load start 32.70, end 12.14.
- First post-speed gate: `build/gate-logs/20261213-111851.82207/test-full.log`, 1,507 / 11 / 0 in 244.308 s at load start 45.15, end 36.57.
- Focused second-pass validation: `/tmp/relay10-droppy-r1/suite-speed-focused2.log`, `/tmp/relay10-droppy-r1/settings-debug-smoke.log`, `/tmp/relay10-droppy-r1/ax-speed-focused.log`.
- Assertion count after the fixed lexical counter: 8,408 sites, unchanged by the harness-speed work.

The table is the slowest-20 review required by R1. Times are from the first post-speed gate unless marked focused; they are evidence of cost, not budgets.

| Test | Post-speed evidence | Verdict and action |
|---|---:|---|
| `Relay5AccessibilityAndKeyboardTests.testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops` | 17.685 s → 1.241 s focused | **Shrunk harness cost.** Removed a fixed 50 ms-per-surface delay; layout/key-loop recalculation is synchronous, with one settling retry only after a real failure. Every surface and assertion remains. |
| `Relay5AccessibilityAndKeyboardTests.testSettingsPanesExposeAccessibilityLabels` | 14.643 s → 15.304 s focused under matrix-render load | **Justified for R1, root-caused in R3.** The remaining cost is HIServices AX tree materialisation over every Settings pane, not the harness sleep. Poll granularity now 25 ms with the same 10 s ceiling. |
| `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels` | 14.362 s → 15.517 s focused under matrix-render load | **Justified for R1, root-caused in R3.** Same AX-server cost across 30 populated surfaces; the populated fixture is semantically distinct from the empty-state audit and is not deleted. |
| `TransformAwkwardInputTests.testZipTwoGBSparseFileRoundTripsWithoutTouchingTheOriginal` | 11.339 s | **Justified.** This is the real system `zip` compressing two billion logical zero bytes; shrinking it would delete the large-sparse-file proof. It is a production performance data point, not harness waste. |
| `TransformAwkwardInputTests.testArchiveRoundTripAcceptsZeroByteUnicodeEmojiLongReadOnlyAnd500Files` | 9.967 s | **Justified.** Real zip/tar creation and extraction of 500 hostile names is the behavior under test; parallelising or hard-linking members would no longer exercise the shipped tools honestly. |
| `AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl` | 9.702 s → 6.946 s focused | **Shrunk harness cost.** Same six-second per-surface AX ceiling, but 25 ms polling granularity instead of a fixed 100 ms minimum per poll. |
| `ClipboardScaleBenchmarkTests.testSearchOverTwelveHundredClipsStaysInsideFrameBudget` | 7.072 s → 0.257 s focused | **Shrunk fixture cost.** Search measurement now seeds `service.items` directly; exact candidate count/match assertions remain. Capture-path writes are covered elsewhere. |
| `SettingsRedrawTests.testSettingsPaneSwitchLatency` | 6.249 s → 1.783 s debug focused | **Split by configuration.** Debug performs a cheap smoke pass because its timing assertions are compiled out; release retains every pane plus first/steady-state assertions. |
| `DropRecipeFileTrayScaleTests.testFileTrayFiveHundredPlanningSaveRecentBasketAndCancellationMetrics` | 5.548 s | **Justified.** It intentionally exercises planning, persistence, recent state, Basket integration and cancellation at 500 files in one end-to-end scale proof. |
| `BasketFeatureTests.testPhysicalBasketRecipeRoundTrip501ResumeAndExportBack` | 5.183 s | **Justified.** The physical 501-file round trip is a data-loss/recovery boundary; reducing the count would weaken the retention/resume proof. |
| `ShelfIntakeVisualPassTests.testSyntheticLegacyAndEvidenceRowsRenderAcrossWidthsAndAppearances` | 4.623 s | **Justified.** Offscreen visual evidence across widths/appearances is inherently render-bound and is part of the required design evidence. |
| `ResponsivenessTests.testWatchdogLogsAStall` | 4.202 s → 0.030 s focused | **Shrunk and flake-fixed.** The first speed pass accidentally made success depend on where a shortened sleep landed relative to the one-second timer; a post-matrix gate exposed it. The watchdog now has an internal event probe/manual ping seam, so the test places exactly one ping inside the deliberate main-thread block and hammers 20/20 green. |
| `SettingsDynamicTypeGeometryTests.testSettingsPanesDoNotOverlapOrHorizontallyClipAtAccessibilityFive` | 4.194 s → 3.544 s focused | **Shrunk harness cost.** Same AX-materialisation budget with 25 ms polling; geometry coverage of every pane remains. |
| `PropertyAndInvariantTests.testClipboardOrderedPruneAndSizeCapMatchNaiveOracle` | 3.939 s | **Justified.** The naive oracle comparison is the correctness proof; its CPU/op-count guard is the performance guard. |
| `DropRecipeSavedSelectorTests.testSavedSelectorOffscreenMatrixAndLayoutMeasurements` | 3.779 s | **Justified.** This is intentional offscreen visual/layout matrix evidence. |
| `DropRecipeInterruptedTests.testRealTwoProcessSavedDraftKeepsTheLastOf501UntilApproval` | 3.483 s | **Justified.** It intentionally crosses a real two-process interruption boundary with 501 rows. |
| `DropRecipeSavedSelectorTests.testRenameFlowValidationEnterToSaveCancelAndCallbacks` | 3.151 s | **Justified.** Real keyboard/editing paths are being exercised; no fixed sleep dominates the measurement. |
| `DropRecipeWorkflowVisualPassTests.testSyntheticSetupAndMixedResultsSurfacesRenderForVisualPass` | 2.888 s | **Justified visual evidence.** |
| `DropRecipeVisualPassTests.testSyntheticRecentAndReceiptSurfacesRenderForVisualPass` | 2.821 s | **Justified visual evidence.** |
| `DropRecipeFileTrayScaleTests.testFileTrayRowInitialRenderMetricsAcrossSizes` | 2.820 s | **Justified.** Initial render across sizes is itself the measured product behavior. |

## Speed conclusion so far

Using the green baseline run (287.071 s) would understate the host contention in the original three-run flake hunt; its median full-suite time was 381.513 s. The first post-speed gate was already 244.308 s, and the subsequent measured reductions remove at least another 24 s from the normal suite-critical path (key-view loop alone accounts for about 16.4 s). The final R1 verdict must still come from three consecutive post-change full runs with their loads recorded; this document is the per-test verdict table, not the final wall-time proof.

## Final R1 consecutive-run proof (2026-12-13)

Post-fix full-suite runs were consecutive and green: the full gate ran 1,517 tests / 11 skips / 0 failures in 156.768 s (load 6.87 → 3.93), followed by 150.125 s and 177.138 s runs, both 1,517 / 11 / 0. Median 156.768 s versus the original flake-hunt median 381.513 s (59% lower) or the original green baseline 287.071 s (45% lower). Assertion sites are 8,410, up from 8,408 rather than reduced. Logs: `/tmp/relay10-r1-final-gate2.log`, `/tmp/relay10-r1-suite-run2.log`, `/tmp/relay10-r1-suite-run3.log`.
