# Optimisation round 1 — idle resource timers

Branch: `optimise/01-idle-resource-timers` on `optimise/base-2026-11-27`.

## What changed

1. **Brightness polling follows its Live Activities switch.** Before, the watcher sampled DisplayServices every 250 ms whenever the private symbol existed, even if the Brightness activity was switched off; only the visible post was gated. Now `updateBrightnessWatcher()` starts the 250 ms timer only while `settings.live.brightness` is on and DisplayServices is available, and the defaults observer tears it down as soon as the setting changes.
2. **Display reconciliation backs off.** Before, the display-layout fallback timer fired every 5 seconds for the life of the app. Now it keeps that fast cadence through the unstable first minute after launch or a real layout rebuild, then drops to every 30 seconds with a 5-second tolerance. Late/missed display recovery is retained; steady-state wakeups are not.

## Before / after

| Path | Before | After |
|---|---:|---:|
| Brightness activity switched off | 240 timer wakeups/minute, no user-visible benefit | 0 brightness wakeups/minute |
| Brightness activity switched on | 240/minute | unchanged, because the feature is enabled |
| Display sync, first unstable minute | 12 checks/minute | unchanged |
| Display sync, stable layout | 12 checks/minute forever | 2 checks/minute |

These are wakeup-count reductions from the timer cadences, not a claim that total idle CPU is already under target. Clipboard, Caps Lock, agents and live UI still need the broader item-3 work.

## Verification

- Focused regression tests: **4/4 passed**.
- Full debug suite: **835 tests, 1 skipped, 0 failures** in 28.947 s.
- Full release suite: **835 tests, 1 skipped, 0 failures** in 22.452 s.
- Release Pulse after the change: end-to-end p95 **116.38 ms** including the intentional 80 ms dwell; dwell-bypassed wall **17.17 ms**, CPU **4.09 ms**; query p95 **2.530 ms**.
- `git diff --check`: clean.

## Remaining risk

The default Brightness activity remains on, preserving the legacy behavior; users who turn it off now actually stop its polling. A larger idle win requires either a public brightness-change event (none exists) or a product decision to sample less eagerly while the feature is on.
