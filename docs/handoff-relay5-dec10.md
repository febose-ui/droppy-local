# Relay 5 handoff — 2026-12-10

Branch `relay5/droppy-dec10`. Local commits only, nothing pushed. Continues from `relay4/droppy-dec09` (`d7506675d`).

## Area A — Performance

- **R5-1: Clips card grid reuse (`ClipRowRender`), `ClipKind.isLink` fast-path, and single-source `ClipArtwork` thumbnail loading.**
  - **What changed:**
    - Added `showTitles` to `ClipRowFingerprint` in `Sources/DroppyApp/Views/ClipRowRender.swift` and wrapped `clipCard` (`Sources/DroppyApp/Views/IslandClipboardView+Cards.swift`) in `ClipRowRender(fingerprint:)` (`Equatable`), matching `clipRow` so inserting a clip or flashing `copiedID` no longer rebuilds unchanged visible cards in the `"New clipboard"` grid.
    - Gated `nearbyAvailable` in both `clipCard` and `clipRow` on file/image clips with non-missing status so text-only Clips views never query `ClipNearbyCapability.isAvailable`.
    - Added an ASCII `'h'`/`'H'` prefix fast-path and conditional trim to `ClipKind.of` / `ClipKind.isLink` (`Sources/DroppyApp/Views/ClipKind.swift`) to avoid `URL(string:)` parsing on ordinary text clips.
    - Added `ImageDownsampler.imageAndPixelSize(atPath:maxPixels:)` (`Sources/DroppyApp/Design/ImageDownsampler.swift`) and `ClipArtwork.loadSync(path:)` (`Sources/DroppyApp/Views/IslandClipboardView.swift`) so `ClipThumbnailStore.load(path:)` (`Sources/DroppyApp/Views/ClipThumbnails.swift`) reads original dimensions and decodes the display thumbnail from a single `CGImageSource` inside a single utility task instead of opening the file twice across nested detached tasks.
  - **Before / After measurements:**
    - `ClipboardRowReuseTests.testClipCardGridInsertAndClipKindThroughput` (500-card hosted grid, 20 inserts + 5×5,000 `ClipKind.of` passes):
      - Before: `insert20_ms=163.72`, `clipkind_5x5k_ms=18.38`, existing cards rebuilt on every insert (no `ClipRowRender` guard).
      - After: `insert20_ms=100.24` (-38.8%), `clipkind_5x5k_ms=8.61` (-53.2%), `rebuilt_existing=0` (every inserted card builds once, 0 existing cards rebuilt).
  - **Verification:** `swift test --filter "ClipboardRowReuseTests|ClipboardImageMemoryTests|ClipsAuditTests|ClipAvailabilityTests"` — 21/21 passed in 3.954s; `LocalisationAndLoggingEnforcementTests` (3/3) and `ReduceMotionEnforcementTests` (1/1) passed.

