# Merge handoff: main into relay8b/droppy-dec11 (in progress)

Status as of 2026-12-11: **mid-integration, tree does not compile yet.**
This document is the authoritative continuation guide. Read it before
touching the merge.

## Direction (owner-decided, do not revisit)

- **Main wins conflicted UI/product surfaces.** Main's two commits
  `f4102e1dc` + `a0476a0e3` (Usage/Settings/Transform redesign, 87 files,
  +14.6k/−4.3k) are the product base.
- **Relay's orthogonal work is re-applied on top** as deliberate small
  patches, never by resurrecting relay's extracted monolith parts.
- Owner authorized updating `/Users/ops/droppy` main directly once the
  merged state validates (full `swift test` green + `scripts/bundle.sh`).
  Local-only delivery: no push, no PR.

## Why mechanical merging failed (key lesson)

Relay split monoliths into `+`-extension files; main edited the same
monoliths inline. Hunk-level merge (`-X theirs`) then:
1. cleanly applied relay's *extractions* wherever main hadn't modified
   those exact lines — deleting methods from base files whose only
   surviving copies lived in relay's extension files, and
2. produced mixed files with duplicated/missing members where both sides
   edited the same type.

**Rule that falls out:** for any file both sides heavily edited, take
main's file *wholesale* (`git checkout main -- <file>`), then re-apply
relay additions. Never trust the hunk-mixed version of such a file.

## What has been done (commits on relay8b/droppy-dec11)

1. `22e79d115` — mechanical merge commit (-X theirs, main versions for
   the 5 modify/delete files).
2. `c8bbb5e81` — retired 45 relay extraction files duplicating main's
   monolith types; held 63 relay extension files out of the tree
   (copies in `/tmp/hold/…` — recreate if lost with
   `git show c8bbb5e81^:<path>`).
3. Uncommitted/next: `git checkout main --` applied to
   `Design/DroppyDesign.swift`, `Views/Settings/SettingsUsagePane.swift`,
   `Views/Settings/SettingsComponents.swift`, `Views/NoteEditorCard.swift`,
   `Views/IslandUsageView.swift`. Deleted `DroppyDesign+Layout/+Type/
   +Utilities` (main's design file already carries TextSize, snapped
   fonts, rSmall/rTile/rWindow/rPanel tokens, DroppyFonts). Restored
   `Windows/NotchPanel+Interaction.swift`,
   `Services/SystemStatsService+Network.swift`,
   `Services/SystemStatsService+PlatformReaders.swift` from hold — they
   are additive relay content main never had. Added
   `Design/DroppyDesign+TypeScale.swift` (orthogonal relay Dynamic Type
   machinery + captionFont/bodyFont/emphasisFont/titleFont wrappers used
   in ~90 files; additive only, verified no redeclaration of main tokens).

## Triage verdicts for held files (static analysis, method-name overlap
## against main's corpus — validated for Transform, treat as heuristic elsewhere)

- **PERMANENTLY RETIRED (main reimplemented the same subsystem):** all
  `DropRecipeSession+*`, `DropRecipeRecentSearchView+*`,
  `DropRecipesQuickView+*`, `DropRecipePreviewCard+Sections`,
  `CLIProxyParsers*`, `UsageReport{Aggregation,Parsing}`,
  `SettingsUsagePane+*`, `AgentMonitor+*Parsing` (mostly),
  `IslandAgentsView+Actions`, `AgentSessionSheet+Sections`,
  `IslandClipboardView+{Actions,Toolbar}`, `IslandNotesView+{Actions,Keyboard}`,
  `IslandHomeworkView+Rows`, `IslandFilesView+Rows`.
- **DropRecipeRelaunchProbe+***: relay test scaffolding. Main has its own
  `DropRecipeRelaunchProbe` type in `DropRecipesWindowController.swift`
  but the probe extensions target relay internals (FSProbeCounter etc).
  Default: retire with the probes; revisit only if roundtrip tests are
  reinstated.
- **RESTORED already:** NotchPanel+Interaction, SystemStatsService+Network,
  SystemStatsService+PlatformReaders, (+Layout restored then re-deleted
  as pure duplicate).
- **UNRESOLVED, need compile-driven judgement** (mixed overlap — probably
  contain relay row/body view content main's rewrite didn't absorb, or
  vice versa): `IslandClipboardView+{List,Rows}`, `IslandDayList+{Rows,Strips}`,
  `IslandFilesView+{Header,Selection}`, `IslandHomeworkView+Composer`,
  `IslandNotesView+{Composer,Sections}`, `IslandAgentsView` bits
  (`AgentSectionHeading`, `AgentsSymbol`, `AgentsEmptyState`,
  `AgentHowToRow`, `ConfirmationLine`, `StepLine`, `SheetButton` — small
  view helpers referenced 1–2 files each; check whether main's rewritten
  agents views already cover them before re-adding).
- `BasketContent` (was in relay `BasketView.swift`): referenced by 2
  surviving files — check `BasketView+Review.swift` and fix.

