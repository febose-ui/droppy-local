# Relay 8C handoff — 2026-12-11

Branch `relay8c/droppy-dec11b`, continuing directly from `relay8b/droppy-dec11` at `ce403b964`. Local commits only: no push, no PR, nothing installed, and `/Users/ops/droppy` is not updated by this thread.

Read first:

- `docs/handoff-relay8-dec11.md` — R8-1 through R8-39 are complete; do not redo them.
- `docs/handoff-merge-main-into-relay8b.md` — the merge direction and continuation guide. Main wins product/UI surfaces; relay's orthogonal accessibility, Dynamic Type, performance, cache and memory work is re-applied as small patches.

Items are numbered R8C-1, R8C-2, … with evidence.

## Starting state

- `git merge --no-edit relay8b/droppy-dec11`: already up to date.
- Starting worktree: clean on `relay8c/droppy-dec11b` at `ce403b9647710c68043a5ad4eeb4fe9190a8b340`.
- Prior worktree `/Users/ops/.t3/worktrees/droppy/relay8b-droppy-dec11-b640525bb6119639`: `git status --short` empty, so there was no carry-over patch.
- `swift build` was already green before this thread; full `swift test` had compiled but had not completed after the merge.

- **R8C-1: merged-tree baseline before new patches.** The first complete post-merge `swift test` run executed **1434 tests, 11 skipped, 60 failures in 324.9 s** (host load averages about **10.7–16.2**). Versus the pre-merge 1419–1424 baseline, the count is +10 to +15 because main brought the redesigned Usage/Settings/Transform suite; exact final count is explained after triage. The failures were not one regression: they split into real merged-product regressions (thumbnail sizing, Dynamic Type, keychain/threading, privacy parsing, Escape/accessibility labels, Reduce Motion, shared states), source-scanning tests still aimed at relay's retired split-file layout, localization-catalog drift, and a small set of load-sensitive wall-clock guards. Log: `/tmp/relay8c-swift-test-d0-1.log`.

- **R8C-2: clip thumbnails are display-sized again, so cached scrolling hits do not redecode.** Main's `ClipArtwork.cardPixels=1280` made each 2400×1600 fixture decode to roughly 4.3 MB; the 12 MB cache could retain only two of the eight scroll-pass images, so the merged baseline decoded **408** times in 400 cached loads and took **11,749.7 ms**. Restored relay's display-size bound (**448 px**, about 140 pt at 3x). Focused after: `ClipboardImageMemoryTests` **5/5 passed**; cached scroll pass **8 decodes**, **58.35 ms**, 8 entries; five-thousand-clip/36-unique-image memory test remained bounded at **23 entries / 12,323,584 bytes / peak +16.2 MiB**. Log: `/tmp/relay8c-focused-clipthumb.log`.

- **R8C-3: Music output picker is again the topmost Escape target.** Main's rewrite kept `MusicOutputPickerState` and `OutputPickerContent`, but `ShelfMusicPage` had reverted to private `@State`, and `NotchHUDView` had no island-level cancel route observing the picker. Re-applied the shared `@ObservedObject` wiring and restored the zero-size `.cancelAction` plus `.onExitCommand` collapse route, conditionally removed while the picker is open. The old regression test duplicated the missing wiring inside the test, so it passed vacuously; rewrote it against the real `NotchHUDView` (Escape ignored while shared state is open, then collapses after it closes) and the real `OutputPickerContent` close control. Focused: **1/1 passed in 1.482 s**. Log: `/tmp/relay8c-focused-outputpicker.log`.

- **R8C-4: Dynamic Type growth restored on the Basket, tag chips and Transform drop zone.** Re-applied relay's small patches onto main's files: `BasketPanel.fullSize` is again `DroppyUI.windowScale()` capped at 1.5×; `TagChip` uses `DroppyUI.bodyFont` and a scaled minimum height; `DropRecipeDropZone` is a content-sized ZStack with `minHeight` rather than a fixed-height overlay, with scaled type and `fixedSize` text. Focused after: Basket sizing **passed**, drop-zone growth **passed** (default reference remains ≥110 and xlarge grows), lock/tag chip **passed**. Logs: `/tmp/relay8c-focused-dynamictype.log` plus the focused tag rerun.

- **R8C-5: CLIProxy lazy keychain, nested quotas and privacy boundary fixed.** Main's authoritative `CLIProxyServiceTests` exposed three real merged-product defects: store init synchronously read Keychain, explicit refreshes read it on the main actor, and nested quota responses dropped the sibling plan. Init now restores the cached snapshot without touching securityd and infers only the cached-key state; explicit refresh reads the key off-main; the root quota payload is parsed so `plan_type` survives while nested windows deduplicate by id. Relay's email/secret masking conflicted with main's authoritative canonical-model assertions, so it was moved to a render-boundary `displayNameForDisplay` used by both Usage surfaces and the Markdown report; the relay parser test was rewritten to pin that boundary rather than mutation of the stored model. Focused after: **all 28 CLI proxy parser/service tests passed in 1.248 s**. Log: `/tmp/relay8c-focused-cliproxy-suite.log`.

- **R8C-6: source-scanning tests now follow main's merged file layout.** Updated relay tests that were still reading retired split files (`NoteRow`, `IslandHomeworkView+Composer/+Rows`, `ShelfMusicPage+Transport/+Queue`, `DroppyDesign+Type`, `BasketWindowController`) to scan the consolidated files or the whole `DroppyDesign` family. No relay monolith split was resurrected. Also corrected the dead-control audit's stale `SettingsLockPane.swift` citation to `SettingsLockAndShortcutsPanes.swift`. These were test-infrastructure/layout fixes, not product rewrites; the underlying hit-frame, composer-focus, font-prewarm and window-frame invariants already exist in main's consolidated files. Focused after: **8/8 passed in 0.099 s**. Log: `/tmp/relay8c-focused-layout-tests.log`.
