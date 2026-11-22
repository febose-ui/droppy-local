# Pass 14 — daily-use hardening marathon on the pass 13 tree (2026-11-22)

Branch `pass14/plan-2026-11-22`, worktree `../droppy-pass14`, on top of pass 13
(`f5689d8`). Solo, headless, no subagents. Phases run in order; findings land
below as each phase completes.

## Phase 1 — baseline

- Debug: **800 tests, 1 skipped, 0 failures**, zero warnings.
- Release: **800 tests, 1 skipped, 0 failures**, zero warnings.
- Baseline matches the pass-13 tip exactly. (pt-PT catalog re-verified in
  Phase 7.)

## Phase 2 — Agents surface beyond Devin

**1 defect fixed** (`0d48b47`): **a recycled pid isn't a live Devin
session.** `session_locks/<id>.lock` files outlive their processes (81 stale
locks on this Mac), and macOS recycles pid numbers — `kill(pid, 0)` could
answer true for an unrelated process that took over a dead session's pid,
resurrecting a closed session as a live row (with its stale `live_row_times`
marking it "working" forever). The reader now compares the process start time
(`proc_pidinfo pbi_start_tvsec`) against the lock's mtime: a process that
began >60 s after the lock was written is a different program wearing the
number. Unreadable start time keeps the liveness-only verdict (same policy as
every other pid-keyed reader). `StoreProvider.sessions` gains a `procStarted`
parameter so the next pid-keyed provider shares it. New test:
`testDevinRecycledPidIsNotTheSession` pins the recycled, real-owner and
unreadable-start cases.

Swept clean: `AgentMonitor` poll loop (3/10/30/60 s cadence, quiet back-off,
`pollNow` pause-cancel), `finished`/`AgentSummary` announcement priority
(needs-you outranks done), `uniqueSessions` T3/native dedup (verified the
query selects `thread_id`, so per-thread dedup is real), `GrokAgentReader`
(read-only psql, 2 s timeouts, per-bot collapse), `AgentStatsSummary` (pure,
nil-safe leverage), `AgentVisibility` (default-on keys), `AgentLauncher`
(process-tree walk + app fallback), `AgentLaunchSheet` (installed-gated
choices, worktree repo check on folder change only), `AgentSessionSheet`
(two-click stop, steer gated by `canSteer`), `AgentMenuBarItem` (host-item
swap/restore, 12-entry cap), codex transcript tail (bounded reads, quiet
expiry), T3 read (readonly sqlite + timeout + WAL stamp).

## Phase 3 — Schedule, Study, Timetable, Revision, meeting links

**2 fixes**:

- **A missed Canvas deadline vanished overnight** (`cf66df9`).
  `upcomingHomework` filtered `start >= today`, so a deadline missed on
  Monday left the feed by Tuesday — while `HomeworkBoard.overdueCount`,
  `tonight` and the "N overdue" pill exist precisely to surface overdue
  work. The filter now looks back 30 days (`daysBack`): the miss nags until
  ticked off, without flooding the feed with term-old history. Support
  lessons still stay lessons. New fixture test
  `testOverdueCanvasHomeworkStaysInTheFeed` pins the boundaries. The commit
  also carries TimetableSource's 4s sqlite guard (same file, documented
  below).
- **Never wait on a stuck sqlite3** (`8a21f1c` + the same-file change in
  `cf66df9`). `StudyEnhancedStorage.query` and `TimetableSource.query`
  drained their pipes and then `waitUntilExit`ed with no bound — `.timeout
  1000` covers a busy lock, but a wedged sqlite3 would hang the
  TimetableSource actor and every `CalendarService.load` queued behind it.
  Both now carry the same 4-second terminate guard `SQLiteJSON`, the T3
  reader and `GrokAgentReader` already had. Convention parity; the
  corrupt-file `ok == false` contract was already fixture-pinned.

Swept clean: `CalendarService` (request tickets, `beforePublish` seam,
separate today snapshot, week/month ranges), `MeetingLinks` (pure
classification, click-only join, punctuation trimming, dot-suffix host
match), `TimetableSource` (keep-last-good on failed reads, stable derived
ids, support-session filter), `RevisionSource` (same keep-last-good
pattern, deck title cleanup), `StudyEnhancedStorage` (hex pipe, UTF-16
sniffing, LIKE-injection guard), `IslandTodayView` (30 s TimelineView,
week-start task id, access-grant refresh), `HomeworkBoard` overdue/due-soon
bounds, `DroppyStore.allHomework` merge.

## Phase 4 — system & background services

