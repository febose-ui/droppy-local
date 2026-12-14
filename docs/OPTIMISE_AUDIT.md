# Optimisation audit — 2026-11-27

Branch: `optimise/base-2026-11-27`, based on the QoL stack and `smooth/base-2026-11-27`. Worktree: `/Users/ops/droppy/.worktrees/qol-20261127`.

## Method and boundary

Audited against the installed `/Applications/Droppy Local.app` (1.1.0 build 2) plus the matching source. Runtime probes used the installed binary's read-only reports, CGWindowList, Dock/menu-bar accessibility metadata, launch validation events, process samples, `system_profiler`, and the existing offscreen review/snapshot fixtures. The machine has a notch MacBook display and a second AirPlay 1080p display.

The owner rule against driving the real pointer/keyboard still stands, so “use” here means launching/relaunching the real app, reading its real windows/state/integrations, and exercising the built-in review paths rather than synthetic physical input. That limitation is a Needs-owner item for the final manual pass, not a reason to invent coverage.

Measured baseline:

- Launch validation after a graceful quit/relaunch: menu-ready **78.3 ms**, startup-ready **540.6 ms**; target is under 500 ms.
- Process soon after that launch: **1.7% CPU**, **113.8 MB RSS** while still settling.
- Later ordinary running sample with active agent work visible: about **2.3% CPU**, **50.6 MB RSS**; this is not a clean idle measurement because several agent sessions were active.
- Installed size: **24 MB** total; executable 20 MB, icon 1.1 MB, resources about 2.5 MB.
- No recent Droppy crash reports found.
- Dock and menu bar presence are correct; login item is present.
- Two on-screen island windows exist, one per display. Agent hooks are installed/current/reachable for Claude Code and Codex.
- `docs/SMOOTHNESS.md` already covers launch pill width oscillation and first-open latency, so those are deliberately not repeated as fix items here.

## Ranked findings

Rank is impact × confidence × effort, not merely severity. Statuses are updated as fixes ship.

| # | Status | Finding | Evidence | Impact | Effort |
|---:|---|---|---|---|---|
| 1 | In PR | **Brightness is sampled 4×/sec forever, even when the activity is off.** `watchBrightness()` starts unconditionally whenever DisplayServices is available; it is not gated by `settings.live.brightness` and is not re-evaluated when settings change. | `LiveActivityCenter.swift` timer interval 0.25; `post` is gated but the polling cost is not | High resource | S |
| 2 | In PR | **Launch is just over target.** Startup-ready was 540.6 ms in the installed-app validation log. Startup serially starts panels, hooks, notes reminders, lyrics, live activities, calls, all droplets, services, MCP, Pulse and settings observers before recording ready. | `/tmp/droppy-audit-launch.events.jsonl`; `AppDelegate.applicationDidFinishLaunching` | High | M |
| 3 | Next | **Idle/wake cost is still too high in real daily state.** A sample with active agents showed ~2.3% CPU. Confounders include legitimate active agent monitoring, but the unconditional 4 Hz brightness timer, 1 Hz clipboard polling, 5 s display sync, 2 s Caps fallback and 10 s working-agent polling all contribute permanent wakeups. | `top`/`ps` sample plus service timer audit | High | M/L |
| 4 | In PR | **Command Center/menu has a large empty vertical hole.** The rendered menu is visually polished at top and bottom, but hundreds of points of unused black space separate the first tile row from the footer, making it look unfinished rather than intentionally spacious. | `backups/qol-evidence-20261127/after-snapshots/menu.png` | Medium visual | S/M |
| 5 | In PR | **Lock screen settings are confusing after the QoL feature landed.** The top-right master switch is disabled/coming-later, most lower controls are disabled, while the real working controls (full-screen Now Playing and lid-closed awake) are in one small card at the top. The page hierarchy does not teach what actually works. | `SettingsLockPane.swift / SettingsShortcutsPane.swift`; user-facing behavior verified in source | High UX | S/M |
| 6 | In PR | **First run is not an introduction.** `showIntroIfNeeded` only opens the island and closes it six seconds later. There is no explanation of hover, files, clipboard, basket shake, Pulse, Settings, permissions, or the menu bar/Dock presence. Replay intro does the same. | `AppDelegate.showIntroIfNeeded` | High UX | M |
| 7 | In PR | **The Help menu is empty.** The main menu creates a Help menu with no items, a visible dead end in a now Dock-visible app. | `AppDelegate.setupMainMenu` | Medium UX | S |
| 8 | In PR | **Display sync wakes every 5 seconds forever.** The timer exists because displays can arrive late without a reliable notification, but there is no backoff after a stable layout, so even an idle multi-display session keeps a permanent timer. | `AppDelegate.startDisplaySync` | Medium resource | S/M |
| 9 | In PR | **Classic clipboard list eagerly renders every row.** The default New clipboard grid is lazy, but Classic list uses `VStack` inside `ScrollView`; long histories realize every row and every thumbnail/menu up front. | `IslandClipboardView.swift` | Medium perf | S |
| 10 | In PR | **Notes list eagerly renders every note.** Notes uses `VStack` inside `ScrollView` for pending and done sections, so a long-lived daily database pays full layout cost whenever the page opens or state changes. | `IslandNotesView.swift` | Medium perf | S/M |
| 11 | Next | **The installed app's real idle baseline is not yet clean enough to optimize honestly.** Current measurements are confounded by active T3/agent sessions and the audit itself. A controlled measurement needs a quiet period or a fixture that preserves the installed-app surface. | process samples varied 1.7–2.3% during active work | Medium | S |
| 12 | Next | **External/no-notch display behavior needs a visual pass.** Two island windows exist and geometry uses a no-notch fallback, but CGWindow/AppKit coordinate conversion makes the raw y values easy to misread; there is no current visual evidence that the external display island is positioned and sized as intended. | `CGWindowList` + `NSScreen` frames; no screenshot permission | Medium reliability/visual | M |
| 13 | In PR | **Share-link UX is honest but weak.** Copying a textual `file://` URL is truthful, but it is not as useful as a rich pasteboard item/file promise and gives recipients no graceful instructions when they are not on the same Mac. | `docs/qol-06-local-share-links-2026-11-27.md`, `LocalShareLink.swift` | Medium UX | M |
| 14 | Next | **Update/install recovery remains manual.** The app has no signed update channel, no notarization, and no in-app recovery if a local install is damaged. This is partly an owner decision, so it is not the first autonomous fix. | ad-hoc signed bundle; prior gap analysis | High | owner/L |
| 15 | In PR | **Dock and menu bar can both be hidden at once.** The two visibility switches are independent and no guard keeps one visible, so a user can make the running app visually unreachable even though it is still running. | `AppDelegate.applySettings`; `SettingsGeneralPane` rows | High UX | S |

