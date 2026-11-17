# Main-thread hangs: instrumentation, probes and findings

Lane 1 (2026-11-17). **Nothing in this document was built, run or measured by
this lane.** The lead holds the single build/test/measurement lock. Every number
below is either copied from the existing log or a pending measurement.

## What the baseline actually says

Source (read only): `~/Library/Logs/DroppyLocal/hangs.log`. It is written by
`MainRunLoopMonitor`, which observes the main `CFRunLoop` with an observer and
records a busy turn once the gap between `kCFRunLoopAfterWaiting` and
`kCFRunLoopBeforeWaiting` reaches 100 ms. It is a **busy-turn** measure, not a
deadlock detector: an unrecovered hang never reaches the `beforeWaiting`
observer and therefore is not logged by it.

Histogram counted from the file on 2026-11-17 (638 lines, matches the board):

| Bucket | Turns |
| --- | --- |
| ≥ 1 s | 6 |
| 0.5–1 s | 22 |
| 0.2–0.5 s | 179 |
| 0.1–0.2 s | 431 |
| **Total** | **638** |

Worst turns: 5.265 s (11-13 20:10), 3.190 s (11-16 17:23), 1.935 s, 1.447 s,
1.108 s. Latest line at planning time: 0.174 s (11-17 08:26). The log records a
duration but **no stack**, so the cause of none of these turns is known.

`MainThreadWatchdog` (in `Services/Responsiveness.swift`) is a second, older
mechanism: a background thread pings the main queue once a second and logs a
stall ≥ 2 s to the same `hangs.log`. It is opt-in via the environment variable
`DROPPY_WATCHDOG_PINGS=1`, is checked in `AppDelegate`, and also records no
stack. Neither mechanism identified a culprit; this lane adds one that does.

## The opt-in stack instrumentation

`Services/MainRunLoopMonitor.swift` now owns a gated stack sampler. **It is OFF
by default and does no stack work at all while off.**

- **Exact defaults key:** `settings.diagnostics.hangStacks` (Bool).
- **Dedicated log:** `~/Library/Logs/DroppyLocal/hang-stacks.log`. One entry per
  sustained stall, with an ISO-8601 timestamp, the duration, and the sampled
  main-thread frames (one per line, e.g. `ImageIO CGImageDecode + 412`).
- `MainRunLoopMonitor.start()` calls
  `HangInstrumentation.shared.startIfEnabled { mach_thread_self() }`. If the key
  is absent, false or non-Bool, this is a single Bool read: no Mach call, no new
  queue, no timer, no file. The Mach call is inside the closure so it is only
  evaluated after the gate opens.
- When enabled, a background utility queue pings the main queue every 100 ms.
  While a ping is unanswered the sampler reads the blocked main thread's
  register state with `thread_get_state` (public Mach API), symbolizes the
  program counter with `dladdr`, and follows the frame-pointer chain with
  `vm_read_overwrite`. Once the main thread answers, one entry is written with
  the total stall duration and the de-duplicated frames. Optimized Swift often
  omits frame pointers, in which case the entry degrades to sampled PCs — this
  is a best-effort stack, not a full unwind, and it is labelled as such.
- No sampling or file IO ever runs on the main thread. The existing
  duration-only logging to `hangs.log` is unchanged, so before/after counts for
  that file stay comparable.

Enable it for a measurement run (the `.build/*/DroppyApp` binaries read the real
app domain, so a launch argument is the least invasive way to set the key):

```
open "/Applications/Droppy Local.app" --args -settings.diagnostics.hangStacks 1
# or, for a bare binary:
.build/release/DroppyApp -settings.diagnostics.hangStacks 1
```

To disable again, launch without the argument, or
`defaults delete local.febose.droppy settings.diagnostics.hangStacks`. The
normal app never touches this key on its own, and no Settings control is wired
to it by this lane.

## Scripted probes (lead runs these)

All probes are read-only toward the app: they never launch, quit, install or
relaunch Droppy, and never drive the owner's pointer or keyboard. The
clipboard/drop probes write **only to a named pasteboard**, never `.general`.

For clipboard/drop probes, point at the running isolated-review process's pasteboard:

