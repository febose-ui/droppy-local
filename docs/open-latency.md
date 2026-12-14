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
    calls `performShortcut(.toggleIsland)` — the **same callback ⌃⌥⌘D uses**.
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

Per open, three opt-in events carry wall-clock timestamps captured at call time:

1. `open-trigger` — when the app received the debug trigger (just before
   `performShortcut`).
2. `island-opened` — near the end of `setExpanded(true)` (the **original** stop
   signal; unchanged and comparable with earlier runs).
3. `island-open-committed` — from a one-shot `beforeWaiting` run-loop observer
   ordered after Core Animation's commit observer, i.e. once the open's first
   transaction (SwiftUI layout + CA commit) has been committed (added 2026-11-17).

Two latency series are reported, both in milliseconds against the same
`open-trigger`: `island-opened.time - open-trigger.time` and
`island-open-committed.time - open-trigger.time`. Because the hotkey callback
is a **toggle**, every other trigger closes the island and emits neither stop
signal; the parser pairs each stop signal with the *nearest preceding* trigger
and ignores closes. This is correct for `island-open-committed` because it
follows its `island-opened` by one run-loop turn (~16 ms), far inside the probe's
`--interval` (0.25 s), so no new trigger can land in between. Events keep call
order because `ValidationRecorder` writes on one serial queue.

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


For a safe offscreen measurement that cannot read the owner's pasteboard or home, an isolated review copy may opt in with one additional flag:

```bash
DROPPY_OPEN_PROBE=1 DROPPY_OPEN_PROBE_ISOLATED=1 \
DROPPY_VALIDATION_LOG=/tmp/droppy-open-probe \
DROPPY_ISOLATED_REVIEW_ROOT=<fresh DroppyReview-UUID root> \
  .build/release/DroppyApp
```

That measures the real panel path in the isolated shell; it is explicitly not the same host context as a non-isolated scratch bundle, so label the scope when comparing numbers.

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

- The original stop signal is the **`island-opened` recorder event**, recorded
  near the end of `setExpanded(true)`; it does **not** include SwiftUI
  layout/commit. Since 2026-11-17 a second, opt-in **`island-open-committed`**
  event is recorded right after the main run loop commits the open's first
  Core Animation transaction. Neither is a displayed frame: window-server compositing is still
  not included, so p95 remains a proxy for main-thread plus first-layout
  response, not a first-pixel-time guarantee.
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
launch), the distinct notification name, the trigger event shape, and (since
2026-11-17) both stop-signal event names and their shared display field. These
fail on the pre-change tree because the helpers do not exist, and they do not
launch an app or post a real notification. The Python parser maths is covered
by `python3 -I scripts/probe-open-latency.py --self-test` (no app, post or log
needed) and documented under "Pure parser maths" below.

## 2026-11-17 evening re-check (Lane b)

This section supersedes the older "What is measured" / "Limits" wording where
they mention only one stop signal. The earlier `island-opened` series is kept
unchanged for comparability; `island-open-committed` is new.

### What changed

- `Services/ValidationRecorder.swift`: added `islandOpenedEvent`,
  `islandOpenCommittedEvent` and `openTriggerEvent` name constants, an `isEnabled`
  gate, the pure `islandOpenFields(display:)` helper, and `islandOpened` /
  `islandOpenCommitted` convenience emitters. `event()` now also checks
  `isEnabled`. Timestamp capture (`Date()` at call time) and the utility-queue
  write are unchanged.
