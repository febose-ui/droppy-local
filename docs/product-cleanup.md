# Product cleanup — the three open settings decisions

Lane 5, 2026-11-17. The previous session left three product decisions open: the
**Lock screen** page, the **Audio Control** page, and the **Wi-Fi network names
"Allow…"** button. This pass checked each for a reader/action in the shipped
code, chose an option, and recorded what is left for a human.

**Nothing was deleted.** Each page keeps its route, sidebar row, title, icon and
all of its controls. What changed is that each surface now carries a plain
"Coming later" note, and the inert controls are disabled (dimmed) so a switch
never pretends to drive something that does not exist.

## How the check was done

Grepped the whole repo for the preference keys, the frameworks each feature
would need, and any action behind the button:

- `settings.lock.*` / `lock.*` keys, `SkyLight`, `highAlert`, `screensaver`
- `settings.audio.*` / `audio.*` keys, `AudioHardwareCreateProcessTap`,
  `kAudioHardwareProcessTap`, per-app level readers
- `CLLocationManager`, `requestWhenInUseAuthorization`,
  `NSLocationWhenInUseUsageDescription`, `CNCopyCurrentNetworkInfo`, Wi-Fi/SSID
  readers

Result: **no reader and no action exists for any of the three.** The only hit
outside the panes themselves is `@AppStorage("settings.lock.enabled")` in
`Views/Settings/SettingsRootView.swift` (the toolbar master switch), which is
also read by nothing. Every `lock.*` and `audio.*` key is written by a
`SToggleRow`/`SMenuRow` and read nowhere. The Wi-Fi "Allow…" `SButtonRow` had no
`action`, so `SSetUp` did not even draw the button — only its title/help text
was visible.

## Decisions

| Item | Option | Evidence: keys and readers | Why | To finish it, a human must decide |
| --- | --- | --- | --- | --- |
| Lock screen page (`SettingsRoute.lockScreen`, `LockScreenPane`) | **Coming later** | Writes `settings.lock.highAlert`, `.artwork`, `.volume`, `.brightness`, `.screensaver`, `.awake`, `.darkTimer`, `.darkAlert`, `.statusRow`, `.enabled`. Zero readers. No SkyLight usage anywhere. | A real lock-screen player needs Apple's private SkyLight APIs. AGENTS.md records "Lock screen (needs private SkyLight APIs)" as not built. This is a private-API + whole-feature decision, not a small wiring fix. | Whether to adopt a private API (App Store / notarization risk and OS-version fragility), or drop the page. If adopted, which of the nine controls to implement first and where the Now Playing card renders (SystemVersion / lock screen). |
| Audio Control page (`SettingsRoute.audioControl`, `AudioControlPane`) | **Coming later** | Writes `settings.audio.remember`, `.paused`, `.system`, `.curve`. Zero readers. No process-tap API in the tree. `AudioOutput.swift` only lists/sets the **system** output; `LiveActivityCenter.swift` reads system volume via Core Audio device properties, not per-process levels. | Per-app sliders need Core Audio process taps (macOS 14.2+) plus a way to attribute audio to a process and set its level. AGENTS.md records "per-app Audio Control sliders (needs Core Audio process taps)" as not built. Not small and not a clear fit for a background app that avoids permissions. | Whether per-app control is worth a process-tap entitlement and a per-app volume model, or whether system-output volume (already on the Home/Music surfaces) is enough. If yes: minimum macOS version, how to list apps, and whether "Remember volumes" persists by bundle ID. |
| Wi-Fi network names ("Allow…", `LiveActivitiesPane`) | **Coming later** | The row had no action. `SystemStatsService.swift` says the network name "needs Location permission, so it is not read" and reports only the connection type ("Wi-Fi"/"Ethernet"). No CoreLocation import, no `NSLocationWhenInUseUsageDescription`, no `CNCopyCurrentNetworkInfo` in the repo. | Reading the SSID needs Location authorisation, an Info.plist usage string (a file outside this lane), and a new reader wired into `SystemStatsService` / `LiveActivityCenter`. The on/off Wi-Fi alert itself is real and stays. | Whether asking for Location permission is acceptable for a network-name caption. If yes: add the usage string, choose when to prompt (the old "Allow…" click), handle denial, and decide where the name appears (currently nothing displays it). |

## What changed in this pass

- New pure helper `Sources/DroppyApp/Views/Settings/ComingLater.swift` holds the
  three notices and the `routesWithInertControls` set. It keeps the product
  decision testable without driving a window.
- `SettingsComponents.swift`: `SComingLaterNotice`, a plain amber note card on
  existing `SettingsMetrics` tokens. It is not a control.
- `SettingsLockAndShortcutsPanes.swift`: note at the top of `LockScreenPane`;
  the existing control block is wrapped in a disabled, dimmed `Group`.
- `SettingsDropletPanes.swift`: same for `AudioControlPane` (below its hero).
- `SettingsLiveActivitiesPane.swift`: the dead "Allow…" row is now a plain row
  reading "Coming later — network names aren't read in this build", with the
  full reason in its help/tooltip. The working `live("Wi-Fi", …)` toggle above
  it is untouched.
- `Tests/DroppyAppTests/SettingsWiringTests.swift`: two tests cover the
  classification and the honesty of the copy.

## Visibility, keywords and inventory

No route, sidebar group, droplet row, page title, icon or keyword changed, so
`testSidebarInventoryIsTheWholeSettingsWindow` and
`testEveryPageHasItsOwnNameIconAndSearchWords` are unchanged and still hold.
All three items remain findable and openable; they are labelled, not hidden.

## Limits / gaps outside this lane

- This is a product-labelling pass, not an implementation. It does not grant
  permissions, add Info.plist keys, or call private APIs.
- No UI was driven and no build/test was run by this lane: the lead holds the
  build lock. Exact checks are in the handoff report.
- The dead `settings.lock.*`/`audio.*` keys are still written by the UI code
  (now disabled but present). A future pass may remove them once a human
  confirms the pages should not ship at all — that is a deletion this pass
  deliberately avoided.
