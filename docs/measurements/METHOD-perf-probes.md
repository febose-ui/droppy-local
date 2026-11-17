# Performance probes: method and what is still unmeasured

Lane 5 (performance) added three probes and two small fixes. Nothing here was built, run or measured by the lane that wrote it. The lead holds the build and measurement lock, so every number below is a pending measurement, not a result.

## Probes

| Probe | Command | What it reads | Writes |
| --- | --- | --- | --- |
| Idle, 10 minutes | `scripts/measure-idle.sh <label> [--seconds 600] [--settle 60] [--pid N]` | `proc_pid_rusage` on one running `DroppyApp` process, via `scripts/idle-sample.c` (no root) | `docs/measurements/idle-<label>-<stamp>.csv` and `.json` |
| Launch and island-open latency | `python3 -I scripts/measure-launch.py <validation-log-base> <label>` | `<base>.events.jsonl` written by a launch with `DROPPY_VALIDATION_LOG=<base>` | `docs/measurements/launch-<label>.json` |

Both scripts are read-only with respect to the app. Neither launches, quits, installs or relaunches it. The lead starts the installed app, sets the state (island closed, Spotify or Music running or not), then runs the idle probe.

### Idle probe details

- Samples every 5 s for the requested duration (default 600 s, 120 samples). The first `--settle` seconds (default 60) pass before sampling starts.
- CSV columns match the existing files: `elapsed_s, cpu_percent, interrupt_wakeups_s, package_idle_wakeups_s, footprint_mib, resident_mib, billed_energy_counter_delta`.
- The JSON summary gives the sample mean (equal spacing, so this is the time-weighted mean), the maxima, and footprint first, last, min, max and drift. Drift is the number that shows whether the footprint is flat over time.
- A partial CSV is kept if the process exits mid-run. Samples are never discarded.
- The JSON records the operator-set context that the script cannot see: macOS version, model, whether Spotify or Music is running. It does not record island state; write that in the label or the notes.
- The summary `awk` was checked by hand against `idle-final.csv` (36 samples, footprint mean 38.38 MiB). The script itself has not been executed by this lane.

### Launch and island-open probe details

- Startup numbers come from the app's own `startup-menu-ready` and `startup-ready` events, measured from process start in milliseconds. Pick a label per launch; the script refuses to overwrite an existing JSON.
- Island-open latency is **not measurable from the current app**. `toggleIsland` is recorded as a `shortcut` event, but nothing records when the island becomes visible. The script pairs each `shortcut` (action `toggleIsland`) with the next `island-opened` event within 5 s and reports `unmeasured` when none exists.

## Fixes in this lane (each has a regression test; none is built yet)

1. **Queue artwork carried over to a different track.** Artwork for Playing Next is keyed by playlist position. When the playlist or the track at a position changed, the old picture stayed and was never reloaded. `NowPlayingService.unchangedPositions` keeps only positions whose track is identical. Test: `MediaLifecycleTests.testQueueArtworkKeepsOnlyPositionsWhoseTrackIsUnchanged`. Note: this test exercises a new static helper, so on the pre-fix tree it fails to compile rather than failing an assertion.
2. **Watermark preference rewritten every minute.** A clipboard merge (60 s ticker) wrote `clipboard.sync.merged` even when no peer had new clips. The write now happens only when the watermark changes. Test: `ClipboardSyncLifecycleTests.testRepeatMergeWithUnchangedWatermarkDoesNotRewritePreferences`, which counts writes through a `UserDefaults` subclass. This test fails on the pre-fix tree (two writes instead of one).

## Numbers the lead must measure (not yet measured)

Run each on the installed app, in this order, leaving at least 60 s between launch and sampling. Keep every CSV, including bad runs.

1. **Idle, closed island, Spotify playing:** `measure-idle.sh idle-closed-playing`. Watch `interrupt_wakeups_s` and `footprint.drift_mib`. Previous CSVs already show ~7.7–13.6 wakeups/s with Spotify open, and they do not establish an improvement.
2. **Idle, closed island, nothing playing (no Spotify or Music running):** `measure-idle.sh idle-closed-quiet`. This is the lowest-activity case. It isolates the stats (60 s), clipboard (60 s) and basket/caps tickers from media polling.
3. **Idle, closed island, Music open but stopped:** `measure-idle.sh idle-music-stopped`. A stopped player is still polled every 15 s (see Suggestions).
4. **Footprint over 10 min:** from runs 1 to 3, check that `drift_mib` stays near zero and `max_mib - min_mib` is small. Do not use these numbers to claim an overall improvement; they cover one process in an uncontrolled desktop.
5. **Launch:** launch the installed app with `DROPPY_VALIDATION_LOG=<scratch base>`, wait for `startup-ready`, quit it, then run `measure-launch.py <base> launch-<date>`. Previous values were 283 ms (warm) and 578 ms initially; these are not claimed as current.
6. **Island-open latency:** not measurable until the app emits an `island-opened` event (see Suggestions). Do not report a number for this until then.