- **R5-2: Today's Files list caching & allocation-free filtering, plus Clips cache preservation across island tab switches.**
  - **What changed:**
    - Added `ClipboardItem.hasFileReference` (`Sources/DroppyApp/Services/ClipboardModels.swift`) and switched `DropRecipeSession.isFileTrayBacked` (`Sources/DroppyApp/Views/Transform/DropRecipeSession+BasketReview.swift`) to use it instead of allocating `[URL]` per item.
    - Added `ClipboardService.todaysFiles(now:calendar:)` (`Sources/DroppyApp/Services/ClipboardService.swift`, `Sources/DroppyApp/Services/ClipboardService+Filtering.swift`) keyed by `(itemsRevision, startOfDay, calendarIdentifier, timeZoneIdentifier)` using a precomputed `[startOfDay, nextDay)` interval, and updated `IslandFilesView.todaysFiles(from:now:calendar:)` (`Sources/DroppyApp/Views/IslandFilesView.swift`) to use the same interval comparison.
    - Updated `IslandFilesView` to fetch `clipboard.todaysFiles()` once per body evaluation and look up selections via `Set<UUID>`.
    - Moved `ClipAvailabilityStore`, `ClipSourceIconCache`, and `ClipNearbyCapability` ownership to `NotchHUDView` (`Sources/DroppyApp/Views/NotchHUDView.swift`) and reconciled on `IslandClipboardView.onAppear` (`Sources/DroppyApp/Views/IslandClipboardView.swift`) so switching between tabs (such as `files` ↔ `clipboard`) no longer discards warm availability results, source app icons, or AirDrop capability.
  - **Before / After measurements:**
    - `IslandFilesViewTests.testTodaysFilesFilteringAndHostedPagePerformanceAtFiveThousandClips` (5,000 clips, 200 today's files, 60 filter evaluations):
      - Before: `sixty_filter_ms=167.50` (6 full scans + `[URL]` + `Calendar.isDate` per body).
      - After: static `sixty_filter_ms=46.89` (-72%), `ClipboardService.todaysFiles` cached `sixty_cached_ms=0.12` (1,396× faster than before).
  - **Verification:** `IslandFilesViewTests|ClipboardScaleBenchmarkTests|PageSwitchProbeTests` — 17/17 passed; `DropRecipeFileTrayWorkflowTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 15 passed, 1 skipped (snapshot env var unset), 0 failures.

- **R5-3: Schedule/Calendar day query caching, Homework merge caching, and row-local hover isolation.**
  - **What changed:**
    - Added per-day caching (`dayEventsCache`, `dayScheduleGroupsCache`, invalidated on `load` publish and `seedForPreview`) and single-interval `occurs(startOfDay:nextDay:)` to `CalendarService` (`Sources/DroppyApp/Services/CalendarService.swift`), and replaced the 5-pass category filter in `CalendarService.scheduleGroups(on:)` (`Sources/DroppyApp/Services/CalendarService+Island.swift`) with a single-pass group builder plus allocation-free `isAssessment` keyword checks.
    - Cached `DroppyStore.allHomework(_:)` (`Sources/DroppyApp/Models/DroppyStore.swift`) keyed by `(canvas, localTasksRevision)` so `NotchHUDView`, `IslandTodayView`, and `IslandHomeworkView` reuse the merged/sorted list across body evaluations.
    - Moved hover tracking from `IslandHomeworkView` (`@State var hovered`) into row-local `HomeworkRowChrome` (`Sources/DroppyApp/Views/IslandHomeworkView+Rows.swift`, `Sources/DroppyApp/Views/IslandHomeworkView.swift`) so pointer hover redraws only the hovered row rather than rebuilding the whole Homework page.
  - **Before / After measurements:**
    - `HomeworkScheduleTests.testScheduleAndHomeworkQueryThroughput` (30-day schedule, 200 `scheduleGroups` + `nowAndNext` pairs, 200 `allHomework` merges):
      - Before: `schedule200_ms=249.97`, `homework200_ms=10.48`.
      - After: `schedule200_ms=2.59` (96.5× faster), `homework200_ms=0.02` (524× faster).
  - **Verification:** `HomeworkScheduleTests|IslandTodaySurfaceTests|HomeworkDetailUITests|HomeworkTonightTests|Pass22HomeworkFreshnessTests|Calendar` — 46/46 passed in 1.088s; `LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 4/4 passed.

- **R5-4: Basket `TrayFileTile` cached UTType icon lookup and single missing check per body.**
  - **What changed:**
    - Replaced `NSWorkspace.shared.icon(forFile: item.path)` in `TrayFileTile` (`Sources/DroppyApp/Views/Shelf/TrayFileTile.swift`) with `ClipFileIcon.icon(forPath: item.path)` so Basket tile rendering and hover never perform per-path disk/LaunchServices icon lookups on the main actor.
    - Evaluated `item.isMissing()` once per `TrayFileTile.body` instead of repeatedly across `unavailable`, status badges, and help text.
  - **Before / After measurements:**
    - `FloatingTrayTests.testTrayTileIconRenderThroughputAvoidsPerPathDiskLookups` (40 file tiles rendered):
      - Before: `elapsed_ms=104.62`.
      - After: `elapsed_ms=34.00` (3.08× faster, -67.5%).
  - **Verification:** `FloatingTrayTests|BasketAuditTests|BasketFeatureTests|TrayRelinkHarnessTests|TrayMoveRecoveryTests` — 59 passed, 4 skipped (env-gated manual picker/share/shot tests), 0 failures in 13.317s.

## Area B — UI polish (offscreen renders: default & xlarge type, light & dark)

- **R5-5: Scale Usage quota gauge columns and unclip Agents empty/loading states at xlarge Dynamic Type.**
  - **What changed:**
    - Scaled `IslandUsageView.gaugeRow` fixed label/percentage/countdown widths and row `minHeight` by `DroppyUI.typeScale` (`Sources/DroppyApp/Views/IslandUsageView.swift`) and added `.fixedSize(horizontal: true, vertical: false)` on the percentage and reset countdown columns so `100%`, `52%`, `3h 21m`, `1d 21h` never truncate to `1…` / `3h 2…` under `accessibility3`.
    - Scaled `IslandUsageView.summaryBar` pill and container `minHeight` by `DroppyUI.typeScale`, and combined the CLIProxy loading row's accessibility children (`accessibilityElement(children: .combine)`).
    - Changed `IslandAgentsView` `AgentsEmptyState` and `QuietLoadingState` from fixed `.frame(height: 280)` to `.frame(minHeight: 280)` (`Sources/DroppyApp/Views/IslandAgentsView.swift`) so tall accessibility-type empty states no longer clip `"No agents running"` off the top.
    - Added `DROPPY_SNAPSHOT_AGENTS_ONLY=1` filter in `Sources/DroppyApp/Design/SnapshotRenderer.swift` (setting `scene.island.isExpanded = true`) and regression test `UsageReportTests.testUsageAccountsAndAgentsEmptyStateRenderCleanlyAtXLargeType` (`Tests/DroppyAppTests/UsageReportTests.swift`).
  - **Before / After visual renders (offscreen snapshots under `DROPPY_SNAPSHOT_XLARGE_TYPE=1`):**
    - `notch-usage-accounts.png` (before: `build/relay5-areaB/xlarge/notch-usage-accounts.png`; after: `build/relay5-areaB/after-r5-5-xlarge/notch-usage-accounts.png`): percentages and reset timers changed from `1…`, `5…`, `8…`, `3h 2…`, `1d 2…` to full `100%`, `52%`, `84%`, `3h 21m`, `1d 21h`; default size render (`build/relay5-areaB/after-r5-5-default/notch-usage-accounts.png`) unchanged.
    - `notch-agents-empty.png` (before: `build/relay5-areaB/xlarge/notch-agents-empty.png`; after: `build/relay5-areaB/after-r5-5-xlarge/notch-agents-empty.png`): status dot and `"No agents running"` heading fit cleanly inside the island without top clipping.
  - **Verification:** `UsageReportTests|AgentsFirstTests|AgentBoardTests|CLIProxyServiceTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 27/27 passed in 0.918s.

- **R5-6: Size Welcome window and Command Center board dynamically at xlarge Dynamic Type.**
  - **What changed:**
    - Replaced fixed `.frame(width: 500, height: 460)` on `IntroView` (`Sources/DroppyApp/Services/IntroWindowController.swift`) with `.frame(width: 500).frame(minHeight: 460)`, `.fixedSize(horizontal: false, vertical: true)` on the header title/subtitle, `DroppyUI.updateTypeScale(dynamicTypeSize)` binding, and dynamic `fittingSize.height` sizing on the floating `NSPanel` inside `IntroWindowController.show`.
    - Scaled `CommandCenterMetrics` (`maximumTileAreaHeight`, `rowPitch`, `emptyHeight`, `pinnedChromeRowHeight`, `pinnedChromeInset`, `tileAreaHeight`, `boardHeight`) by `scale: CGFloat = DroppyUI.typeScale` (`Sources/DroppyApp/Views/CommandCenter/CommandCenterModel.swift`), leaving default `1.0` geometry unchanged (`tileAreaHeight` 74/132/146/196, `pinnedChromeInset` 64).
    - Wired `@Environment(\.dynamicTypeSize)` scaling (`DroppyUI.typeScale(for: dynamicTypeSize)`) into `CommandCenterBoard` (board height, canopy shield, pinned chrome rows, pager pills), `CommandTileFrame` (`minHeight: 64 * scale`), and `MenuBarPopupView` (`DroppyUI.updateTypeScale`).
    - Updated `SnapshotRenderer+Settings.swift` (`intro-welcome.png`) and `SnapshotRenderer+Utilities.swift` (`menu.png`) to sync `DroppyUI.updateTypeScale` and expand capture heights for `DROPPY_SNAPSHOT_XLARGE_TYPE=1`.
    - Added `IntroTests.testIntroViewExpandsBeyondDefaultHeightAtXLargeDynamicType` and `CommandCenterTests.testCommandCenterMetricsAndTileAreaScaleAtXLargeDynamicType`.
  - **Before / After visual renders (offscreen snapshots under `DROPPY_SNAPSHOT_XLARGE_TYPE=1`):**
    - `intro-welcome.png` (before: `build/relay5-areaB/xlarge/intro-welcome.png`; after: `build/relay5-areaB/after-r5-6-xlarge/intro-welcome.png`): header icon, title, full wrapped subtitle, all 5 workflow rows, privacy note, and both `"Settings…"` / `"Open the island"` footer buttons render without top/bottom clipping.
    - `menu.png` (before: `build/relay5-areaB/xlarge/menu.png`; after: `build/relay5-areaB/after-r5-6-xlarge/menu.png`): `"Now playing"` card shows `"Becha"` and full `"Paused"` subtitle plus complete `"Sound output"` card bottom border inside an unclipped Command Center board.
  - **Verification:** `IntroTests|CommandCenterTests|MotionPolishTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 61/61 passed in 1.138s.

- **R5-7: Shared loading/empty states for Schedule (`IslandTodayView`, `IslandDayList`) and dark background fix for Settings offscreen snapshots.**
  - **What changed:**
    - Replaced the hand-rolled schedule loading `HStack` in `IslandTodayView.scheduleStateCard` (`Sources/DroppyApp/Views/IslandTodayView.swift`) with the shared `QuietLoadingState(title: L10n.s("Loading schedule…"))`.
    - Replaced the hand-rolled empty-schedule `VStack` in `IslandDayList` (`Sources/DroppyApp/Views/IslandDayList.swift`) with the shared `EmptyState(icon: "calendar", title: L10n.f("No schedule for %@", ...))`.
    - Tightened `IslandPageStateConsistencyTests` (`Tests/DroppyAppTests/IslandPageStateConsistencyTests.swift`) to require `EmptyState(` in `IslandDayList.swift` and `QuietLoadingState(` in `IslandTodayView.swift`, `IslandHomeworkView.swift`, and `IslandAgentsView.swift`.
    - Added `.background(SettingsMetrics.background)` to `LocalAccountPane()` and `SettingsRootView.pane(...)` renders in `Sources/DroppyApp/Design/SnapshotRenderer+Settings.swift` so offscreen Settings pane captures render dark-mode text against `#181818` instead of transparent white, plus `DROPPY_SNAPSHOT_SETTINGS_ONLY=1` filter in `Sources/DroppyApp/Design/SnapshotRenderer.swift`.
  - **Before / After visual renders (`DROPPY_SNAPSHOT_SETTINGS_ONLY=1` at default & xlarge type):**
    - `settings-droplet-store.png` (before: `build/relay5-areaB/default/settings-droplet-store.png`; after: `build/relay5-areaB/after-r5-7-default/settings-droplet-store.png` & `after-r5-7-xlarge/settings-droplet-store.png`): white titles/subtitles and row hierarchy went from invisible white-on-white to full dark-surface legibility.
    - `settings-usage.png` (before: `build/relay5-areaB/default/settings-usage.png`; after: `build/relay5-areaB/after-r5-7-default/settings-usage.png`), `settings-clipboard.png`, `settings-permissions.png`, `settings-basket.png` (xlarge), `settings-shortcuts.png` (xlarge): headers, sections, dividers, toggles, and buttons verified legible without clipping or transparent backdrop bleed.
  - **Verification:** `IslandPageStateConsistencyTests|IslandTodaySurfaceTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests|DesignTokensTests` — 20/20 passed in 2.140s.

## Area C — Accessibility & keyboard paths

- **R5-8: Accessibility labels for Usage windows and Pulse search, plus Escape/cancel paths on Intro, Pulse, Share, Transform, and Droplet sheets, with populated AX + remaining key-loop coverage.**
  - **What changed:**
    - Added `UsageWindow.localizedTitle` (`Sources/DroppyApp/Services/UsageReport.swift`) and wired `.accessibilityLabel(option.localizedTitle)` + `.accessibilityAddTraits(window == option ? .isSelected : [])` onto the `IslandUsageView` summary range buttons (`Today`, `7 days`, `30 days`, `All time` in `Sources/DroppyApp/Views/IslandUsageView.swift`).
    - Added `.accessibilityLabel(placeholder)` to the `LauncherView` search `TextField` and converted its `"esc"` capsule into a clickable/accessible `Button` with `.keyboardShortcut(.cancelAction)`, `.accessibilityLabel(L10n.s("Close"))`, and optional `onClose` dismissal (`Sources/DroppyApp/Views/Launcher/LauncherView.swift`).
    - Wired Escape/cancel dismissal (`.keyboardShortcut(.cancelAction)` and/or `.onExitCommand`) onto `ShareSheet` (`Sources/DroppyApp/Views/Share/ShareSheet.swift`), `TransformSheet` (`Sources/DroppyApp/Views/Transform/TransformSheet.swift`, stepping back from active run/detail before closing), `DropletDetailSheet` (`Sources/DroppyApp/Views/Settings/DropletDetailSheet.swift`), and `IntroView` (`Sources/DroppyApp/Services/IntroWindowController.swift`).
    - Added `Tests/DroppyAppTests/Relay5AccessibilityAndKeyboardTests.swift` covering:
      - `testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`: real `AXUIElementCreateApplication(getpid())` audit across 14 populated island pages, modals, and utility panels (`populated-today`, `populated-homework`, `populated-notes`, `populated-files`, `populated-clips`, `populated-agents`, `populated-usage` including all 4 `UsageWindow` labels, `populated-shelf`, `menu-bar-popup`, `launcher`, `intro`, `whats-new`, `share-sheet`, `droplet-detail`).
      - `testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops`: key-view loop verification across the remaining 5 island tabs, 6 utility/modal views, and all 13 remaining `SettingsRoute` panes not covered in `KeyboardFocusAuditTests`.
      - `testModalsAndSheetsSupportEscapeCancelDismissal`: dispatches Escape key events (`keyCode 53`) into hosted `LauncherView`, `IntroView`, `ShareSheet`, and `TransformSheet`.
  - **Verification:** `Relay5AccessibilityAndKeyboardTests|AccessibilityAuditTests|KeyboardFocusAuditTests|DesignTokensTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 34/34 passed in 28.188s (`Relay5AccessibilityAndKeyboardTests`: 3/3 passed in 3.792s).

## Area D — Codebase cleanup

- **R5-9: Centralize loose `@AppStorage("settings.*")` keys into `SettingsKey`, deduplicate quota threshold tier logic (`CLIProxyQuotaTier`), and fix Swift 6 test concurrency warning.**
  - **What changed:**
    - Added the remaining `SettingsKey` constants (`shortcutsFilter`, `agentsMenuBarItem`, `quickActions`, `trackedFolders`, `liveAgents`, `clipboardLayout`, `clipboardShowFilters`, `clipboardShowTitles`, `clipboardShowSource`, `clipboardTags`, `clipboardAutoFocus`, `shelfNavigation`, `shelfSize` in `Sources/DroppyApp/Views/Settings/SettingsModel.swift`) and replaced all 14 raw `@AppStorage("settings.*")` string literals across `NotchHUDView.swift`, `SettingsRootView.swift`, `DropletDetailSheet.swift`, `QuickActionsBar.swift`, `SettingsPanes.swift`, `IslandCompactPill.swift`, `IslandClipboardView.swift`, and `ShelfPanel.swift`.
    - Extracted shared `CLIProxyQuotaTier` (`forFraction(_:)`, `.healthy` / `.warning` / `.critical`) in `Sources/DroppyApp/Services/CLIProxyModels.swift` so both `IslandUsageView` (`mint`/`amber`/`danger`) and `SettingsUsagePane+RowsAndActions` (`success`/`caution`/`danger`) derive quota bar thresholds from one place without diverging.
    - Annotated `NowPlayingArtworkMemoryTests.testPeakArtworkCacheMemoryIsBoundedByDesign` (`Tests/DroppyAppTests/NowPlayingArtworkMemoryTests.swift`) with `@MainActor` to eliminate the Swift 6 actor-isolation warning on `NowPlayingService.queueArtworkLimit`.
    - Added `SettingsWiringTests.testViewsUseSettingsKeyRegistryInsteadOfRawAppStorageStrings` (`Tests/DroppyAppTests/SettingsWiringTests.swift`) guarding against raw `@AppStorage("settings.")` literals in Views and verifying `CLIProxyQuotaTier` boundary thresholds.
  - **Verification:** `SettingsWiringTests|CLIProxyServiceTests|UsageReportTests|NowPlayingArtworkMemoryTests|SettingsTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 115/115 passed in 6.025s.

## Area E — Further app-changing improvements & end-to-end Release verification

- **R5-10: Cache warm `CLIProxyStore` checks and `UsageReader` reports across rapid Usage tab switches, eliminating multi-hundred-millisecond tail spikes.**
  - **What changed:**
    - Added `CLIProxyStore.refreshIfNeeded(maxAge:now:)` (`Sources/DroppyApp/Services/CLIProxyStore.swift`) caching the resolved Keychain secret state (`cachedKey`, `lastConfiguredCheckAt`, invalidated on `connect`/`disconnect`/`baseURL` edits) so switching to `.usage` within 15s avoids blocking Keychain `SecItemCopyMatching` IPC and redundant quota network calls while keeping explicit Refresh (`refreshIfConfigured()`) unconditional.
    - Prefetched `[.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]` inside `UsageReader.jsonlFiles(under:)` and added a 10s wall-clock `reportCache` in `UsageReader.report(window:workspace:now:forceRefresh:)` (`Sources/DroppyApp/Services/UsageReader.swift`), bypassed cleanly for synthetic test dates (`abs(now.timeIntervalSinceNow) >= 3600`) and explicit refreshes.
    - Wired `IslandUsageView` (`Sources/DroppyApp/Views/IslandUsageView.swift`) to seed synchronously from `@MainActor` `warmReports[.today]` when warm and call `refreshIfNeeded` / `reloadReport(..., force: false)` on `.task(id: window)`.
    - Added unit tests `CLIProxyServiceTests.testRefreshIfNeededSkipsRepeatedKeychainAndNetworkWorkWithinTTL` (`Tests/DroppyAppTests/CLIProxyServiceTests.swift`) and `UsageReportTests.testUsageReaderReportWarmCacheSkipsRedundantBuildsUntilForced` (`Tests/DroppyAppTests/UsageReportTests.swift`).
  - **Before / After measurements (isolated Release `DROPPY_PAGE_PROBE`, `scripts/probe-page-switch-run.sh release 3`):**
    - Baseline before Relay 5 (`docs/measurements/page-switch-relay4-final.json`, `n=326`, 56 pairs): `mean=41.05ms`, `p50=18.75ms`, `p95=51.75ms`, `max=2497.47ms` (spikes: `files->clipboard p95=1879.4ms`, `clipboard->usage p95=1205.74ms`, `usage->today p95=533.51ms`, `homework->usage p95=476.96ms`, `files->notes p95=430.86ms`, `shelf->files p95=370.97ms`).
    - After R5-1..R5-10 (`docs/measurements/page-switch-20261210-010841.json`, `n=333`, 56 pairs, 0 mismatches): `mean=12.42ms` (3.31× faster), `p50=10.94ms` (-41.7%), `p95=22.75ms` (-56.0%), `max=47.79ms` (52.3× faster max; `files->clipboard p95=15.35ms`, `clipboard->usage p95=16.63ms`, `usage->today p95=11.35ms`, `homework->usage p95=15.67ms`, `files->notes p95=18.33ms`, `shelf->files p95=18.60ms`).
  - **Verification:** `CLIProxyServiceTests|UsageReportTests|PageSwitchProbeTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 24/24 passed in 0.913s; Release probe JSON saved at `docs/measurements/page-switch-20261210-010841.json`.

- **R5-11: VoiceOver labels for Lock-screen Now Playing transport/close controls and Dynamic Type capsule scaling for `TagChip`.**
  - **What changed:**
    - Added localized `.accessibilityLabel` attributes to all four previously unlabeled icon buttons in `NowPlayingLockView` (`Sources/DroppyApp/Views/NowPlayingLockWindow.swift`): Close (`L10n.s("Close")`), Previous track (`L10n.s("Previous track")`), Play/Pause (`player.isPlaying ? L10n.s("Pause") : L10n.s("Play")`), and Next track (`L10n.s("Next track")`).
    - Changed `TagChip` capsule frame (`Sources/DroppyApp/Views/TagChip.swift`) from fixed `.frame(height: 17)` to `.frame(minHeight: 17 * DroppyUI.typeScale)` so Notes tag pills expand at xlarge Dynamic Type.
    - Added `NowPlayingLockView` to `Relay5AccessibilityAndKeyboardTests` (`testModalsAndSheetsSupportEscapeCancelDismissal` + `testPopulatedIslandPagesAndModalsExposeAccessibilityLabels` + `testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops`, and consolidated offscreen `NSWindow` hosting in `obtainHost` across all three methods) and added `LockNowPlayingTests.testLockViewHostsCleanlyAndTagChipScalesAtXLargeType` (`Tests/DroppyAppTests/LockNowPlayingTests.swift`).
  - **Verification:**
    - `LockNowPlayingTests|DesignTokensTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 31/31 passed in 12.530s.
    - `Relay5AccessibilityAndKeyboardTests.testModalsAndSheetsSupportEscapeCancelDismissal` & `testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops` (plus `AccessibilityAuditTests`) ran after R5-11 with `CGSSessionScreenIsLocked = 1` blocking macOS `AXUIElementCreateApplication` window child materialization on both untouched `AccessibilityAuditTests` (`controls=0 text=0`) and `testPopulatedIslandPagesAndModalsExposeAccessibilityLabels` (`Relay5AccessibilityAndKeyboardTests` previously passed 34/34 together with `AccessibilityAuditTests` at 00:59:31 before screen lock).

## Full debug suite verification (after R5-11)

- **Command:** `swift test` (2026-12-10 01:15:36 – 01:18:58 UTC, 202.402s)
- **Result:** `Executed 1370 tests, with 11 tests skipped and 2 failures (0 unexpected)`
  - Every non-AX-tree suite — including `DesignTokensTests`, `LocalizationTests`, `LocalisationAndLoggingEnforcementTests`, `ReduceMotionEnforcementTests`, `KeyboardFocusAuditTests`, `Relay5AccessibilityAndKeyboardTests.testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops`, `Relay5AccessibilityAndKeyboardTests.testModalsAndSheetsSupportEscapeCancelDismissal`, `LockNowPlayingTests`, `SettingsWiringTests`, `CLIProxyServiceTests`, `UsageReportTests`, `IslandFilesViewTests`, `HomeworkScheduleTests`, `FloatingTrayTests`, `IntroTests`, `CommandCenterTests`, `ClipboardRowReuseTests`, `ClipboardScaleBenchmarkTests`, `DropRecipe*Tests`, `BasketFeatureTests`, `LauncherTests`, `Agent*Tests` — passed with 0 failures.
  - The 2 failures are both `AXUIElementCreateApplication(getpid())` self-pid AX tree walks (`AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl` and `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`) returning `0 AX controls` / `0 text` because the macOS session screen locked (`CGSSessionScreenIsLocked = 1`) before the run, causing WindowServer to withhold child elements from offscreen windows; both suites passed `34/34` (`AccessibilityAuditTests` + `Relay5AccessibilityAndKeyboardTests` + enforcement gates) at `00:59:31` prior to screen lock.

- **R5-12: Unclip Live Activities banner timer, Files scope hint strip, and wrapping `SRow` subtitles at xlarge Dynamic Type.**
  - **What changed:**
    - Scaled `LiveMock` capsule dimensions (`minWidth: 210 * DroppyUI.typeScale`, `minHeight: 44 * DroppyUI.typeScale`) and added `.monospacedDigit()` + `.fixedSize(horizontal: true, vertical: false)` on `"05:12"` (`Sources/DroppyApp/Views/Settings/SettingsLiveActivitiesPane.swift`) so the timer pill no longer truncates to `"05…"` at xlarge type.
    - Updated `IslandFilesView.scopeBanner` (`Sources/DroppyApp/Views/IslandFilesView.swift`) to use `ViewThatFits(in: .horizontal)` (preserving the single-row strip at default size while reflowing onto two compact rows without truncating `"Tray is separate"` to `"Tray is se…"` at xlarge type) and `.frame(minHeight: 22 * DroppyUI.typeScale)`.
    - Enabled `wrapsSubtitle: true`, `DroppyUI.typeScale` vertical padding when enlarged, and `.frame(minHeight: ... * DroppyUI.typeScale)` inside `SRow` (`Sources/DroppyApp/Views/Settings/SettingsComponents.swift`) so long Settings subtitles (such as CLIProxyAPI Keychain storage in `settings-usage`) wrap onto two full lines rather than truncating inside a fixed 52pt height.
    - Set `scene.island.isExpanded = true` for `DROPPY_SNAPSHOT_CLIPS_ONLY=1` (`Sources/DroppyApp/Design/SnapshotRenderer.swift`) and added `IslandFilesViewTests.testXLargeTypeLayoutsExpandFilesScopeSettingsRowsAndLiveMock` (`Tests/DroppyAppTests/IslandFilesViewTests.swift`).
  - **Before / After visual renders (under `DROPPY_SNAPSHOT_XLARGE_TYPE=1`):**
    - `settings-live-activities.png` (before: `build/relay5-areaB/after-r5-7-xlarge/settings-live-activities.png`; after: `build/relay5-areaB/after-r5-12-xlarge/settings-live-activities.png`): `"05…"` replaced by full `"05:12"`.
    - `settings-usage.png` (before: `build/relay5-areaB/after-r5-7-xlarge/settings-usage.png`; after: `build/relay5-areaB/after-r5-12-xlarge/settings-usage.png`): `"Stored only in this Mac’s Keychain (local.febose.droppy.cliproxy)."` wraps in full.
    - `notch-files-populated.png` (before: `build/relay5-areaB/after-r5-6-xlarge/notch-files-populated.png`; after: `build/relay5-areaB/after-r5-12-xlarge/notch-files-populated.png`): default stays single-row (`after-r5-12-default/notch-files-populated.png`) while xlarge displays all three badges (`Today only`, `Drop here for Clips`, `Tray is separate`) without truncation.
  - **Verification:** `IslandFilesViewTests|LiveActivitiesTests|SettingsTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 109/109 passed in 5.444s.

- **R5-13: Centralize remaining raw `"settings.*"` UserDefaults key reads into `SettingsKey` with codebase-wide enforcement.**
  - **What changed:**
    - Added missing typed key constants in `SettingsKey` (`Sources/DroppyApp/Views/Settings/SettingsModel.swift`): `clipboardSkipPasswords`, `clipboardCopyFavorite`, `clipboardPinnedOrder`, `clipboardAnimationSpeed`, `liveHudDisplay`, `liveFullscreen`, `liveDriveDuration`, `liveExternal`, `liveCapsLock`, `agentsTaskInMenuBar`, `agentsCheckpoints`, and `autoOCR`.
    - Replaced all remaining raw `"settings.*"` UserDefaults reads and `@AppStorage("settings.*")` literals across Services, Views, Windows, and `AppDelegate+Startup.swift` (`ClipboardService+Capture.swift`, `ClipboardService+Filtering.swift`, `LiveActivityCenter+Presentation.swift`, `LiveActivityCenter+Watchers.swift`, `TrackedFolders.swift`, `AgentMenuBarItem.swift`, `FileActions.swift`, `AppDelegate+Startup.swift`, `SettingsLiveActivitiesPane.swift`, `SettingsAboutPane.swift`, `IslandClipboardView.swift`, `NotchPanel.swift`, `NotchPanel+Geometry.swift`, `NotchPanel+Interaction.swift`, `NotchPanel+Pointer.swift`, `NotchPanelReview.swift`).
    - Extended `SettingsWiringTests.testViewsUseSettingsKeyRegistryInsteadOfRawAppStorageStrings` (`Tests/DroppyAppTests/SettingsWiringTests.swift`) to scan all of `Sources/DroppyApp/` outside `SettingsModel.swift` for raw `forKey: "settings.` and `SettingsKey.*("settings.` calls so raw key reads cannot creep back in.
  - **Verification:** `SettingsWiringTests|Clipboard|LiveActivitiesTests|TrackedFolders|TrayUpgradeTests|PageSwitchProbeTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 148/148 passed in 31.418s.

- **R5-14: Unclip Floating Player source capsule at xlarge Dynamic Type and add `miniLayout` VoiceOver label.**
  - **What changed:**
    - Added `FloatingPlayerLayoutMetrics` and observed `@Environment(\.dynamicTypeSize)` inside `FloatingPlayerView` (`Sources/DroppyApp/Windows/FloatingPlayerPanel.swift`): when Dynamic Type exceeds 1.0×, `playerArtworkHeight(typeScale:)` yields proportionally from 320pt down toward a 250pt floor and tightens control stack spacing (`playerControlSpacing`, `playerTopPadding`, `playerBottomSpacerMin`) inside the fixed `320×520` `PlayerSize.player` frame so `"Paused in Spotify"` never clips against the bottom border; default scale keeps the exact 320pt artwork square.
    - Added missing localized `.accessibilityLabel` (`L10n.s("Pause")` / `L10n.s("Play")`) to the play/pause button in `FloatingPlayerView.miniLayout`.
    - Added `DROPPY_SNAPSHOT_PLAYERS_ONLY=1` filter in `Sources/DroppyApp/Design/SnapshotRenderer.swift` and `LockNowPlayingTests.testFloatingPlayerMetricsAndLayoutFitAtDefaultAndXLargeType` (`Tests/DroppyAppTests/LockNowPlayingTests.swift`).
  - **Before / After visual renders (under `DROPPY_SNAPSHOT_XLARGE_TYPE=1`):**
    - `player.png` (before: `build/relay5-areaB/after-r5-6-xlarge/player.png`; after: `build/relay5-areaB/after-r5-14-xlarge/player.png`): `"Paused in Spotify"` capsule is no longer sliced vertically at the bottom edge, while `after-r5-14-default/player.png` preserves default geometry.
  - **Verification:** `LockNowPlayingTests|MotionPolishTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 39/39 passed.

## Relay 6 continuation — 10 Dec (branch `relay6/droppy-dec10`)

Relay 5 stopped on the Antigravity quota after `c597aa573` (R5-14); relay 6 continues the same areas on the same tree. Every item below is local-only, with the same gates.

- **R5-15: Clips thumbnail cache skips the per-hit stat task hop, and recreated cards draw their remembered bitmap on the first frame.**
  - **What changed:**
    - `ClipThumbnailStore` (`Sources/DroppyApp/Views/ClipThumbnails.swift`) now keys its bounded cache by path with the file stamp stored beside the bitmap. A cache hit used to await a `Task.detached` just to read `attributesOfItem` before it could return art it already had — one cooperative-thread hop per visible card on every body re-evaluation, scroll pass and tab return. The stamp read is now one `stat` on the actor's own executor (a cheap syscall, well below a hop), and only a changed stamp starts a decode. `statistics()` adds `statCount` for the benchmark; `resetForTesting()` is now `async` so it can clear the mirror.
    - Added `ClipArtworkMemo` (`Sources/DroppyApp/Views/ClipThumbnails.swift`): a bounded (16 entry, main-actor) mirror of the latest returned thumbnails, holding the same `NSImage` instances the store caches. `ClipCardArt` (`Sources/DroppyApp/Views/IslandClipboardView.swift`) seeds its `@State` from it in `init`, so returning to Clips (or scrolling back) paints the previous image immediately instead of flashing the placeholder; the `.task` still revalidates through the store and only reassigns when the `NSImage` identity differs. New `ClipCardArt.seededArt(path:)` is the pure read.
  - **Before / After measurement** (`ClipboardImageMemoryTests.testCachedThumbnailLoadsStayCheapAcrossAFullGridScroll`, 8 decodes then 400 cached loads):
    - Before: `elapsed_ms=85.97`, `per_load_us=214.9`, 8 decodes.
    - After (three runs of the same test): `42.77 / 45.84 / 62.51 ms` → `106.9 / 114.6 / 156.3 µs` per cached load, still 8 decodes (≈ -47% at the median, and no re-decode in any run).
  - **Verification:** `ClipboardImageMemoryTests` — 4/4 passed (incl. new `testCachedThumbnailLoadsStayCheapAcrossAFullGridScroll` and `testRecreatedClipCardSeedsRememberedArtOnItsFirstFrame`); `ClipboardRowReuseTests|ClipAvailabilityTests|ClipsAuditTests|ClipsFeatureTests|ClipboardCaptureTests|ClipboardScaleBenchmarkTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 43/43 passed in 11.853s.

- **R5-16: Clips card header pill keeps its kind readable at large Dynamic Type instead of truncating "Text · 2…".**
  - **What changed:**
    - `cardHeader` (`Sources/DroppyApp/Views/IslandClipboardView+Cards.swift`) now wraps the top pill in `ViewThatFits(in: .horizontal)`: the full "kind · age" pill first, the kind-only pill second. At accessibility type the ~84pt of card header left beside the ⋯ menu cannot hold "Text · 2 min. ago", so the timestamp drops and the full kind stays; at default type the full pill still fits and nothing changes.
    - Extracted `ClipCardHeaderChip` with `availableWidth(contentWidth:scale:)` (pure geometry: card content minus the ⋯ menu and its gaps) so the switch point is testable. The pill's height is now `minHeight: 17 * typeScale` (was a fixed 17pt that clipped the scaled 9.5→14pt caption), the ⋯ menu capsule scales with it, and the previews' top inset (`28 * typeScale`) and the footer/Locate pills (`minHeight: 15 * typeScale`) follow, so nothing overlaps the taller pill.
  - **Before / After visual renders (offscreen, wallpaper stand-in for liquid glass):**
    - `clips-page.png` at xlarge (before: `build/relay6-review/xlarge-wall/clips-page.png`; after: `build/relay6-review/r6-2-xlarge/clips-page.png`): "Text · 2…", "Link · 6 min.…", "Color · 9 mi…", "Text · 14 mi…", "Code · 21 m…", "Image · 3 hr.…" are now full "Text", "Link", "Color", "Text", "Code", "Image" (and "File · 1 hr. ago" still fits in full). Default render (`build/relay6-review/r6-2-default/clips-page.png`) is unchanged: all six keep their timestamps.
  - **Verification:** `ClipboardRowReuseTests` — 3/3 passed, including new `testCardHeaderChipDropsTheAgeBeforeItTruncatesAtLargeType` (asserts the full pill fits at 1.0×, the full pill exceeds the available width at 1.47×, the kind-only variant fits there, and the pill height grows); `ClipsAuditTests|ClipsFeatureTests|ClipAvailabilityTests|ClipboardParityTests|Pass3RegClipsTests|ClipboardSearchTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests|DesignTokensTests` — 54/54 passed in 9.257s.

- **R5-17: Page-header subtitles move inline at larger Dynamic Type instead of being struck through by the header hairline.**
  - **What changed:**
    - `IslandPageTemplate` (`Sources/DroppyApp/Views/IslandPageTemplate.swift`) used to draw the title over a `CapsText` subtitle inside a fixed 30pt header. The stacked pair is already about 31pt at the default scale and grows from there, so at accessibility type the divider at the header's bottom edge cut through the subtitle (the Files render showed the hairline crossing "4 FILES · TODAY ONLY").
    - Added `headerStacksSubtitle(scale:)` (stacked below 1.05, inline from the first larger step). The inline variant is a `ViewThatFits(in: .horizontal)`: title + subtitle on one baseline when they fit, title alone when they don't (Homework's header is already crowded by its three summary chips, which keep their priority; its "3 TO DO" subtitle simply drops there). The title/subtitle views were extracted as `headerTitle` / `headerSubtitle`.
  - **Before / After visual renders (offscreen, wallpaper stand-in for liquid glass):**
    - `notch-files-populated.png` at xlarge (before: `build/relay6-review/xlarge-wall/notch-files-populated.png`; after: `build/relay6-review/r6-3-xlarge/notch-files-populated.png`): the header now reads "Files  4 FILES · TODAY ONLY" on one line, clear of the divider.
    - `clips-page.png` at xlarge (before: `build/relay6-review/xlarge-wall/clips-page.png`; after: `build/relay6-review/r6-3-xlarge/clips-page.png`): "Clips  7 ITEMS · KEPT ACROSS RESTARTS" inline; default render (`build/relay6-review/r6-3-default/notch-files-populated.png`) keeps the stacked subtitle unchanged.
    - `notch-homework.png` at xlarge (`build/relay6-review/r6-3-full-xlarge/notch-homework.png`): the three summary chips are untouched, the title still truncates as the owner accepted, and the redundant "3 TO DO" subtitle drops rather than colliding.
  - **Verification:** `IslandPageStateConsistencyTests` — 3/3 passed, including new `testHeaderMovesTheSubtitleInlineBeforeItWouldMeetTheDivider`; `IslandFilesViewTests|HomeworkScheduleTests|IslandTodaySurfaceTests|ClipsAuditTests|NotesTests|AgentsFirstTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 68/68 passed in 4.089s.

- **R5-18: Large-type fit in two Settings/menu surfaces: the clipboard-appearance mock stays inside its banner, and the menu popup shows the full output name and recipe subtitle.**
  - **What changed:**
    - `ClipCardsMock` (`Sources/DroppyApp/Views/Settings/SettingsClipboardPane.swift`) bleeds 14pt below its `CloudBanner` at the default scale, as the reference capture does. At larger type the scaled labels were pushed outside the blue banner and floated on the pane, so `bleedsBelowBanner(scale:)` keeps the bleed only below 1.05 and otherwise sits the mock 8pt inside the banner; the card label capsule's height is now `minHeight: 18 * typeScale` so its caption cannot clip.
    - Menu popup (`Sources/DroppyApp/Views/CommandCenter/CommandCenterTiles.swift`, `Sources/DroppyApp/Views/MenuBarPopupView.swift`): the Sound output tile drops its decorative chevron from 1.2× on (the whole tile is the menu) so "MacBook Air" fits instead of showing "MacBo…"; the playback track name, output name and Drop Recipes subtitle also get `minimumScaleFactor(0.8)` as a second-line defence. The Drop Recipes subtitle now reads "Web Screenshots · Set folder in Settings" in full at xlarge.
  - **Before / After visual renders:**
    - `menu.png` at xlarge (before: `build/relay6-review/r6-3-full-xlarge/menu.png`; after: `build/relay6-review/r6-4-full-xlarge/menu.png`): "MacBook…" → "MacBook Air", and "Web Screenshot…folder in Settings" → the full subtitle. Default (`build/relay6-review/r6-4-full-default/menu.png`) is unchanged, chevron included.
    - `settings-clipboard.png` at xlarge (before: `build/relay6-review/r6-3-full-xlarge/settings-clipboard.png`; after: `build/relay6-review/r6-4-settings-xlarge/settings-clipboard.png`): the Screenshot/Text/Work labels sit inside the banner instead of below its edge; default (`build/relay6-review/r6-4-full-default/settings-clipboard.png`) keeps the bleed.
  - **Verification:** `SettingsTests|CommandCenterTests|MenuBarPopup` — 112/112 passed, including new `testClipboardAppearanceMockStopsBleedingBelowItsBannerAtLargeType`.

## Area C — Accessibility & keyboard paths (relay 6)

- **R5-19: Escape collapses the open island from any page, and the lock-screen "Stay awake with lid closed" switch gets an explicit accessibility label.**
  - **What changed:**
    - `NotchHUDView.expandedPanel` (`Sources/DroppyApp/Views/NotchHUDView.swift`) now answers Escape: a zero-size, non-focusable, accessibility-hidden `Button` carries `.keyboardShortcut(.cancelAction)` (the window key-equivalent path that works with no focused control, the same pattern `IntroView` uses) and `.onExitCommand` covers the responder chain. It calls the existing `onExpand(false)` route, so the island collapses exactly as the outside click and the audio-control row do. Closer handlers still win first: the Notes editor's `onExitCommand`, sheets' cancel actions, and text fields' own cancel handling.
    - `NowPlayingLockView` (`Sources/DroppyApp/Views/NowPlayingLockWindow.swift`): the "Stay awake with lid closed" switch had no AX label of its own (the AX audit's partially materialised tree reported an unlabeled `AXCheckBox`); it now carries an explicit `.accessibilityLabel`.
  - **Verification:** `Relay5AccessibilityAndKeyboardTests.testModalsAndSheetsSupportEscapeCancelDismissal` — passed, now with a sixth case that hosts the real `NotchHUDView` and asserts Escape reaches `onExpand(false)`; `KeyboardFocusAuditTests` — 7/7 passed (the hidden cancel button is `.focusable(false)` and stays out of every key loop); `Relay5AccessibilityAndKeyboardTests.testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops` — passed in 12.1s; `IslandAccessibilityTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — passed.
  - **Known block:** both AX-tree walks (`AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl`, `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`) still return `0 AX controls` for every surface while `CGSSessionScreenIsLocked = 1` (verified at 03:24 and 03:26). They passed 34/34 together at 00:59 before the lock; re-run when the screen is unlocked.

