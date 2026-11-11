# Isolated app-shell review

Build first, then run `scripts/review-isolated.sh release 60` from this repository. Use `debug` for a debug build. This script does not install or relaunch the installed app. It prints a fresh system-temp directory containing `ready.json`, `app.log` and `idle.csv`. Each run settles for five seconds, samples its own child PID using `scripts/idle-sample.c`, then terminates only that child. Artifacts remain for review.

The opt-in environment variable `DROPPY_ISOLATED_REVIEW_ROOT` must name a fresh direct child of the system temp directory named `DroppyReview-<UUID>`. Missing, nested, symlinked and previously populated roots fail before app startup. Normal launches use the same standard preferences, pasteboards and paths as before.

## What it exercises

The real AppDelegate, main menu construction, SwiftUI notch hierarchy, display reconciliation, clipboard polling against a named empty board, empty agent-directory polling, system stats worker and hidden-panel lifecycle run in a separate process. Notch windows are moved offscreen, no status item is created, and global hotkey registration/input monitors are skipped. Installed-app coexistence is permitted only in this mode.

Preferences (including explicit SwiftUI AppStorage stores), app support, logs, simulated agent homes, screenshot directory and potential sync paths are rooted in the temporary directory. Media uses an empty injected player list and script executor. Calendar is seeded empty before constructing AppDelegate. Grok DB queries, live HUD system feeds and launch-at-login registration are disabled. Clipboard and drag pasteboards have unique names. The temporary screenshot directory is watched instead of consulting the owner's screenshot preference.

`ready.json` records actual PID, preference domain, pasteboard names, offscreen frames, fake home and AppDelegate startup duration. It contains no user content. The runtime is a controlled fixture, not an OS sandbox: do not open arbitrary files or interact with settings during measurement.

## Limits

This measures an offscreen app shell with deterministic/empty external data. It includes more of the app than IdleFixtureTests, but excludes live player responses, real clipboard contents, populated agent databases, live HUD feeds, visible desktop compositing, global input and normal status-item placement. It cannot establish normal-use energy, visual frame rate, first-use permission behavior or physical integration correctness. CPU counters exclude child-process CPU. Record configuration and raw samples, and compare only like fixtures.

The startup number measures AppDelegate setup, not time from process spawn to an interactive visible island. Offscreen rendering and system caches also limit attribution. A difference between runs is an observation, not proof of causation.

## Regression coverage

IsolatedReviewTests checks direct-temp containment, UUID names, symlink and seeded-root rejection, pasteboard namespace separation, and unchanged standard-preference object identity for normal launches. The script's actual launch report supplies integration evidence. All other app tests continue to use their injected temp preferences/named boards; the isolated app fixture is run separately.
