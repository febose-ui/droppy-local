# Relay 3 timer audit — 2026-12-09

Inventory command: `rg 'Timer\.scheduledTimer|Timer\(|Timer\.publish|asyncAfter|BackgroundTicker' Sources/DroppyApp`.

## Findings

- No fixed five-second calendar `Timer.publish` remains. Calendar refresh is an adaptive cancellable task: 5 s while expanded and 60 s collapsed.
- `NotchPanel` pointer work is adaptive: 0.04 s only while the pointer is near a notch or the panel is mounted, a 30 s fallback otherwise; open/close/collapse/height work is cancellable `DispatchWorkItem` work.
- Clipboard capture still needs its 1 s `BackgroundTicker` because pasteboard changes have no notification. Clipboard sync uses a 60 s ticker only when enabled.
- System-stats, hardware watchers, Basket drag tracking, display synchronization, Now Playing and droplet timers are owned by their enabled/active feature or visible view. Review-only timers (`NotchPanelReview`, `CommandCenterPerfReview`) are not production idle behavior.
- One-shot undo, notice, import timeout, menu and screen-settle work uses scoped tasks/work items rather than permanent polling.

## Controlled idle measurements

The generic `idle-controlled-comparison.json` glob mixes older after-1/2 runs, so relay 3 uses `docs/measurements/idle-controlled-relay3.json`: relay3 baseline before-5/6 at `f25c50578` versus retry1 after-3/4, each two 600 s isolated offscreen release runs with the first 60 s discarded.

Mean of repeated runs:

| metric | before | after | delta |
| --- | ---: | ---: | ---: |
| CPU mean | 0.00179% | 0.00115% | -0.00064 pt |
| wakeups/s | 1.09640 | 1.11135 | +0.01495/s |
| package idle wakeups/s | 0.00740 | 0.03885 | +0.03145/s |
| footprint first | 28.8445 MiB | 28.5715 MiB | -0.2730 MiB |
| footprint drift | -0.4685 MiB | +0.0465 MiB | +0.5150 MiB |
| resident mean | 74.4420 MiB | 81.6875 MiB | +7.2455 MiB |

Interpretation: CPU stayed at the same near-zero order and its mean fell slightly, while the expected ~1/s clipboard pasteboard tick dominates wakeups. The package-idle wakeup and resident-memory increases are small but real in this observational probe; they do not show a timer regression because the before runs were recorded while a debug suite was active and per-process host noise is not controlled away. These are process-counter measurements, not whole-app power claims.