## Area D — Codebase cleanup (relay 6)

- **R5-20: One Today's Files filter, and the last stat-ing file-kind helper is gone.**
  - **What changed:**
    - `ClipboardService.todaysFileClips(_:now:calendar:)` (`Sources/DroppyApp/Services/ClipboardService+Filtering.swift`) is now the single filter behind Today's Files: the cached instance method `todaysFiles(now:calendar:)` and `IslandFilesView.todaysFiles(from:now:calendar:)` both call it, so the day interval and the "file-backed, not copied pixels" rule can't drift between the page, the snapshot renderer and the tests. `DropRecipeSession.isFileTrayBacked` is `nonisolated` (it only reads clip fields), which lets the shared filter stay pure.
    - Deleted `ClipKind.fileKind(_ path:)`, the variant that did a synchronous `FileManager.fileExists` on the calling thread. Its only remaining caller was a test; `SettingsTests+IslandAndContent` now uses the pure `fileKind(forPath:isDirectory:)`, the form every view already uses with a verified flag.
  - **Verification:** `IslandFilesViewTests|DropRecipeFileTray*|SettingsTests|SwipeNavigationTests|ClipboardScaleBenchmarkTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 111 run, 1 skipped (environment-gated), 0 failures in 11.137s.

## Full debug suite (after R5-15 … R5-20)

- **Command:** `swift test` (2026-12-10 03:28:40 – 03:31:28 UTC, 147.8s)
- **Result:** `Executed 1377 tests, with 11 tests skipped and 2 failures (0 unexpected)`
  - The 2 failures are the same `AXUIElementCreateApplication(getpid())` self-pid walks blocked by the locked screen (`AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl`: "usage: no controls or text materialized"; `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`: every surface `0 AX controls`). Every other suite passed, including all six new relay-6 tests.
  - 1377 vs relay 5's 1370: +4 from `ClipboardImageMemoryTests` / `ClipboardRowReuseTests`, +1 from `IslandPageStateConsistencyTests`, +1 from `SettingsTests`, +1 from `DropRecipeSurfaceTests` (one added test each in the last two, the other suites unchanged).

## Area E — further app-changing work

- **R5-21: Drop Recipes window large-type fit: the drop zone grows instead of clipping its prompt, and the recipe summary and destination stack instead of truncating.**
  - **What changed:**
    - `DropRecipeDropZone` (`Sources/DroppyApp/Views/Transform/DropRecipeWorkflowComponents.swift`) drew its two-line prompt and hint as an overlay on a shape with a fixed 96/110pt height. At accessibility type that clipped the prompt to "Drop PNG or JPEG files for Web Screen…" on one ellipsised line. It is now a `ZStack` with `.frame(minHeight: 96/110)` and `fixedSize(horizontal: false, vertical: true)` on both texts, so the dashed zone keeps its reference height at the default scale and grows with the content.
    - The recipe selector's second row (`Sources/DroppyApp/Views/Transform/DropRecipesQuickView+Support.swift`) put `shortSummary` and the destination path on one `HStack`, so at large type both truncated ("≤1600 px · JPEG · -w…", "missing…stination"). A `ViewThatFits(in: .horizontal)` keeps the one-row layout at the default scale and stacks the two facts (each with its own line) when they no longer fit.
  - **Before / After visual renders (`drop-recipes-run-validation-light.png`, 420×520 window):**
    - Before: `build/relay6-review/r6-4-full-xlarge/drop-recipes-run-validation-light.png`; after: `build/relay6-review/r6-5-full-xlarge/drop-recipes-run-validation-light.png`. The recipe row now reads "≤1600 px · JPEG · -web" and "missing-drop-recipe-destination" in full on separate lines, and the drop prompt wraps to "Drop PNG or JPEG files for Web …" instead of ellipsising mid-word.
  - **Verification:** `DropRecipeSurfaceTests|DropRecipeTests|DropRecipeHistoryTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 19/19 passed, including new `testDropZoneGrowsPastItsReferenceHeightAtLargeType` (fitting height ≥110 at 1.0 and > +20pt at 1.47).

