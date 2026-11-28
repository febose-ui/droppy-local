# Smoothness measurements — 2026-11-27

Branch: `smooth/base-2026-11-27`, based on `qol/08-real-app-packaging` (`cfdda10`). Worktree: `/Users/ops/droppy/.worktrees/qol-20261127`.

## Method notes

`xctrace record --template 'Animation Hitches'` was attempted three times against `DROPPY_ISLAND_REVIEW=1 .build/release/DroppyApp`. The target ran and finished, but xctrace never completed saving a usable trace (`Document Missing Template Error` after extended waits). Do not keep retrying it unchanged. The useful baseline so far is the app's own island-review frame log.

Baseline review command:

```sh
DROPPY_ISLAND_REVIEW=1 .build/release/DroppyApp
```

## Round 0 baseline observations

| Flow | Current number | Target | Status |
|---|---:|---:|---|
| Launch/compact pill width settle | about 12–15 logged width changes over ~0.36s, width path 347→319→345 in the first captured run | no visible flicker/layout jump | below target |
| First programmatic open | open requested at 1.00s; expanded frame first logged at 1.18s (~180ms) | <150ms | below target |
| Reopen while closing | requested 2.60s; expanded frame logged 2.62s (~20ms) | interruptible/no snap | good in this probe |
| Close/unmount | close at 2.50s; compact frame returned at 5.02s in first probe | no flicker/jump | needs instrumentation; not necessarily a dropped-frame problem |
| Idle CPU/wakeups | not yet measured this run | <1% CPU, no wakeups | unmeasured |
| Animation Hitches export | unusable trace export | numeric hitch ratio | blocked by xctrace save/export failure |

Important evidence logs in `/tmp` may not survive reboot: `/tmp/droppy-round0-island.stdout` was overwritten by a retry and is no longer a valid baseline; `/tmp/droppy-round1-island.stdout` is from an experiment that was reverted.

## Round 1 experiment, reverted before commit

Experiment: coalescing/snapping `compactWing` geometry updates in `NotchPanel` reduced logged compact geometry lines from 26 to 10 in one probe, but did not fix the root visual pop: other service observers still animated the compact width down to ~273–287pt before the delayed wing measurement snapped it back to 345pt. The change was reverted and must not be committed as-is.

Likely root cause to investigate next: compact width is a feedback loop among service-state observers (`NowPlaying`, `LiveActivityCenter`, `AgentMonitor`, charging) and measured wing width. During launch the fallback `compactExtraWidth` changes as asynchronous service state arrives, while the measured wing width is also changing. Freezing only the wing measurement is insufficient. Investigate holding a single launch-time compact width until both service state and measured wing width have settled, or separating content measurement from service-state fallback sizing so width convergence is monotonic.

## Command Center Liquid Glass scrolling — 2026-11-28

Branch: `feat/glass-command-center`, stacked on PR #77 (`optimise/02-command-center-fit`). Fixture: `DROPPY_COMMAND_CENTER_PERF=1`, release binary, isolated preferences, all eight tiles placed on one grid page, three programmed vertical scroll passes. Host: MacBook Air, macOS 26.6.1, built-in 60 Hz display (not ProMotion). No real pointer or keyboard input was driven.

### Animation Hitches before/after

Before means the PR #77 board plus the same isolated scroll fixture, without the glass overlay. After means the Liquid Glass implementation.

| Metric over the 1.0–7.0 s scroll window | Before | After |
|---|---:|---:|
| Instruments `hitches` rows after 1 s | **1 × 216.7 ms** at 1.016 s | **0** |
| Frame-lifetime p50 | 16.11 ms | **16.12 ms** |
| Frame-lifetime p95 | 33.34 ms | **33.33 ms** |
| Frame-lifetime max | 41.47 ms | **48.52 ms** |
| Surface swaps in window | 332 (55.3/s) | **353 (58.8/s)** |
| Frame-start gap p95 | 33.34 ms | **16.79 ms** |

Per-pass after numbers: down 58.9 swaps/s, up 57.8 swaps/s, down 59.4 swaps/s. Median frame lifetime stayed at one 60 Hz display interval. Some glass frames have two/three-interval lifetimes (p95 33.33 ms, max 48.52 ms), but Instruments did not classify any post-startup frame as a hitch. The 120 fps ProMotion target could not be verified on this 60 Hz MacBook Air; the implementation adds no production timer, polling loop or per-frame state write, so refresh-rate scaling is left to the system compositor.

A SwiftUI-template recording was also attempted. Instruments 16.0 / Xcode 26 completed the trace but reported **“Trace file had no SwiftUI data”**, matching the currently broken SwiftUI instrument on macOS 26.6; no SwiftUI lane numbers are available from this toolchain.

Evidence captures are in `docs/evidence/command-center-glass/`; raw Instruments exports remain outside the repository in `/Users/ops/droppy/backups/glass-evidence-20261128/`. The bitmap captures prove layout/scroll position but do not include WindowServer-composited Liquid Glass; literal composited screenshots or video need Screen Recording permission.
