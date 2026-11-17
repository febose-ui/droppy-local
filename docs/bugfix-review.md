# Bug-fix review — 2026-11-10

This pass fixes specific concurrency, timer and parser defects. It is not a claim that every possible bug in the application has been found.

## Clipboard sync

Previously a detached read could finish after sync was disabled, importing remote clips and advancing merge watermarks. Multiple detached writes could complete out of order and replace a newer snapshot with an older one.

`ClipboardSync` now cancels queued work on disable, rejects stale merge completions, coalesces concurrent reads, and uses `ClipboardSyncFileStorage` to serialize file IO off the main actor. New writes supersede queued old writes. Watermarks merge monotonically. A malformed stored machine ID is replaced with a UUID so it cannot become a relative path outside the sync folder. Deinitialization cancels pending work.

An atomic file write already underway may finish after disabling sync; cancellation cannot recall IO that has already started. The change prevents queued writes and stale imports, without blocking the UI on a filesystem barrier. These tests use temporary folders or suspended fake storage, never the owner's iCloud clipboard files.

Coverage: `ClipboardSyncLifecycleTests` exercises disabling during a suspended read, read coalescing, cancelled/newest queued writes and invalid machine IDs.

## System stats

The previous unchecked sampler state was mutated by both a timer queue and detached island-open reads. Startup/manual refresh also performed disk and system queries synchronously on the main actor.

One sampler actor now owns CPU baselines, cached disk values and sampling order. Production refreshes await that actor. Sequence and lifecycle-generation guards reject older results and reads finishing after stop. Snapshots retain cached disk values so dropping an older completion does not discard the only disk reading. Battery and memory snapshot values are explicitly Sendable.

Network throughput uses a monotonic ContinuousClock (including time asleep) instead of wall-clock dates, avoiding rate spikes when the Mac's clock changes. The power notification source owns its weak callback context; teardown removes/invalidates the source on its main run loop before releasing that context. The previous retained context had no matching release on normal teardown.

Coverage: `StatsSamplingTests` controls read completions to verify newer-result ordering, stop during a pending read, and throughput across a backwards wall-clock correction. Existing battery/charging regressions still cover injected synchronous readers. Production initial stats use neutral placeholders until the first worker result arrives.

## Timer and lyrics

`TimerService` converts minute inputs before multiplication and clamps countdowns to 0–24 hours, preventing integer overflow and negative presets. Display formatting rounds a countdown up, so it does not show zero before the deadline; stopwatches still show elapsed whole seconds. Formatting guards non-finite/oversized conversion, and backwards clock movement cannot produce a negative stopwatch value. Clock/alarm injection permits deadline testing without sleeping or playing sounds. The timer now ticks once per second, matching its displayed precision, rather than ten times per second.

`LyricsService.parseLRC` rejects non-finite, negative and malformed timestamps, including invalid seconds and empty colon components, before sorting/line selection.

Coverage: `TimerInputTests` covers integer extrema, countdown display/deadline/one alarm, stopwatch formatting and malformed lyric tags.

## Limits

No pointer or keyboard input was synthesized. Physical hotkey, Caps Lock and cross-app drag checks remain subject to the previously recorded verification limits. No new idle benchmark was taken for these fixes; the previous measurements must not be attributed to this build. Official-app coexistence and native status-item placement remain unverified as described in release-validation.md.

## Bug hunt, 2026-11-17 (lane 3: windows, tracked folders, drops, quit)

Four defects provable from code. Each has a regression test in `Tests/DroppyAppTests/BugHuntRegressionTests.swift`. The tests were written but not run in this lane; the lead's build and test run is the first execution.

**Second copy quitting cleared shared history.** Trigger: a second copy launches while one runs, yields at launch, then quits. Its `applicationWillTerminate` still ran "Clear history on quit" (`ClipboardService.clearAll`, which sweeps the image folder), stopped the agent socket, and flushed notes. Result: with that setting on, the running copy's unpinned history and copied images were deleted from disk. Fix: `AppDelegate.ownsSharedState` is set only after the single-instance check passes; shared-state teardown runs only for that copy, and `clearsClipboardOnQuit(ownsSharedState:clearOnQuit:)` gates the clear. Test: `testOnlyTheCopyThatOwnsTheHistoryClearsItOnQuit`.

**Downloads and Office saves listed twice, once half-written.** Trigger: a browser or Word writes `report.pdf.crdownload` (or `.download`, `.part`, `~$` lock files) into a tracked folder, then renames it. Result: the temporary name became a Clips item, and the finished file a second item. Fix: `TrackedFolders.isSettled` leaves those names out of every listing, so only the finished name is reported. Tests: `testInProgressDownloadNamesAreNotReported` and `testDownloadThatFinishesUnderItsNameIsReportedOnce` (real folder events).

**Hidden external-display island took clicks.** Trigger: "Show the island on" is Every display, a built-in screen exists, and the external display's island is hidden (the default "When active" when idle). The window stays at alpha 0 over the top centre of that display, 190×34 pt just below the menu bar (`NotchDetector.geometry`), so clicks on toolbars and tabs there were swallowed. Fix: `NotchPanel.applyHiddenAlpha` also sets `ignoresMouseEvents` when the island is hidden for the app or on an external display. Hover still works because it reads the global pointer position, not window events, and the pointer path re-runs `applyHiddenAlpha` on each move. The user's right-click-reveal window (alpha 0.01) keeps its events. Test: `testHiddenIslandsStopTakingClicks` (exercises `passesClicksThrough`, not the live window).

**Multi-file drops in arbitrary order.** Trigger: several files dragged in from Finder onto Clips or a Quick Action tile. `loadFileURLs` appended each URL as its provider finished, so the order was load-completion order. Fix: `DropLoads.urls` stores each result in its start index and delivers them in that order. Test: `testDroppedFilesKeepTheirDropOrderWhateverOrderTheyLoad` drives completions in reverse. It is deterministic, but it targets the new helper, so against the old code it would not compile rather than fail on order. Treat it as a regression check on the helper, not as a before-and-after proof.

**Limits.** None of this was run in the lane: no build, no test, no live drag, no second launch, no external display. The click-through and ownership changes are checked by pure-function tests, not by a live window or a live second process. Nothing here was measured against the hang log.

**Owner (found, not changed):**
- `hangs.log` (631 lines) holds only `main run-loop turn` entries, no watchdog lines. The longest turns are 5.265 s (2026-11-13 20:10) and 3.190 s (2026-11-16 17:23). Nothing in the log ties them to a cause. A trace (Instruments, or the signpost category `MainRunLoop`) is needed before any fix.
- Sleep/wake and Space changes: no observer for `didWakeNotification`, `screensDidWakeNotification` or `activeSpaceDidChangeNotification` in the app. Recovery depends on the 5 s display sync and the `.canJoinAllSpaces` collection behaviour. Unverified on hardware.
- Relaunch mid-quit: a new copy started while the old one is still terminating sees it in `runningApplications` and quits itself, so nothing may be left running. Fixing this needs a short wait at launch and a live relaunch to test. Not changed.
- `ScreenshotMonitorService.checkForNewScreenshots` lists the whole Desktop (or custom screenshot folder) on the main actor on every write event. This is a plausible hang source on a large or iCloud-synced folder. Not measured, not changed.
- `MainThreadWatchdog` writes two lines per stall (one "still blocked", one on answer), and it measures wall-clock time, so a stall that spans sleep would be logged as a stall of the sleep length. Unverified.
- `DroppyStore` init runs `NotesDatabase.production()` before the second-copy check, so a second copy still runs the idempotent legacy import. Not changed.