```
export DROPPY_READY_JSON=<review root>/ready.json   # contains "clipboard" and "drag" names
```

| Probe | Command | Effect |
| --- | --- | --- |
| Clipboard burst | `scripts/probe-hangs-clipboard.sh 200 4096` | 200 string writes of 4 KB to the review clipboard board |
| Many large files | `scripts/probe-hangs-drop.sh 12 2097152` | 12 × 2 MB temp files published on the review drag board |
| Media changes | `scripts/probe-hangs-media.sh 40 50` | 40 bursts of the two player-change distributed notifications |
| Display changes (dry run) | `scripts/probe-hangs-display.sh 8 100` | prints the planned mode cycle, changes nothing |
| Display changes (real) | `scripts/probe-hangs-display.sh 8 100 --confirm` | briefly toggles the main display 8 times, restores the original mode |

`scripts/probe-hangs-helper.swift` is the shared engine; the four wrappers just
supply arguments. The drop probe prints the temp directory it creates; delete it
after the run. The `--confirm` display probe briefly flickers the main display
and must only be run by the lead when that is safe; it restores the original
mode in a `defer`. None of these scripts is executed by this lane.

Suggested lead sequence: enable instrumentation, start the app, let it settle,
run each probe, then inspect `hang-stacks.log` for the frames that coincide with
new stalls in `hangs.log`. Capture `hangs.log` line counts immediately before
and after.

## Before / after table template (fill after the lead measures)

`hangs.log` before (2026-11-17, counted above): 638 total, 6 ≥1 s, 22 0.5–1 s,
179 0.2–0.5 s, 431 0.1–0.2 s, worst 5.265 s. Keep the same window length and
app state for the after count and record the date.

| Window (date, duration, app state) | Total | ≥1 s | 0.5–1 s | 0.2–0.5 s | 0.1–0.2 s | Worst | New `hang-stacks.log` frames |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Before — existing log, 638 lines, through 2026-11-17 08:26 | 638 | 6 | 22 | 179 | 431 | 5.265 s | n/a (not instrumented) |
| After — _fill: date / length / state_ | | | | | | | |

Delta is **not** a reduction until the lead has actually run the after window.
Do not attribute any change to this instrumentation without that measurement.

### Lead result — 2026-11-17 scripted probe window

The installed release was relaunched with `-settings.diagnostics.hangStacks 1`.
Over a probe window covering a 200-payload clipboard burst, 12 × 2 MB file drop
on a named pasteboard, 80 media-change notifications and an 8-step display
dry-run, `hangs.log` stayed at **647 turns before and 647 after (delta 0)**, and
no new `hang-stacks.log` entry appeared. This is a short, synthetic window; it
shows these traffic patterns did not create a stall on this run, not that stalls
can never recur.

Two stalls were captured earlier in the same instrumented launch:
- 0.956 s during startup: dyld / Swift metadata / ICU locale loading and
  SwiftUI `AttributeGraph` update — one-time warm-up work, not app IO.
- 0.237 s: QuartzCore `CABackingStoreUpdate` / layer display during a normal
  AppKit update cycle — system compositing.

The ScreenshotMonitorService work described below was moved off the main actor
by the lead in commit `5aeee42` (enumeration, per-file metadata and full-size
decode now run on a utility task; only the HUD publish hops back, guarded by a
generation counter). `Tests/DroppyAppTests/ScreenshotMonitorTests.swift` covers
the pure selection. The historical 638-turn log predates that fix and these two
captured stacks, so no overall reduction is claimed.

## Concrete main-thread work found in review (NOT fixed here)

`Sources/DroppyApp/Services/ScreenshotMonitorService.swift` was **not owned by
this lane**; it was read but not edited here. Its file-system source dispatches to
`.main` (line 171) and `checkForNewScreenshots()` (lines 184–201) runs on the
main actor and, on every write to the Desktop folder:

- lists the whole Desktop with `FileManager.contentsOfDirectory` including
  `.contentModificationDateKey` (line 186),
- calls `url.resourceValues(forKeys:)` per screenshot file (line 190), and
- decodes a full-size screenshot with `NSImage(contentsOf:)` (line 199) before
  publishing the HUD.

