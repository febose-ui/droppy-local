# Pass 16 — 2026-11-22 — nicer: drop-catch haptic

Branch `pass16/plan-2026-11-22` off pass 15 tip `6b1de34`. Solo, no
subagents. A small feel improvement rather than a defect fix.

## The change

**A light trackpad tap when a file lands.** Droppy already popped
(`.generic`) when the island opened; now every drop surface answers the
catch too — `.alignment`, the pattern macOS uses for a snap landing:

- files dropped on the closed notch or open island (Clips' `acceptDrop`)
- files dropped on a basket (`ShelfTrayStore.accept`, both the plain and
  folder-targeted paths)

The tick fires inside the `loadFileURLs` completion — when files have
actually landed — not at drag-hover, and never for an empty result. All
haptics now go through one helper, `DroppyHaptics`, gated by the existing
**Haptic feedback** setting (`settings.general.haptics`); the island-open
pop moved onto it too, so the two patterns share one gate.

- Test: `testDropHapticFollowsTheHapticsSetting` pins the gate — on by
  default, off silences it.
- Review/isolated runs get haptics off already
  (`AppRuntime` overrides the key to `false`).

## Verified

- Debug: **804 tests, 1 skipped, 0 failures** (803 + 1 new).
- Release: **804 tests, 1 skipped, 0 failures**.

## Still open

- PRs #43–#63 untouched; this PR joins the queue.
- `/Applications/Droppy Local.app` still the pass-12 install.
- The physical feel needs a Force Touch trackpad to confirm; the gate is
  the part that's pinned headlessly.
