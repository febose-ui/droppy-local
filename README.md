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
- `~/droppy-website/` — website, reference capture and Node dependencies, moved outside this repository
- `.build/`, `build/` — generated caches (on this machine, symlinks into `~/Library/Caches/DroppyLocal/`)

`AGENTS.md` is the detailed working guide for agents editing this repo.

## Current limits

The agent monitor reads Claude Code, Codex, T3 Code and Grok Bot in the
background and shows active work in the closed island and menu bar. Grok Bot
uses Homebrew `psql` and the OS user’s existing local trust connection to the
`grokbot` database on localhost:5432, with read-only transactions and short
timeouts. No runtime token is read or stored. Missing tools, unavailable
databases and changed schemas produce no Grok sessions. Waiting for input
or computer takeover is shown as idle, rather than counted as active work.

Settings → Local Account creates, renames and deletes a local identity (name
and ID only). It is independent of official Droppy accounts. Deleting it leaves
notes, files, history and iCloud data intact. The account pane also exposes
clipboard sync, which uses the Apple Account configured in macOS.

## Local droplets

Settings → Droplet Store → Local droplets imports JSON packages, previews the
name/author, and installs a private copy. The Droplets island page renders their
text and links. Remove deletes only the installed copy; importing the same ID
updates it. See [the example](examples/study-links.droplet.json).

Version 1 requires `version: 1`, an `id` of 1–64 lowercase letters/digits/hyphens,
`name` and `author` (1–80 characters), and 1–12 `rows`. Each row has `label`
(1–80 characters), `value` (up to 500 characters), and an optional HTTPS `link`
(up to 2048 characters, without embedded credentials). Files must be regular
JSON files no larger than 64 KB. Up to 100 droplets can be installed.

This runtime renders static text and links. It does not execute scripts, load
native code, fetch live data or support official Droppy plugin packages.
Installed copies live in `~/Library/Application Support/local.febose.droppy/LocalDroplets`.
Lyrics retains its separate Install/Remove action and opt-in online lookup.
Other supported built-ins use Open; unavailable catalog entries remain disabled.

Website files and node_modules were moved intact to `~/droppy-website`.
Generated Swift artifacts live in `~/Library/Caches/DroppyLocal` through ignored
symlinks. Git history is retained; historical website objects still occupy `.git`.