A large screenshot or a Desktop with many files can hold the main thread for a
long turn — a plausible contributor to the 0.2–5 s bucket, though the existing
log has no stack to confirm it. Suggested fix for whoever owns that file: move
the directory enumeration, resource-value reads and image decode off the main
actor (the repo already has `Design/ImageDownsampler.swift` for display-size
decode), then hop to the main actor only to publish `latestScreenshot` and the
HUD state. Regression test there should assert the decode/listing happen off
main and that only one screenshot per URL is announced.

No concrete main-thread work was found in this lane's own two source files:
`MainRunLoopMonitor` already dispatches its stall logging to a utility queue,
`BackgroundTicker` samples on background queues and hops to the main actor only
on a change, `NapGate` and `onMain` do only cheap main-thread work, and
`MainThreadWatchdog.write` already runs on its own queue. The only change here
to an existing file is caching the watchdog's `ISO8601DateFormatter` instead of
allocating one per write (off-main, minor). The instrumentation itself is
designed so that all sampling and IO stay off the main thread.

## Limits of this evidence

- All Swift in this lane was written but not compiled or executed here; the
  lead's build/test/bundle run is the first verification.
- The stack is sampled PCs plus a best-effort frame-pointer walk, not a guarded
  unwind; it may be partial or raw addresses when symbols/frames are absent.
- A single sample cannot distinguish "blocked in a syscall" from "spinning";
  the sampler takes repeated frames during a stall to make that distinction.
- `hangs.log` counts are observational: other apps and host activity were not
  controlled, so a before/after difference is not automatically attributable.
- The probes reproduce traffic, not the owner's real drag/hotkey input; no
  physical input was synthesized.

## 2026-11-17 evening — Droplet detail sheets (Lane a)

**I did not build, run, launch or measure anything.** Everything below is from
reading source, the owning commit, and read-only tails of `hangs.log` and
`hang-stacks.log`. The lead holds the build/test lock.

### The new log lines

`hangs.log` was 647 lines at 09:50 and 685 at the time the task was written
(38 new turns since 09:54Z). While this section was being written it had grown
to 694 lines; the counts below are that snapshot, so later lines are not
included.

| Window | Total | ≥1 s | 0.5–1 s | 0.2–0.5 s | 0.1–0.2 s |
| --- | --- | --- | --- | --- | --- |
| 09:54:55Z–16:02:45Z (the 38-turn window in the brief) | 37 | 1 | 2 | 19 | 15 |
| 21:10:14Z–21:13:11Z (arrived while writing) | 10 | 0 | 0 | 3 | 7 |
| Whole file at snapshot | 694 | 7 | 25 | 204 | 458 |

Worst turns in the new window: 1.279 s (10:02:54Z), 0.758 s (10:04:05Z),
0.500 s (10:27:24Z), 0.459 s (13:37:22Z), 0.432 s (21:10:56Z).
`hang-stacks.log` still contains only the two entries recorded above (09:32
and 09:40); there is **no stack for any of the new turns**, so their cause is
not measured, only inferred from code.

One caveat on the brief's timeline: the 1.279 s and 0.758 s turns are at
10:02 and 10:04Z, but `dd8f864` is timestamped 10:26:10Z. The 0.500 s at
10:27:24Z does follow it. The "they began after dd8f864" story therefore fits
the smaller recurring turns but not the two largest ones.

### Confirmed synchronous main-thread work in the detail path

Both defects were introduced with `DropletDetailSheet.swift` in `dd8f864` and
are fixed in this lane:

- `DropletDetailSheet.swift` — `AudioControlDetail`: the `@State` initializers
  called `AudioOutput.devices()` and `AudioOutput.currentDeviceID()` directly.
  Those are synchronous Core Audio HAL property reads (`AudioObjectGetPropertyData`
  / `...Size`, plus one name and one transport read per device) made whenever
  the view struct was created — i.e. when the sheet opened and on re-render.
  The "Use" button also called `AudioOutput.setDefault` and `currentDeviceID()`
  on the main actor.
- `DropletDetailSheet.swift` — `WindowListDetail`: the `@State` initializer and
  the `.task` both called `WindowList.onScreen()`, which is a synchronous
  `CGWindowListCopyWindowInfo` call into the window server, on the main actor.

