# Two simultaneous Live Activities — 2026-11-27

The priority queue already supported up to four activities, but the compact pill crowded them all into the left side as one primary plus small side pills. `DualLiveActivityLayout` now splits the first two across the notch:

- one activity: unchanged, primary seat on the left and its detail on the right;
- two or more activities: the highest-priority activity is on the left side of the notch and the next is on the right side, each with its own icon/title;
- approvals still outrank Live Activities and use the full approval treatment;
- overflow beyond two remains queued but is not crowded into the notch wings.

Tests cover the empty, single-activity fallback and two-sided split.