## Limits of this lane's evidence

- Nothing here was compiled or executed. The Swift fixes and the new tests have not been run in debug or release.
- The tests use fake scripts (`NowPlayingService` with injected executors, fake clipboard storage). They do not exercise Music or Spotify, iCloud, or a real island.
- `measure-idle.sh` sees one process. Other Droppy processes, system daemons, and the IOKit power sources are outside it.
- Ordinary host input and other apps are not suppressed, as in earlier CSVs (`docs/release-validation.md`). These are observational numbers.

## Suggestions for files this lane does not own

These are not implemented. Each needs its own measurement before anyone changes it.

- `Views/Island*` / `Windows/NotchPanel.swift` (lead): `LiveActivityCenter` calls `NowPlayingService.setWatched("island", !isClosed)`, so the fast 1.5 s poll runs whenever the island is open, on any tab. Only the music page needs it. Narrowing the watcher to the music page would cut osascript spawns while Home or Schedule is showing.
- `Views/IslandCompactPill.swift` (lead): the pill observes the whole `SystemStatsService`, so every stats publish re-evaluates it, even though it needs only `battery` and `isChargingHUDActive`. Observing a narrower object would stop the 60 s closed-state redraw.
- `Windows/NotchPanel.swift` (lead): add `ValidationRecorder.event("island-opened")` when the island becomes visible. Without it, island-open latency cannot be measured.
- `NowPlayingService` cadence (owner decision): a paused or stopped player is polled every 15 s and an unwatched playing one every 8 s. Track and play-state changes already arrive as notifications, so the 8 s and 15 s polls mostly refresh elapsed time and volume. Lengthening them is a policy change, and AGENTS.md records the current cadence as deliberate. Measure first (suggestion 1 and 3 above).
- `ClipboardSync` peer merge: every minute it re-reads and decodes every other Mac's JSON, even when none changed. Skipping unchanged files by modification date would avoid that, but needs care with the watermark semantics. Measure the folder size and merge time before changing it.

## 2026-11-17 executed probes (lead)

The probes were run on the installed app with Spotify open; ordinary host input was not suppressed. The `island-opened` event from suggestion 3 was implemented (`NotchPanel.setExpanded`), but this pass did not press a real shortcut, so latency is still unmeasured.

| Probe | Before | After |
| --- | --- | --- |
| Idle CPU (mean / max) | 0.03065% / 0.11766% (120 samples) | 0.03175% / 0.08338% (99 samples) |
| Interrupt wakeups (mean / max) | 5.1890/s / 17.3947/s | 13.4533/s / 44.5547/s |
| Footprint first → last | 53.67 → 48.97 MiB | 34.735 → 37.079 MiB |
| Launch: menu-ready / startup-ready | — | 14.6 ms / 152 ms |

Raw data: `droppy-before-20261117.csv` (system temp, 10 min exactly), `idle-after-integrated-20261117-075353.{csv,json}`, `launch-after.json`. The after sample covered 495 s of monotonic time inside a 10-minute wall window; host sleep or throttling is the likely reason for the shorter sample. Footprint start differs by ~19 MiB between the two runs, so it is not a like-for-like comparison. CPU means are effectively the same (both ~0.031%). The higher wakeup rate in the after window is an observation, not evidence of a regression from these changes: agent and host activity differed between the two windows, and no factor was controlled. These numbers cannot establish whole-app idle performance, a footprint trend, or the under-100 ms island-open target.

## Controlled idle rerun (Lane 4, 2026-11-17)

The 2026-11-17 before/after pair above is **not comparable** and is preserved only as history. One window yielded 120 samples / 600 s monotonic, the other 99 samples / 495 s; footprint start differed by ~19 MiB (steady state vs. freshly launched); agent and host activity were uncontrolled; and no media or island state was held constant. `scripts/measure-idle.sh` is left as-is. This section defines a replacement probe with a fixed protocol and an explicit repeatability range.

### Script and protocol

