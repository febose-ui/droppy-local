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

## Current limits

The agent monitor reads Claude Code, Codex, T3 Code and Grok Bot in the
background and shows active work in the closed island and menu bar. Grok Bot
uses Homebrew `psql` and the OS user’s existing local trust connection to the
`grokbot` database on localhost:5432, with read-only transactions and short
timeouts. No runtime token is read or stored. Missing tools, unavailable
databases and changed schemas produce no Grok sessions. Waiting for input
or computer takeover is shown as idle, rather than counted as active work.

Settings has no account service. The header opens About; the former account
and droplet Delete controls were removed. Clipboard sync uses iCloud Drive
(text only), and Lyrics has explicit Install/Remove actions. Removing it
cancels its request and clears its cache immediately. Other supported built-ins
use Open; unsupported store entries (including per-app Audio Control) are
disabled rather than labelled installed.
These are limitations, not completed account or third-party store services.

Website assets and node_modules are ignored, but remain on disk for local
website work. Ignoring them does not shrink historical Git objects.
