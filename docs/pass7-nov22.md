# Pass 7 — 2026-11-22

## Base and inputs

- **Starting SHA:** `8638e27` (tip of `pass6/plan-2026-11-22`, PR #53 — left open and untouched).
- **Branch/worktree:** `pass7/plan-2026-11-22` at `/Users/ops/droppy-pass7`, solo pass, no subagents.
- **Scope:** re-verify the pass-6 baseline, then a daily-use regression hunt in the areas pass 6 did not already pin — Schedule, live activities, reminders, screenshot monitor, Basket/tracked folders — plus the leftover rough edges the board recorded (AgentHub steer-id case, queued steers on a stale-session drop, LapBoard hash attribution, TimetableSource failed-read cache). "Coming later" and out-of-scope items stayed skipped.

## Baseline re-verified

- **Debug:** 786 tests, 1 skipped, 0 failures, zero warnings — matches pass 6.
- **Release:** 786 tests, 1 skipped, 0 failures, zero warnings — matches pass 6.

## Regression hunt — finding (with a regression test)

1. **`LapBoard.slice` attributed the wrong commit hashes to a trimmed or split lap** (`1535c78`).
   `lap.commits` is ordered by commit time, parallel to the `.committed` steps (`LapRecorder` loads it `ORDER BY committed_at`; `LapBuilder` appends a hash at the same event that appends the step). `slice` counted the `.committed` steps inside the kept window but then took `lap.commits.prefix(committed)` — always the *earliest* hashes. A leading trim, or the later half of a split that kept only later commits, still claimed the first hashes and lost the ones it actually contained (visible in the Laps view's per-slice hash list and in replay exports as the wrong SHAs). Fix: offset the hash window by the number of `.committed` steps the cut removed before the slice start, then take the retained count. New test `testASliceKeepsTheCommitsThatHappenedInsideItNotTheFirstOnes` splits a two-commit lap between its commits — on the old code the second slice claimed `1a2b3c4` instead of `5e6f7a8`.

## Board-flagged leftovers — verdicts

- **AgentHub steer-id case:** not a bug. Session ids are hook-issued UUIDs matched case-insensitively only at join time; `stop()` falls back to SIGINT when the session id is absent, so no case drift can strand it.
- **Queued steers surviving a stale-session drop:** ambiguous, not changed. A steer queued for a session that later re-registers should still deliver — dropping it would silently lose a user instruction; the stray entry costs bytes. Documented, left as is.
- **TimetableSource failed-read cache:** already hardened — only successful reads start the cache clock, and a failed read keeps the last good timetable while retrying.
- **`LiveActivityCenter.watchAudio` listener accumulation:** a new CoreAudio property listener is added per device-set change and old ones are not removed. Real but unbounded only across hardware churn, untestable without devices; documented, not changed this pass.

## Areas inspected with no defect found

- **Schedule:** `CalendarService` (ticket invalidation, actor reader, today snapshot), `TimetableSource` (read-only WebKit store, stable ids, failed-read cache), `IslandCalendarView`/`IslandDayList`/`IslandTodayView` day navigation and next-event logic.
- **Homework:** `HomeworkBoard` bucketing/tonight/due-soon/quick-add, `IslandHomeworkView` filtering and local tasks, store `completedHomework`/`localTasks` persistence.
- **Live activities:** `LiveActivityCenter` watcher set (network/drives/audio/Bluetooth/recording/Wi-Fi/downloads/brightness/caps lock), `LiveActivityQueue` priority ordering and bounds, `ActivityKind`/`ActivityAction` mappings.
- **Agents:** `AgentHub` approvals/queued steers/stop plans/overlap/session cleanup, `AgentBoard` state mapping and stuck detail, `LapExport` totals/masking, `LapRecorder` chronological loading, `SessionLapReader`/`LapBuilder` event ordering and privacy filter.
- **Reminders:** `NoteReminders` (re-checked post-pass-6).
- **Screenshot monitor:** `ScreenshotMonitorService` generation guards (re-checked).
- **Basket/tracked folders:** `BasketDelivery`/`BasketPanel`/`ShelfTrayStore`/`TrackedFolders` (re-checked after pass 5's edge-pick fix).
- **Misc:** `ClipboardSync` epoch/identity dedup/serialized storage, `AwakeService` assertion lifecycle, `MainRunLoopMonitor` stall detection, `IslandHelpers` time/due-label edges.

## Tests

- **Debug:** 787 tests, 1 skipped, 0 failures, zero warnings (786 + 1 new).
- **Release:** 787 tests, 1 skipped, 0 failures, zero warnings.
- The new test was verified to fail against the pre-fix code before the fix was committed (claimed `1a2b3c4`, kept `5e6f7a8`).

## Still left

- PRs #43–#53 remain open for the owner; nothing merged or closed.
- `/Applications/Droppy Local.app` is still the pass-2 build — this pass ran tests only, no app probes were needed.
- `watchAudio` CoreAudio listener accumulation noted above stays open (needs hardware to verify a fix).
- "Coming later" list unchanged.