`scripts/measure-idle-controlled.sh` reuses read-only `scripts/idle-sample.c` (unchanged) and never launches, quits, installs or relaunches any app. It samples one already-running `DroppyApp` PID with `proc_pid_rusage` on `CLOCK_MONOTONIC`. It starts no media app, so it quits none: Spotify was running at planning time and is deliberately left alone. The only OS interactions are read-only `pgrep`/`ps`/`sw_vers`/`sysctl`/`PlistBuddy`/`git rev-parse`/`shasum`, plus a temporary `clang` compile of the sampler.

Per run:

- **Fixed window:** `idle-sample.c PID 600` produces exactly 120 five-second samples over 600 s of monotonic time (5 s × 120 = 600 s). A run is only `valid` when it has 120 rows and a last-sample elapsed of 595–605 s; the sampler's exit code is also checked. A bad run is kept (CSV + JSON) and flagged `valid: false` with the reason — never silently trimmed or back-filled.
- **Warm-up discard (`--warmup`, default 12 = 60 s):** the first N samples are excluded from **every** statistic, so `footprint_first_mib` is a settled baseline that can be compared across phases. This directly addresses the ~19 MiB footprint-start mismatch above. The raw CSV keeps all 120 samples; the JSON records `total_samples`, `samples_used` and `warmup_samples_discarded`. All four runs in a comparison must use the same `--warmup`.
- **Recorded context:** build identity (`kind`, app path, bundle id/version, git commit, binary SHA-256, exact launch command), host (macOS/build/arch/model/chip), Spotify/Music state before and after, best-effort `claude`/`codex`/`node` process counts before and after, ISO start/finish and the exact script invocation. A player state change during a run is recorded as a confound. Island state is operator-set and goes in `--note`; it is not auto-detected.
- **Statistics:** mean and max CPU, mean and max interrupt wakeups, package-idle wakeup mean, footprint first/last/min/max/drift, resident mean, and a per-run 95 % CI for the CPU mean. The CI assumes independent samples; five-second samples are autocorrelated, so it **overstates precision** and is secondary.

Four runs, same host and same installed build unless the lead intentionally changes the build between the before and after phases (record the git commit / SHA-256 in each JSON):

```sh
scripts/measure-idle-controlled.sh run before-1 --note "closed island; Spotify playing; host idle"
scripts/measure-idle-controlled.sh run before-2 --note "closed island; Spotify playing; host idle"
scripts/measure-idle-controlled.sh run after-1  --note "closed island; Spotify playing; host idle"
scripts/measure-idle-controlled.sh run after-2  --note "closed island; Spotify playing; host idle"
scripts/measure-idle-controlled.sh summarize
```

Before each run: launch/relaunch the app, set the island to closed, leave Spotify in the same state, and allow a short operator settle. Add `--pid N` only if more than one `DroppyApp` exists. Re-running a tag needs `--force`. Each run takes ~10 min of measurement plus the settle; four runs take ~40 min. If any run is `valid: false`, re-run that tag with `--force` before summarizing.

**Raw output paths** (relative to the repo root; all under `docs/measurements/`):

- `idle-controlled-before-1.csv` / `.json`, `idle-controlled-before-2.csv` / `.json`
- `idle-controlled-after-1.csv` / `.json`, `idle-controlled-after-2.csv` / `.json`
- `idle-controlled-comparison.json`

`summarize` re-derives metrics from the four CSVs and writes `idle-controlled-comparison.json`: for each phase it reports `confidence_range_min_max` (min and max across the repeated runs) for CPU mean/max, wakeup mean/max, package wakeups and footprint first/last/min/max/drift, plus `mean_of_runs` and a `delta_after_minus_before_mean`. The **primary confidence statement is that min/max-across-repeats range**; it needs at least two valid runs per phase and the script warns when that is not met.

### What this establishes, and what it does not

Establishes: the repeatability of this per-process idle probe on this host under an operator-held state; whether CPU, wakeups and settled footprint are stable or drifting within and between two builds; a like-for-like before/after comparison when the four runs share host, media state, island state and warm-up.

Does **not** establish: whole-app or system-wide performance (one PID only); a cause for any wakeup or CPU difference (ordinary host input and other apps are not suppressed and agent activity is only counted, never controlled); a general footprint trend if the phases used different settle/warm-up or states; island-open latency or launch time (use the separate probes); real music playback, physical drag or Caps Lock behaviour; any result from a `valid: false` run. A non-zero delta is a signal to investigate, not proof that a code change caused it. The old CSVs and the 2026-11-17 table above remain untouched as historical records.

