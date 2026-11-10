# Droppy Local

A personal macOS notch app (Swift/SwiftUI) modelled on Droppy: shelf, file
tray, Basket, clipboard history, Now Playing, school timetable and homework,
focus timer, system stats and a coding-agent monitor, all living in the notch.
It has its own identity (`local.febose.droppy`, "Droppy Local") and never
touches the official Droppy app or its preferences.

Requires macOS 14 or later and Swift 6 (Xcode 26 toolchain).

## Build and run

```bash
scripts/bundle.sh            # release build, wrapped as "build/Droppy Local.app"
open "build/Droppy Local.app"
```

`scripts/bundle.sh debug` builds the debug configuration. `scripts/relaunch.sh`
rebuilds, quits only a running Droppy Local and opens the new build. Run the
app as a bundle: a bare `.build/*/DroppyApp` has no status item.

## Test

```bash
swift test
swift test -c release
```

Tests use throwaway preference domains that are removed afterwards, and never
send playback commands.

## Review without the running app

```bash
DROPPY_SNAPSHOT_DIR=/tmp/droppy-snapshots swift run DroppyApp   # every island page as PNGs
DROPPY_SETTINGS_REVIEW=general .build/release/DroppyApp          # one Settings pane
DROPPY_ISLAND_REVIEW=1 .build/release/DroppyApp                  # open/close cycle, prints window sizes
```

Main-thread stalls of 2s or more are logged to `~/Library/Logs/DroppyLocal/hangs.log`.

## Layout

- `Sources/DroppyApp/` — the app (`AppDelegate.swift`, `Windows/`, `Views/`, `Services/`, `Models/`, `Design/`)
- `Tests/DroppyAppTests/` — XCTest suite
- `index.html`, `.reference/` — a mirror of the getdroppy.app home page (`npm run build`); its `public/` assets are re-mirrored, not tracked

`AGENTS.md` is the detailed working guide for agents editing this repo.
