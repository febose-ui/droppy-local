# Remote Continuation — Droppy Local (from PR #90 `d8547ea76`)

- **Branch:** `antigravity/droppy-revolution-continuation`
- **Base revision:** `d8547ea76406f39ddabfbae6f9d40e030bdcab14` (`origin/relay10/droppy-revolution-dec13-r5-gh`)
- **Upstream `main` observed:** `cf59bc3b2aaea3992a475092544912c19542b8cb` (1 behind, 490 ahead at base)
- **Worktree:** `/home/antigravity/droppy-relay10-worktree` (separate from `/home/antigravity/febose-ui/droppy-local` on `main`, whose uncommitted edits were left untouched)
- **Remote host:** Ubuntu 24.04 Linux VM (`4 vCPU`, `15 GiB RAM`, no `swift`, `swiftc`, `xcodebuild`, or macOS SDK)
- **GitHub / PR #90 status:** PR #90 untouched; draft PR #91 previously pushed at `5356ffb`; Round 5 commits below remain local until push is authorized.

## Status taxonomy

- `IMPLEMENTED AND VERIFIED` — implemented and executed cleanly on this Linux VM.
- `IMPLEMENTED — MAC VALIDATION PENDING` — implemented and statically checked on Linux; native Swift compilation, XCTest execution, rendering, or runtime probes require macOS.
- `INVESTIGATED — EVIDENCE INSUFFICIENT` — source traced; root cause cannot be proven without macOS runtime evidence or missing local artifacts.
- `BLOCKED — EXTERNAL DEPENDENCY` — requires macOS SDK/Xcode, unlocked console, or the Mac's uncommitted local worktree.

## Commit log

| Commit | Scope | Status |
| --- | --- | --- |
| `cdeed1e` | R6.4 Transform and Settings close/reopen lifecycles | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `5f854ab` | R6.4 Runtime cycle probe hardening + immutable Transform fixture | Python/probe: `IMPLEMENTED AND VERIFIED`; Swift fixture/probe wiring: `IMPLEMENTED — MAC VALIDATION PENDING` |
| `d5d3e40` | Port `cf59bc3b2` Drop Recipes record cards into split architecture | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `28be1e8` | R7 Agent hook, approval rules, IPC writes, hub bounds, and secret redactor | `bin/agent-hook` + `scripts/test-agent-hook.py`: `IMPLEMENTED AND VERIFIED`; Swift agent fixes: `IMPLEMENTED — MAC VALIDATION PENDING` |
| `c73faaf` | R8–R12 Lock-player accessibility, pt-PT wording, dead calendar caches, script checks | Python/JSON/scripts: `IMPLEMENTED AND VERIFIED`; Swift fixes: `IMPLEMENTED — MAC VALIDATION PENDING` |
| `969ac3f` | R13 Initial remote continuation log and macOS validation checklist | `IMPLEMENTED AND VERIFIED` |
| `df81482` | R7 `ClipboardSync`, `CLIProxy`, and `LyricsService` input/URL/size/overflow hardening | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `cff8db6` | R10 `TrayFileTile` remove accessibilityLabel + `DroppyRulerSlider` NaN/step safety | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `0f9cf26` | R11 Move `SettingsClipboardPane.importHistory` read/parse off main actor | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `efd6f7c` | R13 Update continuation docs for Round 2 fixes | `IMPLEMENTED AND VERIFIED` |
| `2416831` | R7 Harden `Capture/` lifecycles, re-entry, cancellation, and geometry guards | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `d6011ef` | R7/R8/R10 Surface `LauncherView` `actionFailure`, fix `stop()`/`open()` races and parser bounds, rescue dead test | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `3763a18` | R10/R11 Cache HTTP/ISO8601 date formatters, pin POSIX backup locale, add non-hover checklist remove action | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `0a2e0a2` | R13 Update continuation docs for Round 3 fixes | `IMPLEMENTED AND VERIFIED` |
| `363ad8d` | R7/R10 Harden MCP framing, timeouts, boolean validation, timer bounds, Esc deny, and URL routing | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `baa4b63` | R7 Reset `FilePreviewWindow` fullscreen state on reopen, guard stale close, close `NotchCover` windows | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `5356ffb` | R13 Update continuation docs for Round 4 fixes | `IMPLEMENTED AND VERIFIED` |
| `9c450d1` | R7 Prevent encrypted clipboard overwrite, reject boolean `sizeCapMB`, clamp convert quality, check cancellation | `IMPLEMENTED — MAC VALIDATION PENDING` |
| `ab4f166` | R7/R8 Guard `CalculatorDroplet` exponent depth, fix `CleanerDroplet` removal reporting, release `ObsidianDroplet` bookmark URL | `IMPLEMENTED — MAC VALIDATION PENDING` |

---

## Detailed change records

### 1. R6.4 — Transform window lifecycle (`cdeed1e`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:** In `d8547ea76`, `TransformWindowController.close()` called `panel?.performClose(nil)` instead of closing directly (unlike `IntroWindowController` and `WhatsNewWindowController`), which can no-op/beep on never-ordered or unkeyed panels. `windowWillClose(_:)` also lacked an object-identity guard (`notification.object as? NSPanel === panel`) and did not clear `panel?.delegate`. `Tests/DroppyAppTests/LifecycleProbeTests.swift` allocated `TransformWindowController()` and called `close()` without ever calling `prepare(_:)`, leaving the real `NSPanel`/`NSHostingController`/`TransformSheet`/`TransformRun` graph untested.
- **Implementation:** `close()` now calls `panel?.orderOut(nil)` then `panel?.close()`. `windowWillClose(_:)` guards on `notification.object as? NSPanel === panel`, clears `self.panel = nil` first, then clears `delegate` and `contentViewController`. Intentional in-flight `TransformRun` tasks (`[weak self]`) remain untouched.
- **Files changed:** `Sources/DroppyApp/Views/Transform/TransformWindowController.swift`, `Tests/DroppyAppTests/LifecycleProbeTests.swift`.
- **Regression coverage:** Updated `testTransformControllersReleaseAfterClose` to prepare a real panel with a disposable temp file, order offscreen, close, and assert `contentViewController == nil` and `delegate == nil`. Added `testTransformControllerReopenAfterCloseRebuildsPanelAndReleases` and `testTransformControllerIgnoresStaleWindowWillCloseNotification`.
- **Verification performed:** Static source tracing, delimiter/balance checks, and Swift ratchet verification on Linux.
- **Remaining uncertainty:** Does not prove absence of SwiftUI/AppKit `MALLOC_SMALL` retention during 100+ release cycles.
- **Potential overlap with the Mac worktree:** HIGH — the Mac worktree reportedly has uncommitted changes to `Tests/DroppyAppTests/LifecycleProbeTests.swift` (and untracked `UIPolishRegressionTests.swift`). Reconcile hunks carefully instead of overwriting.

