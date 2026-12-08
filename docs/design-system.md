# Droppy Design System

All surface chrome across the Dynamic Island, Command Center, Pulse launcher, Basket, Menu Bar popup, Floating Player, and Settings shares one token module in [DroppyDesign.swift](Sources/DroppyApp/Design/DroppyDesign.swift).

## 1. Typography (`DroppyUI.TypeScale`)

Six steps (`Inter` for UI copy, `Inter Tight` with tabular figures for display headings and counters). Nothing renders below `9.5 pt`; `DroppyUI.snapTypeSize(_:)` snaps legacy sizes upward onto the scale.

| Step | Size (pt) | Face | Role |
| :--- | :--- | :--- | :--- |
| `.micro` | `9.5` | Inter | Shortcut keycaps, micro badges, compact chart labels |
| `.caption` | `10.5` | Inter | Timestamps, secondary metadata, badge counts |
| `.body` | `11.5` | Inter | Default list rows, descriptions, buttons |
| `.callout` | `13.0` | Inter | Row titles, Settings controls, primary sheet items |
| `.title` | `15.5` | Inter Tight | Section headers, sheet titles |
| `.hero` | `22.0` | Inter Tight | Hero player titles, large empty-state counters |

## 2. Spacing (`DroppyUI.Space`)

Six steps shared across card interiors, stacks, and page shells:

- `xs` = `4 pt`
- `s` / `sm` = `6 pt`
- `m` / `md` = `10 pt`
- `l` / `lg` = `14 pt`
- `xl` = `18 pt`
- `xxl` = `24 pt`

## 3. Radii & Concentric Alignment

Every rounded container uses continuous curvature (`style: .continuous`):

- `rXS` = `8 pt` (keycaps, pills, compact chips, tight row thumbnails)
- `rSmall` = `10 pt` (inner cards, preview frames, compact controls)
- `rTile` = `14 pt` (Command Center tiles, `.notchCard()`, icon tiles)
- `rCard` = `18 pt` (floating HUD cards, Settings cards)
- `rWindow` = `20 pt` (menu popup, Command Center window, Pulse launcher, Quick Actions chrome)
- `rPanel` = `22 pt` (expanded notch panel, Basket panel, floating player, sheets)
- `DroppyUI.innerRadius(outer:padding:minimum:)` (`max(minimum, outer - padding)`) computes nested card corner radii cleanly without manual magic numbers.

## 4. Colour & WCAG Contrast

- **Surfaces:** `pureBlack` (`#000000`), `charcoal` (`#0B0B0D`), `panel` (`#101015`), `surface` (`#181818`), `surfaceCard` (`#1C1C1C`), `raised` (`#2A2A2A`), plus `lightPageSurface` (`#F2F2F5`) for Light Settings shortcuts.
- **Typography ink:** `text` (`0.96`), `textSecondary` (`0.72`), `textTertiary` (`0.56`) — verified `>= 4.5:1` (`WCAGContrast`) against `#000000`, `#0B0B0D`, `#181818`, `#1C1C1C`, and `#2A2A2A`.
- **Contrast-aware helpers:** `DroppyUI.textColor(for:contrast:)`, `textSecondaryColor(for:contrast:)`, `textTertiaryColor(for:contrast:)`, `strokeColor(contrast:strong:)`.
- **Semantic roles:** `blue`, `blueBright`, `accent`, `success`/`mint`, `successBright`, `doneGreen`, `amber`/`warning`, `warningWarm`, `cyan`/`rest`, `info`, `indigo`/`linkBlue`, `violet`, `idleBlue`, `danger`/`test`, `dangerStrong`, `lightSuccess`, `lightWarning`.

## 5. Surfaces, Liquid Glass & Accessibility

- `DroppySurfaceBackdrop` ([DroppyDesign.swift](Sources/DroppyApp/Design/DroppyDesign.swift)) and `GlassBackdrop` / `IslandBackground` ([DroppyTheme.swift](Sources/DroppyApp/Models/DroppyTheme.swift)) pair `NSGlassEffectView` / `NSVisualEffectView` with calibrated dark scrims (`>= 0.52` over liquid glass, stronger under `contrast == .increased`).
- **Reduce Transparency:** collapses translucent materials onto opaque `DroppyUI.charcoal` (`#0B0B0D`).
- **Increased Contrast:** strengthens strokes (`strokeColor(contrast:)` at `0.30` / `0.45`, `1.25 pt`) and darkens glass scrims (`min(0.84, scrim + 0.18)`).

## 6. Motion (`DroppyMotion` & `DroppyPressStyle`)

- Durations: `fast = 0.12s`, `base = 0.20s`, `slow = 0.30s`.
- Curves: `DroppyMotion.state(_:reduceMotion:)` (snappy ease-out state transitions), `DroppyMotion.move(response:dampingFraction:reduceMotion:)` (spatial spring, `0.86` damping).
- **Reduce Motion:** disables scale-bounce in `DroppyButtonStyle`, `DroppyPressStyle`, `MoodOrb`, and `WaveformBadge`, replacing slide transitions with opacity fades (`0.12s`).

## Verification

- `DesignSystemTests` ([DesignSystemTests.swift](Tests/DroppyAppTests/DesignSystemTests.swift)) enforces WCAG contrast ratios, scale/concentric helper math, and scans `Sources/DroppyApp/Views` and `Windows` against off-scale corner radii, sub-`9.5 pt` typography, and unallowlisted inline `Color(hex:)` literals.
- Offscreen snapshot evidence lives under [docs/evidence/ui-design-system/](docs/evidence/ui-design-system/README.md).
