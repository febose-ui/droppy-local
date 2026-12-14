# relay1 baseline, 8 December 2026

Measured in this worktree before the backlog implementation. The installed
`/Applications/Droppy Local.app` was left running and untouched. Runtime numbers
therefore come from the isolated offscreen review copy, not from the owner's
real island.

## Gates

- Release build before carry-over: green, 335.27 s, zero warnings
  (`/tmp/relay1-build-clean.log`). Incremental release build after the carried
  keychain-startup fix: green, 174.17 s, zero warnings
  (`/tmp/relay1-carryover-build.log`).
- Current debug test baseline at `240724c`: **1,284 tests, 9 skipped,
  12 failures** in 171.7 s. All 12 failures were in the single real-window
  `FilePreviewLifecycleTests.testRealPreviewWindowPDFSequenceFromTodaysFiles`;
  the same test passed alone in 3.03 s, so this is an order-dependent or
  windowing-environment flake to fix during the pass, not a known product
  regression. The prior worktree baseline was 1,282 tests, 9 skipped, 2
  timing-threshold failures in `ClipAvailabilityTests`.
- `scripts/bundle.sh release`: green; strict `codesign --verify --deep --strict`
  on `build/Droppy Local.app`: green.

## Launch

`docs/measurements/launch-relay1-baseline.json`:

- `startup-ready`: one sample, median/min/max **65.053 ms**.
- `startup-menu-ready`: not emitted by the isolated review copy.
- island-open latency: unmeasured. `OpenLatencyProbe` is deliberately disabled
  for isolated runs, while a second non-isolated copy self-terminates because
  the owner's installed Droppy is already running and must not be touched.

## Controlled idle

Two valid 10-minute runs of the already-running isolated offscreen app, 120
samples each with the first 12 discarded:

| run | mean CPU % | max CPU % | wakeups/s mean | wakeups/s max | footprint first→last MiB | footprint drift MiB | resident mean MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| before-1 | 0.00260 | 0.04785 | 1.3004 | 1.7982 | 28.126→28.345 | +0.219 | 76.225 |
| before-2 | 0.00164 | 0.01261 | 1.2743 | 1.9964 | 28.454→28.360 | −0.094 | 74.416 |

Full evidence: `docs/measurements/idle-controlled-before-1.{csv,json}` and
`docs/measurements/idle-controlled-before-2.{csv,json}`.

## Snapshots

59 pre-change PNG renders are under `docs/snapshots/relay1/before/`.
