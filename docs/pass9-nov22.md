# Pass 9 — 2026-11-22

## Base and inputs

- **Starting SHA:** `6edb445` (tip of `pass8/plan-2026-11-22`, PR #55 — left open and untouched).
- **Branch/worktree:** `pass9/plan-2026-11-22` at `/Users/ops/droppy-pass9`, solo pass, no subagents.
- **Scope:** re-verify the pass-8 baseline, hunt leftover daily-use bugs in the unswept surfaces — the always-visible compact pill, system stats, and the notes view — plus any remaining daily-use services. "Coming later" and out-of-scope items stayed skipped.

## Baseline re-verified

- **Debug:** 789 tests, 1 skipped, 0 failures, zero warnings — matches pass 8.
- **Release:** 789 tests, 1 skipped, 0 failures, zero warnings — matches pass 8.

## Regression hunt — finding (with a regression test)

1. **Screen picks missed a display's bottom and right edges** (`744e788`).
   `NSMouseInRect` is `[minX, maxX) × (minY, maxY]` — it excludes a rect's right and bottom edges. Every "which display is the pointer on" pick used it: `NotchDetector.screen(containing:)` (behind `currentScreen`, the Pulse launcher and the floating player), `AppDelegate.activeNotchPanel` (the island hotkey's panel), `LiveActivityCenter.isShown` ("Under pointer" display choice) and `RingOverlayLayout.frame` (the action ring). A pointer parked on a second display's bottom row or rightmost column matched no screen, and all of those fell back to the main display — the island, launcher, player, activity or ring could open on the wrong screen. Same class as the pass-5 basket fix; the pick is now `NotchDetector.frameIndex` (inclusive `pointerHolds`, `margin: 0`), shared with `BasketPanel.screenIndex`, and `pointerHolds` is marked `nonisolated` since it is pure. The test pins bottom-edge and right-edge picks and proves `NSMouseInRect` really did miss both — the same style as pass 5's basket pin.
   - **Not changed:** `isPointerAtTop`'s frame guard keeps `NSMouseInRect` — the band only reaches the top of a display, whose edge `NSMouseInRect` already includes, so swapping it is behavior-identical. `NotchPanel`'s 40 pt-expanded hot-zone check was left too (a miss there just hides the pill one pixel early).

## Areas inspected with no defect found

- **Always-on UI:** `IslandCompactPill` — wing priority (approval > live activity > agents > timer > music > charging > pinned note > battery > notes), measured `HugWidth` layout, the 3-second "needs you" announcement task, and its accessibility actions.
- **System stats:** `SystemStatsService` — monotonic clock for rates, wrapping CPU tick subtraction, `host_statistics64` memory, `fraction` division guard, `WeakStatsBox`/`PowerSourceObservation` callback lifetime.
- **Notes page:** `IslandNotesView` — expand/collapse with `tidiedOnClose` (empty-title takes the body's first line, body checklist lines move to the list, all-empty asks before delete), undo bar timing, keyboard selection (`↑↓` move, Return expand, Space tick, ⌘⌫ delete, `s` star, Esc back-out), the list-focus `belongs(to:)` rules, drop delegate and handoff chooser.
- **Other services:** `L10n` (catalog load, en→key fallback, pt prefix matching, override application), `HotKeyCenter`/`HotKeyAdvisor` (Carbon registration, honest `.alreadyTaken`/`.failed` results, collision table), `StudyEnhancedStorage` (read-only sqlite, hex key/value encode for `|` keys, ok-flag so a failed read isn't an empty store), `NotchDetector` geometry.

## Tests

- **Debug:** 790 tests, 1 skipped, 0 failures, zero warnings (789 + 1 new).
- **Release:** 790 tests, 1 skipped, 0 failures, zero warnings.

## Still left

- PRs #43–#55 remain open for the owner; nothing merged or closed.
- `/Applications/Droppy Local.app` is still the pass-2 build — this pass ran tests only, no app probes were needed.
- The edge pick is fixture-pinned; live verification needs a second display (pointer at its bottom/right edge → launcher and island should still open there).
- "Coming later" list unchanged.
