# Pass 3 — regression hunt + "Coming later" feasibility (2026-11-22)

Lead: Devin (T3 thread). Lanes: Hy4 Flash delegates (`opencode-go/hy4-flash-free`,
variant `high`), each on `pass3/<lane>` branched off `pass3/plan-2026-11-22`
(= main `656ecc2`, the pass-2 release). Baseline suite: 729 tests, 1 skipped,
0 failures, debug and release.

Each lane's detailed findings land in `docs/quality/pass3/<lane>.md` on its own
branch (separate files so lane PRs never conflict); this file consolidates them
at integration time.

## Lane map

| Lane | Area | Branch | Findings file (on the lane branch) |
| --- | --- | --- | --- |
| reg-island | Island + pill, notch window, pager, menu popup/Command Center | `pass3/reg-island` | `docs/quality/pass3/reg-island.md` |
| reg-clips | Clipboard, Clips, Notes, Homework, persistence | `pass3/reg-clips` | `docs/quality/pass3/reg-clips.md` |
| reg-capture | Capture, Transform, Droplets, Quick Actions, Basket | `pass3/reg-capture` | `docs/quality/pass3/reg-capture.md` |
| reg-settings | Settings panes, dead-switch sweep, L10n + pt-PT fit | `pass3/reg-settings` | `docs/quality/pass3/reg-settings.md` |
| reg-launcher | Pulse launcher, shortcuts/hotkeys, integrations | `pass3/reg-launcher` | `docs/quality/pass3/reg-launcher.md` |
| feat-browser | Feature: browser playback metadata | `pass3/feat-browser-nowplaying` | `docs/quality/pass3/feat-browser.md` |
| feat-kbd | Feature: keyboard-brightness HUD | `pass3/feat-kbd-backlight` | `docs/quality/pass3/feat-kbd-backlight.md` |

## Consolidated findings

(filled at integration)

## "Coming later" status — re-checked 2026-11-22

| Item | Status | Evidence |
| --- | --- | --- |
| Keyboard-brightness HUD | under re-check (feat-kbd lane) | pass-2 stub `Services/Live/KeyboardBrightness.swift` reports unsupported |
| Browser playback metadata | attempting via AppleScript (feat-browser lane) | Safari/Brave installed; Automation-consent gated |
| Spotify true queue | **still blocked** | `sdef /Applications/Spotify.app` re-verified 2026-11-22: zero queue verbs/properties; Web API needs an account |
| Translation | **already shipped in pass 2** | `Services/Droplets/TranslateDroplet.swift` — real `TranslationSession` behind `if #available(macOS 15, *)`; "on macOS 14" stays blocked (API floor) |
| Hosted share links | still blocked | needs a server/account — owner scope |
| Paid droplets | still blocked | owner scope |
| PROLED | still blocked | no hardware |
| Signing/notarization | still blocked | needs a Developer ID |
| Lock-screen widgets | still blocked | private SkyLight API |