## Known remaining compile-error themes (from build3 mining)

- `Space`/`Palette`/`pane`/`test`/`detail`/`Motion` "no member" cascades:
  should collapse now that DroppyDesign.swift is pure-main. If they
  persist, they are relay-era member references main renamed — fix per
  call site or add small alias extensions.
- `reduceMotion` "invalid redeclaration": duplication *inside single
  types* in merge-mixed files; the wholesale-main checkouts should have
  cleared the design ones. Remaining ones: inspect the specific struct.
- `musicOutputPicker`/`showsOutputPicker`/`OutputPickerSheet` errors:
  the known ShelfMusicPage hazard. Relay split transport/queue/picker
  into extension files (now retired per main-wins); main rewrote
  ShelfMusicPage wholesale. Verify main's picker implementation is
  intact, then port relay's picker fixes as a fresh small patch:
  deterministic OutputPickerContent renders, non-greedy height
  (3 devices ≈ 92pt), row height scales with type (28→36.4pt), Escape
  closes picker not island. Original work in commit `0c818f266`.
- `pruneTranscriptCache`, `LapEdits` — relay agent-monitor additions
  (commit `9dd6eb536` transcript cache pruning). Re-apply as small patch
  against main's AgentMonitor.swift.
- `NetworkCounters`/`readRealBattery`/etc — fixed by SystemStats restore.

## Relay orthogonal fixes still to re-apply (small, deliberate patches;
## each had a focused green test pre-merge — see docs/handoff-relay8-dec11.md)

1. `6b30454a3` LyricsMemoryCache — `Services/Media/LyricsMemoryCache.swift`
   is self-contained (check if it survived — it was never in conflict);
   verify `LyricsService` still uses it, rewire if main rewrote the service.
2. `9290fbebe` launcher `.app`-bundle filter — small logic patch in
   launcher sources.
3. `9dd6eb536` agent transcript digest pruning.
4. Clipboard payload-footprint cap + `ClipAvailabilityStore` reconciliation
   perf (clip reconciliation bench harness exists in Tests).
5. Screenshot preview downscaling (`ImageDownsampler` survived in Design/).
6. `4886dae17` Schedule permission/loading renders (test-side).
7. Relay settings custom controls (DroppySwitchControl etc.) — ZERO
   references in merged tree because main's rewritten settings use
   standard controls. Do NOT re-add unless re-theming settings; document
   as deliberately dropped.

## Test suite state (not started)

- `swift test` compile will fail in many relay-era test files targeting
  superseded UI. Strategy: same compiler-driven triage — retire tests of
  superseded relay UI with a note here; keep orthogonal tests green.
- Main's own `CLIProxyServiceTests` (+903 lines) is authoritative for
  quota behavior — it must pass unmodified.
- Snapshot matrix infrastructure (SnapshotRenderer+*.swift files) survived
  in `Design/`; whether its fixtures compile against main's views is
  unknown. `scripts/render-a11y-matrix.sh` is the validator.

## Validation gates before touching /Users/ops/droppy

1. `swift build` clean.
2. `swift test` green (count and time it; pre-merge baseline 1419–1424
   tests, 11 skipped, ~213s).
3. `scripts/bundle.sh` → "Build complete!".
4. Only then: fast-forward/merge into `/Users/ops/droppy` main locally.
   No push.

## Progress checkpoint — app core compiles (2026-12-11)

Additional integration decisions made after the first compile iterations:

- `swift build` is green (`/tmp/merge-build-next4.log`, exit 0).
- Main was taken wholesale for the merge-mixed product surfaces:
  `IslandFilesView`, `IslandAgentsView`, `IslandHomeworkView`,
  `NoteEditorCard`, `FloatingPlayerPanel`, `ShelfMusicPage`,
  `IslandNotesView`, `IslandTodayView`, `IslandClipboardView`,
  `NotchHUDView`, `LauncherView`, `SettingsPanes`,
  `SettingsLiveActivitiesPane`, `ShareSheet`, `SharePanelController`, and
  `SettingsRootView`. This deliberately drops hunk-corrupted relay UI, not
  the relay ideas; orthogonal relay behaviour is re-added as small patches.
