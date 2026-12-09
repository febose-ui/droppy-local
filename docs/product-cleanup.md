# Product cleanup — the three open settings decisions

Lane 5, 2026-11-17. The previous session left three product decisions open: the
**Lock screen** page, the **Audio Control** page, and the **Wi-Fi network names
"Allow…"** button. This pass checked each for a reader/action in the shipped
code, chose an option, and recorded what is left for a human.

**Nothing was deleted.** Each page keeps its route, sidebar row, title, icon and
all of its controls. What changed is that each surface now carries a plain
"Coming later" note, and the inert controls are disabled (dimmed) so a switch
never pretends to drive something that does not exist.

> **2026-11-17 evening update.** The Audio Control decision below was superseded
> later the same day by dd8f864: the page and the Droplet Store sheet now share
> a working `AudioControlDetail` that switches the system output through public
> Core Audio. See the evening decision table at the end of this file for the
> current, per-control state; the daytime rows below are kept as the record of
> the first pass. The evening pass also fixes two things that were still live
> problems: a toolbar "Lock screen" toggle with no reader, and the stale
> page-level classification of Audio Control as inert.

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
- `SettingsLockPane.swift / SettingsShortcutsPane.swift`: note at the top of `LockScreenPane`;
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

## 2026-11-17 evening — per-control decision table

After dd8f864 the daytime table is no longer accurate for Audio Control. This
pass re-audited every control on the three surfaces and added a testable,
per-control model (`Views/Settings/SettingsControlAudit.swift`). The rule is the
owner's: **a control either works, or it is disabled and clearly says "Coming
later" with a one-line honest reason.** No control may look live and do nothing.

| Control | Decision | Why | Evidence (file:line) |
| --- | --- | --- | --- |
| Lock screen — High Alert, animated artwork, edge volume/brightness sliders, screensaver, keep-awake, dark timer/alert backgrounds, status widgets row (9 controls) | **Coming later** — kept, wrapped in a disabled + dimmed group under a "Coming later" note | A lock-screen player needs Apple's private SkyLight APIs, which this build deliberately avoids. No reader exists for any `lock.*` key. | `Views/Settings/SettingsLockPane.swift / SettingsShortcutsPane.swift:21` (notice), `:58` (`.disabled(true)`); zero `lock.*` readers in `Sources/`, only writer `SToggleRow`; `ComingLater.swift:14-17` names SkyLight. |
| Lock screen — toolbar "Lock screen" switch | **Coming later** — kept but now disabled, with a Coming later help label and accessibility hint | It wrote `settings.lock.enabled`, which nothing reads. It was the one control still looking live after the daytime pass. | `Views/Settings/SettingsRootView.swift:172-184` (now `.disabled(true)` + `ComingLater.lockScreen.detail`); `SettingsKey` (`SettingsModel.swift:165-200`) declares no lock key; only other hit is the binding at root `:14`. |
| Audio Control page — "Use" buttons on each system output device | **WORKS** (public Core Audio) | Switches the system default output through `AudioOutput.devices()/setDefault`. The Settings page and the Droplet Store sheet both render the same `AudioControlDetail`, so they cannot contradict each other. | `Views/Settings/SettingsDropletPanes.swift:15` and `Views/Settings/DropletDetailSheet.swift:72` both render `AudioControlDetail`; `:199-201` calls `AudioOutput.setDefault`; `Services/AudioOutput.swift:33,44` (public Core Audio). |
| Audio Control — per-app volume sliders | **Coming later** — no dead sliders drawn; honest footnote instead | Per-app levels need Core Audio process taps (macOS 14.2+) plus per-app attribution, which this build does not create. The footnote says the system output *can* be changed today, so it does not contradict the working buttons. | `DropletDetailSheet.swift:209` (`Text(ComingLater.audioControl.detail)`); `ComingLater.swift:19-22` ("Only the system output can be changed today"); no process-tap API anywhere in `Sources/`. |
| Wi-Fi — "Allow…" / network name | **Coming later** — plain row with a "Coming later" subtitle and no button | Reading the SSID needs Location authorization via `CLLocationManager.requestWhenInUseAuthorization` plus `CWWiFiClient.shared().interface()?.ssid()`, an `NSLocationWhenInUseUsageDescription` key in Info.plist (outside this lane), a display surface for the name, and the owner accepting the prompt. Wiring a prompt that would terminate the app without the usage string is not an honest "works". The Wi-Fi on/off alert itself is real and untouched. | `Views/Settings/SettingsLiveActivitiesPane.swift:28-32` (actionless row, status from pure `WiFiNameStatus.text(for: .noReaderInThisBuild)`); `Services/SystemStatsService.swift:101-102` ("needs Location permission, so it is not read"); `Resources/Info.plist` has no Location usage string. |

### What changed in this evening pass

- New `Views/Settings/SettingsControlAudit.swift`: authoritative per-control
  state (works / coming later) with a reason and evidence for each, plus a pure
  `WiFiNameStatus.text(for:)` mapping so the Wi-Fi row's copy is headless and
  testable. Additive — the older `ComingLater` marker is untouched, so the
  pinned wiring tests still pass.
- `Views/Settings/SettingsRootView.swift`: the "Lock screen" toolbar switch is
  disabled and labelled Coming later instead of offering a no-op.
- `Views/Settings/SettingsLiveActivitiesPane.swift`: the Wi-Fi row's subtitle
  comes from the pure status function instead of a literal.
- `Tests/DroppyAppTests/SettingsTests.swift`: four tests pin the audit (complete
  + labelled, lock controls and toolbar stay coming later, audio works for
  output but not per-app, Wi-Fi status text maps honestly).

### Owner-only / out of lane

- Accepting the macOS Location prompt if Wi-Fi names are ever enabled. This
  pass deliberately did **not** request authorization: the required
  `NSLocationWhenInUseUsageDescription` key lives in `Resources/Info.plist`,
  outside this lane, and calling `requestWhenInUseAuthorization` without it
  would terminate the app. Adding that key, a real SSID reader and a place to
  show the name is a separate, owner-approved decision.
- The private-API decision for a real lock-screen player and the process-tap /
  entitlement decision for per-app audio remain unchanged.
