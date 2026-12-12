# Swarm handoff — perf-energy lane

- Lane: 02 perf-energy — runtime performance, energy and memory of the island and windows
- Branch: `relay9/droppy-perf-energy-seq-dec12` (T3-created sequential worktree; requested lane branch family `relay9/droppy-perf-energy-dec12`)
- Base commit: `24958315807f55565a808495a2f02fb7e305a64c` (`fix(agents): own lap SQLite handles outside actor deinit`, also the services-lane tip)
- Start time: 2026-12-12 13:41 machine local
- Scope: `Sources/DroppyApp/Windows/**` except `Windows/SettingsWindow.swift`; `Sources/DroppyApp/AppDelegate*.swift` and `main.swift`; `Sources/DroppyApp/Views/Shelf/**`, `Views/Basket/**`, `Views/NotchHUDView.swift`, `Views/IslandCompactPill.swift`, `Views/NotchKit.swift`, `Views/ScreenshotHUDView.swift`, `Views/NowPlayingLockWindow.swift`; `Sources/DroppyApp/Design/IslandMotion.swift`, `Design/ListMotion.swift`, `Design/ImageDownsampler.swift`; performance tests added under `Tests/DroppyAppTests/` named `Perf*Tests.swift`.
- Run mode: one sequential Droppy thread. No push, no PR, no install, no launch of the real app.
- Carry-over: `/Users/ops/.prompts/20261212/swarm/carry/droppy/` contained no patch or archive outside `applied/`; nothing to apply.
- Prior handoffs read: `docs/handoff-relay8d-dec12.md` (R8D-1 through R8D-24), `docs/handoff-relay8c-dec11.md` (R8C-1 through R8C-31), and `docs/swarm-dec12/HANDOFF_services.md` (SW01-1 through SW01-8). Completed probes, cache work, media polling reductions, startup deferral, and splits listed there are not being redone.

Items are numbered SW02-1, SW02-2, … with evidence.

## Items

