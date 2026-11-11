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
