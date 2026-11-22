# Parity plan — 2026-11-21

Goal: close the feature gaps against commercial Droppy (getdroppy.app) with our own code, names and artwork. Every item below is tracked with a current status and the files it touches. Status is re-checked and written to the **Final status** column after each area merges.

Branch: `feat/parity-2026-11-21`. One PR per numbered area to `main`. Lead holds the single build/test/install lock; 5 Hy4 Flash subagents (`opencode-go/hy4-flash-free`) write code + tests only in disjoint worktrees.

Baseline for the ≤10 % regression gate (from `docs/CHANGELOG.md`, 2026-11-20, installed build):

| Metric | 11-20 baseline |
| --- | ---: |
| Island open p95 (opened / first-frame committed, 50 opens) | 11.66 ms / 25.68 ms |
| Isolated idle CPU (30 min) | 0.0029 % |
| Isolated idle footprint | 19.83 MiB (+0.44 MiB / 20 min) |
| Debug + release suite | 434 tests, 1 skipped, 0 failures |

`HAVE` = implemented in source today. `PARTIAL` = some of the item exists but it is fixed, incomplete or unvalidated. `MISSING` = not present. `LATER` = honestly marked Coming later with a reason (dead switches are not allowed). Paths are relative to `Sources/DroppyApp/` unless prefixed.

---

## FINAL STATUS — 2026-11-21 (all areas merged and installed)

All 14 areas merged to `main`, one PR each: #23 widget Home, #24 Pulse launcher, #25 Transform, #26 Tray, #27 Live activities, #28 Command Center, #30 Capture studio, #31 Meetings, #32 Media, #33 Droplets, #34 Integrations, #36 Clipboard, #39 Share (local half), #40 Localization. PR #35 was an unrelated external PR. GitHub Actions is blocked by billing; every merge was on the lead-run local checks.

