# Relay 3 dead-probe and dead-code audit — 2026-12-09

Scope: `docs/quality/*/probes`, probe scripts, bundled resources, and `SettingsKey` constants after the relay 3 splits.

## Result

Lines removed: **0**.

- `docs/quality/pass3/probes/probe_kbd_iokit.swift` (92 lines) and `probe_kbd_hid.swift` (127 lines) are still explicitly linked as evidence and reproduction source from `docs/quality/pass3/feat-kbd-backlight.md`; they are not unreferenced throwaway files, so they were kept.
- The live probe wrappers in `scripts/` remain referenced by measurement docs and regression tests (`probe-hangs-*`, `probe-open-latency-*`).
- All 36 `SettingsKey` constants are referenced in current source.
- All bundled resources are referenced: both Inter fonts and `droppy-512.png`.
- No zero-length source/test/script files were found. A rough type-reference scan found no unreferenced production type; `SettingsControlAudit` initially looked unused but is pinned by `SettingsTests+AgentsAndControls`.

This audit intentionally did not delete historically linked evidence just to produce a line count.
