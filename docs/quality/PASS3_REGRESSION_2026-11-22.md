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

Integrated on `pass3/plan-2026-11-22`: all seven lane branches merged with no
conflicts; the only cross-lane breakage was the browser feature shipping
`L10n` literals without catalog entries — caught by the settings lane's new
`testEveryL10nLiteralHasACatalogEntry` — fixed in `25e8c42` (catalog
1506 → **1512 keys, 0 missing pt-PT**). Combined suite on the merged state:
**767 tests, 1 skipped, 0 failures, debug and release** (baseline 729).

### Fixed (16 findings, each with a regression test)

| # | Severity | Lane | Finding | Fix |
| --- | --- | --- | --- | --- |
| C-1 | high | clips | `trim()` evicted by array tail → a file drop deleted a just-imported batch (incl. sync merges) | evict oldest by `date`; `Pass3RegClipsTests` |
| C-2 | medium | clips | import dedup on `text` only → file clip swallowed a text clip whose text was its path | dedup key `type + text`; `Pass3RegClipsTests` |
| C-3 | medium | clips | `loadItems` deleted genuine imports/syncs of old demo texts on every launch | match exact seeded `(detail, text)` pair; `Pass3RegClipsTests` |
| L-1 | high | launcher | MCP stdio session torn down whenever the Integrations pane appeared (switch off + stdio opt-in) | `isStdioSession` + `shouldStopOnPaneAppear`; `IntegrationsTests` |
| L-2 | medium | launcher | `HotKeyAdvisor` advisories computed but never rendered — recording ⌥Space warned nowhere | conflict row + `ShortcutCenter.rowSubtitle`; `HotKeyCenterTests`, `LauncherTests` |
| L-3 | medium | launcher | file-search merge deduped on raw path strings; `resolvingSymlinksInPath()` leaves `/var` untouched | `canonicalPath` (POSIX realpath) on both sources; `LauncherTests` |
| S-1 | high | settings | Settings export threw on `Data` prefs (widget layout, snippets, bookmark) → "Couldn't export settings" on any configured install | base64 `$droppy.data.v1` wrappers, validated import; `SettingsTests` |
| S-2 | medium | settings | system language unreachable — pt Mac rendered English, no way back to System | `resolveLocale` falls back to `Locale.preferredLanguages`; "System" picker option; `LocalizationTests` |
| S-3 | medium | settings | 4 `L10n.s` literals absent from the catalog (silent English in pt-PT) | keys added + new literal-coverage scanner test |
| S-4 | medium | settings | sidebar/nav/pane titles + search matched raw English keys, not translations | `SettingsRoute.localizedTitle`; `LocalizationTests` |
| S-5 | low | settings | store filter silently reset on pane switch | `storeFilter` into `SettingsModel`; `SettingsTests` |
| I-1 | P2 | island | Command Center "Timers" tile claimed no timer service though pass 2 shipped one | live countdown/phase + working start/pause, `.live` capability |
| I-2 | P3 | island | pill Live Activity action buttons hard-coded English (escaped extraction) | routed through `L10n` (`ActivityAction.localizedLabel`) |
| R-1 | high | capture | Retina captures annotated at half scale (point vs pixel space) | `MarkupCanvasLayout.pixelStrokes` in `MarkupEditorView.reRender`; `CaptureStudioTests` |
| R-2 | medium | capture | tray tile pin/preview help + accessibility strings were raw literals, English in pt-PT | routed through `L10n`, 7 new keys; `LocalizationTests` |
| S-6 | low | settings | audit cited renamed file `LiveActivitiesPane.swift` | evidence corrected + filename-existence assertion |

### Open (documented, not changed)

- **island F3 (P3):** `NotchPanel+Pointer.swift:90` vacated-area test uses
  `NSRect.contains` instead of inclusive `pointerHolds` — pre-existing, needs
  a real pointer at a screen edge to prove; recommended fix recorded.
- **clips C-4 (low):** CSV importer splits quoted multi-line fields —
  pre-existing limitation.
- **capture 3 (low):** store row label can go stale after an out-of-band
  settings change (cosmetic; needs a broad observer).
- **capture 4 (info):** interactive overlay/permission dialog remain
  owner-only verified, same limit as pass 2.
- **launcher 4 (low):** URL-scheme/Finder "add files to tray" writes to
  `shelf.tray.v1`, which has no visible surface since the Tray page was
  removed in the declutter — files land in a store nothing reads.
- **settings:** sidebar keyword manifest is English-only ("háptico" finds
  nothing); hard-reset scope is `settings.*` by design but wider than the
  confirm copy; imported language applies on next launch; menu rows not
  bitmap-reviewed.

### pt-PT rendered fit (settings lane)

All 16 Settings panes rendered offscreen in pt-PT and English
(`docs/quality/pass3/shots/`): **no clipped or truncated strings** found.

## "Coming later" status — re-checked 2026-11-22

| Item | Status | Evidence |
| --- | --- | --- |
| Keyboard-brightness HUD | **still blocked — proven again on this Mac** | `docs/quality/pass3/feat-kbd-backlight.md` + verbatim transcripts: IOHID read/`GetReport`/`GetValueWithOptions` all `kIOReturnUnsupported`; 1431-service IOKit walk finds only the *display* backlight; CoreBrightness is private. Honest stub kept (PR #43) |
| Browser playback metadata | **built** | `BrowserNowPlaying` + `BrowserMetadataParser` (PR #47): opt-in, frontmost Safari/Chromium tab title via the existing AppleScript runner, YouTube/YTM allowlist, per-browser Automation consent shown honestly, "best guess" labels, transport refused. 19 new tests |
| Spotify true queue | **still blocked** | `sdef /Applications/Spotify.app` re-verified 2026-11-22: zero queue verbs/properties; Web API needs an account |
| Translation | **already shipped in pass 2** | `Services/Droplets/TranslateDroplet.swift` — real `TranslationSession` behind `if #available(macOS 15, *)`; "on macOS 14" stays blocked (API floor) |
| Hosted share links | still blocked | needs a server/account — owner scope |
| Paid droplets | still blocked | owner scope |
| PROLED | still blocked | no hardware |
| Signing/notarization | still blocked | needs a Developer ID |
| Lock-screen widgets | still blocked | private SkyLight API |
