# Droplet Store details — 2026-11-21 parity update

The parity program added fifteen real local droplets in **Settings › Droplets**, each toggleable and opening its own sheet. Timer, Weather (Open-Meteo, no key), Calculator, Window Snap, Voice Transcribe, Action Ring, Emoji Picker, Camera Mirror, Breather, Batteries, Teleprompter, Text Capture, Obsidian, Cleaner and Translate (macOS 15+) are all local code; nothing downloads a droplet.

Key boundaries, stated in the UI: Translate on macOS 14 says "Coming later — on-device Translation needs macOS 15"; interactive text-capture marquee says "Coming later"; Obsidian reads/writes only inside the owner-picked vault; Cleaner deletes only after confirmation and never touches system files; Accessibility, Location, Speech, Camera and Screen Recording are requested only when the relevant droplet is turned on. 34 pure tests back the droplet logic.

## Earlier details (2026-11-17)

 The owner asked to make six store rows real: Audio Control, AI Stats, Thaw,
LocalSend, DockDoor and Stocks & Crypto (NVDA, GOOGL). Each is now a detail
sheet from its store row (`DropletDetailSheet`). No sidebar pages were added;
the pinned Settings inventory is unchanged.

| Droplet | What this build actually does | Why it stops there |
| --- | --- | --- |
| AI Stats | Totals from `LapRecorder`/`SessionLapReader` already on this Mac: agent minutes, hands-on minutes (or "—" when unmeasured), step-ins, commits, sessions and leverage. Pure helper `AgentStatsSummary`, no new reader, no network. | Nothing — this one is fully local. Hidden folders are respected by the readers. |
| Stocks & Crypto | Off by default. `MarketService` fetches NVDA and GOOGL from Yahoo's public chart endpoint and BTC/ETH from CoinGecko, with a 60 s cache, 10 s timeout, fixed User-Agent, error text and pure JSON parsers. Only those four symbols are requested. | Both endpoints are public and were verified live on 2026-11-17; no key is used or stored. A rate-limit response shows an honest error, never a fabricated price. |
| Audio Control | Switches the system default output device through public Core Audio (`AudioOutput.devices()/setDefault`). The sidebar pane now shows the same working list. | Per-app volume sliders need a Core Audio process tap this build does not create. The sheet says so; it does not show dead switches. |
| Thaw | Toggles Droppy's own menu bar icons (main, agent, Clips) with existing settings keys. | macOS has no public API to enumerate or hide other apps' status items. That part is stated plainly. |
| DockDoor | Lists on-screen windows with app name and title via public `CGWindowList` (`WindowList`), with a pure filter covered by tests. | Live thumbnails and Dock-hover previews need ScreenCaptureKit, Screen Recording permission and a private Dock hook. None are faked. |
| LocalSend | A "Nearby share" action in Clips file menus uses `NSSharingService.sendViaAirDrop` with the file URLs. The detail sheet opens Clips. | The LocalSend peer-to-peer protocol is not implemented; AirDrop is the honest public substitute. No account, server or new permission. |

## Verification

- `swift build -c release`, `swift test`, `swift test -c release`: 340 tests, 1 skipped, 0 failures.
- `DropletFeatureTests` covers store routing for all six names, the honest
  summary text, AI Stats totals with unmeasured hands-on time, the market
  parsers on real response shapes and malformed input, and the window filter.
- Live endpoint check on 2026-11-17: NVDA 156.14; BTC 64,280; ETH 1,796.87.
  Rates change; the check only proves the endpoints and parsers match.

## Still owner-only

Screen Recording permission (glass finish and any future window thumbnails),
VoiceOver speech, physical drag and hotkey input, and the product decision to
add private APIs for per-app audio, Dock hover or third-party menu bar control.
