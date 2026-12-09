# Relay 3 Transform / Drop Recipes pass — 2026-12-09

## Changes

- Split the 802-line `DropRecipesQuickView.swift` into a 255-line shell plus focused `+Run` (70 lines), `+Recent` (361 lines) and `+Support` (126 lines) extensions.
- Added light and dark offscreen snapshot coverage for the everyday runner's destination-validation state in `SnapshotRenderer+Transform.swift`; fixtures use isolated preferences and a nonexistent temporary destination, never real recipes or user folders.
- Validation messages are now scannable rows with an icon, neutral primary text and a quiet amber background instead of bare amber text, while the action remains directly underneath.
- Centralized workflow card/control radii in `DropRecipeWorkflowUI` and reused them in the runner tabs and shared cards.

## Proof

- `swift build`: passed, **0 warnings**.
- `swift test --filter DropRecipeWorkflowVisualPassTests`: **2 tests, 0 failures**.
- `swift test --filter DropRecipeSurfaceTests`: **4 tests, 0 failures**.
- Snapshot render: 60/60 PNGs, no failures, including the two new transform validation captures.
- Before/after validation snapshot drift: dark 15.55%, light 15.27%, intentionally concentrated in the validation message row; final evidence is under `docs/snapshots/relay3/transform/`.
