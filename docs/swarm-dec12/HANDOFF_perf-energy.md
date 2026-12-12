# Swarm lane SW02 handoff — runtime performance, energy and memory

- Lane: `perf-energy` (runtime performance, energy and memory of the island and windows)
- Branch: `relay9/droppy-perf-energy-dec12`
- Base commit: `09326de07338d2c5c23a998abb1379a66c142b48` (`relay8d/droppy-dec12` tip)
- Start time: 2026-12-12 12:39:42 WET
- Scope: `Sources/DroppyApp/Windows/**` except `Windows/SettingsWindow.swift`; `Sources/DroppyApp/AppDelegate*.swift`; `Sources/DroppyApp/main.swift`; `Sources/DroppyApp/Views/Shelf/**`; `Sources/DroppyApp/Views/Basket/**`; `Views/NotchHUDView.swift`; `Views/IslandCompactPill.swift`; `Views/NotchKit.swift`; `Views/ScreenshotHUDView.swift`; `Views/NowPlayingLockWindow.swift`; `Design/IslandMotion.swift`; `Design/ListMotion.swift`; `Design/ImageDownsampler.swift`; and new `Tests/DroppyAppTests/Perf*Tests.swift`.
- Prior handoffs read: `docs/handoff-relay8d-dec12.md` (R8D-1 through R8D-23) and `docs/handoff-relay8c-dec11.md` (R8C-1 through R8C-31). No `docs/swarm-dec12/HANDOFF_*.md` existed on this base. No `.agents/inbox/` exists in this worktree.

Items are numbered SW02-1, SW02-2, … with measurements as medians of at least three runs plus host load where relevant.

## Items
