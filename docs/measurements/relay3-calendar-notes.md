# Relay 3 Calendar and Notes visual pass — 2026-12-09

Before evidence: `docs/snapshots/relay3/tokens/` (the current pre-pass state after the design-token migration). After evidence: `docs/snapshots/relay3/calendar-notes/`.

## Changes

- Schedule day stepping now has plain left/right arrow keyboard shortcuts in addition to the visible previous/next buttons and their VoiceOver labels.
- Event times moved down one hierarchy level from emphasis to body type and use the shared secondary text colour, making the subject the dominant text in each row.
- Notes row spacing, facts spacing, vertical padding and corner radius now use `DroppyUI.Space` / `DroppyUI.rSmall` rather than one-off numbers.
- Notes list section spacing moved onto the same rhythm. The rows are slightly more compact; in `notch-notes.png` the Anytime section now becomes visible at the bottom instead of being entirely below the fold.

## Proof

- `swift build`: passed, **0 warnings**.
- `swift test --filter IslandTodaySurfaceTests`: **7 tests, 0 failures**, including the new plain-arrow keyboard shortcut regression test.
- Snapshot render: 58/58 PNGs, no missing or failed renders.
- Pixel drift from the token-pass snapshots: calendar day 1.71%, categories 0.85%, browsed schedule day 1.88%; notes list 17.87% because rows intentionally shifted upward and revealed the next section, notes empty 2.24%, expanded note 4.47%. The handoff chooser was visually unchanged apart from fixture noise (0.02%).