- **R5-22: The next-school-day preview's time gutter scales with Dynamic Type instead of wrapping "11:30" onto two lines.**
  - **What changed:**
    - `IslandDayList.nextDayPreview` (`Sources/DroppyApp/Views/IslandDayList.swift`) drew each lesson's start time in a fixed 38pt column with no line limit. At accessibility type "11:30" and "14:00" needed more room and wrapped to "11:3" / "0" and "14:0" / "0". The width now comes from the pure `lessonTimeColumnWidth(scale:)` (38 × scale) and the text is `.lineLimit(1)`.
  - **Before / After visual render (`today-after-school.png` at xlarge):**
    - Before: `build/relay6-review/r6-5-full-xlarge/today-after-school.png`; after: `build/relay6-review/r6-6-full-xlarge/today-after-school.png`. "11:30" and "14:00" sit on one line in their column; the default render keeps the 38pt gutter.
  - **Verification:** `IslandTodaySurfaceTests|HomeworkScheduleTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 29/29 passed, including new `testNextDayPreviewTimeGutterScalesWithType`.

- **R5-23: The Pulse launcher and the Clips classic list join the snapshot matrix, and the launcher's fixture rows survive a field write-back.**
  - **What changed:**
    - Added `SnapshotRenderer+Launcher.swift`: `launcher.png` renders `LauncherView` from fixed `LauncherCandidate` rows (apps, a settings pane, a file, a clip) in its own preferences domain — no Spotlight query, no real clipboard, no desktop — at 640×460 in both the default and xlarge passes. This surface had no render before.
    - `LauncherCenter.seedForPreview(sections:query:)` now also disables live searching. A focused `TextField` can write its binding back (the same query), which used to start a real search — settings-only rows first, then Spotlight — and replace the fixture mid-render.
    - `clips-list.png` renders `IslandClipboardView(layoutOverride: "Classic")` from the same Clips fixtures as `clips-page.png`, so the second layout is reviewed at both scales too.
  - **Renders:** `build/relay6-review/r6-8-default/{launcher,clips-list}.png` and `r6-8-xlarge/{launcher,clips-list}.png` — header, grouped rows, footer hints and the classic list rows all fit at accessibility type (the launcher's last group is simply below the scroll, as in the app).
  - **Verification:** `LauncherTests` — 41/41 passed, including new `testLauncherPreviewFixtureSurvivesAFieldWriteBack`.

## Measurements after relay 6 (release, isolated routes)

- **Island open** (measured on R5-22's release build; `scripts/probe-open-latency.py`, 40 opens, `DROPPY_OPEN_PROBE_ISOLATED=1`): `island-opened` p50 0.68 ms / p95 1.05 ms; `island-open-committed` p50 **3.74 ms** / p95 **5.69 ms** / max 7.03 ms. Previous isolated run (`open-latency-relay3-isolated.json`): committed p50 6.06 / p95 7.89 / max 120.1. Artifact: `docs/measurements/open-latency-relay6.json`. No open-path work was needed; this is the "no problem found" line for that part of Area A.
- **Island page switches** (measured on R5-22's release build; `scripts/probe-page-switch-run.sh release 3`, n=333, 56 pairs, 0 mismatched commits): mean **7.60 ms**, p50 **6.69 ms**, p95 **13.59 ms**, max 33.68 ms — versus relay 5's `mean 12.42 / p50 10.94 / p95 22.75 / max 47.79` on the same isolated route. Slowest pairs are still the three school pages → Music (agents→shelf p95 28.7 ms), all well inside the 100 ms target. Artifact: `docs/measurements/page-switch-relay6.json`.

- **R5-24: The Local Account sync footnote gets the page's horizontal inset.**
  - **What changed:** the footnote under Settings › Local Account (`Sources/DroppyApp/Views/Settings/SettingsLocalAccountPane.swift`) was a bare `Text` at the section level, so it ran edge-to-edge while every other footnote sits at `DroppyUI.Space.m`. It now has that inset and `fixedSize(horizontal: false, vertical: true)`.
  - **Before / After visual render (`settings-local-account.png` at xlarge):**
    - Before: `build/relay6-review/r6-8-xlarge/settings-local-account.png` (first line starts at the pane's left edge and is cut at the right edge); after: `build/relay6-review/r6-9-settings-xlarge/settings-local-account.png` (both lines inset and fully readable). The default pane gets the same correction.

- **R5-25: The New agent / Hand to… tool chips keep the full "Claude Code" at large type instead of truncating to "Claude C…".**
  - **What changed:** the tool chips in `AgentLaunchSheet` and `NoteHandoffChooser` (`Sources/DroppyApp/Views/AgentLaunchSheet.swift`, `Sources/DroppyApp/Views/NoteHandoffChooser.swift`) let their labels truncate when the three-chip row ran out of width at accessibility type. The labels now have `.lineLimit(1)` and `.minimumScaleFactor(0.85)`, so the row keeps one line and shrinks the longest name just enough instead of ellipsising it.
  - **Before / After visual renders (xlarge):**
    - `notch-agents-new.png` (before: `build/relay6-review/r6-8-xlarge/notch-agents-new.png`; after: `build/relay6-review/r6-10-agents-xlarge/notch-agents-new.png`): "Claude C…" → "Claude Code".
    - `notch-agents-handoff.png` (after: `build/relay6-review/r6-10-agents-xlarge/notch-agents-handoff.png`): both chips ("Claude Code", "OpenCode") render in full.
  - **Verification:** `Agent*Tests|NotesTests|NoteHandoffTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 142/142 passed in 10.85s.