### 2. R6.4 — Settings window reuse & transient UI reset (`cdeed1e`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:** Commit `8a8ea21` deliberately keeps one reusable `SettingsWindow` and `NSHostingController`, preserving `route`, `search`, and store filters. However, `SettingsWindowController.close()` left `model.shortcutSheet`, `model.toast`, and `model.toastTask` active, so reopening could flash a stale toast or re-present a prior Shortcuts modal sheet on another route.
- **Implementation:** Added `SettingsModel.dismissTransientUI()` (cancels and clears `toastTask`, clears `toast` and `shortcutSheet`, leaves `route`/`search`/`storeQuery`/`storeSort`/`storeFilter` intact). Conformed `SettingsWindowController` to `NSWindowDelegate` (matching `IntroWindowController`, `WhatsNewWindowController`, and `TransformWindowController`), calling `dismissTransientUI()` on `close()` and guarded `windowWillClose(_:)`.
- **Files changed:** `Sources/DroppyApp/Views/Settings/SettingsModel.swift`, `Sources/DroppyApp/Windows/SettingsWindow.swift`, `Tests/DroppyAppTests/SettingsWindowLifecycleTests.swift`.
- **Regression coverage:** Added `testCloseClearsTransientSheetAndToastWhilePreservingNavigationAndFilters`, `testProgrammaticCloseClearsTransientStateAndCancelsStaleToast`, and `testStaleWindowWillCloseNotificationDoesNotClearActiveTransientUI`.
- **Verification performed:** Static source tracing, `NSWindowDelegate` concurrency-pattern parity check with existing `@MainActor` controllers, delimiter checks.
- **Remaining uncertainty:** Must be compiled with `-strict-concurrency=complete` and run under `SettingsWindowLifecycleTests` on macOS (also confirming no unintended interaction with `SettingsWindow.close()` in xctest).
- **Potential overlap with the Mac worktree:** Low–moderate (check if `SettingsWindow.swift` or `SettingsModel.swift` were touched in the 17 modified files).

### 3. R6.4 — Runtime cycle probe reliability & immutable Transform fixture (`5f854ab`)
- **Problem and evidence:**
  - Revalidation correction: `scripts/probe-runtime-energy.py`'s `rt.send_action` already waits on `runtime-perf-action` count increment; however, `scripts/probe-runtime-cycles.py` did **not** audit expected vs observed action counts across phases, did not fail on dropped/incomplete cycles, omitted run parameters (`window_surfaces`, delays, settle, warmup) from its JSON artifact, ran `page:files` seed and Basket settle sleeps even when `--cycles 0 --basket-warmup 0` (explaining `basket_wall_s: 5.01` and `page_switch_footprint_delta_mib: 1.562` in `docs/measurements/runtime-windows-second100-r6-20261213-214350.json`), and left `open(src, 'w')` unclosed in `compile_metric()`.
  - `AppDelegate+ProbeShortcuts.swift` passed `[RuntimeEnergyProbe.actionURL(root: review.root)]` to `TransformWindowController.shared.prepare(...)` — the mutable command file overwritten on every probe notification.
- **Implementation:**
  - Swift (`IMPLEMENTED — MAC VALIDATION PENDING`): Added `RuntimeEnergyProbe.transformFixtureFileName`, `transformFixtureURL(root:)`, and `ensureTransformFixture(root:)`; wired `case .openTransform:` to use it.
  - Python (`IMPLEMENTED AND VERIFIED`): Rewrote `scripts/probe-runtime-cycles.py` with explicit UTF-8 `with open`, `none` mode in `selected_window_pairs`, full `probe_config` metadata in JSON, empty-phase skipping, `action_audit` + `incomplete_phases` enforcement (`--allow-incomplete` opt-out), injectable `run_single_repetition(...)`, and `--self-test`. Added `scripts/test-probe-runtime-cycles.py` covering all 8 window surfaces (`settings`, `intro`, `whatsnew`, `lock`, `transform`, `floating`, `launcher`, `command`) independently, `all`, `none`, invalid selections, dropped-action detection, config JSON completeness, and empty-phase skipping.
- **Files changed:** `Sources/DroppyApp/Windows/RuntimeEnergyProbe.swift`, `Sources/DroppyApp/AppDelegate+ProbeShortcuts.swift`, `Tests/DroppyAppTests/PerfRuntimeEnergyProbeTests.swift`, `scripts/probe-runtime-cycles.py`, `scripts/test-probe-runtime-cycles.py`.
- **Verification performed:** `python3 -B scripts/probe-runtime-cycles.py --self-test` PASS; `python3 -B scripts/test-probe-runtime-cycles.py -v` **5/5 OK**; `py_compile` OK. Swift test `testTransformFixtureIsSeparateFromActionFileAndCreatedOnce` pending macOS.
- **Remaining uncertainty:** Window memory question remains **`INVESTIGATED — EVIDENCE INSUFFICIENT`**: the five `docs/measurements/*r6-gh-20261214-040907.json` files are absent here, and `floating`, `launcher`, and `command` have not yet been isolated in release probes on macOS.
- **Potential overlap with the Mac worktree:** Low (check `AppDelegate+ProbeShortcuts.swift` and `PerfRuntimeEnergyProbeTests.swift`).

### 4. Port `cf59bc3b2` — Split Drop Recipes record cards (`d5d3e40`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:** `main` (`cf59bc3b2`) improved saved-draft/interrupted-part cards, adaptive drop zone, notice dismissal target, and receipt clipboard safety, while Relay 10 split the monolithic `DropRecipesView.swift` into modular files with `DroppyUI` tokens.
- **Implementation:** Mapped behavior 1-to-1 without restoring the monolith or raw `.system(size:)` fonts (also caught and used existing `DroppyUI.rSmall` rather than nonexistent `rChip`):
  - `DropRecipeSession.swift`: added `recordCheckLabel: String?`.
  - `DropRecipeStatusCards.swift`: added `DropRecipeRecordHeader` and `DropRecipeFolderRow` with `DroppyUI` tokens; readable saved drafts show no status pill (never `"Ready to save"`); unreadable drafts show amber `"Needs review"`; card header shows a spinner while checking files (`checkLabel != nil`, suppressed on saved-draft card when `hasUnresolvedTransfer` is true); consistent `.bordered`/`.controlSize(.small)` action bars and divider-separated layout.
  - `DropRecipeWorkflowUI.swift`: 20×20 dismiss hit target via `.padding(-3)` in `DropRecipeNoticeBanner`; refined targeted stroke/icon/fill, `.allowsHitTesting(false)` on inner `VStack`, `.contentShape`, `.accessibilityHint`, and unified `.bordered` `"Choose screenshots…"` button in `DropRecipeDropZone`.
  - `DropRecipeReceiptView.swift`: removed `.keyboardShortcut(.defaultAction)` from `"Copy receipt"` so Return does not silently overwrite the clipboard.
  - `Tests/DroppyAppTests/DropRecipeRecordCardTests.swift`: added and adapted to the split views, plus source-level assertions against `"Ready to save"` and receipt `.defaultAction`.