- Retired as proven duplicates of main's absorbed implementations:
  `BasketView+Review.swift`, `IslandClipboardView+Cards.swift`, and
  `DroppyLayouts.swift` (main's `NoteEditorCard` owns `FlowChips`).
- Additive relay seams restored already:
  - semantic colour tokens, Palette, spacing/motion additions, WCAG maths,
    `QuietLoadingState`, Increased Contrast-aware text/stroke tokens;
  - real Dynamic Type scaling in `DroppyUI.font/display/number` with the
    scale-1.0 output unchanged;
  - `CommandCenterContentHeightKey` measured tile-height sizing;
  - `nonisolated DropRecipeSession.isFileTrayBacked`;
  - agent transcript generation pruning (`pruneTranscriptCache`);
  - lap edit storage (`LapEdits`) required by main's Live Activities pane;
  - UsageReport's derived presentation cache;
  - clip thumbnail `loadSync` sharing ImageIO decode work;
  - Clips `showFiltersOverride`, Launcher `onClose`, and scaled Share sheet
    sizing needed by snapshot/test harnesses.
- `SystemStatsService+Network` and `+PlatformReaders` remain restored because
  they are additive relay service structure main never had.

## Current test-compile triage (next work)

`swift test` does not compile yet: 103 unique test errors
(`/tmp/merge-test-build1.log`). They are not all equivalent:

1. Orthogonal relay features to re-add to the merged app: `ScheduleLoadState`,
   `ClipboardHistoryRecoveryState`, `ClipCardArt` visibility, type-scale and
   layout measurement helpers, usage-reader cache counters, custom settings
   controls where still test-covered.
2. Tests of superseded relay-only UI to retire or rewrite against main:
   clipboard row reuse internals, agent item animation keys, some Files review
   internals, probe-only DropRecipe relaunch harness entry points.
3. Main-authoritative tests must pass unmodified, especially
   `CLIProxyServiceTests` and the redesigned Usage/Settings behaviour.

Do not delete a failing test file wholesale unless its subject no longer exists
in either main's product direction or relay's orthogonal work.

## Exact continuation state after commit `2411b047b`

- Worktree clean at commit `2411b047b` (`merge: restore a compiling core after the main redesign`).
- `swift build` passed with exit 0 in `/tmp/merge-build-next4.log`.
- `swift test` was then run to compile tests in `/tmp/merge-test-build1.log`; it failed with 103 unique test errors. No test files have been edited or deleted yet.
- Immediate plan before interruption:
  1. Restore orthogonal UX/accessibility/performance pieces (`EmptyState` actions, `ClipboardHistoryRecoveryState` integrated into Files/Clips, `ScheduleLoadState`, `FloatingPlayerLayoutMetrics`, `IslandCalendarRefreshPolicy`, UsageReader cache expiry/forceRefresh counters) where they are real relay improvements.
  2. Retire or rewrite only tests of superseded relay-only internals: clipboard row reuse, agent row animation keys, custom checkbox/switch representables, some Files review internals, DropRecipe probe-only relaunch entry points. Do not delete whole files blindly; preserve tests that still apply.
  3. Re-run `swift test`, iterate compiler-driven, then full suite and `scripts/bundle.sh` before updating `/Users/ops/droppy`.
- Important references:
  - Relay `ClipboardHistoryRecoveryState`: `git show 87025f680:Sources/DroppyApp/Views/IslandClipboardView.swift` lines around 82.
  - Relay `ScheduleLoadState`: `git show 87025f680:Sources/DroppyApp/Views/IslandTodayView.swift` lines around 55.
  - Relay `FloatingPlayerLayoutMetrics`: `git show 87025f680:Sources/DroppyApp/Windows/FloatingPlayerPanel.swift` lines around 116.
  - Relay `IslandCalendarRefreshPolicy`: `git show 87025f680:Sources/DroppyApp/Views/NotchHUDView.swift` lines around 432.
  - Usage cache tests needing real reader support: `Tests/DroppyAppTests/UsageReportTests.swift` around lines 180 and 350.

## Orthogonal state restoration checkpoint

After `f517cbacb`, the first deliberate re-application batch landed in the
working tree and `swift build` stayed green (`/tmp/merge-build-states.log`):

- `EmptyState` regained optional primary/secondary recovery actions without
  changing its default layout.
- `ClipboardHistoryRecoveryState` is back and is shown by both Files and Clips
  when encrypted history cannot be decrypted.
- `ScheduleLoadState` is back and Schedule/Homework now show quiet loading or
  permission-recovery cards instead of blank/misleading content.
- `FloatingPlayerLayoutMetrics` is back and the player layout consumes its
  Dynamic Type-sensitive artwork/spacing/padding values.

## Test-compile checkpoint after API restoration

The next re-application batch restored UsageReader's short-lived report cache,
force-refresh counters, bounded parsed-file retention, quota tiers, settings
contrast palette constants, calendar duplicate-refresh policy, Dynamic Type
layout helpers, and wired `ClipThumbnailStore`/`ClipArtworkMemo` into
`ClipCardArt`. Relay-only superseded internal test files were retired:
`ClipboardRowReuseTests`, `AgentsPageStabilityTests`,
`DroppySwitchStyleTests`; two probe/internal test functions were removed from
`IslandFilesViewTests` and `DropRecipeReceiptTests`. `swift build` is green
(`/tmp/merge-build-apis2.log`). `swift test` then compiled successfully and
began executing the suite (`/tmp/merge-test-build4.log`); the 5-minute tool
deadline stopped it mid-run while tests were passing, not because of a test
failure. Next step: rerun `swift test` with a longer/background window, triage
runtime failures, then run `scripts/bundle.sh`.
