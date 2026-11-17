# Drop automation + display/wake — Lane 3 (2026-11-17)

Companion to the 2026-11-17 "close the gaps" board plan. Owned files for this lane:

- `Sources/DroppyApp/Windows/NotchPanel+Pointer.swift` (read; no edit needed — pure helpers already testable)
- `Tests/DroppyAppTests/DropAutomationTests.swift` (new)
- `Tests/DroppyAppTests/DisplayWakeTests.swift` (new)
- `docs/drop-automation.md` (this file)

No other file was changed. No production behavior was altered: every assertion
targets an existing pure helper or a real in-process notification/pasteboard seam,
so there is no forced production change to review.

## What the tests assert

### DisplayWakeTests.swift
- Posts the **real** `NSWorkspace.willSleepNotification`, `didWakeNotification`,
  `screensDidSleepNotification` and `screensDidWakeNotification` through
  `NSWorkspace.shared.notificationCenter` in-process and checks an observer is
  called exactly once per post. (Distributed screen-lock notifications are **not**
  posted — `DistributedNotificationCenter` is process-wide and could reach the
  owner's other apps.)
- `IslandDisplays.pick` is unchanged by repeated wake posts (no duplicated or
  dropped display, missing-display fallback intact).
- `DisplayLayout` compares by value and repeated `DisplayLayout.current()` reads
  are stable — the gate that keeps islands from being rebuilt redundantly.
- `NapGate` holders are idempotent across simulated wake: repeating a holder does
  not stack an activity, and releasing one holder does not stop one another holder
  still needs.

### DropAutomationTests.swift
- `NotchPanel.pointerHolds` is inclusive on every edge (the off-by-one that made
  the island flicker at the top of the screen), honours the leave margin, and
  `vacatedAreaHolds` expires after one second.
- A hidden/external pill passes clicks through while its hover geometry still
  resolves. (The click-through truth table is also in
  `BugHuntRegressionTests.testHiddenIslandsStopTakingClicks` — referenced, not duplicated.)
- A **named** `NSPasteboard` plus a temporary folder carries several file URLs in
  order with no duplicates.
- `[NSItemProvider].loadFileURLs` (backed by `DropLoads`) yields every file in
  drop order — the ordered path Quick Actions and Converter use.
- `ClipboardService.acceptDrop` is driven with providers built from those files:
  it accepts every distinct file and never stores a repeated file twice.

Multi-file load order itself is already covered by
`BugHuntRegressionTests.testDroppedFilesKeepTheirDropOrderWhateverOrderTheyLoad`;
these tests reference it rather than duplicating it.

## Exact checks for the lead (lead holds the build/test lock)

```sh
cd /Users/ops/droppy
swift test --filter DropAutomationTests
swift test --filter DisplayWakeTests
# then the full gates from AGENTS.md:
swift test
swift test -c release
scripts/bundle.sh
```

Expected: the five `DropAutomationTests` cases and four `DisplayWakeTests` cases
pass in debug and release. No app launch, no window, no general pasteboard, and no
pointer/keyboard input is involved. Test defaults/pasteboards come from
`TestDefaults` and are cleaned up in `tearDown`.

## Findings and gaps (files this lane does not own)

1. **No sleep/wake observer exists.** `grep` across `Sources/DroppyApp` found no
   `didWake`/`willSleep`/`screensDidWake`/`screensDidSleep` observer. Display changes
   reach the app only via `NSApplication.didChangeScreenParametersNotification`
   (`NotchPanel.screenParametersDidChange` → `updateGeometry(animated: false)`), and
   `AppDelegate` rebuilds islands only when `DisplayLayout.current()` differs. There
   is therefore no app state to duplicate or timer to stop on wake, and no safe seam
   for a wake-specific regression test. Per the brief, this gap is **described, not
   forced into a production change**. If the owner later wants explicit wake handling,
   add it in `AppDelegate.swift` / `Windows/NotchPanel.swift` (Lane 2 owns NotchPanel;
   AppDelegate is off-limits to this lane) with a guarded, one-shot observer.
2. **`ClipboardService.acceptDrop` does not preserve drop order.** It loops
   providers and calls `addFiles([url])` as each async load finishes, so the stored
   order in Clips follows completion order, not drop order. The ordered helper
   (`[NSItemProvider].loadFileURLs` / `DropLoads`) already exists in
   `Services/FileActions.swift` and is used by Quick Actions/Converter; wiring
   `acceptDrop` through it (e.g. `providers.loadFileURLs { service.addFiles($0) }`)
   would give Clips the same order guarantee. That file is not owned by this lane,
   so it is reported rather than changed.
3. Real external-display and sleep/wake behaviour, real Finder drag sessions and
   physical drop delivery remain owner-only checks.

## Physically unverifiable here / skipped by rule

- **No physical drag**: dragging from Finder with the real pointer/keyboard is not
  driven (owner's no-pointer/no-keyboard rule). The pasteboard and providers are
  built in-process instead.
- **`pmset sleepnow` was SKIPPED**: `HIDIdleTime` was **3.4 s**, below the 5-minute
  minimum required by the board rule. No sleep/wake command was run.
- Real sleep/wake while the app is installed, a real second display, VoiceOver
  speech and glass visuals stay owner-only. No AppleScript, `pmset`, install,
  relaunch, build or test was run by this lane.