- **Verification performed:** Verified every `L10n` key exists in `Localizable.xcstrings` (`"Checking files and output names…"`, `"Needs review"`, `"Discard the saved draft?"`), verified `DroppyUI.rSmall`, `DropRecipe.init`, `FileIdentity.current(for:)`, `storage.draftURL`, `storage.transferURL`, and `saveDraft` signatures exist on the branch, and ran delimiter/ratchet checks.
- **Remaining uncertainty:** Offscreen renders (`DROPPY_RECORD_CARD_SHOT_DIR`) and `DropRecipeRecordCardTests` execution pending macOS.
- **Potential overlap with the Mac worktree:** Moderate — check whether any of the 17 modified files on the Mac touched `DropRecipe*.swift` or `DropRecipesSection.swift`.

### 5. R7 — Agent hook, approvals, IPC writes, hub bounds, and secret redactor (`28be1e8`)
- **Problem and evidence:**
  - `bin/agent-hook`: shell wrapper unwrapping silently dropped extra positional arguments (`["bash", "-c", 'eval "$1"', "_", "rm -rf /"]`); Unix socket path had no owner/type/mode check before connecting (`/tmp` squatting); reply reading had no byte limit or `with` context manager; `commit_hash` fired on failed tool calls and non-commit / `--dry-run` commands; `isinstance(True, int)` treated boolean exit codes as ints; `reply["message"]` / `steer["text"]` / `tool_input` lacked strict type guards.
  - `AlwaysAllowRules.swift`: `neverAlways` and `subcommandTools` checks were case-sensitive (on default case-insensitive APFS, `RM`, `SUDO`, `BASH`, `CURL`, `Python3`, `Git push` bypassed them) and missed high-risk binaries (`.`, `source`, `tar`, `zip`, `unzip`, `rg`, `fd`, `nc`, `ncat`, `netcat`, `socat`, `sftp`, `ftp`, `patch`, `install`, `truncate`, `sqlite3`, `tmux`, `screen`, `script`, `expect`, `crontab`, `at`, `codesign`, `xattr`, `plutil`, `ditto`, `hdiutil`, `installer`, `pkgutil`, `chsh`, `dscl`, `scutil`, `networksetup`, `pmset`, `pbcopy`, `git-upload-pack`, `git-receive-pack`).
  - `AgentIPCServer.swift`: `reply()` retried `EAGAIN` infinitely with `usleep(1000)` on the serial IPC queue; `readAvailable()` did not check `newline` distance against `AgentWire.maxLineBytes` before forwarding.
  - `AgentHub+Approvals.swift`: `checkpointArrived(nil, ...)` returned before popping `decisions[request.requestId]`, leaking an entry for every approval outside a git repo when `checkpointer` is active.
  - `AgentHub.swift`: stale session eviction in `touch(...)` dropped `sessions` and `receipts` but left `queuedSteers[id]` and `dirty` entries behind.
  - `AgentHub+Telemetry.swift`: `isCommit(_:)` matched `git commit --dry-run`, `git commit --help`, `git commit -h`, and quoted `echo 'git commit'`.
  - `SecretRedactor.swift`: missed hyphenated headers/keys (`X-API-Key`, `api-key`, `access-token`), `Authorization: Basic`, JWTs (`eyJ...`), and `npm_`/`glpat-`/`hf_` tokens.
- **Implementation:** Fixed all seven items and added `scripts/test-agent-hook.py` plus Swift tests in `Tests/DroppyAppTests/AgentHubTests.swift`.
- **Verification performed:**
  - `bin/agent-hook` + `scripts/test-agent-hook.py`: `IMPLEMENTED AND VERIFIED` — **11/11 OK** in 2.04s on Linux.
  - `SecretRedactor` regexes: cross-checked 11 cases in Python `re`.
  - Swift changes & `AgentHubTests.swift`: `IMPLEMENTED — MAC VALIDATION PENDING`.