## Correction during verification

The initial Basket finding was withdrawn before any fix work: exact string search missed the symbolic `SettingsKey.basketEnabled`, `basketInstant`, `basketAutoHide`, `basketMulti` and `basketShake` readers in `BasketWindow`/`BasketDelivery`. Those controls are wired. This is exactly why the audit separates confirmed evidence from candidate scans; no Basket fix PR was started from the false positive.

## Additional observations not in the top 15

- Agent hook integration is healthy: Claude Code and Codex both report installed/current/reachable.
- Login item, Dock pin, menu bar item, full icon and regular-app activation policy are present.
- Empty states for Clips, Files, Notes and several settings/droplet surfaces are present; the problem is more often feature discovery than blankness.
- Many older audit findings are already fixed and must not be re-raised: Pulse now defaults to ⇧⌥Space and migrates ⌥Space, the shortcuts filter is wired, and Action Ring has a trigger path.
- The lock-pane disabled controls are deliberately honest rather than pretending to work; the issue is hierarchy/confusion, not deception.
- App size is not currently a top problem at 24 MB, though the executable dominates it.

## Round plan

1. ~~Gate brightness polling by its Live Activity setting and update the watcher when defaults change.~~ In round 1 PR.
2. ~~Reduce permanent display-sync wakeups without losing late-display recovery.~~ In round 1 PR.
3. ~~Defer noncritical startup work and establish a cleaner launch/idle measurement.~~ In round 6/7 PRs.
4. ~~Fix the Command Center/menu empty layout.~~ In round 2 PR.
5. ~~Re-clarify the Lock screen pane around what actually works.~~ In round 8 PR.
6. ~~Add a safeguard so Dock and menu bar cannot both be hidden.~~ In round 9 PR.
7. Continue down the ranked list only after each fix is tested, documented, installed and inspected.

## Optimisation round 6 update — startup deferral

Startup work was split into the pieces needed for a usable island/menu and
non-critical background features. Agent polling/hooks, reminders, lyrics, the
basket, live activities, call monitoring, droplets, Finder services/MCP, Pulse
and What's New now start about 250ms after the core UI is ready, with yields
between groups so they do not form one monolithic main-thread block.

Measured `startup-ready` in three release launches after the change:
**134.5ms, 97.1ms, 96.3ms**. The pre-change instrumented launch on the same
worktree was over 900ms with services serialised; the original audit baseline
was **540.6ms**. This is a real perceived-startup improvement, but deferred
service initialisation still needs deeper reduction; it is interleaved rather
than eliminated.

## Optimisation round 7 update — lazy droplets and first-open prewarm

Round 7 reduced two remaining launch/open costs:

- `DropletRegistry.startAll()` and `DropletsParityB.startAll()` now instantiate
  only enabled optional droplets instead of every shared droplet singleton.
  Lookup by a store row or settings key still registers the service lazily, so
  the Store and island surfaces keep working when a droplet is enabled later.