Fix (file:function): `Responsiveness.swift` — new `OffMainValueLoader<Value>`,
which runs the injected synchronous closure on a `Task.detached(priority:
.utility)`, hands back the value on the main actor only while its ticket is
still the generation's current one, and exposes `performAndReload` for the
device-switch side effect. `DropletDetailSheet.swift` — `AudioControlDetail`
and `WindowListDetail` now start empty with a loading state and fill from that
helper; a result from a superseded load is discarded. No Core Audio or
`CGWindowList` call remains on the main actor in these two sheets.

Regression tests: `Tests/DroppyAppTests/HangFixesTests.swift` injects a
suspended loader and asserts (1) the work runs off main while a main-actor hop
still completes, (2) a result whose ticket was superseded is discarded, and
(3) the `performAndReload` side effect runs off main. No window, network or
real system call is used.

### Reviewed and already off the main actor

- `DropletDetailSheet.swift` — `AIStatsDetail` already awaits
  `AgentHub.shared.lapRecorder?.laps(since:)` inside `.task`; `LapRecorder` is an
  actor and its SQLite reads run there. `AgentStatsSummary.from` is pure. The
  `map` to `AgentStatsLap` only reads scalars. Not changed here.
- `DropletDetailSheet.swift` — `MarketsDetail` uses `MarketService`, whose
  fetches are `async` URLSession calls and whose parsers are `nonisolated`.
- `SessionLapReader` is an actor; `MainRunLoopMonitor` and `HangInstrumentation`
  write and sample on background queues. No main-thread IO was found in any
  other file owned by this lane (`DropletDetail.swift`, `AgentStatsSummary.swift`,
  `LapRecorder.swift`, `SessionLapReader.swift`, `Responsiveness.swift` apart
  from the addition above).

### Confirmed but outside this lane's files — needs handoff

`Sources/DroppyApp/Views/Shelf/ShelfHomePage.swift:205-208` calls
`AudioOutput.devices()` and `AudioOutput.currentDevice()` from `onAppear` on
the main actor, and line 186 calls `AudioOutput.setDefault` on the main actor.
This is the same class of blocking Core Audio IPC, it predates `dd8f864`, and
it is a better fit for the 10:02/10:04 turns than the droplet sheets. I did
**not** edit that file; whoever owns it should apply the same
`OffMainValueLoader` pattern.

`WindowList.onScreen` itself is pure filtering once given an array
(`WindowList.entries(from:)` is already unit-tested), so no change was needed
in `Sources/DroppyApp/Services/WindowList.swift`.

### Still unexplained

- No stack was captured for the new turns, so the fixes above remove real
  main-thread calls but are not proven to account for the 38 turns. Only a
  lead-run before/after window (with the stack flag on) can establish that.
- The two largest new turns predate the suspect commit; their cause remains
  open. The `ShelfHomePage.onAppear` calls above are the leading suspicion but
  are equally unmeasured.
- The 21:10Z cluster arrived during this write-up and has no stack either.
- `hangs.log` counts are observational: other apps and host activity were not
  controlled, so a later difference is not automatically attributable to
  these changes.
- All Swift in this lane is written but not compiled or executed here; the
  lead's build/test run is the first verification.

### Lead follow-up (2026-11-17 21:33)

- Integrated and compiled. Lead fixes on top: `ShelfHomePage` read the output
  device in a `@State` default (evaluated on every view re-init) and enumerated
  devices in `onAppear`; both now load once off main through
  `AudioOutput.snapshotOffMain()`. `OffMainValueLoader` uses `NSLock.withLock`
  (lock()/unlock() are unavailable in async code).
- The 21:10–21:13Z cluster (9 turns, max 0.432 s) came from the previously
  installed build while five agent worktrees and the lead's builds started; the
  test bundle never starts `MainRunLoopMonitor`, so tests do not write here.
- After installing this build: 4 turns (21:30:19–21:31:04Z, max 0.417 s), all
  in the launch and open-probe window, no stack captured (flag off). No
  steady-state measurement was taken; treat these as launch cost, not a fix
  verdict.
