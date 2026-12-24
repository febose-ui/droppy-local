# Mac Validation Pending Checklist

Everything below was implemented on branch `antigravity/droppy-revolution-continuation` from `d8547ea76406f39ddabfbae6f9d40e030bdcab14` on a remote Linux VM (no Swift compiler, macOS SDK, AppKit runtime, or Mac dirty worktree). Execute these steps only when the owner confirms the laptop is free, keeping runs isolated and offscreen.

## 0. Reconcile with the Mac's uncommitted worktree state

1. Inspect the 17 modified tracked files and 6 untracked files in `/Users/ops/.t3/worktrees/droppy/relay10-droppy-revoluti-4467034e9adf377c` **before** applying the continuation patch.
2. Highest-risk overlap files:
   - `Tests/DroppyAppTests/LifecycleProbeTests.swift` (and untracked `UIPolishRegressionTests.swift`)
   - `Sources/DroppyApp/Views/Transform/DropRecipeStatusCards.swift`, `DropRecipeWorkflowUI.swift`, `DropRecipeReceiptView.swift`, `DropRecipeSession.swift`
   - `Sources/DroppyApp/Resources/Localizable.xcstrings`
3. Inspect all five local `docs/measurements/*r6-gh-20261214-040907.json` files (absent from GitHub) and confirm why the island/page/Basket JSON had an empty `repetitions` array.
4. Check `git apply --check /path/to/droppy-relay10-continuation.patch` before applying.

## 1. Focused regression tests (single worker — shared preferences domain)

```sh
swift test --jobs 1 --no-parallel --filter 'LifecycleProbeTests|SettingsWindowLifecycleTests|PerfRuntimeEnergyProbeTests|DropRecipeRecordCardTests|AgentHubTests|LocalizationTests|CalendarServiceTests|CLIProxyServiceTests|ClipboardSyncLifecycleTests|CaptureStudioTests|LauncherTests|DropletsParityATests|IntegrationsTests|FilePreviewLifecycleTests|ClipboardParityTests|CalculatorDropletUsabilityTests|DropletsParityBTests|FileTransformTests|MediaParityTests'
```