- **R5-26: The "Done for today" strip grows with Dynamic Type, and a lesson-free day scrolls instead of overflowing into the day navigation.**
  - **What changed:**
    - `doneStrip` (`Sources/DroppyApp/Views/IslandDayList+Strips.swift`) drew its three lines (DONE FOR TODAY / subject / "Tomorrow · 8:30") in a fixed 44pt box. At accessibility type the content was ~55pt, so it overflowed upward and covered the bottom of the day-navigation chevrons. The height now comes from `IslandDayList.doneStripHeight(scale:)` (44 × scale, `minHeight`).
    - The lesson-free branch of `IslandDayList.body` (`Sources/DroppyApp/Views/IslandDayList.swift`) — notes due, "No school on …", and the next school day's preview — was a plain `VStack` with no scroll, so at large type it could overflow the card the same way. It is now a `ScrollView` with the same bottom fade as the timetable, and the inner frame no longer claims infinite height.
  - **Before / After visual renders (xlarge):**
    - `today-done-for-today.png` (before: `build/relay6-review/r6-8-xlarge/today-done-for-today.png`; after: `build/relay6-review/r6-12-full-xlarge/today-done-for-today.png`): the strip sits below the chevrons with its full three lines, and the lessons below scroll.
    - `today-after-school.png` (after: `build/relay6-review/r6-12-full-xlarge/today-after-school.png`): notes, "No school on Thursday" and the three-line next-day preview fit below the navigation and scroll if they grow.
  - **Verification:** `IslandTodaySurfaceTests|HomeworkScheduleTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 23/23 passed, including new `testDoneForTodayStripHeightScalesWithType`.

- **R5-27: Antigravity task titles wrap to two lines and the task column widens at large type.**
  - **What changed:** the Antigravity panel's 135pt task column (`Sources/DroppyApp/Views/AntigravityTasksView.swift`) truncated every title to "Review the c…", "Polish the w…" at accessibility type. The column is now `135 × min(typeScale, 1.3)` and a task title takes a second line there (`lineLimit` 1 at the default scale, 2 from 1.2×, with `fixedSize` vertical so it wraps instead of clipping); the row's `minHeight` follows the same capped scale. The default layout is unchanged.
  - **Before / After visual renders (`notch-antigravity-progress.png` / `-usage.png` at xlarge):**
    - Before: `build/relay6-review/r6-12-full-xlarge/notch-antigravity-progress.png`; after: `build/relay6-review/r6-13-xlarge/notch-antigravity-progress.png`. "Review the c…" → "Review the checkout changes", and the other two tasks read in full; the detail pane keeps enough width for the step text.
  - **Verification:** `Antigravity*Tests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 17/17 passed.