- One real island host pre-builds its expanded content invisibly shortly after
  launch. Unlike the rejected separate-offscreen-window experiment, this stays
  in the real panel hierarchy, cannot receive hits, does not report a height,
  cancels if the user opens first, and is claimed once per process.

Corrected-probe A/B on one release binary: first open→commit was **87.07ms**
with prewarm disabled and **44.82ms** with it enabled; later committed opens
were about **5–10ms** in both runs. Full verification: **842 tests, 1 skipped,
0 failures** in both debug and release.

Residual launch note: `startup-ready` is now around 100ms, but the first one or
two main-run-loop turns can still be ~120ms because pre-delegate application
startup, panel creation and first SwiftUI layout happen before the island is
interactive. That is below the 500ms launch target but still not literally
stall-free.

## Optimisation round 8 update — lock settings hierarchy

The Lock screen pane now separates the working implementation from the design
preview. The working card sits under **Available now**, keeps the real
full-screen Now Playing button and lid-closed awake toggle, and has proper card
padding so its copy is not clipped by the rounded card. The inert toolbar
master switch was removed entirely rather than remaining visible-but-disabled;
the lower controls remain explicitly grouped under **Design preview — coming
later** with copy explaining that this build does not draw on the secure lock
screen. Before/after evidence:
`backups/qol-evidence-20261127/optimise/lock-settings-before/settings-lockScreen.png`
and
`backups/qol-evidence-20261127/optimise/lock-settings-after/settings-lockScreen.png`.

## Optimisation round 9 update — Help and reachability safeguards

The Dock-visible app no longer ships an empty Help menu: it now leads to
Keyboard Shortcuts, What’s New and Troubleshooting. Dock and menu bar
visibility can still be chosen independently, but the settings checkboxes refuse
to turn off the last visible entry point, and the live app repairs externally
written both-off preferences by restoring the lightweight menu bar item. The
visibility row now tells the user why one surface stays on.

## Optimisation round 10 update — first-run introduction

First run now opens a concise welcome panel instead of silently opening and
closing the island with no explanation. It teaches the five core daily paths —
opening the island, files/clipboard, shaking for a Basket, Pulse, and Settings
permissions/visibility — plus the local-privacy boundary. The panel uses the
existing `didShowIntro` key so current installs are not interrupted after
updating; About → Introduction replays the same panel. English and pt-PT
renders are in `backups/qol-evidence-20261127/optimise/intro-after*/`.

## Optimisation round 11 update — Amphetamine-style Stay Awake

Stay Awake is now a first-class power feature rather than only an indefinite
assertion hidden in a Command Center tile. The user can choose **Indefinitely**,
**15 minutes**, **30 minutes**, **1 hour**, **2 hours** or **4 hours** in
Settings → General → Power or directly on the Stay Awake tile. Timed sessions
store an absolute end date, so relaunching Droppy resumes only the remaining
time; if the end passed while the app was away, the preference is off instead
of silently starting a new session. When the timer expires, the power assertion
is released and the owning preference is turned off, so the UI and restart
state agree. The tile also shows the actual end time for a timed session.

The existing lid-closed mode remains deliberately separate and battery-limited.
Ordinary Stay Awake still uses `PreventUserIdleDisplaySleep`; Apple's power
assertion documentation states that while display dimming is prevented, the
system cannot go into idle sleep, matching the feature's visible “display and
Mac awake” copy.

Installed-app validation also exercised the real power assertion end to end:
a timed session created `PreventUserIdleDisplaySleep = 1` with
`pid 73465(DroppyApp) ... "Droppy Stay Awake"`; after its short validation end,
the assertion count returned to 0, `stayAwakeEnabled` became false and the end
date was removed. The owner's previously unset Stay Awake keys were restored
after the probe.

Verification: **851 tests, 1 skipped, 0 failures** in both debug and release.
English and pt-PT Settings renders:
`backups/qol-evidence-20261127/optimise/stay-awake-settings/settings-general.png`
and
`backups/qol-evidence-20261127/optimise/stay-awake-settings-pt/settings-general.png`.

## Optimisation round 12 update — richer local share links

Copying a local share link no longer replaces the zip with only plain text. The
pasteboard now carries one item with two complementary flavors: the archive as
a real file URL for Finder and file-aware targets, and the honest `file://` URL
as text for editors, chat fields and terminals. The local-link path also skips
the intermediate archive-only clipboard write, so the action produces one final
pasteboard state rather than two rapid overwrite states.

This does not pretend to be a hosted or LAN link. The UI still says local only,
this Mac, no expiry, and recipients on another Mac get no magical connectivity.
What improved is paste behavior on this Mac: file-aware destinations can receive
the zip itself while text destinations still receive the explicit local URL.

Verification: **852 tests, 1 skipped, 0 failures** in both debug and release.