Verify specifically:
- `TransformWindowController`: `testTransformControllersReleaseAfterClose`, `testTransformControllerReopenAfterCloseRebuildsPanelAndReleases`, `testTransformControllerIgnoresStaleWindowWillCloseNotification`.
- `SettingsWindowController`: `testCloseAndReopenReusesWindowHostingTreeAndModel`, `testCloseClearsTransientSheetAndToastWhilePreservingNavigationAndFilters`, `testProgrammaticCloseClearsTransientStateAndCancelsStaleToast`, `testStaleWindowWillCloseNotificationDoesNotClearActiveTransientUI`.
- `DropRecipesWindowController`: `testDropRecipesPreparedPanelIgnoresStaleCloseAndReleases` (offscreen `prepare()`, stale `windowWillClose`, repeated `prepare()`, and `close()` teardown).
- `RuntimeEnergyProbe`: `testTransformFixtureIsSeparateFromActionFileAndCreatedOnce` (plus existing allowlist tests).
- `DropRecipeRecordCardTests`: `testCardsRenderInEveryStateSizeAndLanguage` (optionally with `DROPPY_RECORD_CARD_SHOT_DIR=/tmp/droppy-record-cards` for visual review), `testOpeningADraftReportsTheFileCheckUntilThePreviewAppears`, `testUncheckedDraftCardNeverClaimsReadyToSaveAndReceiptAvoidsDefaultActionCopy`.
- `AgentHubTests`: case-insensitive `AlwaysAllowRule` rejection, expanded `neverAlways`, `SecretRedactor` tokens/headers, `isCommit` dry-run/help/echo rejections, `testDecisionsAreClearedWhenCheckpointerReturnsNil`, and live Unix-socket `bin/agent-hook` round-trip.
- `CLIProxyServiceTests` / `ClipboardSyncLifecycleTests`: `testNormalizedBaseURLUsesHTTPSForRemoteHostsAndGuardsNonFiniteWindows`, `retryAfterLabel` on `.nan`/`.infinity`/`1e20`, IMF-fixdate/RFC 850/asctime (double-space) `parseRetryAfter` checks, and `testReadOthersSkipsSymlinksOversizedFilesAndSurvivesExtremeDates`.
- `CaptureStudioTests`: `testNonFiniteGeometryClockAndTrimInputsFailSafely`, `testScreenRecorderIgnoresReentrantStartWhileRequesting`, and `testCaptureWindowControllersIgnoreStaleCloseAndClearContentOnClose` (offscreen `prepare()` seam).
- `LauncherTests`: rescued `testActivationFailureStaysOpenAndSaysWhatHappened` (previously inside `private extension Duration`, never run by XCTest), `testEvaluatorGuardsDeepNestingUnaryErrorsAndNonFiniteInputs`, plus confirm `LauncherView` displays `actionFailure` and sets `.isSelected` on the active row.
- `DropletsParityATests`: `testWeatherParsesOpenMeteoAndRejectsGarbage` including fractional-seconds ISO8601 timestamp via cached formatters, `testWindowSnapRejectsInvalidFramesAndNonFiniteGap`, and `testTranslateInvalidPairReportsErrorWithoutOutput`.
- `IntegrationsTests`: valueless query-key `.missingValue`, non-local `file://` host rejection, boolean `seconds` rejection (`CFBooleanGetTypeID`), `IntegrationTimerStore` cap (`maximumTimers == 8`), `testNonFiniteApprovalTimeoutDoesNotTrap`, and `testStdioTransportDropsOversizedLineThroughNewline`. Also verify `MCPLoopbackListener` `SO_RCVTIMEO`/`SO_SNDTIMEO` doesn't interrupt valid 30s approval waits and `Esc` denies `MCPApprovalView` without auto-approving on Return.
- `FilePreviewLifecycleTests`: `PreviewWindowStateMachine.reset()` after `.closed`, `testFilePreviewWindowIgnoresStaleWindowWillCloseNotification`, and reopening preview still allows entering fullscreen.
- `ClipboardParityTests`: `testLostKeyKeepsCiphertextAndShowsUnavailable` now asserts ciphertext byte-identity after `addItem(...)` while `historyUnavailable == true` (preventing wrong-key overwrite), plus `testBooleanSizeCapPreferenceFallsBackToDefault`.
- `CalculatorDropletUsabilityTests`: chained exponentiation (`2^2^...`, 160 terms) returns `.failure(.unexpectedToken)` instead of overflowing the stack.
- `DropletsParityBTests`: `CleanerDroplet.removeFolder(at:)` returns `false` on missing directory and `true` only when removal succeeds; `testBatteryParsingRejectsBooleansAndHandlesHugeCapacities`; `testTeleprompterReadScriptFileRejectsSymlinksAndOversizedFiles`; also verify `ObsidianDroplet` releases prior security-scoped URL on reconnect/restore and clears `messageIsSuccess` on `chooseVault` error.
- `FileTransformTests`: `testEmptyTransformInputsAndNonFiniteGifSizeAreGuarded` and `testArchiveRunHonorsPreCancelledTask` (also confirm live `ArchiveService.run` cancellation terminates launched subprocess cleanly and `ExportProgress` calls `cancelExport()`).
- `MediaParityTests`: `testSpotifyArtworkURLAllowlistRejectsNonHTTP`, `testLyricsCacheLoadRejectsSymlinksTraversalAndOversizedFiles`, and `testClearTrackToNilClearsStaleQueue`.
- `VoiceTranscribeDroplet` / `CameraMirrorDroplet` / `TextCaptureDroplet` / `WindowSnapDroplet` (live Mac checks when permitted): confirm no-mic `AVAudioEngine` does not trap, failed `start()` removes the installed tap, toggling Camera Mirror off and back on re-adds the input cleanly, rapid OCR drops cancel superseded work, and `WindowSnapDropletService` rejects non-`AXUIElement` values and missing screens.
- `LocalizationTests`: catalog schema, `pt-PT` `"Utilizador: %@"`, `"Playback position"`, zero missing keys, zero hardcoded literals.
- `NowPlayingLockView` / `TrayFileTile` / `DroppyRulerSlider` / `NoteEditorCard` (R10): confirm VoiceOver exposes `"Playback position"` with adjustable ±5% seek, active lyric line reports `.isSelected`, Reduce Transparency suppresses blurred artwork, Reduce Motion scrolls without animation, Basket remove button speaks `"Remove from Basket"`, `DroppyRulerSlider` avoids `NaN` on zero width / zero span / non-positive step, and checklist rows expose `"Remove checklist item"` without requiring hover.
- `SettingsClipboardPane.importHistory` (R11): confirm large export reads off the main actor via `OffMainValueLoader` and preserves the exact toast messages.

