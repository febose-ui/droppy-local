# Relay 3 Settings architecture pass — 2026-12-09

## Changes

- Split the 806-line `SettingsComponents.swift` into a 255-line core shell/row file plus focused `+Controls`, `+Lists` and `+Inputs` files.
- Split `SettingsLockAndShortcutsPanes.swift` into `SettingsLockPane.swift` (58 lines) and `SettingsShortcutsPane.swift` (580 lines).
- Split the 632-line `SettingsUsagePane.swift` into a 112-line pane shell plus account-limit, report-section and row/action extensions (143–213 lines each).
- Added shared `SRowText` and used it from both standard settings rows and the denser shortcut rows, removing the duplicated title/subtitle layout while preserving each row's outer metrics.
- Centralized settings card/chip radii in `SettingsMetrics`.
- Settings sidebar search already existed and was preserved: it routes across all sidebar pages with a clear-search empty state, so no duplicate search UI was added.
- Updated stale file citations in `SettingsControlAudit` and cleanup docs for the new file names.

## Proof

- `swift build`: passed, **0 warnings**.
- `swift test --filter SettingsTests`: **75 tests, 0 failures** (includes `SettingsTests` 72/72 and `Hunt1120SettingsTests` 3/3).
- Settings snapshot renderer: 17/17 routes rendered before and after.
- Byte-identical before/after captures for `settings-usage.png`, `settings-shortcuts.png`, `settings-lockScreen.png`, `settings-appearance.png` and `settings-permissions.png`; the pass changed structure and shared layout implementation, not appearance. Final evidence for the three panes named by the brief is under `docs/snapshots/relay3/settings/`.
