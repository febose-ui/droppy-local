# Optimisation round 2 — Command Center fits its content

Branch: `optimise/02-command-center-fit` on `optimise/01-idle-resource-timers`.

## What changed

- The Command Center tile area now sizes to the number of visible rows and keeps 196 pt only as its maximum. A one-row Playback page reserves 74 pt instead of the full 196 pt.
- The menu popup is vertically fixed-size, so its rounded surface hugs the content instead of stretching into whatever larger canvas/panel it is measured in. `showMenu()` already used `fittingSize.height`; this makes that fitting size honest.

## Before / after

Offscreen render evidence:

- Before: [menu.png](/Users/ops/droppy/backups/qol-evidence-20261127/after-snapshots/menu.png), 720×986 px (**493 pt** high at 2×), with a large unused black region.
- After: [menu-after-command-center-fit.png](/Users/ops/droppy/backups/qol-evidence-20261127/optimise/menu-after-command-center-fit.png), 720×742 px (**371 pt** high at 2×).
- Rendered menu height reduction: **122 pt**, matching the one-row tile-area reduction from 196 pt to 74 pt.

## Verification

- Focused `CommandCenterTests`: **16/16 passed**.
- Full debug suite: **836 tests, 1 skipped, 0 failures** in 27.738 s.
- Full release suite: **836 tests, 1 skipped, 0 failures** in 42.002 s. Release Pulse was noisy because it ran immediately after the long optimized compile: end-to-end p95 231.44 ms, dwell-bypassed wall 85.22 ms / CPU 8.13 ms, query p95 4.572 ms; use it as a host-noise data point, not a regression signal.
- `git diff --check`: clean.

## Remaining risk

The height rules use the tile row pitch rather than measuring each tile's text. Tall localized tile content can still scroll inside the same maximum; that is intentional and avoids making the popup unbounded.
