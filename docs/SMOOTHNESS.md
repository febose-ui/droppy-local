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


## Optimisation round 3 — compact pill settling fix

Root cause found: the first pill measurement was not stable truth. Battery
state began as an empty `BatterySnapshot` even though the power-source read is
sub-millisecond, and calendar facts also arrive asynchronously. The pill
therefore measured a temporary half-empty fallback, shrank, then expanded as
real battery/calendar content appeared. Coalescing only the measurement had
hidden the symptom without removing that content-state cascade.

Fixes on `optimise/03-compact-pill-settling`:

- initialise the battery snapshot synchronously (measured at about 0.067ms per
  power-source read on this machine), while keeping injected readers for tests;
- during a 1.5s launch/display-rebuild settling window, allow the measured
  compact wing to grow beyond the first allowance but never shrink below it;
- after that window the pill hugs the real measurement normally.

Verification probe:

```text
before:  width changed repeatedly through launch (roughly 12–15 logged frame
         changes over ~0.36s in the original baseline; the later reproduction
         showed 357→279→345 over ~0.8s)
after:   no compact-width geometry changes before the programmatic open;
         the first captured line stayed at 347x32 until the island opened
```

Permanent evidence copies:

- `backups/qol-evidence-20261127/smoothness/compact-before.log`
- `backups/qol-evidence-20261127/smoothness/compact-battery-only.log`
- `backups/qol-evidence-20261127/smoothness/compact-after-settling.log`

This fixes the launch width oscillation, not first-open latency. First open
remains the next measured target.

## Round 1 experiment, reverted before commit

Experiment: coalescing/snapping `compactWing` geometry updates in `NotchPanel` reduced logged compact geometry lines from 26 to 10 in one probe, but did not fix the root visual pop: other service observers still animated the compact width down to ~273–287pt before the delayed wing measurement snapped it back to 345pt. The change was reverted and must not be committed as-is.

Likely root cause to investigate next: compact width is a feedback loop among service-state observers (`NowPlaying`, `LiveActivityCenter`, `AgentMonitor`, charging) and measured wing width. During launch the fallback `compactExtraWidth` changes as asynchronous service state arrives, while the measured wing width is also changing. Freezing only the wing measurement is insufficient. Investigate holding a single launch-time compact width until both service state and measured wing width have settled, or separating content measurement from service-state fallback sizing so width convergence is monotonic.

## Optimisation round 4 — asynchronous frame display

Stage timing showed the cold open's synchronous `setFrame(..., display: true)`
forced the first expanded SwiftUI layout/display inside `updateGeometry`: about
95ms of the open path in one instrumented run. `display: false` now lets the
ordinary Core Animation commit present the new frame instead of forcing a
synchronous display flush during every frame update. This also affects compact
width animation frames, not just opening.

Probe numbers on this machine (4s after launch, cold first open followed by
warm opens): first committed open improved in one controlled probe from
166.63ms to 84.14ms; warm committed opens stayed about 6–12ms. A later clean
repeat under changing host/startup load measured 176.24ms cold, so cold-open
latency is improved but remains variable and is not yet guaranteed below the
150ms goal. The remaining cold cost is first expanded-view layout; prewarming
is the next candidate and must not merely hide the cost inside launch.

Verification evidence:

- `/tmp/droppy-open-opt3-baseline.open-latency.json`
- `/tmp/droppy-open-displayfalse.open-latency.json`
- `/tmp/droppy-open-opt4-final.open-latency.json`
