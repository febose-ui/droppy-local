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