## 2. Full gates and strict concurrency

```sh
scripts/check-scripts.sh
scripts/gate.sh --quick
scripts/gate.sh
swift test -c release --jobs 1 --no-parallel
scripts/gate.sh --matrix   # only when permitted / required for final UI acceptance
git diff --check
```

Confirm:
- `scripts/check-scripts.sh` reports `check-scripts: PASS` including `idle-sample.c`, `probe-open-latency-post.c`, `probe-hangs-helper.swift`, `probe-runtime-cycles.py --self-test`, `test-probe-runtime-cycles.py`, and `test-agent-hook.py`.
- Zero new strict-concurrency diagnostics (`strict unique=0` preserved — specifically verify `OSAllocatedUnfairLock<[DateFormatter]>` in `CLIProxyClient.swift` and `OSAllocatedUnfairLock<ISO8601DateFormatter>` in `WeatherService.swift` match existing `TimetableSource`/`NoteDates`/`NotesDatabase` locks).
- `Task.detached`, `@unchecked Sendable`, and `try!` ratchets did not increase.
- Release app bundle builds and `codesign --verify --deep --strict "build/Droppy Local.app"` passes.

## 3. R6.4 independent release window-cycle measurements

Build release first (`swift build -c release`), then run each surface in its **own** process with matching `100` warmup, `100` measured, and `5 s` settle (no shared process accumulation):

```sh
for surface in settings intro whatsnew lock transform floating launcher command all; do
  python3 -I scripts/probe-runtime-cycles.py \
    --config release --cycles 0 --basket-warmup 0 \
    --window-warmup 100 --window-cycles 100 --window-settle 5 \
    --window-surfaces "$surface" --repetitions 3 \
    --out "docs/measurements/runtime-window-${surface}-r6-continuation.json"
done

python3 -I scripts/probe-runtime-cycles.py \
  --config release --cycles 100 --warmup 5 --basket-warmup 100 \
  --window-surfaces none --window-cycles 0 --window-warmup 0 \
  --window-settle 5 --repetitions 3 \
  --out docs/measurements/runtime-island-pages-basket-r6-continuation.json
```

Record for every run:
- `probe_config`, git SHA, build config, load average start/end, `action_audit.complete == true`, `incomplete_phases == []`.
- Per-surface medians and min–max spreads for `footprint_mib` delta, `resident_mib` delta, `threads` delta, and `file_descriptors` delta.
- Compare `floating`, `launcher`, and `command` specifically against the earlier combined `+7.781 MiB` resident sample; do not add isolated deltas together or claim a leak without allocation/retained-graph evidence (`leaks` / `vmmap` / Allocations).

## 4. Visual & accessibility checks (offscreen / isolated)

- Render `DropRecipeRecordCardTests` captures in `en` and `pt-PT`, widths `360` and `640`, dark and light.
- Verify `NowPlayingLockWindow` under VoiceOver, Reduce Motion, and Reduce Transparency.
- Verify `LauncherView` error card presentation when `actionFailure` is set and `.isSelected` readout on result rows.
- Verify `CaptureStudioView` pre-selects the first display when opened with an already-populated catalog, and `NoteEditorCard` exposes `"Remove checklist item"` via VoiceOver without hover.
- Confirm R3 `HostedAXPrecondition` reports `result=ready` (unlocked session + AX trust) before trusting AX audit results; report locked runs as `UNVERIFIED`.
- Verify `SettingsClipboardPane.importHistory` on a large synthetic export (off-main read via `OffMainValueLoader`).

## 5. Integration readiness

- Keep PR #90 as a draft until the owner approves integration.
- Remember `origin/main` (`cf59bc3b2`) and `origin/relay10/droppy-revolution-dec13-r5-gh` (`d8547ea76`) are diverged; recalculate `git rev-list --left-right --count` before proposing merge/rebase.