- **Remaining uncertainty:** ICU `NSRegularExpression` edge behavior, socket `EAGAIN` under load, and `AgentHubTests` execution require macOS. Note: `bin/agent-hook` tests on Linux verify POSIX `lstat` mode/uid checks; re-run `AgentHubTests` on macOS to confirm `AgentIPCServer` (`0o600`) round-trips identically.
- **Potential overlap with the Mac worktree:** Low (check if `Agent*` files or `bin/agent-hook` are in the Mac's dirty set).

### 6. R8–R12 — Accessibility, pt-PT consistency, dead cache removal, and script hygiene (`c73faaf`)
- **Problem and evidence:**
  - **R10 (`NowPlayingLockWindow.swift`):** playback scrubber (`DragGesture(minimumDistance: 0)`) had no VoiceOver label/value/adjustable action; blurred artwork ignored `accessibilityReduceTransparency`; active lyric button lacked `.isSelected` trait; Reduce Motion still ran a `0.01s` `withAnimation` transaction.
  - **R8 (`Localizable.xcstrings`):** `'You: %@'` was translated as `'Você: %@'`, violating `docs/i18n-style.md` (which forbids `você` forms; neighboring replay entries use third-person formal `'Permitiu'`/`'Recusou'`).
  - **R12 (`CalendarService.swift`):** `DayEventsCacheKey`, `dayEventsCache`, `dayScheduleGroupsCache`, and `invalidateDayCaches()` were flagged in `docs/relay10/cache-inventory.md` as dead (never inserted into or read; only cleared twice).
  - **R12 (`scripts/i18n-merge-manifests.py`, `scripts/check-scripts.sh`):** bare `open()` calls without context manager/encoding; new Python checks (`scripts/probe-runtime-cycles.py --self-test`, `scripts/test-probe-runtime-cycles.py`, `scripts/test-agent-hook.py`) were not wired into `check-scripts.sh`.
- **Implementation:** Fixed all four items minimally (`"Playback position"` key already existed in `Localizable.xcstrings`; catalog edit is a single line `"Você: %@" -> "Utilizador: %@"` with zero re-sorting).
- **Verification performed:** `scripts/check-scripts.sh` platform-independent checks, catalog JSON/format/key scan, `git grep` confirming zero remaining references to removed `CalendarService` cache symbols. Swift compilation & AX/VoiceOver verification pending macOS (`IMPLEMENTED — MAC VALIDATION PENDING`).
- **Potential overlap with the Mac worktree:** Low–moderate (check `Localizable.xcstrings` and `CalendarService.swift`).

---

### 7. R7 — `ClipboardSync`, `CLIProxy`, and `LyricsService` safety hardening (`df81482`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `ClipboardSync.readOthers`: read any `.json` file in the sync folder with no symlink/regular-file check or byte cap, computed `identity(of:)` twice per clip, and passed `clip.date.timeIntervalSince1970 * 1000` straight to `Int(...)` (fatal trap on extreme/corrupt peer timestamps).
  - `CLIProxySettings.normalizedBaseURL`: defaulted bare non-loopback hosts (e.g. `proxy.example.com`) to plaintext `http://`, risking cleartext management-key transmission; `CLIProxyLimitWindow.remainingPercent`, `resetCountdown`, and `CLIProxyError.retryAfterLabel` converted unguarded `TimeInterval`/`Double` values to `Int(...)` (trap on `.infinity` or huge JSON values).
  - `LyricsService`: used `URLComponents(string: ...)!`, passed unguarded `duration` to `Int(duration.rounded())`, and accepted unbounded LRC/HTTP payloads.
- **Implementation:** Added `maxPeerFileBytes = 2 MiB`, resource-value symlink/regular-file/size guards, single-pass `identity(of:)`, and overflow-safe fallback in `ClipboardSync.swift`; defaulted bare loopback hosts (`127.0.0.1`, `localhost`, `::1`, `[::1]`) to `http://` and bare remote hosts to `https://` plus `.isFinite`/365-day caps in `CLIProxyService.swift`; added `duration.isFinite`/7-day caps, `512 KiB` LRC cap, `2 MiB` HTTP response cap, and safe `guard var components` in `LyricsService.swift`.
- **Files changed:** `Sources/DroppyApp/Services/ClipboardSync.swift`, `Sources/DroppyApp/Services/CLIProxyService.swift`, `Sources/DroppyApp/Services/LyricsService.swift`, `Tests/DroppyAppTests/CLIProxyServiceTests.swift`, `Tests/DroppyAppTests/ClipboardSyncLifecycleTests.swift`.
- **Regression coverage:** Added `testNormalizedBaseURLUsesHTTPSForRemoteHostsAndGuardsNonFiniteWindows`, `retryAfterLabel` non-finite/overflow assertions, and `testReadOthersSkipsSymlinksOversizedFilesAndSurvivesExtremeDates`.
- **Verification performed:** Static tracing, delimiter/string lexer, R2/R5 ratchets, and `git diff --check`.
- **Remaining uncertainty:** `swift test` execution on macOS required (especially confirming `URL.resourceValues` symlink handling on APFS and `CLIProxyClient` end-to-end tests).
- **Potential overlap with the Mac worktree:** Low.

### 8. R10 — `TrayFileTile` accessibility & `DroppyRulerSlider` NaN/step safety (`cff8db6`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:** The Basket remove button (`xmark.circle.fill`) in `TrayFileTile.swift` had `.help(L10n.s("Remove from Basket"))` without `.accessibilityLabel`. `DroppyRulerSlider.swift` divided by unguarded `geo.size.width`, `range.upperBound - range.lowerBound`, and `step`, and passed unguarded `value` to `Int(...)`.
- **Implementation:** Added `.accessibilityLabel(L10n.s("Remove from Basket"))` in `TrayFileTile.swift`; added `max(1, geo.size.width)`, `max(Double.leastNormalMagnitude, ...)`, `safeStep`, and finite `value` guards across layout, drag, readout, and `.accessibilityAdjustableAction` in `DroppyRulerSlider.swift`.
- **Files changed:** `Sources/DroppyApp/Views/Shelf/TrayFileTile.swift`, `Sources/DroppyApp/Views/DroppyRulerSlider.swift`.
- **Verification performed:** Static tracing, `L10n` key check (`"Remove from Basket"`, `"Volume"`, `"Value"`, `"Off"`, `"%lld percent"` all present in catalog), delimiter/string lexer.
- **Remaining uncertainty:** VoiceOver and offscreen rendering check pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### 9. R11 — Off-main clipboard history import (`0f9cf26`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:** `SettingsClipboardPane.importHistory()` read `Data(contentsOf: url)` and ran `ClipboardService.parseImport(data)` synchronously on `@MainActor` (duplicating `NSOpenPanel` setup), whereas `importMaccy()` and `importRaycast()` directly below already used `OffMainValueLoader`.
- **Implementation:** Reused `chooseImportFile` and moved the disk read and `nonisolated static func parseImport` onto `OffMainValueLoader<[String]?>`, preserving exact toast messages (and skipping `"No clips found"` when reading fails).
- **Files changed:** `Sources/DroppyApp/Views/Settings/SettingsClipboardPane.swift`.
- **Verification performed:** Verified `ClipboardService.parseImport` is `nonisolated`, `OffMainValueLoader` accepts `@Sendable () -> Value`, delimiter/string lexer, and zero new ratchets.
- **Remaining uncertainty:** Compilation and large-export UX check pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### 10. R7 — `Capture/` lifecycles, re-entry, cancellation, and geometry guards (`2416831`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `MarkupEditorWindowController` and `CaptureStudioWindowController` did not conform to `NSWindowDelegate`, did not clear `delegate`/`contentViewController`/`window` on close, and could overwrite a previous window (including retained Retina `NSImage`s in the markup editor).
  - `ScreenRecorder.start(preferredDisplayID:range:)` and `start(windowID:range:)` lacked an `isBusy` re-entry guard, `start(windowID:range:)` converted unguarded `window.frame` sizes to `Int`, `output.owner` was not cleared on failure/stop, and `liveURL` remained set after `stop()`/`reset()`.
  - `CaptureCoordinator` used `try? await Task.sleep(...)`, silently proceeding to capture after task cancellation.
  - `CaptureOverlayController.begin(mode:)` skipped `makeKeyAndOrderFront` when the pointer was outside every screen frame and did not clear `panel.contentView` in `teardown()`.
  - `CaptureGeometry.pixelRect`/`pixelSize`, `captureArea`/`captureWindow`, `CaptureTime.clock`, `MarkupGeometry.pixelationBlockSize`, `MarkupCanvasLayout.fitScale`, and `MarkupEditorView.canvasAspect` lacked `.isFinite`/overflow guards before `Int(...)` or layout division.
  - `CaptureStudioView` only populated `selectedDisplayID` in `onChange` (leaving it `nil` if the catalog was already loaded on appear) and did not trim whitespace or check `.isFinite` / `start >= 0` on trim inputs.
- **Implementation:** Fixed all items above; extracted internal offscreen `prepare(...)` helpers on both window controllers (matching `TransformWindowController.prepare`). Added `testNonFiniteGeometryClockAndTrimInputsFailSafely`, deterministic `testScreenRecorderIgnoresReentrantStartWhileRequesting`, and offscreen `testCaptureWindowControllersIgnoreStaleCloseAndClearContentOnClose` in `Tests/DroppyAppTests/CaptureStudioTests.swift`.
- **Files changed:** `Sources/DroppyApp/Services/Capture/CaptureCoordinator.swift`, `CaptureOverlayController.swift`, `CaptureService.swift`, `MarkupCanvas.swift`, `ScreenRecorder.swift`, `Sources/DroppyApp/Views/Capture/CaptureStudioView.swift`, `MarkupEditorView.swift`, `Tests/DroppyAppTests/CaptureStudioTests.swift`.
- **Verification performed:** Swift delimiter/string/interpolation lexer (18/18 OK), R2/R5 ratchets (0), `L10n` key check (0 missing), `git diff --check`.
- **Remaining uncertainty:** Compilation, AppKit `NSWindowDelegate` runtime checks, and invalid-trim user feedback UX (intentionally skipped new `L10n` strings to avoid `.xcstrings` conflicts) pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### 11. R7/R8/R10 — `LauncherView` `actionFailure`, `stop()`/`open()` races, parser bounds, and dead test rescue (`d6011ef`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `LauncherCenter.actionFailure` documented keeping Pulse open so activation errors are visible, yet `LauncherView.swift` never rendered it.
  - `LauncherCenter.stop()` cancelled `searchTask`/`fileSearch` without incrementing `searchGeneration`, `open()` did not cancel pending searches or clear `actionFailure`, and `runSearch` did not check `!Task.isCancelled` after awaits.
  - `LauncherEvaluator.ExpressionParser` had no recursion depth limit (deeply nested parens/unary minus risk stack overflow), swallowed `.divisionByZero` under unary minus (`-(1/0)`), and lacked `.isFinite` checks on numeric literals, unit conversions, `parseConversion`, and currency products.
  - `LauncherView.resultRow` lacked `.accessibilityAddTraits(selected ? .isSelected : [])`.
  - `testActivationFailureStaysOpenAndSaysWhatHappened()` sat inside `private extension Duration` (`Tests/DroppyAppTests/LauncherTests.swift:730`), so XCTest never discovered or ran it (confirmed via repo-wide misplaced-test scan as the only such method).
- **Implementation:** Fixed all items above, moved `testActivationFailureStaysOpenAndSaysWhatHappened()` into `@MainActor extension LauncherTests`, and added `testEvaluatorGuardsDeepNestingUnaryErrorsAndNonFiniteInputs()`.
- **Files changed:** `Sources/DroppyApp/Services/Launcher/LauncherCenter.swift`, `LauncherEvaluator.swift`, `Sources/DroppyApp/Views/Launcher/LauncherView.swift`, `Tests/DroppyAppTests/LauncherTests.swift`.
- **Verification performed:** Misplaced-test scan, Swift lexer, ratchets (0), `L10n` check (0 missing), `git diff --check`.
- **Remaining uncertainty:** Visual spacing of the `actionFailure` card and `LauncherTests` execution pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### 12. R10/R11 — Formatter caching, POSIX backup locale, and non-hover checklist remove action (`3763a18`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `CLIProxyClient.parseRetryAfter` allocated up to three `DateFormatter`s per HTTP-date parse (and did not normalize RFC 9110 double-space asctime dates).
  - `WeatherParser.parseTime` allocated and mutated an `ISO8601DateFormatter` on every call (up to 3 calls per `WeatherParser.parse`).
  - `NotesDatabase.backupDateFormatterLock` did not pin `en_US_POSIX` on its `"yyyyMMdd-HHmmss"` backup filename formatter.
  - `NoteEditorCard` hid the checklist item remove button from both pointer and accessibility until hovered.
- **Implementation:** Cached the 3 HTTP-date `DateFormatter`s under `OSAllocatedUnfairLock<[DateFormatter]>` with whitespace normalization in `CLIProxyClient.swift`; cached fractional and plain `ISO8601DateFormatter`s under two `OSAllocatedUnfairLock<ISO8601DateFormatter>` properties in `WeatherService.swift`; pinned `en_US_POSIX` in `NotesDatabase.swift`; added `.accessibilityAction(named: L10n.s("Remove checklist item"))` on checklist rows in `NoteEditorCard.swift`; expanded `CLIProxyServiceTests` (RFC 850 + double-space asctime) and `DropletsParityATests` (fractional ISO8601).
- **Files changed:** `Sources/DroppyApp/Services/CLIProxyClient.swift`, `Sources/DroppyApp/Services/Droplets/WeatherService.swift`, `Sources/DroppyApp/Services/Notes/NotesDatabase.swift`, `Sources/DroppyApp/Views/NoteEditorCard.swift`, `Tests/DroppyAppTests/CLIProxyServiceTests.swift`, `Tests/DroppyAppTests/DropletsParityATests.swift`.
- **Verification performed:** Weekday check (`2026-12-08` is Tuesday), `OSAllocatedUnfairLock<` repo-pattern check, Swift lexer, ratchets (0), `L10n` check (0 missing), `git diff --check`.
- **Remaining uncertainty:** `-strict-concurrency=complete` check on `OSAllocatedUnfairLock<[DateFormatter]>` / `OSAllocatedUnfairLock<ISO8601DateFormatter>` and VoiceOver verification pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### False positives verified and skipped in Round 3
- `Sources/DroppyApp/Services/TimetableSource.swift:293`: `key` is a constant `private let key = "cadence_curated_schedule_v11"` (no SQL injection).
- `Sources/DroppyApp/Services/TimetableSource.swift:26`, `NoteDates.swift:238`, `NotesDatabase.swift:212`: `DateFormatter` instances were already cached under `OSAllocatedUnfairLock`.
- `Sources/DroppyApp/Views/Capture/MarkupEditorView.swift:69-71`: `canvasSurface` already has `.accessibilityElement(children: .ignore)`, `.accessibilityLabel`, and `.accessibilityHint`.
- `Sources/DroppyApp/Views/Settings/SettingsUsagePane+RowsAndActions.swift:295` and `AgentHookInstaller.swift:244`: cold user-triggered paths (`exportStamp` once/twice per copy click; `AgentHookInstaller` already pins `en_US_POSIX`), left untouched to avoid churn.

### 13. R7/R10 — MCP framing, timeouts, boolean validation, timer bounds, Esc deny, and URL routing (`363ad8d`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `MCPStdioTransport.readLoop` wiped `line = Data()` mid-line when `line.count > MCPProtocol.maxRequestBytes`, allowing the remainder of an oversized line to be parsed as a separate request; `writeAll` force-unwrapped `buffer.baseAddress!` and did not retry on `EINTR`.
  - `MCPLoopbackListener.serve` left blocking client sockets with no `SO_RCVTIMEO`/`SO_SNDTIMEO`, allowing 8 stalled local clients to exhaust `maxClients = 8`.
  - `MCPServer.startStdio` overwrote `self.stdio` without stopping any prior transport.
  - `OneShotApproval.startTimeout` passed unguarded `TimeInterval` into `UInt64(...)` (traps on `.nan`/`.infinity`/overflow) and left the 30s sleep task running after early resolution.
  - `MCPArguments.seconds` accepted JSON booleans (`true`/`false`), which bridge to `NSNumber` (`1.0`/`0.0`) on Darwin.
  - `IntegrationTimerStore.start` pruned expired entries but never enforced `maximumTimers = 8` on live entries or guarded finite durations.
  - `MCPApprovalView`'s Deny button had no `.keyboardShortcut(.cancelAction)`.
  - `DroppyURLRouter.parse` returned `.duplicateValue` for valueless single keys (`?route`, `?tab`, `?text`), ignored valueless `url` items alongside valid ones in `/add/tray`, and accepted non-local `file://` hosts (e.g., `file://evil.example/etc/passwd`).
- **Implementation:** Fixed all eight items across `Sources/DroppyApp/Services/Integrations/` (intentionally keeping `Allow` without `.defaultAction` so accidental Return never approves writes) and expanded `Tests/DroppyAppTests/IntegrationsTests.swift` (with immutable `payloadData` capture for strict concurrency in `testStdioTransportDropsOversizedLineThroughNewline`).
- **Files changed:** `DroppyURLRouter.swift`, `IntegrationTimerStore.swift`, `MCPApprovalController.swift`, `MCPEngine.swift`, `MCPLoopbackListener.swift`, `MCPProtocol.swift`, `MCPServer.swift`, `MCPStdioTransport.swift`, `Tests/DroppyAppTests/IntegrationsTests.swift`.
- **Verification performed:** Swift lexer (12/12 OK), R2/R5 ratchets (0), `L10n` key check (0 missing), `git diff --check`.
- **Remaining uncertainty:** Compilation, `CFBooleanGetTypeID()` bridging on macOS, loopback `SO_RCVTIMEO`/`SO_SNDTIMEO` interaction tests, and `IntegrationsTests` execution pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### 14. R7 — `FilePreviewWindow` reopen fullscreen state reset, stale close guard, and `NotchCover` close (`baa4b63`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - Closing `FilePreviewWindow` set `fullScreenState.phase = .closed`, and reopening a new window in `show(_:)` never reset it — breaking fullscreen transitions on every subsequent preview. `show(_:)` also force-unwrapped `QLPreviewView(...)!`, and `windowWillClose(_:)` lacked an object-identity guard and did not clear `closing?.delegate`.
  - `NotchCover.apply()` called `orderOut(nil)` without `close()` on discarded cover windows.
- **Implementation:** Added `PreviewWindowStateMachine.reset()`, called `fullScreenState.reset()` on new window creation in `show(_:)`, replaced `QLPreviewView(...)!` with `guard let ... else { throw Failure.unavailable }`, guarded `windowWillClose(_:)` and cleared `delegate`/`contentView` before nilling `window`, and added `$0.close()` in `NotchCover.apply()`. Added tests in `Tests/DroppyAppTests/FilePreviewLifecycleTests.swift`.
- **Files changed:** `Sources/DroppyApp/Windows/FilePreviewWindow.swift`, `Sources/DroppyApp/Windows/NotchCover.swift`, `Tests/DroppyAppTests/FilePreviewLifecycleTests.swift`.
- **Verification performed:** Swift lexer, ratchets (0), `git diff --check`.
- **Remaining uncertainty:** `FilePreviewLifecycleTests` execution (`DROPPY_REAL_WINDOW_TESTS=1` for live AppKit transitions) pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### Round 4 scope notes
- `Sources/DroppyApp/Services/Ask/` is not present on this branch (no Ask files to audit).
- `LazyContentPanel.unmountContent()` already replaces `contentView` with a bare `NSView` on `orderOut`, releasing SwiftUI hosting trees cleanly.

### 15. R7 — Encrypted clipboard overwrite, boolean `sizeCapMB`, `FileActions` quality/cancellation (`9c450d1`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `ClipboardService.saveItems()` guarded only `if !isEncryptionEnabled, historyUnavailable, encryptedStorageKey != nil`. When `historyUnavailable == true` with `isEncryptionEnabled == true` (e.g., wrong Keychain key, as in `testLostKeyKeepsCiphertextAndShowsUnavailable`), calling `addItem(...)` encrypted empty/partial items with the wrong key and overwrote `droppy.clipboard.v1.encrypted`. When `isEncryptionEnabled == true && encryption == nil`, it fell into the plaintext `else` branch and deleted `encryptedStorageKey`.
  - `ClipboardService.sizeCapMB` accepted boolean `UserDefaults` values (`true` bridged to `NSNumber` `1` MB).
  - `FileConverter.Settings.current` and `convertImage` passed unclamped/potentially non-finite `quality` to `CGImageDestinationAddImage`; `DropLoads.urls` did not guard `count > 0`; `FileActions.convert` and `copyText` did not stop on `Task.isCancelled` between files.
- **Implementation:** Guarded both `historyUnavailable && encryptedStorageKey != nil` (regardless of `isEncryptionEnabled`) and `isEncryptionEnabled && encryption == nil` in `ClipboardService+Persistence.swift`; added `import CoreFoundation` + `CFBooleanGetTypeID()` rejection in `ClipboardService+Retention.swift`; clamped `quality` to `0...1` (default `0.85`), guarded `count > 0` in `DropLoads.urls`, and added `!Task.isCancelled` checks in `FileActions.swift`. Updated `ClipboardParityTests.swift` (`testLostKeyKeepsCiphertextAndShowsUnavailable` + `testBooleanSizeCapPreferenceFallsBackToDefault`).
- **Files changed:** `ClipboardService+Persistence.swift`, `ClipboardService+Retention.swift`, `FileActions.swift`, `Tests/DroppyAppTests/ClipboardParityTests.swift`.
- **Verification performed:** Swift lexer (9/9 OK), R2/R5 ratchets (0), `L10n` key check (0 missing), `git diff --check`.
- **Remaining uncertainty:** `ClipboardParityTests` execution and `CFBooleanGetTypeID()` bridging on macOS.
- **Potential overlap with the Mac worktree:** Low.

### 16. R7/R8 — `CalculatorDroplet` exponent depth, `CleanerDroplet` removal truth, `ObsidianDroplet` bookmark release (`ab4f166`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `CalculatorEvaluator.Parser.factor()` recursed directly on `^` without `descend` (unlike `unary()`/`primary()`), allowing chained `2^2^...` input to overflow the stack.
  - `CleanerDroplet.confirmDelete()` ignored `try? FileManager.default.removeItem(at: url)` errors and unconditionally appended `target.label` to `removed`, claiming success when a folder was missing or deletion failed.
  - `ObsidianDroplet.restoreVault()` started security-scoped access on `url` but `releaseAccess()` called `stopAccessingSecurityScopedResource()` on symlink-resolved `vaultURL`; `connect(to:)` and `restoreVault()` did not call `releaseAccess()` before replacing the active vault; `chooseVault()` error path left `messageIsSuccess` stale (`true`).
- **Implementation:** Wrapped `factor()` recursion in `descend`; extracted `CleanerDroplet.removeFolder(at:)` checking `fileExists` and `do/catch` before reporting removal; tracked `accessedURL` in `ObsidianDroplet`, called `releaseAccess()` before replacing vaults, and set `messageIsSuccess = false` on `chooseVault` failure. Added tests in `CalculatorDropletUsabilityTests.swift` and `DropletsParityBTests.swift`.
- **Files changed:** `CalculatorDroplet.swift`, `CleanerDroplet.swift`, `ObsidianDroplet.swift`, `Tests/DroppyAppTests/CalculatorDropletUsabilityTests.swift`, `Tests/DroppyAppTests/DropletsParityBTests.swift`.
- **Verification performed:** Swift lexer, ratchets (0), `L10n` check (0 missing), `git diff --check`.
- **Remaining uncertainty:** Native XCTest execution pending macOS (`TrackedFolders.swift` and `TimerDroplet.swift` audited clean with no edits needed).
- **Potential overlap with the Mac worktree:** Low.

### 17. R7 — Transform cancellation, numeric bounds, and `DropRecipesWindowController` teardown (`6dd0543`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `DropRecipesWindowController.windowWillClose(_:)` lacked an object-identity check, and `tearDownPanel()` cleared `contentViewController` without clearing `delegate` or nilling `panel` first.
  - `ArchiveService.run(...)` had no task cancellation termination handler and drained stderr unboundedly with `readDataToEndOfFile()`; `sourcesByParent(_:)` indexed `sources[0]` without guarding emptiness.
  - `AVAssetExportSession.exportReportingProgress` did not call `cancelExport()` on task cancellation or guard non-finite `.progress`; `VideoTransform.trim` and `MediaCompress.compressVideo` turned cancellations into `TransformError.exportFailed`.
  - `TransformRunner.run(...)` indexed `urls[0]` without guarding `!urls.isEmpty`.
  - `ImageTransform.context(size:)` passed unguarded `CGSize` into `Int(...)`, and `writePNG` left partial files on finalize failure; `PdfTransform.compress` lacked finite/positive `mediaBox` guards and `combine`/`split`/`compress` loops ignored cancellation; `GifMaker` lacked finite checks in `scaledSize`, cancellation checks in its decode loop, and partial-file cleanup on finalize failure.
- **Implementation:** Extracted `DropRecipesWindowController.prepare()`, guarded `windowWillClose` by `notification.object as? NSPanel === panel`, and cleared `panel` before clearing `delegate`/`contentViewController`. Added `withTaskCancellationHandler` (terminating only launched subprocesses under `OSAllocatedUnfairLock`), parent write-pipe close, and 64 KiB `readBoundedStderr` in `ArchiveService.swift`, plus empty guard in `sourcesByParent`. Added `cancelExport()` cancellation handler and finite progress clamp in `ExportProgress.swift`, `CancellationError` propagation in `VideoTransform.swift` and `MediaCompress.swift`, empty guard in `TransformRunner.swift`, finite/`Int32.max` guards and cleanup in `ImageTransform.swift`, bounds/cancellation checks in `PdfTransform.swift`, and finite/cancellation/cleanup guards in `GifMaker.swift`. Added `testDropRecipesPreparedPanelIgnoresStaleCloseAndReleases` (`LifecycleProbeTests.swift`), `testEmptyTransformInputsAndNonFiniteGifSizeAreGuarded`, and `testArchiveRunHonorsPreCancelledTask` (`FileTransformTests.swift`).
- **Files changed:** `DropRecipesWindowController.swift`, `ArchiveService.swift`, `ExportProgress.swift`, `VideoTransform.swift`, `MediaCompress.swift`, `TransformRunner.swift`, `ImageTransform.swift`, `PdfTransform.swift`, `GifMaker.swift`, `Tests/DroppyAppTests/LifecycleProbeTests.swift`, `Tests/DroppyAppTests/FileTransformTests.swift`.
- **Verification performed:** Swift lexer (27/27 Round 6 files OK), R2/R5 ratchets (0), `L10n` check (0 missing), `git diff --check`.
- **Remaining uncertainty:** Native compilation, `OSAllocatedUnfairLock` + `UncheckedSendableBox<Process>` strict-concurrency check, live `cancelExport()`/`process.terminate()` behavior, and `LifecycleProbeTests`/`FileTransformTests` execution pending macOS.
- **Potential overlap with the Mac worktree:** Medium on `LifecycleProbeTests.swift` (known Mac uncommitted edits); low elsewhere.

### 18. R7/R11/R12 — `ShelfTrayStore` intake deduplication, `NowPlayingService` artwork fetches, and `LyricsCacheStore` bounded reads (`1cfdefd`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `ShelfTrayStore.addCopies` invoked `moveTracker.mark($0)` twice per failed placeholder item (redundant bookmark I/O and split snapshot). `ShelfTrayStore.removeFolder` had a stale doc comment claiming it cleared `folderID` rather than removing matching items.
  - `NowPlayingService+Artwork.swift` fetched arbitrary Spotify artwork URLs (no `http`/`https` scheme allowlist, no HTTP status check, no timeout, no byte cap, and no `artworkTask` cancellation on rapid skips). `NowPlayingService.poll` force-unwrapped `output!`, `deinit` did not cancel `artworkTask`/`volumeUpdateTask`, and `clearTrack(source: nil)` left stale Music `upNext` rows behind.
  - `LyricsCacheStore.load` read cached JSON unconditionally with `Data(contentsOf:)` without symlink, regular-file, key-traversal, or size checks.
- **Implementation:** Captured `let mark = moveTracker.mark(url)` once in `ShelfTrayStore+Intake.swift` and corrected the doc comment in `ShelfTrayStore+Folders.swift`. Added `maxArtworkBytes = 16 MiB`, `isAllowedArtworkURL(_:)`, `artworkTask` tracking/cancellation, `HTTPURLResponse` `200..<300` status check, 10s request timeout, and `Task.isCancelled` guards in `NowPlayingService+Artwork.swift`; cancelled `artworkTask`/`volumeUpdateTask` in `deinit`, replaced `output!` with `flatMap`, and cleared stale queue when `source == nil` in `NowPlayingService.swift`. Added `maxEntryBytes = 2 MiB`, key `/` and `\0` rejection, `O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC`, `fstat` regular-file check, and bounded read in `LyricsCacheStore.swift`. Added `testSpotifyArtworkURLAllowlistRejectsNonHTTP`, `testLyricsCacheLoadRejectsSymlinksTraversalAndOversizedFiles`, and `testClearTrackToNilClearsStaleQueue` (`MediaParityTests.swift`).
- **Files changed:** `ShelfTrayStore+Intake.swift`, `ShelfTrayStore+Folders.swift`, `NowPlayingService.swift`, `NowPlayingService+Artwork.swift`, `LyricsCacheStore.swift`, `Tests/DroppyAppTests/MediaParityTests.swift`.
- **Verification performed:** Swift lexer, ratchets (0), `L10n` check (0 missing), `git diff --check`.
- **Remaining uncertainty:** `MediaParityTests` execution and live Spotify/Music artwork cancellation behavior pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### 19. R7/R8 — Droplets audio/camera/AX/OCR/teleprompter/translate/battery hardening (`115e666`) — `IMPLEMENTED — MAC VALIDATION PENDING`
- **Problem and evidence:**
  - `VoiceTranscribeService.startRecording()` called `installTap(onBus: 0, ...)` without checking `format.sampleRate > 0 && format.channelCount > 0` (uncatchable ObjC `NSException` when no input device is available) and assigned `engine = audioEngine` only after `audioEngine.start()` succeeded (so a failed `start()` left the tap installed).
  - `WindowSnapDropletService` fell back to `.zero` when no screen resolved, cast `AXUIElement` via `unsafeBitCast` without checking `CFGetTypeID(value) == AXUIElementGetTypeID()`, and lacked finite/positive frame guards before `AXValueCreate`; `SnapGeometry` lacked non-finite `gap` handling; `WindowSnapTrigger.arm()` left `isArmed = true` when all chords were refused.
  - `CameraMirrorService.stop()` never removed session inputs, causing re-enable to fail `session.canAddInput(input)`.
  - `TeleprompterDroplet.openTextFile()` read picked files synchronously on the main actor with no size cap or symlink check.
  - `TextCaptureDroplet` did not cancel prior `work` tasks or check `!Task.isCancelled` before applying results, allowing stale drops/stopped tasks to overwrite newer state.
  - `TranslateService` left stale `outputText` on invalid language pairs and overwrote state on `CancellationError`.
  - `BatteriesDroplet.parsePowerSource` computed `current * 100 / maximum` (overflowable for huge ints), and `integer(_:)` accepted bridged `CFBoolean` values and unguarded `Int(double.rounded())`.
- **Implementation:** Fixed tap format guard and pre-`installTap` engine assignment in `VoiceTranscribeDroplet.swift`; added `targetScreen` guard, `CFTypeID` check, `isValidPlacementFrame`, and finite `gap` fallback in `WindowSnapDroplet.swift`; cleared `isArmed` on total refusal in `WindowSnapTrigger.swift`; removed inputs in `stop()` and before re-adding in `CameraMirrorDroplet.swift`; added `loadTask` + off-main `O_NOFOLLOW` bounded `readScriptFile(at:limit:)` (2 MiB) in `TeleprompterDroplet.swift`; added `loadGeneration`, prior-task cancellation, and `!Task.isCancelled` checks in `TextCaptureDroplet.swift`; cleared `outputText` on invalid pair and returned cleanly on `CancellationError` in `TranslateDroplet.swift`; added `import CoreFoundation`, `CFBooleanGetTypeID()` rejection, `Int` range guards, and overflow-safe percentage math in `BatteriesDroplet.swift`. Added regression tests in `DropletsParityATests.swift` and `DropletsParityBTests.swift`.
- **Files changed:** `VoiceTranscribeDroplet.swift`, `WindowSnapDroplet.swift`, `WindowSnapTrigger.swift`, `CameraMirrorDroplet.swift`, `TeleprompterDroplet.swift`, `TextCaptureDroplet.swift`, `TranslateDroplet.swift`, `BatteriesDroplet.swift`, `Tests/DroppyAppTests/DropletsParityATests.swift`, `Tests/DroppyAppTests/DropletsParityBTests.swift`.
- **Verification performed:** Swift lexer, ratchets (0), `L10n` check (0 missing), `git diff --check`.
- **Remaining uncertainty:** `AVAudioEngine`, `AVCaptureSession`, Accessibility, `Vision`, `NSOpenPanel`, and `DropletsParityATests`/`DropletsParityBTests` execution pending macOS.
- **Potential overlap with the Mac worktree:** Low.

### Round 6 scope notes
- `DropRecipeHistoryStorage+Persistence.swift` and `+Drafts.swift` already use `lstat`, `O_NOFOLLOW`, `O_NONBLOCK`, `O_CLOEXEC`, `fstat`, `O_EXCL`, `fsync`, and bounded reads; `BrowserNowPlaying.swift`, `BrowserMetadataParser.swift`, `LyricsMemoryCache.swift`, `EmojiPickerDroplet.swift`, `BreatherDroplet.swift`, `DropletHotKeyCenter.swift`, `DropletSurfaceWiring.swift`, `ActionRingTrigger.swift`, `VoiceTranscribeTrigger.swift`, and `ImageDownsampler.swift` were audited with no blocking defects changed.

---

## Remaining roadmap items & open investigations

- **R6.4 runtime isolation (`INVESTIGATED — EVIDENCE INSUFFICIENT`):** Missing the five local `docs/measurements/*r6-gh-20261214-040907.json` files and independent release measurements for `floating`, `launcher`, `command`, and island/pages/Basket.
- **R7 macOS soak/fuzz execution (`BLOCKED — EXTERNAL DEPENDENCY`):** Requires running macOS xctest/soak tests with live `FileManager`, `AVFoundation`, `Vision`, `ScreenCaptureKit`, and `SQLite`.
- **R8–R11 full GUI/AX/perf sweeps (`BLOCKED — EXTERNAL DEPENDENCY`):** Requires macOS build, offscreen snapshot matrix (`7 × 119 = 833` PNGs), unlocked hosted AX probe, and `proc_pid_rusage` / `idle-sample` measurements.
- **R13 branch integration (`BLOCKED — EXTERNAL DEPENDENCY`):** `origin/main` (`cf59bc3b2`) and `origin/relay10/droppy-revolution-dec13-r5-gh` (`d8547ea76`) remain diverged (`1` behind, `490` ahead). Reconcile PR #90 conflicts only with owner authorization after validating the Mac worktree.