Swept clean, no defects: `AwakeService` (single assertion, balanced
create/release/deinit), `AudioOutput` (pure CoreAudio reads, off-main
snapshot), `LaunchAtLoginService` (bundle-id gated, graceful test path),
`WindowList` (pure layer-0 filter), `LocalAccount` (validated, scoped
delete), `SystemStatsService` (sampler actor, generation + sequence guards,
monotonic network clock, wrapping CPU ticks, bounded histories, 30 s disk
reads, power-source observation with weak box, idle-cadence switch),
`LiveActivityCenter` (rail queue with per-activity expiry work items,
opt-in watchers all torn down on key-off, fullscreen hide, AudioDeviceWatch
unwatch-before-watch from pass 8), `LyricsService` (consent-gated,
debounced track changes, disk-then-network cache with limits, cancelled
fetches can't publish, honest approximate flag), `MarketService`
(generation tickets, deduped overlapping fetches, honest partial errors),
`FileActions` (no-overwrite `uniqueDestination`, ordered multi-drop loads,
off-main OCR).

## Phase 5 — island chrome & secondary windows

Swept clean: `IslandCompactPill` (mirrored timer, accessibility labels),
`IslandMenuTracking` (observers stored and removed), `IslandPageTemplate`,
`NoteEditorCard`, `NotesKeyReview` (synthetic-event harness, review-only),
`ScreenshotHUDView`, `FilePreviewWindow` (validated URL, full teardown on
close — preview item cleared, view dropped, references nilled),
`NotchDetector` (every pointer test through inclusive `pointerHolds`,
physical-notch band sized by the measured pill), `ImageDownsampler`
(ImageIO thumbnail path never decodes the full bitmap; off-main loads),
`SnapshotRenderer`, `IslandAccessibility`.

## Phase 6 — local boundaries & out-of-scope surfaces

`FileActions` read in Phase 4 — `uniqueDestination` never overwrites,
symlink targets resolve through `CGImageSource`, unreadable inputs throw
rather than silently pass. `ClipboardSync` stays off-by-default
(`settings.clipboard.icloudSync`), ticker created only while enabled and
cancelled otherwise, epoch guard stops a late write after disable.
`NearbyShare`/`MultipeerConnectivity` is never started — nothing dead is
left running while Sync/Beam stays out of scope. `DroppyDesign`/`DroppyTheme`
contrast constants unchanged from validated passes.

## Phase 7 — i18n / catalog integrity

`swift test --filter LocalizationTests`: 12/12, including pt-PT
completeness (0 missing keys). Passes 11–13 added no unlocalized
user-facing strings: Devin's icon/labels reuse existing `L10n` keys and
`AgentNames.short`, the Home compaction has no UI text, and
`TrayFileTile`'s edge fix changed no strings.

## Phase 8 — release scratch-bundle smoke

`scripts/bundle.sh release`: clean build, zero warnings. Scratch copy at
`/tmp/droppy-p14smoke` with bundle id `local.febose.droppy.p14smoke`
(own defaults domain; `/Applications/Droppy Local.app` untouched).

- **Island open latency** (`DROPPY_OPEN_PROBE`, 40 scripted opens through
  the real hotkey path): opened p50 0.23 ms / **p95 0.31 ms** / max 47 ms
  (first-open warmup); committed p50 2.64 ms / **p95 3.85 ms** / max 54 ms.
  Target p95 < 100 ms: PASS.
- **Idle CPU** (cputime delta, closed island): ~2.7% while this Devin
  session reported *working* — the monitor polls at 10 s, the orb breathes,
  and each T3 read spawns an `sqlite3` subprocess (~5 s wall on the host's
  large `statev2.sqlite`). ~1.4% with all providers hidden via the scratch
  defaults domain — the residual is the always-on 4 Hz brightness /
  drag-pasteboard polls and 2 Hz caps ticker by design. Thread count stable
  (10), no accumulation over the window.
- **Delivery probe:** `droppy-local://add/tray?url=file:///tmp/p14-probe-file.txt`
  delivered via a GURL event to the scratch instance; the file parked in
  `basket.slot0.v1` in the scratch domain only. (First attempt with
  `?path=` was correctly rejected — the route wants `url`.)
- Scratch instance SIGTERMed after the run.

## Phase 9 — final gates

- Debug: **802 tests, 1 skipped, 0 failures** (800 baseline + 2 new).
- Release: **802 tests, 1 skipped, 0 failures**, zero warnings.
- `git diff --check` clean; `scripts/bundle.sh release` clean.
- Commits: `0d48b47` recycled-pid Devin fix, `cf66df9` overdue homework +
  TimetableSource kill-guard, `8a21f1c` StudyEnhancedStorage kill-guard.

## Still open

- PRs #43–#60 untouched (owner merges/closes); pass 14 PR opens separately.
- `/Applications/Droppy Local.app` remains the pass-12 install — say the
  word to install the pass-14 tip.
- Devin stays observe-only; `readT3` reads take ~5 s wall on this host's
  large T3 database (blocked I/O inside a kill-guarded subprocess — noted,
  not a defect, but a future candidate for a cached/trimmed query).
- Second-display and swappable-audio live checks remain host-blocked;
  contract/fixture pins stand.
