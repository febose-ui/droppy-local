# Pass 11 — 2026-11-22

## Base and inputs

- **Starting SHA:** `89cf730` (tip of `pass10/plan-2026-11-22`, PR #57 — left open and untouched).
- **Branch/worktree:** `pass11/plan-2026-11-22` at `/Users/ops/droppy-pass11`, solo pass, no subagents.
- **Scope:** continued daily-use regression over the largest not-yet-read surfaces — clipboard/screenshot services, shelf/basket/droplet stacks, window infrastructure, launcher UI. "Coming later" and out-of-scope items stayed skipped.

## Baseline re-verified

- **Debug:** 791 tests, 1 skipped, 0 failures, zero warnings — matches pass 10 tip.
- **Release:** 791 tests, 1 skipped, 0 failures, zero warnings.

## Fix — tile clicks dead on the right/top edges (`db64de2`)

- `TrayDragSource.SourceView.mouseUp` (the Clips file-group drag surface, also used by Basket tiles) decided a click with `bounds.contains(...)`. `CGRect.contains` excludes a rect's max-X and max-Y edges (empirically probed in the new test — different from `NSMouseInRect`, which pass 9 showed excludes max-X/min-Y), so a `mouseUp` landing exactly on the tile's rightmost column or top pixel row silently did nothing: no Quick Look, no open.
- Fix: the check now goes through `SourceView.isClick`, a pure static that delegates to the shared inclusive `NotchPanel.pointerHolds` (margin 0) — the same predicate passes 5/9/10 converged on for every pointer test.
- Regression test `testTileClickCountsReleasesOnTheRightAndTopEdges` asserts each fixture point sits on an edge `bounds.contains` actually misses, then that `isClick` counts it; just-outside points still miss.
- This was the **last** `bounds.contains`/`frame.contains` pointer test in the source tree — the grep for the remaining sites now returns nothing but the capture paths already routed through the pass-10 inclusive pickers.

## Sweep — all clean

- **Clipboard depth:** `ClipboardService` (dedupe by content hash, retention + byte caps enforced independently, encryption migration, RTF preservation, all-or-nothing multi-file copies, missing-file checks, image sweep, generation-guarded async), `ScreenshotMonitorService` (dispatch source cancelled, off-main enumeration, generation guards), `IslandClipboardView` (file drops, drag keep-alive, downsampled artwork off-main).
- **Homework/notes:** `IslandHomeworkView`, `HomeworkBoard` (pure grouping + quick-add parsing), `NotesDatabase` (transactions, last-good bytes on decode failure, sqlite handle closed in deinit without self-sync — pass 6's fix holding), `DroppyStore` element-wise task persistence.
- **Island surfaces:** `NotchHUDView` (tab routing, drop→Clips/Notes split, stable one-height pages), `IslandAgentsView` (guarded PIDs, honest repair prompts), `IslandTodayView`, `IslandMusicPanel` (scrub/volume wired, honest browser-tab caveat), `IslandHelpers` (`IslandScreenModel`, due labels, time-left clamps).
- **Shelf/basket:** `ShelfPanel` (uniform page heights, nav wiring), `ShelfHomePage`, `TrayFileTile` (pin/remove/QuickLook/share, drag keep-alive, URL dedupe), `ShelfTrayStore` (per-slot persistence, settled writes), `BasketWindow`/`BasketModel` (shake detector, slot pick, safe placement).
- **Windows:** `FloatingPlayerPanel` (lazy mount, size-observer resize anchored top, initial pointer-screen placement via pass-9 inclusive pick, `NowPlayingService` watch paired with orderFront/orderOut), `NotchCover` (notch-hide strips rebuilt only on real frame changes, mouse-ignoring), `LazyContentPanel` (unmount-on-orderOut keeps hidden panels free), `LauncherPanel`, `MenuBarPopupView`, `LauncherView`.
- **Droplets:** `DropletRegistry`, `WindowSnapDroplet`/`ActionRingDroplet` (opt-in, permission-gated), `CalculatorDroplet` (hand parser — no eval, overflow/div-zero/unmatched-paren guards, right-assoc power), `BreatherDroplet` (invalidated timer, Focus-aware schedule, clamped interval), `WeatherService` (bounded TTL cache, cancelled-task fetch, permission only from explicit enable), `EmojiPickerDroplet` (local catalog, folded search), `TextCaptureDroplet` (line grouping + dedupe pure), `DropletHotKeyCenter` (own "DRPD" signature, token unregister, reset in `unregisterAll`), `DropletSurfaceWiring` (one-shot install, weak captures).
- **Capture input path:** `CaptureOverlayController` mouse handlers feed the pass-10 inclusive pickers; the marquee rect clamps via `.intersection(bounds)`, no edge predicate left.

## Verification

- **Debug:** 792 tests, 1 skipped, 0 failures, zero warnings (791 + 1 new).
- **Release:** 792 tests, 1 skipped, 0 failures, zero warnings.
- Focused run: `FilePreviewTests` 3/0 — the fixture assertions also proved which edges `CGRect.contains` misses (max-X/max-Y), correcting an earlier wrong guess.
- `/Applications/Droppy Local.app` untouched; all work in the pass-11 worktree.

## Still left

- PRs #43–#57 untouched — owner merges/closes.
- `/Applications/Droppy Local.app` still the pass-2 build.
- Pass-8 audio-listener swap and pass-9/10 display-edge picks stay contract/fixture-pinned — no second display or pluggable audio device on this host.
- The tile edge fix is fixture-pinned; a live click exactly on a tile's last pixel row/column was not driven (the owner does not want agents driving the real pointer).
- "Coming later" unchanged: keyboard-brightness HUD, Spotify queue, hosted links, widgets, PROLED, signing, paid droplets, macOS 14 translation, per-app volume.
