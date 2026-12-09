# Relay 4 — island page-switch latency

Method: `scripts/probe-page-switch.py` drives the real island in an isolated
review root (`DROPPY_PAGE_PROBE=1`, fail-closed like the open probe). Every
trigger writes one allowlisted tab name into the isolated root and posts a
Darwin notification; the commit event is recorded by a one-shot beforeWaiting
run-loop observer after the tab change renders. Raw data:
`page-switch-relay4-before.json` and `page-switch-relay4-after-audio-notes.json`.

## Harness lessons (fixed this round)

- The first harness version sent every step through `open(at:)`. In the
  offscreen review environment that re-ran the whole open path (open morph,
  geometry, monitors) on many steps, piling work onto the main thread until
  commits stalled for seconds and the run died. Production never sees this:
  `setExpanded(true)` early-returns once the island is visibly open. The probe
  now sets `island.destination` directly while expanded, so each step is a
  pure tab change; the freezes disappeared and all 333 steps complete.
- A commit that never arrives is a measurement, not a harness death: the
  script now records a synthetic ceiling measurement and keeps driving.

## Numbers (release, WMO, same machine)

| series | n | p50 | p95 | max |
|---|---:|---:|---:|---:|
| before (first harness) | 333 | 11.45 ms | 25.5 ms | 67.3 ms |
| after audio cache + notes fix (fixed harness) | 333 | 14.18 ms | 32.07 ms | 91.8 ms |

The two series are **not** directly comparable: the harness changed between
them (the old one sometimes forced extra layout passes, the new one measures
the pure SwiftUI commit), and host load differed. The honest reading is the
shape, not the delta: shelf transitions are the slowest cluster in both.

## Where the time goes

- Everything → shelf is the slowest cluster (before p50 16–26 ms,
  `agents → shelf` p95 57.5 ms): switching to the shelf constructs the music
  page (artwork, lyrics row, visualiser, output menu) because pages are built
  per switch, not kept alive.
- `agents → *` is next: the Agents page tears down monitor-driven rows.
- Non-shelf page-to-page switches sit at p50 9–13 ms.

## Changes made

1. `AudioOutput.cachedSnapshotOffMain` (actor-shared, 10 s TTL): visiting the
   shelf no longer wakes Core Audio and republishes the same output list on
   every switch. This is an efficiency fix (IPC/wakeups on utility threads),
   not a latency fix — the enumeration was already off-main.
2. The Notes idle render no longer nests a collapse tap gesture when no note
   is open. Besides removing a real intermittent crash (SwiftUI gesture-type
   recursion in hosted layouts), the empty-notes page builds a shallower view
   type on every visit.

## Still open

- A same-session A/B of the audio cache (one-binary toggle) was not run; the
  cache's value is wake/IPC reduction and it stays on those grounds.
- The shelf's music page construction is the remaining big cost. Candidates:
  defer the queue/lyrics rows until after first frame, reuse the downsampled
  artwork across switches, or keep the shelf pages alive once built.
