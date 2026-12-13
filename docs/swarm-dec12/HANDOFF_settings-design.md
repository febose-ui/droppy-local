# Swarm handoff — settings-design lane

- Lane: 07 settings-design — Settings and shared Design tokens, system accessibility settings, usability, real-seam splits and final gate
- Branch: `relay9/droppy-settings-design-seq-dec12` (T3-created sequential worktree)
- Base commit: `ca15b259138efdb65d72cf603b6e124fe044450e` (`test(perf): correct contention scaling for full suite`)
- Start time: 2026-12-13 06:20 machine local
- Host load at start: `15.92 12.49 13.21`
- Scope: `Sources/DroppyApp/Views/Settings/**`, `Sources/DroppyApp/Windows/SettingsWindow.swift`, `Sources/DroppyApp/Design/**` except `SnapshotRenderer*`, `SnapshotA11yOverrides.swift`, `IslandMotion.swift`, `ListMotion.swift`, `ImageDownsampler.swift`, plus tests added for those seams.
- Run mode: one sequential Droppy thread. No push, no PR, no install, no launch of the real app, no driving the owner's input devices.
- Carry-over: none pending — `/Users/ops/.prompts/20261212/swarm/carry/droppy/` contained no patch or archive outside `applied/` at 2026-12-13 06:20.
- Prior handoffs read before starting: `docs/handoff-relay9-swarm-dec12.md`, `docs/swarm-dec12/HANDOFF_services.md`, `HANDOFF_perf-energy.md`, `HANDOFF_transform-launcher.md`, `HANDOFF_island-pages.md`, `HANDOFF_tests-tooling.md`, `docs/handoff-relay8d-dec12.md`, and compact inventories of relay8/relay8c/merge guidance. Completed accessibility, token, search, Dynamic Type, performance, split, matrix and test-tooling work listed there is not being redone.
- Inherited caveat: tests-tooling lane ended with an honest incomplete status (P2/P3/P4/P5/P7 open), but its committed infrastructure is present on this branch. This lane does not claim to finish that separate lane; it uses the committed gate/probe tooling where useful.

Items are numbered SW07-1, SW07-2, … with evidence.

## Items

- **SW07-1: literal inventory scanner and baseline counts committed.** Added `scripts/settings-literal-scan.py` plus the `scripts/settings-literal-scan.sh` wrapper. The scanner strips Swift comments without moving line numbers, scans sorted Settings/Design sources, separates lane-owned Design from renderer/motion/downsampling exclusions, counts one file:line per category (the actionable ratchet unit), prints the evidence list, and has a deterministic fixture self-test now wired into `scripts/check-scripts.sh`. Baseline validation: `settings-literal-scan self-test: PASS`; `check-scripts: PASS` (`/tmp/swarm-settings-design-p0-check-scripts.log`). Baseline `swift build` before any lane edit was green with **0 warnings/errors**, `Build complete! (100.82s)`; load `7.08 9.85 12.02` before and `22.95 14.74 13.67` after (`/tmp/swarm-settings-design-p0-build.log`).

  Baseline counts from `scripts/settings-literal-scan.sh --format summary` (`/tmp/swarm-settings-design-p0-literal-baseline.txt`):

  | Scope | system-size fonts | literal corner radii | literal opacities | hard-coded colour lines | animation call lines |
  |---|---:|---:|---:|---:|---:|
  | Settings + Settings window | 49 | 35 | 27 | 35 | 4 |
  | Design owned by this lane | 6 | 0 | 15 | 80 | 7 |
  | Design excluded from this lane | 0 | 13 | 0 | 2 | 1 |

  The Settings font/radius/opacity counts reproduce the prompt's measured **49/35/27** exactly. The hard-coded colour total is a union of literal hex/component/white-or-black-opacity lines; it intentionally includes token-definition and route/art catalogue lines that may be legitimate rather than treating every hit as a defect.
