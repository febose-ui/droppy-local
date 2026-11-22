# Pass 12 — 2026-11-22

## Base and inputs

- **Starting SHA:** `c4935bc` (tip of `pass11/plan-2026-11-22`, PR #58 — left open and untouched).
- **Branch/worktree:** `pass12/plan-2026-11-22` at `/Users/ops/droppy-pass12`, solo pass, no subagents.
- **Scope:** continued daily-use regression over the last large unread surfaces — Home overview + layout, Schedule page, Pulse sources, command centre. "Coming later" and out-of-scope items stayed skipped.

## Baseline re-verified

- **Debug:** 792 tests, 1 skipped, 0 failures, zero warnings — matches pass 11 tip.
- **Release:** 792 tests, 1 skipped, 0 failures, zero warnings.

## Fix — Home grid kept dead blank pages (`f553b78`)

- `HomeWidgetLayout.removing(_:)` removed a tile but left the page it emptied in `pages`; `moving(fromPage:…)` did the same when a drag emptied the source page. The result survived `isValid` (which never checked for empty pages), persisted, and rendered as a real page: an extra dot in the page control and a blank grid — e.g. remove (or drag off) the only tile on page 2 and Home forever showed a second, empty page.
- Both helpers now return `.compacted` — a new pure helper that drops empty pages while keeping at least one, so an all-tiles-removed layout renders as a single empty page instead of becoming invalid.
- `HomeLayoutStore.load` compacts a decoded layout *before* validating, so a blob saved before this fix (interior or trailing empty pages, including all-empty `[[],[]]`) self-heals instead of falling back to `.default` and restoring tiles the owner removed. A blob with no pages at all is still corrupt and falls back — `compacted` is not allowed to rescue it.
- Five tests pin it: page drop on remove, page drop on drag-off, all-empty collapses to `[[]]` and stays valid, stale-blob load preserves placed tiles, page-less blob still falls back.

## Sweep — all clean

- **Home:** `IslandHomeOverview` (page clamping, drop-entered reordering with live layout binding, persist-on-edit, per-tile polls scoped to their own views, favourites strip honours hidden pages' tiles via `page(for:)`-free routing), `HomeAgenda` remaining-day filter.
- **Schedule:** `IslandCalendarView` (`islandWeekStart` already fixed for Sunday-first locales, `nowAndNext` same-day guard, `notesDue` today+overdue union, fitted-row sizing with min-height scroll fallback, deadline/done/late row states, meeting-link join).
- **Pulse:** `LauncherRanking` (pure folded scoring, multi-word partial matching, initials/subsequence tiers, deterministic ordering), `LauncherFileSearch` (observer **tokens** removed on collect/finish — the pile-up that used to accumulate is documented and gone, generation token, timeout-as-result, `/var` vs `/private/var` canonical dedup, depth/visit-capped filesystem walk), grouped fair-slicing per source.
- **Command centre:** `CommandCenterModel`/`CommandCenterConfiguration` (deterministic placement arrays, `validated()` repair keeps deliberately-reduced tile sets, `capped()` relocates orphaned tiles rather than dropping them, save-on-every-mutation).

## Verification

- **Debug:** 797 tests, 1 skipped, 0 failures, zero warnings (792 + 5 new).
- **Release:** 797 tests, 1 skipped, 0 failures, zero warnings.
- Focused: `HomeLayoutTests` 16/0.
- `/Applications/Droppy Local.app` untouched; all work in the pass-12 worktree.

## Still left

- PRs #43–#58 untouched — owner merges/closes.
- `/Applications/Droppy Local.app` still the pass-2 build.
- Pass-8/9/10 contract and fixture pins stand (no second display, no pluggable audio, no real-pointer driving).
- The page-compaction fix is logic-pinned; a live drag emptying a page was not exercised (owner rule).
- "Coming later" unchanged.
