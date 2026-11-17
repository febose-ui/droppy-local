# Island-open latency without human input

The owner does not drive the pointer or keyboard. This probe triggers the **real
hotkey path** (`AppDelegate.performShortcut(.toggleIsland)`) from a separate
process and times it with the app's own opt-in `ValidationRecorder`. No shortcut
key is pressed, no click is synthesized, and nothing is installed or launched by
the probe scripts. **The lead runs the probe**; this lane only wrote the code,
scripts and this note.

## What was added

- `AppDelegate.swift`:
  - `OpenLatencyProbe.isEnabled(isolated:environment:)` — pure gate. The trigger
    is armed only when the launch is **not** isolated/review, has
    `DROPPY_OPEN_PROBE=1`, **and** has a non-empty `DROPPY_VALIDATION_LOG`.
    Normal launches and isolated/review runs register no observer at all.
  - `installOpenProbe()` registers a Darwin-notify listener named
    `droppy.probeOpenIsland` (`.deliverImmediately`). Its C callback hops to the
    main actor with `onMain` and re-posts a local `Notification.Name.droppyProbeOpenIsland`.
    The local observer `probeOpenIsland()` records an `open-trigger` event and
    calls `performShortcut(.toggleIsland)` — the **same callback ⇧⌘D uses**.
  - The local hop means the handler runs on the same thread (main) as a real
    Carbon hotkey, so the measured path matches hotkey delivery, not a different
    entry point.
- `ValidationRecorder.swift`: `openTrigger(sequence:)` and the pure
  `openTriggerFields(sequence:)` helper (`sequence`, `source: "probe"`).
- `NotchPanel.swift` already emitted `island-opened` at the end of the expanded
  branch of `setExpanded`; this lane left that in place and used it as the stop
  signal.
- `Tests/DroppyAppTests/OpenLatencyTests.swift`: pure tests for the gate, the
  notification name and the trigger event shape.

## What is measured

Per open, two events carry wall-clock timestamps captured at call time:

1. `open-trigger` — when the app received the debug trigger (just before
   `performShortcut`).
2. `island-opened` — near the end of `setExpanded(true)`.

Latency = `island-opened.time - open-trigger.time`, in milliseconds. Because the
hotkey callback is a **toggle**, every other trigger closes the island and emits
no `island-opened`; the parser pairs each open with the *nearest preceding*
trigger and ignores closes. Events keep call order because `ValidationRecorder`
writes on one serial queue.

**Start-up events (`startup-menu-ready`, `startup-ready`) measure AppDelegate
set-up, not a visible frame.** They are not island-open latency and must not be
reported as such.

## Exact commands for the lead

The lead holds the build/test lock and runs all of these. Use an installed or
already-built copy; ensure only **one** Droppy process is running (the app's
"one island per Mac" check terminates a second copy). Pick a fresh scratch base
so existing logs are never overwritten.

```bash
# 1. Launch with the debug trigger armed and events enabled (only a copy the lead controls):
DROPPY_OPEN_PROBE=1 DROPPY_VALIDATION_LOG=/tmp/droppy-open-probe \
  open "/Applications/Droppy Local.app"

#    (or run a built executable directly with the same env:
#     DROPPY_OPEN_PROBE=1 DROPPY_VALIDATION_LOG=/tmp/droppy-open-probe \
#       .build/release/DroppyApp )

# 2. Drive 50 opens and parse in one step. The script compiles the tiny poster
#    helper with clang on first use and writes /tmp/droppy-open-probe.open-latency.json:
python3 -I scripts/probe-open-latency.py /tmp/droppy-open-probe --count 50 --interval 0.25

# 3. Re-parse an existing log without posting again:
python3 -I scripts/probe-open-latency.py /tmp/droppy-open-probe --parse-only
```

No `swift build`, `swift test`, `swift run`, install, relaunch, `open` of another
app, `pmset` or physical input is needed for steps 2–3. Step 1 is the only launch
and is the lead's to run.

## 50-open methodology

- Prime the app with the island **closed** and no other UI covering it. The
  script posts Darwin notifications one at a time; because the callback toggles,
  it posts until it has observed 50 `island-opened` events (allow up to
  `3 × count + 10` posts, so a wrong initial state still converges). Keep the
  app unobstructed — do not click or type while the probe runs.
- Use `--interval 0.25` (default). This gives each open/close pair time to
  settle (the close's unmount is delayed by the island spring) and keeps samples
  independent. A shorter interval can measure an open that is still closing.
- Keep the first-open sample. The first open builds the SwiftUI island content;
  later opens reuse it. Report all samples; p50/p95 make a single cold-open
  outlier visible rather than hiding it.
- Record the desktop context: macOS version, model, whether Spotify/Music is
  running, and whether haptics are on (`settings.general.haptics`). These change
  what the main thread is doing during an open.
- Keep every log, including bad runs. The JSON summary is written next to the
  log, never into `docs/measurements/` (another lane owns that folder).

## Results table template

Fill one row per run. Target: **p95 < 100 ms**.

| Run | opens (n) | posts | min (ms) | p50 (ms) | p95 (ms) | max (ms) | p95 < 100 ms? | Context |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| open-latency-1 | 50 | — | — | — | — | — | — | installed release, island closed, quiet |
| open-latency-2 | 50 | — | — | — | — | — | — | same build, second pass |

`p50`/`p95` are linear-interpolated percentiles of the paired latencies. The
script prints them and writes the full `values_ms` array to
`<base>.open-latency.json`.

## Limits

- The stop signal is the **`island-opened` recorder event**, not a displayed
  frame. The measurement ends when the event is recorded near the end of
  `setExpanded(true)`; it does **not** include SwiftUI layout/commit or the
  window server compositing the visible island. p95 here is a proxy for
  main-thread response, not a first-pixel-time guarantee.
- The start signal is when the **app receives** the trigger. Darwin-notify IPC
  transit from the poster process to the app is not included. That is intentional:
  a real hotkey is delivered in-process, so transit is not part of the hotkey
  path we are timing.
- `startup-*`/`shortcut` events in the same log are **not** open latency. Only
  `open-trigger` → `island-opened` pairs count.
- The first open includes one-time SwiftUI content construction; later opens do
  not. If p95 is dominated by one cold sample, report that explicitly.
- Nothing here was built, run or measured by this lane. All numbers above are a
  template. The lead must run the probe on the installed build.
- The probe is **off** in every normal and isolated/review launch; ordinary
  notification traffic cannot open the island through this path.

## Code-review note on main-thread causes

No obvious synchronous main-thread blocker was found in the files this lane
owns that could be safely removed without changing island feel: `performShortcut`
and `setExpanded` do only in-memory work plus the haptic tap and the existing
`updateGeometry` call, and `ValidationRecorder` already captures its timestamp
synchronously and writes on a utility queue. The likely dominant cost of a slow
*first* open is one-time SwiftUI content construction in `NotchHUDView`
(not owned by this lane); the probe is what will quantify it. If the lead's
numbers show p95 ≥ 100 ms on warm opens, instrument that path before changing
it — do not optimize on assumption.

## Regression tests

`Tests/DroppyAppTests/OpenLatencyTests.swift` covers the gate (off for normal,
isolated, missing-flag and empty-log launches; on only for an opted-in real
launch), the distinct notification name, and the trigger event shape. These fail
on the pre-change tree because the helpers do not exist, and they do not launch
an app or post a real notification.