- **R5-28: Clearing or removing clips drops their decoded thumbnails, and the localisation gate skips snapshot fixtures as its own comment intends.**
  - **What changed:**
    - `ClipThumbnailStore.forget(paths:)` (`Sources/DroppyApp/Views/ClipThumbnails.swift`) removes cached bitmaps and in-flight loads for paths that leave the history, and clears the same paths from `ClipArtworkMemo` (the synchronous first-frame mirror). `ClipboardService.removeItem` forgets that clip's files; `clearAll` forgets every unpinned clip's files, so pinned clips that stay visible keep their thumbnails while a cleared history releases the decoded copies immediately. A clip restored by Undo simply decodes again from disk.
    - `LocalizationTests.testNoHardCodedUserFacingLiteralsInViews` now skips `SnapshotRenderer*` files, matching its comment ("snapshot fixtures are never seen by users"). The new launcher fixture (R5-23) had tripped it with `title: "Droppy Local"` and similar fixture strings; this is a gate fix, not a localisation change.
  - **Verification:** `ClipboardImageMemoryTests` — 5/5 passed, including new `testClearAllForgetsUnpinnedThumbnailsButKeepsPinnedOnes`; `LocalizationTests|ClipboardRowReuseTests|ClipAvailabilityTests|ClipsAuditTests|ClipsFeatureTests|ClipboardParityTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 56/56 passed.

## Full debug suite (after R5-21 … R5-28)

- **Command:** `swift test` (2026-12-10 04:23:59 – 04:26:18 UTC, 138.6s)
- **Result:** `Executed 1382 tests, with 11 tests skipped and 2 failures (0 unexpected)` — only the two screen-lock AX-tree walks (`AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl`, `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`); every other suite passed. The intermediate run had one extra failure (`LocalizationTests` flagging the new launcher fixture strings); R5-28 fixed the gate by skipping `SnapshotRenderer*` files, as its own comment already said.

- **R5-29: The Files batch-action strip gets a snapshot with a real selection, and its Review label stays on one line at large type.**
  - **What changed:** `files-selection-actions.png` (`SnapshotRenderer+ClipsFiles.swift`) renders `IslandFilesView` with `initialSelectionOrder` (a real selection, not just the preview highlight) and a fixture recipe store, so the action strip — previously never in the matrix — is reviewed at both scales. At accessibility type its "Review in Drop Recipes" label wrapped to two lines inside the one-line strip; the label is now `.lineLimit(1)` with `minimumScaleFactor(0.8)`.
  - **Before / After visual renders:** before: `build/relay6-review/r6-14-xlarge/files-selection-actions.png` (the label on two lines); after: `build/relay6-review/r6-15-xlarge/files-selection-actions.png` ("1 selected · Choose recipe · Review in Drop Recipes · Clear" on one line). The default render is unchanged.
  - **Verification:** `IslandFilesViewTests|DropRecipeFileTray*|LocalizationTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 49 run, 1 skipped (environment-gated), 0 failures in 12.918s.

## Final full debug suite (after R5-29)

- **Command:** `swift test` (2026-12-10 04:31:38 – 04:34:00 UTC, 141.8s)
- **Result:** `Executed 1382 tests, with 11 tests skipped and 2 failures (0 unexpected)` — the same two screen-lock AX-tree walks; every other suite, including all 14 relay-6 tests, passed.
- **Renders:** the final default and xlarge scene sets are `build/relay6-review/final-default/` and `build/relay6-review/r6-15-xlarge/` (77 scenes each; the launcher and files-selection scenes bring the count from 75).
- **Bundle gate:** `scripts/bundle.sh` succeeded after R5-29 — release build 124.5s, `build/Droppy Local.app` re-signed and bundled (`built build/Droppy Local.app (release)`). Not installed or launched; the installed copy and the owner's real hook settings were not touched.

## Relay 6 continuation — second pass