- Pass-1 release (superseded by pass 2 below): 634 tests, 1 skipped, 0 failures in both debug and release; installed build `d52a14fd751e`; backup `backups/2026-11-21-final/`; island-open p95 2.61 / 5.48 ms.
- **Pass-2 build (`parity/finish-2026-11-21`):** 729 tests, 1 skipped, 0 failures, zero warnings, release build clean. Island-open p95 (50 scripted opens, `performShortcut(.toggleIsland)`): **0.46 ms opened / 3.04 ms committed** vs the 11-20 baseline — no regression. Pulse e2e keystroke→first-results p95 measured at 110.72 ms including the honest 80 ms pointer-dwell (8.90 ms with dwell bypassed); query p95 2.6 ms on 400 fixtures.
- **Re-audit 2026-11-21 (pass 2, `docs/quality/PARITY_VERIFY_2026-11-21.md`):** 5 review subagents re-proved every DONE row against implementation+tests. Confirmed honest: all four MCP security properties, clipboard encryption (Keychain, no plaintext key), permission ordering, honest Coming-later labels. Unticked to PARTIAL then **resolved in pass 2** (`parity/finish-2026-11-21`): all Transform ops now produce real verified output (live-run tests), launcher live sources + real Carbon hotkey registration + e2e p95 measured, tray folder UI + floating-tray sync producer wired to Basket, `captureArea`/`captureWindow` reachable via marquee + window picker, screen-recording Start gate reordered (access → resolve → begin), meetings controls Settings toggle, timer island countdown on the pill, Window Snap / Voice Transcribe / Action Ring trigger paths wired, Translate gated on `#available(macOS 15)` with real `TranslationSession`, Camera mirror transform, Breather Live Activity, Cleaner Trash allowlist/measure/confirm-empty, all missing store rows + per-droplet toggles, MCP `--mcp-stdio`/`DROPPY_MCP_STDIO=1` opt-in gate, ShareSheet presentation on tray tiles and Clips rows, `settings.shortcuts.filter` drives the all-shortcuts section, interactive text-capture marquee, and full L10n extraction — 1492 catalog keys, 0 missing pt-PT, zero scanner violations. Verified: `swift test` 729 tests / 0 failures, release build warning-free.
- Honest "Coming later" / partial items: keyboard-brightness HUD (no public API), YouTube Music in browsers (no public playback metadata — the store row now states this reason), Spotify true queue (needs an account), hosted share links (no server or account), lock-screen widgets (private SkyLight), PROLED camera (no hardware), signed updates/notarization (needs the owner's Developer ID), paid third-party droplets (out of scope), on-device Translation on macOS 14 only (real on 15+ via `TranslationSession`). The interactive marquee and everything else from the pass-2 list is now built.

---

## Area 1 — Widget home (editable layout)

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Editable Home layout: add / remove / reorder, up to 4 widgets per page | MISSING (fixed grid today) | `Views/IslandHomeOverview.swift`, new `Models/HomeWidgetLayout.swift`, new `Services/HomeLayoutStore.swift`, `DroppyStore` | **DONE** · PR #23 (`a2c1ec1`) |
| Favorites bar | MISSING | `Views/IslandHomeOverview.swift`, new layout model | **DONE** · PR #23 |
| Existing tiles become widgets (Schedule, Homework, Agents, Notes, Clips, Mac stats) | HAVE (tiles exist, fixed) | `Views/IslandHomeOverview.swift` | **DONE** · PR #23 |
| Layout persists; migrate old users to the same tiles they had | MISSING | new `HomeLayoutStore.swift`, `DroppyStore` migration, new `HomeLayoutTests.swift` | **DONE** · PR #23 (one-time marker; no `DroppyStore` edit needed) |

## Area 2 — Launcher (our own name, "Thunderstorm"-style)

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Global Option–Space Spotlight-like panel | MISSING | new `Launcher/LauncherPanel.swift`, `Services/HotKeyCenter.swift` | **DONE** · PR #24 + pass 2 — default ⇧⌥Space (legacy ⌥Space migrates), real Carbon register→conflict→unregister→re-register tests, proactive advisories (NBSP/Spotlight/Input Sources/Character Viewer) |
| Search apps, files (NSMetadataQuery), Settings panes, Clips, snippets, open windows | MISSING | new `Services/Launcher/LauncherSources.swift`, new `WindowList` reuse | **DONE** · PR #24 + pass 2 — live-source tests for apps, settings, clipboard, snippets, windows, temp-dir files; local results publish first, file hits merge ≤0.45 s |
| Inline calculator | MISSING | new `Services/Launcher/LauncherEvaluator.swift` | **DONE** · PR #24 |
| Unit + currency conversion (currency online only, clearly labelled) | MISSING | new `Services/Launcher/ConversionService.swift` | **DONE** · PR #24 (`LauncherEvaluator`) |
| Keyboard-first, <50 ms query p95 on fixtures | MISSING | new `Tests/.../LauncherTests.swift` | **DONE** · PR #24 + pass 2 — query p95 2.59 ms on 400 fixtures; honest e2e keystroke→first-results 110.72 ms incl. the 80 ms dwell (8.9 ms bypassed) |
| Configurable hotkey; conflict with Option–Space explained in Settings | MISSING | `Services/ShortcutCenter.swift`, `Views/Settings/*`, new tests | **DONE** · PR #24 + pass 2 — `registerDetailed` status (registered/already-taken/failed+OSStatus) published; `ShortcutCenter.advisories(for:)`/`conflictNote(for:)` rendered in ShortcutsSheet |

## Area 3 — File Transform

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Zip / unzip: zip + tar natively; 7z / RAR labelled when no tool is bundled | MISSING | new `Services/Transform/ArchiveService.swift` | **DONE** · PR #25 + pass 2 — real zip/tar round-trips byte-verified in `TransformLiveRunTests`; 7z/RAR honestly labelled without bundled tool |
| Compress image / video to a target size | PARTIAL (conversion exists) | `Services/FileActions.swift`, new `Services/Transform/MediaCompress.swift` | **DONE** · PR #25 + pass 2 — real ≤400 KB output verified; pass-2 fix: exact-tenth quality steps so the 0.1 floor is reachable |
| Resize / rotate | MISSING | new `Services/Transform/ImageTransform.swift` | **DONE** · PR #25 + pass 2 — fit/fill/exact pixel dims + red/blue pixel rotation verified |
| Trim video | MISSING | new `Services/Transform/VideoTransform.swift` | **DONE** · PR #25 + pass 2 — real AVAssetWriter clip trimmed/compressed; `AVAssetExportSession.progress` polled for the determinate bar |
| Make GIF | MISSING | new `Services/Transform/GifMaker.swift` | **DONE** · PR #25 + pass 2 — real 3-frame 480×300 GIF verified |
| PDF combine / split / compress (PDFKit) | MISSING | new `Services/Transform/PdfTransform.swift` | **DONE** · PR #25 + pass 2 — merge/split/compress page counts verified; pass-2 fix: compress keeps original media-box points |
| Strip metadata | MISSING | new `Services/Transform/MetadataStripper.swift` | **DONE** · PR #25 + pass 2 — EXIF/GPS/TIFF + PDF Title/Author stripped on real files; ImageIO-normalized fields documented |
| Remove background (Vision foreground mask, macOS 14+) | MISSING | new `Services/Transform/BackgroundRemover.swift` | **DONE** · PR #25 + pass 2 — Vision cutout or honest error verified on real image |
| Transform progress + originals safety | MISSING | `TransformRun`, `ProgressGate`, `TransformSheet` | **DONE** · pass 2 — progress threaded through all services, `.done` can't overtake last event; originals byte-identical; unique output names |
| Quick Action tiles + Transform sheet, originals kept by default, progress | PARTIAL | `Views/Basket/QuickActionsBar.swift`, new `Views/Transform/TransformSheet.swift`, new tests | **DONE** · PR #25 + pass 2 — `TransformRun` driven headlessly end-to-end; progress events fire in order through `ProgressGate`; sheet shows a determinate bar |

## Area 4 — Tray upgrades

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Pin items so they survive auto-cleanup | PARTIAL (retention logic exists, no pin) | `Views/Shelf/ShelfTrayStore.swift`, `Views/Shelf/TrayFileTile.swift` | **DONE** · PR #26 |
| Retention menu in Shelf settings | PARTIAL | `Views/Settings/*`, `ShelfTrayStore.swift`, settings key registry | **DONE** · PR #26 (1 day / 1 week / Forever) |
| New folder / gather into folder; folder drops; pinned folders | PARTIAL (folder drops accepted) | `ShelfTrayStore.swift`, `TrayFileTile.swift` | **DONE** · PR #26 + pass 2 — `add(_:intoFolder:)`/`accept(_:intoFolder:)` called from UI; `TrayFolderGrouping` sections rendered as headers with keep/remove menus and drop targets; vanished targets land loose |
| Optional island ⇄ floating-tray sync setting | MISSING | new setting key, `ShelfTrayStore.swift`, new tests | **DONE** · PR #26 + pass 2 — `publishFloatingTray(from:in:)` unions all four basket slots on every slot save (off by default under `traySyncKey`); main tray mirrors own mutations so removals can't resurrect |
| Tracked folders can feed the tray; ignore in-progress downloads | PARTIAL (downloads already ignored) | `Services/TrackedFolders.swift`, `ShelfTrayStore.swift` | **DONE** · PR #26 (opt-in) |

## Area 5 — Live activities

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Download-landed card (file, size, destination) | MISSING | `Services/LiveActivityCenter.swift`, new `Services/DownloadObserver.swift` | **DONE** · PR #27 |
| AirPods / Bluetooth battery ring (public IOBluetooth / IOKit only) | PARTIAL (BT audio exists, no battery) | new `Services/BluetoothBattery.swift`, `LiveActivityCenter.swift` | **DONE** · PR #27 (public IOKit only) |
| Keyboard-brightness HUD | LATER — public brightness readout is unavailable; only private APIs work, so it will be marked Coming later with that reason | new `Services/BrightnessReader.swift` (labelled), `LiveActivityCenter.swift` | **LATER** · PR #27 — "Coming later: macOS does not expose keyboard backlight brightness publicly" |
| Screen-recording indicator card with stop control where public API allows | MISSING | new `Services/RecordingIndicator.swift`, `LiveActivityCenter.swift` | **DONE** · PR #27 (public detection; no cross-app stop claimed) |
| Wi-Fi network name (Location permission; honest if denied) | MISSING | new `Services/WifiReader.swift`, `LiveActivityCenter.swift`, Settings permission prompt | **DONE** · PR #27 (Location usage key added) |
| Multi-activity layout: primary seat + side pills | PARTIAL | `Views/IslandCompactPill.swift`, `LiveActivityCenter.swift` | **DONE** · PR #27 |

## Area 6 — Command Center

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Menu-bar popup as a tile board with several layouts and pages | MISSING | `Views/MenuBarPopupView.swift`, new `Views/CommandCenter/*` | **DONE** · PR #28 (list/grid/focus × playback/system/tools) |
| Tiles: playback, Stay Awake, Wi-Fi/BT status, brightness, volume/output, screenshot, launcher, timers | PARTIAL (sound toggle + shortcut today) | `MenuBarPopupView.swift`, new tiles, existing services | **DONE** · PR #28 (BT/brightness/timers honestly labelled) |

## Area 7 — Capture studio

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Area / window capture (ScreenCaptureKit) | PARTIAL (screenshot HUD exists) | `Services/ScreenshotMonitorService.swift`, new `Services/Capture/CaptureService.swift` | **DONE** · PR #30 + pass 2 — `CaptureOverlayController` marquee + `WindowPickerFilter` + `CaptureCoordinator` reachable from Capture Studio, Screenshot HUD menu, and Text Capture; point-space geometry + Retina scale fixed |
| Markup: arrow, box, text, highlight | MISSING | new `Views/Capture/MarkupCanvas.swift` | **DONE** · PR #30 |
| Blur / pixelate | MISSING | new `Views/Capture/MarkupCanvas.swift` | **DONE** · PR #30 |
| Copy / save / pin | PARTIAL | screenshot HUD, `Services/ClipboardService.swift` | **DONE** · PR #30 |
| Screen recording to MP4 with trim | MISSING | new `Services/Capture/ScreenRecorder.swift`, `Views/Capture/*` | **DONE** · PR #30 + pass 2 — `RecordingStartPlan` orders access → resolve → begin; Start works; denial and empty-catalogue fail honestly |

## Area 8 — Meetings

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| In-call controls (mute / camera / share / leave) via the app's own shortcuts or AppleScript for Zoom, Teams, browser Meet | MISSING | new `Services/Meetings/CallControls.swift`, `Services/MeetingLinks.swift` | **DONE** · PR #31 + pass 2 — toggle under Live Activities bound to `settings.meetings.controls`, searchable; keystroke/AppleScript plumbing tested |
| Detect the active call | MISSING | new `Services/Meetings/CallDetector.swift` | **DONE** · PR #31 |
| Label any app or control that cannot be driven | MISSING | new `Views/Meetings/CallCard.swift` | **DONE** · PR #31 |

## Area 9 — Media

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| YouTube Music in browsers via Now Playing info (honest if unavailable) | MISSING | `Services/NowPlayingService.swift` | **LATER** · PR #32 + pass 2 — stays honestly labelled; the Kaset store row now surfaces the real reason via `MediaSourceSupport.youTubeMusicNote` |
| AirPlay / output picker in the player | PARTIAL (AirPlay button exists) | `Views/IslandMusicPanel.swift`, `Services/AudioOutput.swift` | **DONE** · PR #32 |
| Spotify "Playing Next" if a public route exists, else stay labelled | PARTIAL (playlist successors only) | `NowPlayingService.swift` | **LATER** · PR #32 — true queue needs an account; playlist successors stay labelled |
| Offline lyrics cache | PARTIAL (LRCLIB online) | `Services/LyricsService.swift` | **DONE** · PR #32 (bounded 0600 cache) |
| Unsynced-lyrics fallback | MISSING | `LyricsService.swift`, player views | **DONE** · PR #32 ("Unsynced" tag) |

## Area 10 — Droplets (each toggleable in the store, no code downloads)

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Pomodoro / timer with island countdown | PARTIAL (TimerService exists) | new `Services/Droplets/TimerDroplet.swift`, `TimerService` | **DONE** · PR #33 + pass 2 — `onTick` feeds `TimerPillMirror` via `DropletSurfaceWiring.attach`; live countdown wing on `IslandCompactPill` toggles on tap; phase-complete posts a Live Activity |
| Weather (Open-Meteo, no key, location opt-in) | MISSING | new `Services/Droplets/WeatherService.swift` | **DONE** · PR #33 |
| Calculator | MISSING | new `Services/Droplets/CalculatorDroplet.swift` | **DONE** · PR #33 |
| Window Snap (Accessibility API, edge drag + shortcuts) | MISSING | new `Services/Droplets/WindowSnap.swift` | **DONE** · PR #33 + pass 2 — `DropletHotKeyCenter` (Carbon, own DRPD signature) + `WindowSnapTrigger`: ⌃⌥←/→ snap, ⌃⌥↩ maximize; `handleDrag` documented monitor entry — no fake global edge-drag |
| Voice Transcribe (on-device Speech) | MISSING | new `Services/Droplets/VoiceTranscribe.swift` | **DONE** · PR #33 + pass 2 — `VoiceTranscribeView` (record gated on `.onDeviceReady`) + ⌃⌥T push-to-talk; Speech requested only from the explicit enable action |
| Action Ring (hold shortcut → radial menu) | MISSING | new `Services/Droplets/ActionRing.swift` | **DONE** · PR #33 + pass 2 — `ActionRingTrigger` hold ⌃⌥R + `ActionRingOverlay`; `onSelect` → `DropletRingAction.perform` opens real island pages / re-copies newest clip / honest "nothing bound" |
| Emoji Picker | MISSING | new `Views/Droplets/EmojiPicker.swift` | **DONE** · PR #33 |
| Quick Translate (on-device Translation framework, else labelled) | MISSING | new `Services/Droplets/TranslateDroplet.swift` | **DONE** · PR #33 + pass 2 — `.translationTask` hands a real `TranslationSession` to `translate(with:)` (`#available(macOS 15)`, `LanguageAvailability` check); below 15 the honest Coming-later label stays |
| Camera mirror preview | MISSING | new `Views/Droplets/CameraMirror.swift` | **DONE** · PR #33 + pass 2 — `scaleX −1` transform via `CameraMirrorLayout` (tested) |
| Breather (break reminders) | MISSING | new `Services/Droplets/Breather.swift` | **DONE** · PR #33 + pass 2 — `onReminder` → `LiveActivityCenter.post("breather")` |
| Batteries (Mac + Bluetooth devices) | PARTIAL (Mac battery exists) | new `Services/Droplets/BatteriesDroplet.swift` | **DONE** · PR #33 (public IOKit only) |
| Teleprompter | MISSING | new `Views/Droplets/Teleprompter.swift` | **DONE** · PR #33 |
| Text Capture for screen regions and PDFs (Vision) | PARTIAL (OCR exists) | new `Services/Droplets/TextCapture.swift` | **DONE** · PR #33 + pass 2 — region OCR through the real marquee on the cropped `CGImage`; whole-display stays as fallback; multi-page PDFs state only page 1 is read |
| Obsidian (open vault notes / quick-append, owner-picked path, read/write only inside it) | MISSING | new `Services/Droplets/ObsidianDroplet.swift` | **DONE** · PR #33 |
| Cleaner (caches + Trash size, delete only after confirmation, never system files) | MISSING | new `Services/Droplets/CleanerDroplet.swift` | **DONE** · PR #33 + pass 2 — `.Trash` added to the allow-list; bounded symlink-refusing measure; `confirmDelete` empties child-by-child (50k bound, locked counted, `.Trash` itself never deleted) |
| Toggleable in the store | PARTIAL | Droplet Store catalog, `DropletItem` availability | **DONE** · PR #33 + pass 2 — Timer/Calculator/Translate/Cleaner rows added; `serviceKey(for:)` resolves store names AND settings keys; permission-free droplets install by toggling their own `settings.droplet.*` |

## Area 11 — Integrations

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Finder Services ("Send to Droppy Local tray") | MISSING | Info.plist (NSServices), `AppDelegate.swift`, new `Services/Integrations/ServiceProvider.swift` | **DONE** · PR #34 |
| Alfred / Shortcuts-friendly URL scheme | MISSING | Info.plist (CFBundleURLTypes), `AppDelegate.swift`, new tests | **DONE** · PR #34 |
| Local MCP server (stdio + loopback, opt-in, off by default, notch approval for writes) | MISSING | new `Services/MCP/*` (actual: `Services/Integrations/MCP*.swift`), `Services/Agents/AgentHub.swift`, new tests | **DONE** · PR #34 + pass 2 — `--mcp-stdio`/`DROPPY_MCP_STDIO=1` opt-in gate checked once in `AppDelegate`, persists nothing, shares the loopback engine; approval copy honestly says floating panel |

## Area 12 — Clipboard

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Rich text (RTF / HTML) capture and paste | MISSING | `Services/ClipboardService.swift`, `Services/ClipboardCaptureReader.swift`, item model | **DONE** · PR #36 |
| Real Maccy importer (read-only export/DB, owner-picked file) | MISSING | new `Services/Clipboard/ClipImporters.swift`, `Views/Settings/*` | **DONE** · PR #36 |
| Real Raycast importer (read-only export/DB, owner-picked file) | MISSING | new `Services/Clipboard/ClipImporters.swift`, `Views/Settings/*` | **DONE** · PR #36 |
| Optional at-rest encryption with a Keychain-held key | MISSING | new `Services/Clipboard/ClipboardEncryption.swift`, Settings, new tests | **DONE** · PR #36 (off by default) |

## Area 13 — Localization (as far as honestly possible)

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| String Catalog | MISSING | new `Resources/Localizable.xcstrings`, all user-facing views | **DONE** · PR #40 + pass 2 — `L10n` runtime resolver (the raw `.process` catalog was inert); full extraction across all views; 1492 keys; scanner test enforces no new hard-coded literals |
| English complete | HAVE (inline today) | all views | **DONE** · PR #40 + pass 2 |
| Portuguese complete | MISSING | new `Localizable.xcstrings` | **DONE** · PR #40 + pass 2 — pt-PT complete: 1492/1492 keys filled, proper nouns preserved; runtime language switcher in Settings |
| Other languages only if complete and correct | MISSING (none shipped) | `Localizable.xcstrings` | **NONE SHIPPED** · PR #40 (correct by policy) |

## Area 14 — Cloud share links (local half only)

| Item | Status | Files touched | Final status |
| --- | --- | --- | --- |
| Share sheet that zips and copies files; hooks for a future uploader | MISSING | new `Services/Share/ShareLinks.swift`, file actions | **DONE** · PR #39 + pass 2 — `SharePanelController` + "Share with Droppy…" entry points on tray tiles and Clips rows |
| Hosted part labelled "Coming later" with the reason (no server / account) | MISSING | new share UI label | **DONE** · PR #39 |

---

## Final status — all 14 areas merged and installed (2026-11-21)

| Area | PR | Status |
| --- | --- | --- |
| 1 Widget home | #23 | DONE (re-audit verified: cap/persist/migrate tests + Home snapshot evidence) |
| 2 Pulse launcher | #24 | DONE — ⇧⌥Space default + migration, real Carbon registration tests, live sources, honest e2e p95 measured |
| 3 File Transform | #25 | DONE — every op produces real verified output; determinate progress; originals byte-identical |
| 4 Tray upgrades | #26 | DONE — pin/retention/tracked verified; folder UI + floating-tray sync producer wired |
| 5 Live activities | #27 | DONE (keyboard-brightness marked Coming later) |
| 6 Command Center | #28 | DONE (tiles verified honest: dead controls labelled) |
| 7 Capture studio | #30 | DONE — markup/blur/copy-pin verified; marquee + window picker + recording start gate wired |
| 8 Meetings | #31 | DONE — detection/labelling verified; controls gate has a real Settings toggle |
| 9 Media | #32 | DONE (browser playback + Spotify queue marked Coming later; store row states the real reason) |
| 10 Droplets | #33 | DONE — all 8 seams wired (timer pill, snap/voice/ring triggers, gated Translate, mirror, breather, cleaner Trash); store rows + per-droplet toggles |
| 11 Integrations | #34 | DONE — Finder service + URL scheme verified, MCP loopback+security DONE; stdio opt-in gate wired |
| 12 Clipboard | #36 | DONE (rich text, importers, Keychain encryption verified) |
| 13 Localization | #40 | DONE — L10n resolver; 1492 keys fully extracted; pt-PT complete; scanner enforces no regressions |
| 14 Cloud share links | #39 | DONE — zip/copy + hosted label verified; Share with Droppy entry points wired |

Final verification (pass 2, `parity/finish-2026-11-21`): debug `swift test` **729 tests, 1 skipped, 0 failures**, release build + bundle + strict signature clean. Island-open p95 (50 opens): **0.46 ms opened / 3.04 ms committed** vs 11-20 baseline 11.66 / 25.68 ms — large improvement, no regression. Pulse e2e keystroke→results p95 110.72 ms including the honest 80 ms dwell. Controlled idle measurement recorded in `docs/measurements/idle-controlled-after-1.csv`. (Pass-1 release: 634 tests / 2.8 ms / 5.58 ms / 28 MB, installed at `/Applications/Droppy Local.app` with backups in `backups/2026-11-21-final/`.)

---

## Skipped on purpose — mark "Coming later" with the reason

| Item | Reason |
| --- | --- |
| Lock-screen widgets | Requires private SkyLight APIs. |
| PROLED camera wrapping | No hardware to test against. |
| Signed auto-updates / notarization | Needs the owner's Developer ID and notarization credentials. |
| Paid third-party droplets (Sales, Plane, OpenRouter, Pixpaw, CleanMyMac, Devly, Xcode Builds) | Outside scope unless trivial. |

## Out of scope by owner decision (2026-11-21) — do not start, do not add catalog rows

| Item | Reason |
| --- | --- |
| iPhone app | Owner decision. |
| Droppy Sync / Beam | Owner decision. |
| Notification banners / inline reply from the notch | Owner decision. |

## Permission policy

Accessibility, Screen Recording, Location, Speech and Bluetooth are requested **only** when the owner turns the relevant feature on, with a clear explanation. Nothing auto-enables them. Where a public API cannot do the job, the UI says "Coming later" with the reason instead of showing a dead switch.

## Per-area acceptance gate

Build, unit tests for logic, and a live check on a release build (empty states, huge inputs, rapid toggling, sleep/wake, external display, relaunch mid-action). Then: `swift test` (debug + release), `scripts/bundle.sh`, `codesign --verify --deep --strict`, `git diff --check`. Idle RAM/CPU and island-open p95 must not regress more than 10 % from the 11-20 baseline above. One PR per area to `main`; GitHub Actions is blocked by billing, so merge on local checks. Update `CHANGELOG.md`, `docs/droplet-features.md` and the board after each merge. Install (with a dated backup) after every 3 merged areas and at the end.
