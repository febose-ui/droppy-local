# Pass 6 — 2026-11-22

## Base and inputs

- **Starting SHA:** `3f18441` (tip of `pass5/integration-2026-11-22`, PR #52 — left open and untouched).
- **Branch/worktree:** `pass6/plan-2026-11-22` at `/Users/ops/droppy-pass6`, solo pass, no subagents.
- **Scope:** re-verify the pass-5 baseline, re-check the island committed-p95 bump (3.04 → 3.29 ms), and a daily-use regression hunt in Pulse launcher, Clips/Notes/Homework, Capture/Transform, media controls, settings transfer and island idle. "Coming later" and out-of-scope items stayed skipped.

## Baseline re-verified

- **Debug:** 784 tests, 1 skipped, 0 failures, zero warnings — matches pass 5.
- **Release:** 784 tests, 1 skipped, 0 failures, zero warnings — matches pass 5.

## Island committed p95: A/B verdict — host noise, not a regression

The probe (`scripts/probe-open-latency.py`, Darwin notifications into the real toggle path, `ValidationRecorder` events) was run on scratch bundles with distinct bundle ids; the installed `/Applications/Droppy Local.app` (pass-2 build, pid 86705) was left running and untouched.

| Build | opens | trigger→opened p50/p95 | trigger→committed p50/p95/mean |
| --- | --- | --- | --- |
| pass-2 baseline `656ecc2` (same host, same window) | 49 | 0.43 / 0.84 ms | 6.36 / 9.75 / 6.05 ms |
| pass-6 tree (pass-5 head + this pass's fixes) | 100 | 0.49 / 1.96 ms | 6.47 / 10.60 / 7.16 ms |
| pass-5 measurement (earlier, quieter host) | 49 | — / 0.58 ms | 2.65 / 3.29 ms |

Both builds measure statistically identical committed latency on the same host minutes apart — and both drift well above their earlier readings on a quieter machine, with the within-run samples oscillating 1–13 ms in step. The 3.04 → 3.29 ms delta was load noise on the measuring host, not a code change; nothing was taken back. Committed p95 stays ~10× under the 100 ms target in the worst observed conditions (max single sample 95.9 ms on a cold first open).

## Regression hunt — findings (each with a regression test)

1. **`NotesDatabase.deinit` crashed on its own serial queue** (`2d69d81`).
   `deinit` ran `queue.sync {}` — but every queued `save` block retains `self`, so when the last external reference drops while a write is in flight (e.g. a `DroppyStore` released mid-edit), deinit executes **on the database's own queue** and the self-sync is a fatal libdispatch crash. The sync was also provably dead code: deinit can only fire once no self-referencing block remains enqueued. Fix: close the handle directly. New test `testDroppingTheDatabaseMidWriteStillDeallocatesIt` drops the db mid-400-note-write and asserts the weak reference zeroes — on the old code the test process died with SIGTRAP.

2. **unrar extraction silently produced an empty folder** (`d77c1c0`).
   `extract7zRAR`'s unrar branch passed the destination as `unrar x -y archive /path/dir` — unrar only reads the trailing positional argument as a directory when it ends in a path separator; without one it is parsed as a file mask inside the archive, so nothing extracts. Fix: `unrarExtractArguments` builder appends `/`, pinned by `testUnrarDestinationEndsInAPathSeparator`. (7z `-o` and unar `-d` branches were already correct; no unrar binary on this Mac, so the fix pins the documented contract rather than a live run.)

## Areas inspected with no defect found

- **Pulse launcher:** center, sources, evaluator, panel, hotkey wiring; e2e perf suite green (dwell-bypassed wall p95 7.2 ms).
- **Clips:** `ClipboardService` capture/trim/dedup, `IslandClipboardView` filters/drops/async artwork.
- **Notes:** `NoteReminders` plan/due/snooze/focus gating, import, undo, ordering.
- **Homework:** tonight filter, completion, due-soon treatment.
- **Capture:** coordinator permission/cancellation/failure states, `ScreenshotMonitorService` generation guards.
- **Transform:** `TransformRunner` routing, zip/tar argument builders, destination uniquing.
- **Media:** `NowPlayingService` Music/Spotify transport gating, opt-in browser fallback (read-only, frontmost only), `MediaScriptRunner` timeout.
- **Settings transfer:** full-payload validation, `$droppy.data.v1` wrapping, immediate language re-apply.
- **Island idle:** inclusive `pointerHolds`, pointer-tick lifecycle, `NapGate` held only while active.
- **Also swept:** `CalendarService` (ticket invalidation, today snapshot), `BasketDelivery`/`BasketPanel` (inclusive screen pick), `TrackedFolders`, `LiveActivityQueue` priority ordering, `NoteReminders`/`AgentMonitor` timers.

## Tests

- **Debug:** 786 tests, 1 skipped, 0 failures, zero warnings (784 + 2 new).
- **Release:** 786 tests, 1 skipped, 0 failures, zero warnings.
- Both new tests verified to fail/crash against the pre-fix code before the fix was committed.

## Still left

- PR #52 (pass 5 integration) and #43–#51 remain open for the owner; nothing merged or closed.
- `/Applications/Droppy Local.app` is still the pass-2 build — pass 6 ran only from scratch bundles in `/tmp`.
- unrar path not live-verified (no unrar/7z on this Mac); the contract is pinned by the argument test.
- "Coming later" list unchanged.
