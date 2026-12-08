# UI Design System — Verification Evidence

Baseline **BEFORE** (`3cf263ca0`) vs **AFTER** (`ui/design-system-pass`), captured offscreen in isolated review roots without touching the running app or owner preferences.

## 1. Visual Captures

- **BEFORE:** `before/island/` (58 PNGs), `before/settings/` (17 PNGs)
- **AFTER:** `after/island/` (62 PNGs, including `command-center.png`, `launcher.png`, `basket-files.png`), `after/settings/` (17 dark PNGs), `after/settings-light/` (17 light PNGs), `after/accessibility/` (`notch-agents-reduce-transparency.png`, `notch-agents-increase-contrast.png`, `notch-agents-reduce-motion.png`)

Highlights observed in visual inspection:
- Secondary/tertiary text contrast improved cleanly across dark islands and Settings panes (`textSecondary = 0.72`, `textTertiary = 0.56` on `#181818` / `#1C1C1C` / `#2A2A2A`, verified `>= 4.5:1` via `WCAGContrast`).
- Reduce Transparency cleanly replaces Liquid Glass materials with opaque `DroppyUI.charcoal` (`#0B0B0D`), and Increased Contrast strengthens card borders and glass scrim opacity.

## 2. Isolated Performance Comparison

| Metric | BEFORE (`3cf263ca0`) | AFTER (`ui/design-system-pass`) |
| :--- | :--- | :--- |
| Idle 60s CPU median | `0.000775%` (mean `0.001%`) | `0.000960%` (mean `0.0018%`) |
| Idle 60s interrupt wakeups/s median | `1.2991` | `1.1995` |
| Idle 60s package idle wakeups/s median | `0.0` | `0.0` |
| Idle 60s footprint median | `28.501 MiB` | `28.876 MiB` |
| Cold launch `startup-ready` (N=5, ms) | min `29.21`, med `29.93`, max `71.02` | min `29.18`, med `29.25`, max `35.14` |
| `DROPPY_ISLAND_REVIEW=1` expanded frame | `460x491` (unmounts cleanly to `293x32`) | `460x491` (unmounts cleanly to `299x32`) |
| `xcrun xctrace` Time Profiler (3s isolated) | — | Recorded & saved cleanly (0 errors) |

Raw files: `perf/{before,after}-idle.{csv,json}`, `perf/{before,after}-launch.json`, `perf/{before,after}-island-review.txt`.