- `Windows/NotchPanel.swift` (`setExpanded(true)`): `island-opened` now goes
  through the helper. A gated one-shot `CFRunLoopObserver` (`beforeWaiting`, order
  2,000,001 — after Core Animation's 2,000,000 commit observer) emits
  `island-open-committed`. Lead change: the lane first used
  `DispatchQueue.main.async`, but a main-queue block can run in the same run-loop
  pass *before* the commit, so it was not a commit signal. With no
  `DROPPY_VALIDATION_LOG`, `isEnabled` is false and no observer is added.
- `scripts/probe-open-latency.py`: `pair_latencies_ms(events, stop_event)` is now
  parameterised and pure; both series get n/min/p50/p95/max in stdout and JSON
  (top-level `p50_ms` etc. for opened, a nested `committed` object plus flat
  `committed_p50_ms` etc. for committed). Added `--self-test`.
- `Tests/DroppyAppTests/OpenLatencyTests.swift`: three pure tests for the event
  names and the shared display field.
- No synchronous open-path regression was found in the re-diff; **no latency
  behaviour was speculation-fixed**. Candidate verdicts below.

### Candidate review: every change since 25d74df

| Candidate | file:line | On the open path? | Verdict |
| --- | --- | --- | --- |
| `setExpanded` (haptic, UserDefaults, `updateGeometry`, `orderFrontRegardless`, outside-click monitor) | `Sources/DroppyApp/Windows/NotchPanel.swift:215-274` | Yes | File **not changed** in this range. No new work. |
| `updateGeometry` (`NotchDetector.geometry`, `compactExtraWidth`, `setFrame`) | `Sources/DroppyApp/Windows/NotchPanel.swift:451-519` | Yes | **Not changed**. |
| `NotchHUDView.body` / `expandedPanel` / `onAppear` / `.task` | `Sources/DroppyApp/Views/NotchHUDView.swift:112-179` | Yes | **Not changed**; `refreshCalendar()` is an async `Task`. |
| `openingTab` (reads `AgentVisibility` / defaults) | `Sources/DroppyApp/Views/NotchHUDView.swift:250-253` | Init / close only | **Not changed**; never runs on the open turn. |
| `island-opened` recorder event | `.../NotchPanel.swift:248`, `Services/ValidationRecorder.swift` | Yes | Timestamp is synchronous, IO on a utility queue. Behaviour preserved by the refactor. |
| `MarketService` (network fetch, `@MainActor`) | `Services/MarketService.swift:73-163` | No | Used only by Settings › Droplet detail sheet; off by default; fetch runs on `Task`. |
| `AgentStatsSummary` | `Services/AgentStatsSummary.swift:1-50` | No | Only the Settings droplet detail sheet; pure aggregation. |
| `WindowList` | `Services/WindowList.swift:1-32` | No | Only the Settings detail sheet's `.task`. |
| `NearbyShare` | `Services/NearbyShare.swift:1-22` | No | Clips context menu + Settings; `canShare` (AirDrop query) is evaluated only when that menu is drawn, not on open. |
| `ClipboardService.addFiles` / `acceptDrop` | `Services/ClipboardService.swift:226-241` | No | Drop path; ordered loader loads file URLs asynchronously. |
| `ShelfTrayStore.add` / `addCopies` / `acceptDrop` | `Views/Shelf/ShelfTrayStore.swift:67-121` | No | Drop path; copies run on a detached utility task. |
| `ClipboardSync.readOthers` / `finishMerge` | `Services/ClipboardSync.swift:124-200` | No | Actor/`Task`, off main, on startup and a 1-minute cadence. |
| `NowPlayingService` volume debounce guard | `Services/NowPlayingService.swift:186-196` | No | Only on a volume command; async. |
| `HotKeyCenter.register` bounds guard | `Services/HotKeyCenter.swift:14-22` | No | Startup registration only. |
| `ShortcutCenter.KeyCombo(stored:)` | `Services/ShortcutCenter.swift:13-20` | No | Startup / settings only. |
| `IslandNotesView.keepsIslandOpen` | `Views/IslandNotesView.swift:44-48` | No | Only in `onChange(of: editing)`. |
| `NoteCapture` / `NoteDates` / `NotesDatabase.decodeLegacy` | `Services/Notes/*` | No | Note capture and legacy import; not on open. |

### Which build, and the single-instance rule

`AppDelegate.swift:56-64` terminates a second copy with the same bundle ID
("one island per Mac"): **a second instance is not safe** while the installed
copy runs — it quits itself and records nothing. The 09:50 baseline was the
installed release, so quit that copy and relaunch the same installed build with
the environment set. Launching the in-bundle executable directly preserves
bundle identity (its `Info.plist` lives inside the `.app`) and passes the env
reliably:

```bash
BASE=/tmp/droppy-open-probe-20261117
osascript -e 'quit app "Droppy Local"'
pgrep -fl 'Droppy Local' || true                       # must be empty
DROPPY_OPEN_PROBE=1 DROPPY_VALIDATION_LOG="$BASE" \
  "/Applications/Droppy Local.app/Contents/MacOS/Droppy Local" >/dev/null 2>&1 &
sleep 2
pgrep -fl 'Droppy Local'                               # exactly one copy
```

Do **not** set `DROPPY_ISOLATED_REVIEW_ROOT` — isolation disables the probe
(`OpenLatencyProbe.isEnabled`). The island must start **closed** and unobstructed.

**Committed numbers need the new build.** If `/Applications/Droppy Local.app`
is still the pre-change copy, `island-opened` will populate but
`island-open-committed` will be `n=0`. To get both series, the lead must first
install this branch's release (`scripts/install.sh release`) and then relaunch
with the env above. (Alternative for a dev-only read: run
`DROPPY_OPEN_PROBE=1 DROPPY_VALIDATION_LOG="$BASE" .build/release/DroppyApp`
after quitting the installed copy — but that is not the installed release.)
After the run, quit the probe copy and relaunch the installed app normally
(no env vars) so the owner's app is back to its usual state.

### Exact commands (lead holds the build/test lock)

```bash
# 0. Pure parser/self-check — no app, no posting, no log file needed:
python3 -I scripts/probe-open-latency.py --self-test

# 1. 50 paired opens (posts Darwin notifications; do not click or type while it runs):
python3 -I scripts/probe-open-latency.py "$BASE" --count 50 --interval 0.25

# 2. Re-parse the same log without posting again:
python3 -I scripts/probe-open-latency.py "$BASE" --parse-only
```

Step 1 prints both series and writes `$BASE.open-latency.json`. No `swift build`,
`swift test`, `swift run`, install, relaunch, `open` of another app or physical
input is needed for these steps; the only launch is the env-var relaunch above.

### Pure parser maths

All maths is pure and in `scripts/probe-open-latency.py` (exercised by
`--self-test`):

- `pair_latencies_ms(events, stop_event)`: walk events in call order; keep
  `last_trigger = event.time` on `open-trigger`; on `stop_event`, if
  `0 <= event.time - last_trigger < 5 s`, emit `(event.time - last_trigger) * 1000`
  and clear `last_trigger`. Called twice, once per stop signal.
- `percentile(values, f)`: sort; for `n > 1`, `i = (n-1)·f`, interpolate between
  `floor(i)` and `ceil(i)` (numpy's default convention).
- `summarize`: `n`, `min`, `p50`, `p95`, `max`, `mean`, `values_ms`, and a
  `passes_target` flag for `p95 < 100 ms`.

### Results (lead, 2026-11-17 21:30–21:31 UTC)

Target: **p95 < 100 ms** for each series. Keep the first-open sample, record
the desktop context (macOS version, model, Spotify/Music running, haptics),
and keep every log including bad runs.

| Run | build | n opened / n committed | opened p50 (ms) | opened p95 (ms) | opened max (ms) | committed p50 (ms) | committed p95 (ms) | committed max (ms) | p95 < 100 ms? | Context |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| recheck-1 | installed release, branch `fix/bug-audit-2026-11-17` | 50 / 50 | 0.49 | 0.66 | 143.23 (first, cold) | 6.81 | 8.83 | 209.04 (first, cold) | PASS / PASS | island closed at start, macOS 26.6.1, Mac16,12, Spotify running, haptics default |
| recheck-2 | same build, same process, second pass | 50 / 49 | 0.45 | 2.10 | 53.31 | ≈5.0 | ≈9.0 | 53.92 | PASS / PASS | same context; one committed event unpaired |
| audit-1 (2026-11-18) | installed release, main `823ade5` (bug audit #6 + features #13/#14/#15) | 50 / 49 | 0.25 | 1.39 | 79.28 (first, cold) | 2.66 | 3.93 | 95.83 (first, cold) | PASS / PASS | graceful quit then `open --env DROPPY_OPEN_PROBE=1 --env DROPPY_VALIDATION_LOG=<base>`; island closed at start; normal launch restored afterwards; probe log and JSON kept under the session temp folder per the "keep every log" rule |

The 2026-11-18 row is a re-measurement after the audit fixes and the three
Step-2 features landed, not an A/B claim: run-to-run host load varies, so the
small shift from the 11-17 numbers is not attributed to the changes. Both runs
sit far inside the 100 ms target. The one unpaired committed event matches the
behaviour noted in recheck-2.

Measured by the lead on the installed release (launched with `open --env
DROPPY_OPEN_PROBE=1 --env DROPPY_VALIDATION_LOG=<scratch base>` after a graceful
quit; relaunched normally afterwards). Combined 100 opens: opened p50 0.48 ms /
p95 1.67 ms; committed p50 5.91 ms / p95 9.03 ms. The only samples over 100 ms
are the first, cold open (143 ms opened, 209 ms committed), up from 97.6 ms this
morning; it builds the SwiftUI island content once. Neither series is a
displayed frame (window-server compositing is not included).