- **R5-30: Keyboard path for Clips: ⌘F focuses the search, and Escape clears a live search before it leaves the field.**
  - **What changed:**
    - `IslandClipboardView.searchField` (`Sources/DroppyApp/Views/IslandClipboardView+List.swift`) now handles Escape with `.onKeyPress(.escape)`: a non-empty `searchQuery` is cleared and the field keeps focus; an empty query resigns focus. Once the field is no longer focused, the next Escape reaches the island root's cancel handler (R5-19) and collapses the island, so Escape no longer throws away a search mid-typing. The decision is the pure `IslandClipboardView.escapeAction(query:)` (`clearQuery` / `resignFocus`).
    - Added a hidden, non-focusable ⌘F key-equivalent button in the page background (`Sources/DroppyApp/Views/IslandClipboardView.swift`) that calls `island.makeKey()` and focuses the search field — the same pattern the Notes page's ⌘F uses. Clips did not autofocus by default, so keyboard-only use previously had to click the field.
  - **Verification:** `ClipboardRowReuseTests` — 5/5 passed, including new `testEscapeInTheClipSearchClearsTheQueryFirst` (hosts the real view, focuses its `NSTextField`, sends Escape, asserts the query cleared) and `testCommandFFocusesTheClipSearchField` (asserts ⌘F is handled and the field's editor becomes first responder); `ClipboardSearchTests|ClipsAuditTests|ClipsFeatureTests|ClipAvailabilityTests|KeyboardFocusAuditTests|Relay5AccessibilityAndKeyboardTests.testRemainingIslandPagesAndSettingsPanesHaveValidKeyViewLoops|LocalizationTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 66/66 passed in 27.26s.

- **R5-31: Droplet Store rows let the blurb take a second line and grow the "New" chip at accessibility type.**
  - **What changed:** `DropletRow` (`Sources/DroppyApp/Views/Settings/DropletStorePane.swift`) truncated every blurb to one line ("Mute and share without leaving y…") and drew the "New" chip in a fixed 15pt capsule. `DropletStoreLayout.blurbLineLimit(scale:)` now allows a second line from 1.2× (with `fixedSize` vertical so it wraps), and `newChipHeight(scale:)` is 15 × scale, so the scaled caption fits. The default row is unchanged.
  - **Before / After visual render (`settings-droplet-store.png` at xlarge):**
    - Before: `build/relay6-review/r6-13-xlarge/settings-droplet-store.png`; after: `build/relay6-review/r6-31-settings-xlarge/settings-droplet-store.png`. Meetings reads "Mute and share without leaving / your work" in full and the "New" chips are tall enough for their captions; the pane scrolls as before.
  - **Verification:** `SettingsTests|LocalizationTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 104/104 passed, including new `testDropletStoreRowLayoutFollowsTypeScale`.

- **R5-32: The Basket window scales with Dynamic Type, and the Basket joins the snapshot matrix.**
  - **What changed:**
    - `BasketPanel.fullSize` (`Sources/DroppyApp/Views/Basket/BasketWindowController.swift`) was a fixed 264×180, sized for the default scale. At accessibility type the tile names were cut by the well and "Drag all" showed "Dra…". It is now `264×180 × min(max(typeScale, 1), 1.5)`, read whenever the panel is presented, unfolded or tucked; the 56pt tucked state stays fixed. The Intro window already scales this way.
    - Added `SnapshotRenderer+Basket.swift`: `basket-files.png` renders `BasketView` from three fixed files in its own preferences domain at the panel's real size, and `basket-tucked.png` renders the tucked state. The Basket had no snapshot coverage before.
  - **Before / After visual renders (xlarge):**
    - `basket-files.png` (before: `build/relay6-review/r6-32-xlarge/basket-files.png`, 264×180 with names clipped and "Dra…"; after: `build/relay6-review/r6-33-xlarge/basket-files.png`, 389×265 with "Drag all" and all three names legible). The default render stays 264×180 (`build/relay6-review/r6-32-default/basket-files.png`).
  - **Verification:** `BasketFeatureTests|BasketAuditTests|FloatingTrayTests|TrayRelinkHarnessTests|TrayMoveRecoveryTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 84 run, 4 skipped (environment-gated), 0 failures in 13.94s, including new `testBasketWindowSizeFollowsTypeScale`.

- **R5-33: The Share and Transform sheets join the snapshot matrix, and the Share sheet scales with Dynamic Type.**
  - **What changed:**
    - Added `SnapshotRenderer+Sheets.swift`: `share-sheet.png` renders `ShareSheet` from its fixed items, and `transform-sheet.png` renders `TransformSheet` from a temporary PNG. Neither sheet had a render before.
    - `ShareSheet` (`Sources/DroppyApp/Views/Share/ShareSheet.swift`) was a fixed 360pt wide inside a fixed 396×430 floating panel. At accessibility type the subtitle truncated ("…send it your w…") and the file list showed barely one row (the second row was sliced at the scroll edge). `ShareSheet.sheetWidth(scale:)` now scales the sheet (capped 1.5×) and `SharePanelController.contentSize(scale:)` wraps it with the same cap, so the panel grows with the type size. The default 396×430 is unchanged. `TransformSheet` needed no change: its grid already scrolls and its footer wraps.
  - **Before / After visual renders (xlarge):**
    - `share-sheet.png` (before: `build/relay6-review/r6-34-xlarge/share-sheet.png`, 360×420 with the truncated subtitle and a sliced second row; after: `build/relay6-review/r6-35-xlarge/share-sheet.png`, 565×632 with the full subtitle and all three rows). Default (`build/relay6-review/r6-35-default/share-sheet.png`) is unchanged.
    - `transform-sheet.png` at xlarge (`build/relay6-review/r6-35-xlarge/transform-sheet.png`): header, grid sections and the two-line footer note render cleanly; the grid scrolls.
  - **Verification:** `ClipShareTests|Relay5AccessibilityAndKeyboardTests.testModalsAndSheetsSupportEscapeCancelDismissal|LocalizationTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 38 run, 1 skipped (live-picker gate), 0 failures in 17.8s, including new `testShareSheetAndPanelScaleWithType`.

- **R5-34: The Homework list is lazy; a term's worth of assignments no longer builds every row on first layout.**
  - **What changed:** `IslandHomeworkView+Rows.swift` drew its sections and rows in a plain `VStack` inside the `ScrollView`, so the first layout built all 300 rows. It is now a `LazyVStack`; the section headers, task rows and the Done rows are direct lazy children, and the existing `.listMotion` transitions are unchanged.
  - **Before / After measurement** (new `HomeworkDetailUITests.testHomeworkPageBuildsThreeHundredAssignmentsInsideAFrameBudget`, hosted offscreen at 460×page height):
    - 300 assignments: **906.11 ms → 268.93 ms** first layout (3.4× faster; 280/269 across runs).
    - Baseline in the same test: empty page 12.4 ms; 50 assignments 30.8 ms — a realistic term now builds in one or two frames.
  - **Verification:** `Homework*|IslandTodaySurfaceTests|Pass22HomeworkFreshnessTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests|DesignTokensTests` — 78/78 passed in 16.6s.

- **R5-35: Notes search measured over 500 notes; inside budget, guard added (no code change needed).**
  - **Measurement:** `NoteText.matches` over 500 notes (title, body, checklist, tags) with a two-word query: **7.23 ms per keystroke** (20 passes, 144.7 ms), well inside a frame. The empty-query path returns before folding, so an idle Notes page pays nothing. No optimisation was warranted; `NotesTests.testNotesSearchOverFiveHundredNotesStaysInsideAFrameBudget` now guards the 25 ms/keystroke budget.
  - **Verification:** `NotesTests|NoteDateTests|NoteHandoffTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 61/61 passed in 12.72s.

- **R5-36: The Settings window no longer rebuilds on every clipboard capture.**
  - **What changed:** `SettingsRootView` observed `ClipboardService.shared` only for the Clipboard pane's toolbar pause toggle, so every copy while Settings was open invalidated the whole window (sidebar + the visible pane). The toggle is now a small `ClipboardPausedToggle` (`Sources/DroppyApp/Views/Settings/SettingsRootView.swift`) that observes the service itself; the root no longer observes it, and on any other pane a capture is a no-op for the window. This is the same redraw isolation the island already uses for player-driven pieces.
  - **Before / After measurement** (new `SettingsRedrawTests.testClipboardPublishesDoNotRebuildTheSettingsWindowOnAnotherPane`: a hosted 1050×700 Settings window on the General pane, 12 clipboard publishes via `objectWillChange`, one run-loop turn and layout each):
    - Before: median **7.67 ms**, max 18.23 ms.
    - After: median **1.55 ms**, max 3.75 ms (−80% median). The 6 ms budget guards the isolation.
  - **Verification:** `SettingsTests|SettingsWiringTests|Clipboard*|LocalizationTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests|KeyboardFocusAuditTests` — 212/212 passed in 41.3s.

## Full debug suite (after R5-30 … R5-36)

- **Command:** `swift test` (2026-12-10 05:18:15 – 05:21:36 UTC, 199.8s)
- **Result:** `Executed 1390 tests, with 11 tests skipped and 2 failures (0 unexpected)` — the same two screen-lock AX-tree walks; every other suite passed.

- **R5-37: One policy for "large type" and the floating-window cap.**
  - **What changed:** the 1.2× threshold (second lines, the menu chevron giving way) and the 1.5× cap for windows that grow with Dynamic Type were copied in six places. `DroppyUI.isLargeType(scale:)` and `DroppyUI.windowScale(_:)` (`Sources/DroppyApp/Design/DroppyDesign+Type.swift`) now hold both policies; `AntigravityTasksView`, `DropletStoreLayout`, `CommandCenterTiles`' output chevron, `BasketPanel.fullSize`, `ShareSheet.sheetWidth` and `SharePanelController.contentSize` use them. No geometry changes.
  - **Verification:** `DesignTokensTests|SettingsTests|ClipShareTests|BasketFeatureTests|Antigravity*|CommandCenterTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 179 run, 1 skipped, 0 failures in 39.3s, including new `testLargeTypeThresholdAndWindowScaleCap`.

- **R5-38: `FlowChips` is shared design code, the Clips type-filter row uses it, and the filter row joins the snapshot matrix.**
  - **What changed:** the wrapping `Layout` lived inside `NoteEditorCard.swift`; it is now `Sources/DroppyApp/Design/DroppyLayouts.swift` and the Clips type filters use it too (`IslandClipboardView+List.swift`). The four current filter types already fit one row at accessibility type; the wrapping layout means a future type cannot clip the row. Added `showFiltersOverride` (the same test/snapshot seam as `layoutOverride`/`showSourceOverride`) and `clips-filters.png`, which renders the type-filter row from the Clips fixtures at both scales — the row had no snapshot coverage because type filters are off by default.
  - **Renders:** `build/relay6-review/r6-38-default/clips-filters.png` and `r6-38-xlarge/clips-filters.png` — the four pills (All / Images / Files / Code) render at both scales above the card grid.
  - **Verification:** `DesignTokensTests|NotesTests|ClipboardRowReuseTests|ClipboardSearchTests|ClipsAuditTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 69/69 passed, including new `testFlowChipsWrapsPastTheAvailableWidth` (six 80pt chips in 300pt wrap to two rows).

- **R5-39: The populated AX audit no longer flakes on a slow host swap; both AX suites are green with the screen unlocked.**
  - **What changed:** `Relay5AccessibilityAndKeyboardTests.auditAXLabels` reused one offscreen `NSHostingView` for 15 surfaces and stopped as soon as any AX window existed. Swapping the root view leaves the AX server catching up, so one surface per run — a different one each time — read as "0 AX controls". The audit now polls the window and its tree together (up to 2s) until controls appear; every audited surface except `droplet-detail` has at least one, so a genuinely empty surface still reports 0. This is a test-harness fix, not an app change.
  - **Result:** the populated AX audit passed three consecutive runs (2.4–2.8s each); `AccessibilityAuditTests|Relay5AccessibilityAndKeyboardTests` — 4/4 passed in 35.5s with `CGSSessionScreenIsLocked` absent. The R5-19 "known block" is resolved: both AX-tree walks now pass, including every surface touched by R5-15 … R5-38.

## Final full debug suite (after R5-39, screen unlocked)

- **Command:** `swift test` (2026-12-10 05:47 – 05:50 UTC, 198.9s)
- **Result:** `Executed 1392 tests, with 11 tests skipped and 0 failures (0 unexpected)` — **fully green**, including both AX-tree walks (`AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl` and `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`) with `CGSSessionScreenIsLocked` absent. This is the first 0-failure full run of relay 6 and it covers every change from R5-15 to R5-39.
- **Final renders:** `build/relay6-review/final2-default/` and `final2-xlarge/` — 82 scenes each (plus the Transform sheet's fixture PNG): the island pages, Settings panes, player, menu, launcher, Basket (files + tucked), Share and Transform sheets, Drop Recipes, Clips filter row, and the Files batch strip.
- **Final bundle gate:** `scripts/bundle.sh` succeeded after R5-39 (release build 325.1s; `build/Droppy Local.app` re-signed and bundled). Not installed or launched; the installed copy and the owner's real hook settings were not touched.

- **R5-40: The populated AX audit covers the Basket, Transform sheet and Drop Recipes; the tucked Basket gets a real label.**
  - **What changed:** the audit now hosts four more surfaces — `basket-files`, `basket-tucked`, `transform-sheet` and `drop-recipes` — built from the harness's own store, temp PNG and recipe fixtures. It immediately found a real gap: the tucked Basket (the 56pt pill that waits on screen) was a bare SF Symbol plus a count with no accessibility element. `BasketContent.tucked` is now one element labelled "Basket, N files" (new catalog key, en + pt-PT "Basket, %lld ficheiros"). `AXAuditResult` also counts any titled/described element, so the passive tucked surface is checked for a label instead of being exempted outright.
  - **Verification:** `Relay5AccessibilityAndKeyboardTests|AccessibilityAuditTests` — both AX suites pass with the four new surfaces; `LocalizationTests|BasketFeatureTests|BasketAuditTests|FloatingTrayTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 61/61 passed in 65.5s.

- **R5-41: Every Settings pane is AX-audited, and its 78 unlabeled switches now have names.**
  - **What changed:** added `Relay5AccessibilityAndKeyboardTests.testSettingsPanesExposeAccessibilityLabels`, which hosts every `SettingsRoute` pane at 704×900 and runs the same label audit as the island pages. It found **78 unlabeled `AXCheckBox` switches** across General, Account, Shelf, Basket, Clipboard, Live Activities, Droplets, Integrations and Lock screen: a `Toggle("", …).labelsHidden()` has no AX title of its own.
    - `SSwitch` now takes the row's title as its accessibility label, and `SToggleRow` passes it; the direct `SSwitch` rows (Launch at login, Stay awake, Auto-expand) pass theirs.
    - The one-off switches got explicit labels: Parity droplets (`row.title`), Clipboard › Encrypt history, the Shelf and Basket toolbar switches, and Lock screen › Lid-closed awake.
    - Audio Control is exempted from the "0 controls" rule only: it reads output devices off-main and can be a text-only "no output devices" state in a test process; its controls are audited through the droplet detail sheet and the Sound output menu.
  - **Verification:** the new Settings-pane audit passes for all 17 routes; `Relay5AccessibilityAndKeyboardTests|AccessibilityAuditTests|SettingsTests|SettingsWiringTests|KeyboardFocusAuditTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 124/124 passed in 67.8s.

- **R5-42: The AX audit releases its shared host, so it no longer starves later tests.**
  - **What changed:** the audit tests share one offscreen `NSHostingView`; after R5-41 the last Settings pane stayed mounted in it, still observing shared services — the Converter pane watches `DropRecipeSession.shared`, the same session the Basket planning test measures. In the full run that made `BasketFeatureTests.testBasketReviewPlanningMainActorResponsiveness` see a 0.35s main-actor stall against its 0.05s budget (it passed alone). `releaseSharedHost()` now swaps the root for `EmptyView`, orders the window out, drops the content view and clears the static in every audit test's `defer`.
  - **Verification:** `Relay5AccessibilityAndKeyboardTests` — 4/4 in 27.0s; full `swift test` after the change — **1393 run, 11 skipped, 0 failures** in 221.3s (2026-12-10 06:18 – 06:22 UTC), including the Basket responsiveness test.

- **R5-43: The AX audit covers the Files batch strip and both agent launch sheets; their task field and worktree switch get names.**
  - **What changed:** added `files-selection` (a real selection through `initialSelectionOrder`, so the batch action strip is in the tree), `agent-launch` and `agent-handoff` to the populated audit. It found two unlabeled controls in both sheets: the task `TextField` (empty label with only a prompt) and the "Run in its own worktree" `Toggle` (its title is drawn inside the label closure, so the AX checkbox had none). `AgentLaunchSheet` now labels both.
  - **Verification:** the populated audit passes with the three new surfaces; `Relay5AccessibilityAndKeyboardTests|AccessibilityAuditTests|Agent*|NotesTests|NoteHandoffTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 164/164 passed in 62.3s.

## Final full debug suite (after R5-43)

- **Command:** `swift test` (2026-12-10 06:33 – 06:36 UTC, 199.7s)
- **Result:** `Executed 1393 tests, with 11 tests skipped and 0 failures (0 unexpected)` — fully green, including the expanded populated AX audit (island pages, Files batch strip, both agent launch sheets, Basket, Transform, Drop Recipes, lock view), the all-Settings-panes AX audit and the flaky-host isolation fix.
- **Final bundle gate (after R5-43):** `scripts/bundle.sh` succeeded — release build 206.0s, `build/Droppy Local.app` re-signed and bundled. Not installed or launched; the installed copy and the owner's real hook settings were not touched.

- **R5-44: The AX audit now catches unlabeled sliders; five Settings sliders get names, and the island's Escape/field interaction is guarded end to end.**
  - **What changed:**
    - The audit previously exempted `AXSlider` because its value is readable; but a value is not a name ("40%" says nothing). It now flags a slider with no title/description. That found five: Shelf › collapse delay, Basket › shake sensitivity, Clipboard › history limit and Converter › Drop Recipes quality. `SSliderRow` applies the row's title plus the formatted value; the Drop Recipes quality slider (`DropRecipesSection.swift`) does the same.
    - Added `notes-expanded` and `note-handoff` surfaces to the populated audit (the Notes page's in-place editor through the same `previewExpanded` seam the snapshots use, and the `HandoffChooser` sheet). Both pass without changes.
    - Added `testEscapeInTheClipSearchClearsTheQueryWithoutClosingTheIsland`, which hosts the real `NotchHUDView` on Clips, focuses the search `NSTextField`, and sends Escape through the window: the query clears and the island stays open. This proves R5-19's root cancel key equivalent does not preempt a focused field's own Escape.
  - **Verification:** both AX audits pass with the stricter slider rule and the two new surfaces; `Relay5AccessibilityAndKeyboardTests|AccessibilityAuditTests|SettingsTests|NotesTests|DropRecipe*|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 263 run, 2 skipped, 0 failures in 126.1s.

## Final full debug suite (after R5-44)

- **Command:** `swift test` (2026-12-10 06:53 – 06:56 UTC, 144.4s)
- **Result:** `Executed 1394 tests, with 11 tests skipped and 0 failures (0 unexpected)` — fully green with the stricter slider rule, the Notes-editor/handoff audit surfaces and the integrated Clips-search Escape test.

- **R5-45: The Command Center's System and Tools pages join the snapshot matrix; large-type tiles no longer clip their own content.**
  - **What changed:**
    - `CommandCenterBoard`/`MenuBarPopupView` accept an `initialPage`/`commandCenterPage`; `menu.png` now renders Playback, `menu-system.png` and `menu-tools.png` render the other two boards. Those pages had never been rendered, and at accessibility3 they were badly clipped: "Mac may sleep" and the Bluetooth note overflowed their cards, the duration menu showed "Indef…", the Brightness/Timers tiles were cut at the viewport edge and "Pulse" truncating to "Pul…" beside its badge.
    - `CommandCenterMetrics.rowPitch(scale:)` adds a 1.35× wrapping factor from 1.2× (the tile width stays fixed while text scales, so lines multiply); below 1.2 the reference pitch is exact. `tileAreaHeight` uses it.
    - `StayAwakeCommandTile` limits its status to two scaled lines and its detail to one; the duration menu becomes a timer glyph at large type (new "Stay awake duration" AX label/value, en + pt-PT catalog key). `ConnectivityCommandTile`'s Bluetooth note takes two scaled lines beside the camera button. `CommandTileFrame`'s title gets `minimumScaleFactor(0.8)` so "Pulse" fits beside its badge.
  - **Before / After visual renders (xlarge):**
    - `menu-system.png` (before: `build/relay6-review/r6-45-xlarge/menu-system.png`, overflowing text and clipped tiles; after: `build/relay6-review/r6-47-xlarge/menu-system.png`, "Mac may sleep" two lines, timer glyph, "No assertion" one line, Wi-Fi + two-line Bluetooth note + camera button, Brightness 80% + bar + note all inside their cards).
    - `menu-tools.png` (before: `build/relay6-review/r6-45-xlarge/menu-tools.png`; after: `build/relay6-review/r6-47-xlarge/menu-tools.png`, "Pulse" full beside the badge, Screenshots and Timers complete). `menu.png` Playback stays unclipped with the taller row pitch.
  - **Verification:** `CommandCenterTests|LocalizationTests|DesignTokensTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 61/61 passed, including new `testLargeTypeTileRowsGrowFasterThanTheText`.

- **R5-46: The System and Tools pages get their own taller tile grid, so all three tiles fit at the default type size too.**
  - **What changed:** R5-45's larger row pitch was global, but the actual System/Tools tiles are content-driven (~98pt at the default scale) while the board's viewport assumed 72pt rows, so the third tile (Brightness/Timers) was cut at the board's bottom at default size as well. `CommandCenterMetrics` is now page-aware: Playback keeps the reference 72pt pitch/196 cap; System and Tools use 100pt rows and a 220 cap (the xlarge 1.35× wrapping factor still applies). The board passes `selectedPage` to `boardHeight`, so the popup reserves the right height for each page.
  - **Before / After visual renders (default):**
    - `menu-system.png` (before: `build/relay6-review/r6-48b-default/menu-system.png`, the Brightness tile sliced by the board's bottom edge; after: `build/relay6-review/r6-49-default/menu-system.png`, all three tiles complete with the 100% bar and note).
    - `menu-tools.png` (before: `build/relay6-review/r6-48b-default/menu-tools.png`, the Timers tile cut; after: `build/relay6-review/r6-49-default/menu-tools.png`, Screenshots, Pulse and Timers complete). `menu.png` Playback keeps its 74pt cards unchanged.
  - **Verification:** `CommandCenterTests` — 32/32 passed; the exact default geometry test now also asserts the 202pt System/Tools viewport and their 100pt row pitch.

- **R5-47: The standalone AX audit retries under host load instead of declaring surfaces inaccessible.**
  - **What changed:** `AccessibilityAuditTests.audit` waited a single 2s budget for the AX server to expose the hosted window. Under a heavy host (that full run took 328s instead of 145s) 23 surfaces reported "no AX windows materialized" and the audit failed; the same test passed 15s standalone minutes later. It now polls up to 3s and, if the window still is not in the tree, retries once for another second before failing — the same slow-host allowance the Relay5 audit already had.
  - **Verification:** `AccessibilityAuditTests` — passed standalone in 15.3s after the change; the earlier full-run failure was the host/AX-server stall, not a surface.

## Final full debug suite (after R5-47)

- **Command:** `swift test` (2026-12-10 08:48 – 08:52 UTC, 188.9s)
- **Result:** `Executed 1395 tests, with 11 tests skipped and 0 failures (0 unexpected)` — fully green: the stricter slider rule, the Notes-editor/handoff/agent-sheet/Files-strip AX surfaces, the all-Settings-panes audit, the load-tolerant AX window budget, and the page-aware Command Center tile grids.
- **Final bundle gate (after R5-47):** `scripts/bundle.sh` succeeded — release build 145.0s, `build/Droppy Local.app` re-signed and bundled. Not installed or launched; the installed copy and the owner's real hook settings were not touched.

- **R5-48: The menu popup's System and Tools pages join the populated AX audit.**
  - **What changed:** `menu-system` and `menu-tools` surfaces now run the same label audit as the island pages. A reused audit host that had first rendered the Playback popup rendered these pages blank (0 controls, 0 labelled elements, 0 lit pixels), so each menu surface now gets its own host (`releaseSharedHost` before hosting). With that, both pages expose their controls (stay-awake switch, duration menu, Meetings, screenshot folder actions, timer transport) with labels and no issues. No app change was needed.
  - **Verification:** the populated audit passes with the two pages; `Relay5AccessibilityAndKeyboardTests|AccessibilityAuditTests|CommandCenterTests|LocalizationTests|LocalisationAndLoggingEnforcementTests|ReduceMotionEnforcementTests` — 58/58 passed in 44.7s.

- **R5-49: The Command Center board's height follows its measured tile content, and the list/focus layouts join the snapshot matrix.**
  - **What changed:** the board viewport was computed from a row-pitch guess (`72/100 × rows`), so any tile taller than the guess — the System/Tools cards, or the list layout's content-sized rows — was sliced at the board's bottom. `CommandCenterBoard` now measures the scroll content's height (a `PreferenceKey` behind a `GeometryReader`), uses the metric height only as the pre-measurement fallback and as the page/layout cap, and sizes the viewport to the real content up to that cap. The list layout gets its own full-width row pitch (74pt) and the viewport includes the 8pt gaps between rows; its cap is 280pt, enough for three rows at the default scale. `menu-system-list.png` and `menu-system-focus.png` render the System page in both layouts (the focus layout's horizontal tile strip intentionally shows the next tile's edge).
  - **Before / After visual renders:**
    - `menu-system-list.png` at default (before: `build/relay6-review/r6-50-default/menu-system-list.png`, Brightness sliced after "100%"; after: `build/relay6-review/r6-52-default/menu-system-list.png`, the full Brightness card and its note). xlarge list (`build/relay6-review/r6-52-xlarge/menu-system-list.png`) shows all three rows; the grid pages (`menu-system.png`, `menu-tools.png`) keep their full tiles at both scales. `menu.png` Playback is unchanged.
  - **Verification:** `CommandCenterTests` — 32/32 passed, with the corrected spacing-aware viewport values (single row 74, two grid rows 154, three list rows 240, System grid 210).

## Final full debug suite (after R5-49)

- **Command:** `swift test` (2026-12-10 09:28 – 09:31 UTC, 142.2s)
- **Result:** `Executed 1395 tests, with 11 tests skipped and 0 failures (0 unexpected)` — fully green with the measured Command Center board, the list/focus renders, and the expanded AX audits.
- **Final bundle gate (after R5-49):** `scripts/bundle.sh` succeeded — release build 96.9s, `build/Droppy Local.app` re-signed and bundled. Not installed or launched; the installed copy and the owner's real hook settings were not touched.

- **R5-50: Settings pane-switch latency measured; the banner art is cached and the release budget is guarded.**
  - **Measurement:** new `SettingsRedrawTests.testSettingsPaneSwitchLatency` hosts the real 1050×700 Settings window and switches every route, timing the committed frame. Release (`swift test -c release`): first visits — Clipboard **93.6 ms**, Live Activities **200.2 ms**, Converter 73.2, Droplets 66.3, Usage/Store/Shelf/Account 41–54, everything else ≤39; second visits — Clipboard **66.7 ms**, Live Activities **129.9 ms** (the `CloudBanner` art is cached after the first render; the rest is the pane's rows). Debug builds are several times slower and load-sensitive (630–1171 ms Clipboard, 834–1560 ms Live Activities), so the 250 ms assertion runs only in release; debug prints the numbers.
  - **Verification:** `SettingsRedrawTests` — 2/2 passed in release (2.3s, Clipboard redraw median 1.30 ms) and in debug (prints only).

## Final full debug suite (after R5-50)

- **Command:** `swift test` (2026-12-10 09:52 – 09:55 UTC, 147.5s)
- **Result:** `Executed 1396 tests, with 11 tests skipped and 0 failures (0 unexpected)` — fully green, including the Settings pane-switch measurement test (assertion release-only). The app code is unchanged since the R5-49 bundle, which remains the final bundle.
