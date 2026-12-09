# Relay 3 design-token pass — 2026-12-09

Scope: `Sources/DroppyApp/Views` plus the token definitions in `Design/DroppyDesign.swift`.

## What changed

- Added semantic type helpers `captionFont`, `bodyFont`, `emphasisFont` and `titleFont` over the existing 9.5 / 11 / 12.5 / 15 pt scale.
- Migrated **832** numeric `DroppyUI.font(<size>)` calls in views to those helpers. Because `DroppyUI.font` already snapped those inputs to the same scale, most of that migration is representation-only.
- Migrated **26** direct `.system(size:)` text uses that were not SF Symbol metrics. The visible change is intentional: text now uses the app's Inter tokens instead of ad-hoc system/rounded type. Symbol-only `.system(size:)` uses remain because SF Symbol metrics are defined against the system font.
- Added semantic status colours: `activity`, `info`, `success`, `caution` and `danger`; retired stale/duplicate `rest`, `test`, `agentDone` and unused `blueDeep` tokens.
- Merged near-duplicate view colours into those tokens: `#5B8DF6`/`#5B8DEF` → `info`, `#34D399`/`#5FD49A` → `success`, `#FBBF24`/`#F0B249` → `caution`, and exact `danger`/`activity` uses. `amber` and `accent` now expose hex constants for live-activity and data-driven fallback use.
- Remaining numeric `DroppyUI.font` calls are large display/icon sizes (>15 pt) or genuinely dynamic sizes; remaining `Color(hex:)` uses are bespoke art/catalog/data-driven colours, not duplicates of semantic tokens.

## Regression proof

- `swift test --filter DesignTokensTests`: **5 tests, 0 failures**.
- New source tests fail on type-scale numeric `DroppyUI.font` uses and non-symbol `.system(size:)` text fonts in `Views/`, with explicit exemptions only for `DroppyRulerSlider.swift`, `NowPlayingLockWindow.swift` and scaled `Settings/SettingsArt.swift` artwork.
- New source test fails on hard-coded uses of semantic token colours in `Views/`; the only exemption is `DroppyRulerSlider.swift`, whose public default arguments cannot reference app-internal tokens.
- `swift build`: passed with **0 warnings** after migration.
- Offscreen render: 58/58 PNGs, no missing or failed renders. 18 were byte-identical despite time-relative fixtures. Largest intentional visual deltas:
  - `notch-notes-handoff-chooser.png` 19.83% differing pixels, because the sheet now uses Inter token metrics and is slightly more compact.
  - `notch-volume-ruler*.png` about 1.5–1.7%, because ruler tick labels moved from 7.5 pt system rounded type to the 9.5 pt caption floor and are more readable.
  - Other affected island surfaces were mostly below 1.1% pixel drift plus normal clock/time fixture drift.
- After snapshots are in `docs/snapshots/relay3/tokens/`; before snapshots are in `docs/snapshots/relay3/before/`.

## Retry completion addendum — hard-fail colour gate

- Audit result: the first pass had migrated text fonts and semantic duplicate colours, but the test did **not** fail on every new literal hex colour; bespoke view colours could still be added inline.
- Completion pass: ordinary view files now use `DroppyUI.Palette` for the remaining literal colours. The migration is representation-only: every token keeps the exact hex value it replaces.
- Explicit colour exemptions are limited to four files: `DroppyRulerSlider.swift` (public default arguments cannot reference app-internal tokens), `NotchKit.swift` (third-party fallback brand palette), `Settings/SettingsArt.swift` (generated illustration art), and `Settings/SettingsModel.swift` (route identity catalogue).
- `DesignTokensTests.testViewsDoNotIntroduceHardcodedColorLiterals` now scans every `Color(hex:)` literal in `Sources/DroppyApp/Views` outside those exemptions.
- Negative proof: a temporary valid comment containing `Color(hex: "#123456")` in `TagChip.swift` made the new test fail with `TagChip.swift:26 move this colour into DroppyUI.Palette`; the file was restored immediately.
- Positive proof after restoration: `swift test --filter DesignTokensTests` — **6 tests, 0 failures**.
