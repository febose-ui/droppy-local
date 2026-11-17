# Droppy Local gap analysis

Audit date: 2026-11-11. Source: `/Users/ops/droppy`, remote `febose-ui/droppy-local`, main. Have means implemented in source, not a claim of physical-input verification. Partial means limited implementation or missing validation. Impact is user impact; effort S = focused change, M = several components, L = integration/release project. Paths below are relative to Sources/DroppyApp unless prefixed otherwise.

## Comparison evidence

Primary product sources checked on the audit date (marketing claims, not local comparative benchmarks):

- [Droppy features](https://getdroppy.app/features) and [clipboard docs](https://getdroppy.app/docs/clipboard): shelf/widgets, file actions, searchable history and pinned entries.
- [NotchNook](https://lo.cafe/notchnook/): music, calendar meeting links, tray/AirDrop, no-notch displays, Pro lyrics and Live Activities.
- [Boring Notch source/README](https://github.com/TheBoredTeam/boring.notch): media, calendar, shelf/AirDrop and HUD replacement. Its published distribution warning also illustrates that feature breadth does not establish signing readiness.
- [Dropover](https://dropoverapp.com/): temporary shelves, file management and sharing. Cloud sharing is outside this local app's default scope.
- [Yoink](https://eternalstorms.at/yoink/mac/): drag storage across Spaces/fullscreen, Quick Look, app exclusions and clipboard recall.
- [Raycast clipboard](https://www.raycast.com/core-features/clipboard-history): searchable/pinned text/images/links, transient/password exclusions and local encrypted storage.

Droppy Local's school workflow and read-only agent monitoring are useful differentiators. Competitor feature lists are reference points, not a proposal to copy every feature. No competitor CPU/RAM or animation frame-rate comparison was performed.

## Shelf and file workflow

| Area | State / source evidence | Impact | Effort | Plan |
| --- | --- | --- | --- | --- |
| Drag in/out | Have: Views/Shelf/ShelfTrayPage.swift TrayDragSource; ShelfTrayStore.accept | — | — | Retain provider regression coverage; physical Finder drag remains unverified. |
| Multi-file/folders | Partial: ShelfTrayStore.add/addCopies accept many URLs and folders; each tile drags only one | High | M | Add explicit selection and ordered group drag after interaction design approval. |
| Persistence | Have: ShelfTrayStore saves paths, timestamps and protected copies in preferences | — | — | Preserve persistence and original-file protection tests. |
| Protected-copy deletion | Have: ShelfTrayStore.ownedCopyDirectory constrains deletion to direct UUID directories and rejects symlinks | High | S | Constrain deletion to owned UUID directories and reject symlinks. |
| Duplicate drops | Have: ShelfTrayStore filters saved paths and duplicates within one incoming batch | Medium | S | Deduplicate the batch while preserving first occurrence. |
| Quick Look | Have in preview PR: Windows/FilePreviewWindow.swift embeds native QLPreviewView; tray Space/action and Clips menu | High | M | Add native read-only preview with keyboard invocation and missing-file fallback. |
| AirDrop/share | Have in preview PR: existing native action tiles plus ShareLink menus on tray/file clips | Medium | M | Add context sharing using NSSharingServicePicker. |
| Compress | Missing: FileActions has conversion, no archive action | Medium | M | Create a new archive in a chosen destination without overwriting inputs. |
| Rename | Missing: tray stores original paths without rename UI | Medium | M | Owner decision on original rename versus display alias. |
| Missing originals/errors | Partial: Clips marks missing; tray startup prunes missing paths and copy errors are silent | High | M | Preserve recoverable rows and explain failed copies; decide retention behavior first. |

## Clipboard

| Area | State / source evidence | Impact | Effort | Plan |
| --- | --- | --- | --- | --- |
| Search/pins/favorites | Have: Services/ClipboardService.filteredItems/togglePin/toggleStar; Views/IslandClipboardView | — | — | Keep stable ordering and pinned retention regressions. |
| Images | Have: ClipboardCaptureReader TIFF/PNG worker; named-board tests | — | — | Keep cache containment/generation tests. |
| Rich text | Missing: ClipboardCaptureReader records plain string or image; model has no RTF payload | High | L | Design bounded RTF/HTML storage and migration without losing plain text. |
| Multi-file clipboard | Partial: ClipboardCaptureReader retains only first URL | High | M | Add backward-compatible grouped file payload and copy all URLs. |
| Paste stack/direct paste | Missing: no ordered paste queue or focused-app insertion | Medium | L | Owner decision on workflow and any Accessibility permission. |
| Excluded apps/passwords | Have: ClipboardService.isExcluded and password/transient markers; configurable settings | — | — | Retain named-board privacy regressions; unmarked secrets cannot be detected reliably. |
| Auto-expiry | Partial: pruneExpired runs at startup and paste changes; idle history can outlive retention | Medium | S | Prune on history presentation without another idle timer. |
| Settings import robustness | Have: SettingsTransfer validates all settings values as a property list before mutation | High | S | Validate the complete import as a property list before any mutation. |
| At-rest encryption | Missing: Codable payload is in preferences; Raycast documents encryption | High | L | Owner decision on key storage, recovery and migration. |
| iCloud lifecycle | Have after Step 0: ClipboardSync cancellation, epoch guard and serialized IO | — | — | Real multi-Mac sync remains unverified; keep tests off iCloud. |

## Media and HUD

| Area | State / source evidence | Impact | Effort | Plan |
| --- | --- | --- | --- | --- |
| Every player | Partial: NowPlayingService supports Music and Spotify via AppleScript | High | L | Owner decision: public supported-player adapters versus private MediaRemote dependency. |
| Controls/scrub/art | Have for supported players: NowPlayingService, Design/ImageDownsampler, IslandMusicPanel | — | — | Keep fake script and lifecycle tests. |
| Empty playback | Have: no-source timer stops and stale track/art clears; MediaLifecycleTests | — | — | Keep no-player recovery coverage. |
| Lyrics | Partial: opt-in LRCLIB synced lyrics; no unsynced/offline fallback | Low | M | Add explicit unavailable/error states and bounded cache. |
| Queue | Partial: Music playlist successors; shuffle/Spotify explain unsupported queue | Low | L | Do not invent playback order. |
| Volume/battery | Have: LiveActivityCenter Core Audio, SystemStatsService power notifications | — | — | Physical keys remain unverified; native system overlay still appears. |
| Brightness | Missing: no supported brightness adapter | Medium | L | Owner decision on private API or permission-bearing event interception. |
| Calendar/next event | Have: CalendarService, IslandTodayView, ShelfHomePage; StudyEnhanced/EventKit | — | — | Retain actor queries and browsed-range separation. |
| Join meeting | Missing: EventKitReader does not map event URLs to a join action | Medium | M | Validate HTTPS meeting links and add explicit user-triggered join. |
| Timers/stats | Have after Step 0: TimerService/PomodoroTimer and serialized SystemStatsService | — | — | Keep injected-clock, sequence and network-rate tests. |
| Notifications | Partial: LiveActivityCenter handles app/system events, no system notification-center mirror | Low | L | Avoid unsupported notification scraping. |
| Agent pill | Have: AgentMonitor, AgentVisibility, AgentMenuBarItem, IslandCompactPill | — | — | Private source formats remain a compatibility risk; status placement is OS controlled. |

## Feel, settings, onboarding and polish

| Area | State / source evidence | Impact | Effort | Plan |
| --- | --- | --- | --- | --- |
| Open/close/hover/haptics | Have: Windows/NotchPanel, IslandState, NotchPanel+Pointer; settings-controlled feedback | — | — | 60/120fps not measured; do not infer it from spring parameters. |
| Multi-monitor/no-notch | Have in code: NotchDetector, DisplayLayout, AppDelegate.syncDisplays | — | — | Exercise hotplug and no-notch hardware in validation matrix. |
| Fullscreen/Spaces | Partial: canJoinAllSpaces/fullScreenAuxiliary collection behavior | High | M | Run manual multi-display fullscreen/Space switching checks. |
| Stage Manager | Partial: no dedicated regression or observed validation | Medium | M | Owner-run scenario checklist; do not alter window policy without evidence. |
| Settings window/toggles | Partial: native split view; About no longer exposes inactive update/install-counter switches; some other store-only controls remain | High | S | Remove misleading automatic-update/install-counter controls and state actual local behavior. |
| Shortcuts/login | Have: ShortcutCenter Carbon registration; LaunchAtLoginService SMAppService | — | — | Physical delivery and denied login registration need owner-run validation. |
| Import/export | Have: SettingsTransfer limits keys to settings.* | Medium | S | Harden validation; appearance outside that prefix is deliberately not transferred. |
| First run | Partial: AppDelegate.showIntroIfNeeded opens island; Permissions pane explains access | High | M | Owner decision on guided introduction and permission timing. |
| Denied permissions | Partial: calendar accessDenied UI; media AppleScript failure lacks a specific denial explanation | High | M | Inject authorization state and provide Settings recovery action. |
| VoiceOver | Partial: shared transport has explicit labels and adjustable progress; remaining icon/drag surfaces need review | High | S | Label shared transport controls and expose progress as adjustable. |
| Keyboard navigation | Partial: native settings controls; gesture-only progress/drag interactions | High | M | Add focusable alternatives; verify tab/escape/return without pointer. |
| Reduce Motion | Partial: shared press controls and decorative waveforms respect system preference; window/page transitions still need audit | High | S | Gate decorative timelines and shared press animations with system preference. |
| Light/dark | Partial: intentional black notch shell; Settings mostly follows system; many fixed white colors | Medium | L | Owner decision on light surface design; preserve black seam. |
| Localization | Missing: no string catalog; inline English and formatted strings | Medium | L | Extract user-facing strings and plural rules before adding translations. |

## Performance, reliability and delivery

| Area | State / source evidence | Impact | Effort | Plan |
| --- | --- | --- | --- | --- |
| Idle CPU/RAM | Partial: scripts/idle-sample.c and docs/measurements have actual older release data | High | M | Repeat controlled baseline/final on isolated fixture; full-app numbers require a safe fixture first. |
| Idle polling | Partial: no-player media stops; clipboard 1s, display 5s, pointer fallback 30s, stats 60s remain | High | M | Replace polling only where public change notifications preserve recovery behavior. |
| Energy Impact | Missing measurement: prior root/Activity Monitor limitations in release-validation.md | Medium | M | Owner-run Instruments/Activity Monitor measurement; do not substitute CPU as energy. |
| Startup | Partial: recorded warm ~283–310ms; cold/first-use run-loop stalls remain | High | L | Profile clean fixture launches and attribute framework versus app cost. |
| Crash/hang-free | Partial: XCTest and main-loop tracing, no long soak or fleet crash evidence | High | L | Temp-fixture soak, fault injection and owner-run live scenarios. |
| Sleep/wake | Partial: timers use deadlines, stats monotonic clock; no complete wake orchestration test | High | M | Inject lifecycle notifications and refresh without duplicate timers. |
| Display changes | Partial: DisplayLayout guards rebuilds, fallback timer; real unplug/replug unverified | High | M | Add geometry fixtures and manual hotplug matrix. |
| Signed/notarized | Partial: scripts/bundle.sh ad-hoc signs; no Developer ID/notarization | High | L | Owner supplies team/distribution choice; implement release-only signing pipeline. |
| Sparkle | Missing: Package.swift has no dependency/appcast | High | L | Owner selects signed update host, keys and channels before integration. |
| Installer | Partial: scripts/install.sh validates identity then copies app; no DMG package | Medium | M | Build a drag-install DMG after signing strategy is chosen. |
| Uninstaller | Missing: no cleanup tool | Medium | M | Owner decision on retained data; offer app-only removal as default. |
| Release notes | Have: docs/CHANGELOG.md records user-facing changes and shipping limits | Medium | S | Add plain-English change notes with honest signing/update limitations. |

## Measurements and validation boundary

The historical 2026-11-10 before/after/warm observations were CPU **0.02516 / 0.02234 / 0.03072%**, footprint **30.591 / 34.659 / 33.452 MiB**, with Spotify open. They are not measurements of today's fixes. See [release validation](release-validation.md) for raw-file references and wakeups. No overall improvement was established.

This pass does not launch the installed app, read personal state, use the real clipboard or iCloud, or install anything. Tests use named pasteboards and temp folders. A fixture-only performance sample must be labelled as such; it cannot establish whole-app idle CPU/RAM, startup, energy, crash freedom or 60/120fps. These remain release acceptance gates until measured safely.

Step 0: `swift build` passed; `swift test`: **151 tests, 0 failures**. Commits: b677c41 sync, d9aa8d5 stats, e86fb5d timer/lyrics, 93bd1b3 named-board tests, 8398cc7 docs, all pushed to origin main.

## Needs owner decision

- Distribution team/Developer ID, notarization credentials, signed update keys and appcast hosting.
- Renaming original files, changing missing-file/expiry behavior, uninstalling saved data and encryption migration.
- Group-selection shelf UI, first-run flow, light-mode redesign and guided permission prompts.
- Universal media/private APIs, brightness interception, direct paste/Accessibility and system notification mirroring.
- Manual real-input checks: Finder drag, Caps/shortcuts, VoiceOver, fullscreen/Spaces/Stage Manager, sleep/wake and hotplug. No synthetic real pointer/keyboard input per AGENTS.md.

## Ranked top 20

Ranked by impact per effort, with data-loss prevention first. Decision-gated work is skipped, not implicitly approved. Status updates are appended after each five completed items.

| Rank | Gap | Impact | Effort | Disposition |
| --- | --- | --- | --- | --- |
| 1 | Protected-copy deletion containment | High | S | Implemented; see batch record |
| 2 | Reject invalid settings imports atomically | High | S | Implemented; see batch record |
| 3 | Remove misleading update/privacy controls | High | S | Implemented; see batch record |
| 4 | Shared transport accessibility | High | S | Implemented; see batch record |
| 5 | Reduce Motion for shared controls/waveforms | High | S | Implemented; see batch record |
| 6 | User-facing release notes | Medium | S | Implemented; see batch record |
| 7 | Duplicate URLs in a single drop | Medium | S | Implemented; see batch record |
| 8 | Safe full-app benchmark fixture | High | M | Implemented in isolated-app-review PR; controlled offscreen shell, not normal-use measurement |
| 9 | Quick Look | High | M | Implemented in native-file-preview PR, based on isolated-review PR |
| 10 | Denied-media-permission recovery | High | M | Implemented in media-permission-recovery PR; typed failures and explicit retry/settings action |
| 11 | Multi-file clipboard preservation | High | M | Model migration/PR |
| 12 | Keyboard navigation across island | High | M | Native focus and owner validation |
| 13 | Sleep/wake lifecycle regressions | High | M | Fake lifecycle + owner validation |
| 14 | Fullscreen/Spaces/display validation | High | M | Owner-run physical checks |
| 15 | Idle expiry on presentation | Medium | S | Decision: data-removal semantics |
| 16 | Meeting URL join | Medium | M | Implemented 2026-11-17: explicit Join in Schedule rows, Clips menus and note link chips; no auto-open |
| 17 | Group drag-out and richer shelf selection | High | M | Owner decision on UI |
| 18 | Signed/notarized release and Sparkle | High | L | Owner distribution decision |
| 19 | Rich text and encrypted history | High | L | Owner storage/migration decision |
| 20 | Startup/first-use stalls and 60/120fps validation | High | L | Instruments and isolated launch fixture |

## Batch record — first seven focused improvements

Items 1–5: contained tray-copy cleanup; atomic validation of settings imports; accurate About update/privacy information; labelled shared transport and adjustable playback position; reduced motion in shared press effects and decorative waveforms. Items 6–7: user-facing release notes and duplicate-URL drop handling. `GapSafetyTests` covers forged paths, symlink directories, null-containing imports without partial mutation, valid imports and duplicate private copies. `MediaControlsRenderTests` renders shared media controls offscreen in light/dark with a fake absent player. These tests do not validate VoiceOver speech or the system Reduce Motion setting itself (that SwiftUI environment value is read-only).

Final checks: `swift build` passed; debug and release suites each ran **156 tests, 1 skipped, 0 failures**. The skipped test is the opt-in idle fixture, exercised separately with an explicit output path. Whole-app performance, animation FPS and physical integration acceptance are still open. Implementation alone does not satisfy those gates.

The optional `IdleFixtureTests.testIsolatedServicesIdle` measures only an XCTest process holding stopped clipboard/media/stats/countdown services with fake readers. It excludes AppDelegate, real windows, active monitors, agent polling and normal background work. Therefore its counters cannot establish full-app performance. To reproduce: compile `scripts/idle-sample.c` to a system-temp executable, set `DROPPY_IDLE_FIXTURE_TOOL` to that executable and `DROPPY_IDLE_FIXTURE_OUTPUT` to a system-temp CSV, then `swift test --filter IdleFixtureTests`. The fixture settles for 2 seconds and samples for 60 seconds. Never compare its numbers with historical installed-app CSVs.

Remaining work is ranked 8–20 above. Rank 8 is only partially addressed by the service fixture: a full-app dependency-injected fixture is still needed. No claim is made that all app source has received a line-by-line correctness review or that the full polish/reliability bar is achieved.

Service-only measurements (60s, 12 samples each, debug XCTest; no compilation during either window):

| Metric | Before focused batch | After focused batch |
| --- | ---: | ---: |
| CPU % | 0.00388 | 0.00365 |
| Physical footprint MiB | 6.44200 | 6.45142 |
| Interrupt wakeups/s | 9.42541 | 9.44197 |

Raw CSVs and weighted JSON: `docs/measurements/service-idle-{before,after}-20261111.csv`, `service-idle-summary-20261111.json`. These show only a small fake-service configuration, with normal sampling noise; edited SwiftUI views and AppDelegate are not exercised. **Whole-app before/after CPU, RAM, energy, startup and frame-rate acceptance remain unmeasured for this batch.** Neither improvement nor non-regression of the whole app is established.

Release bundle: `/Users/ops/droppy/build/Droppy Local.app`; `scripts/bundle.sh` and `codesign --verify --deep --strict` passed. Not installed or launched.

Implementation commits: `12c0e69` tray/import safety and duplicate drops; `6d0eda8` About capabilities/privacy; `47970f4` shared media accessibility/motion; `b4adf0c` opt-in service benchmark. Release notes and audit updates are in the following documentation commit.

## Continuation: isolated app-shell fixture

`AppRuntime`, explicit `UserDefaults.droppy`/AppStorage routing, named clipboard/drag boards and temporary home/support/log paths now permit a real AppDelegate/SwiftUI process to run without personal data. The review root must be a fresh direct UUID child of system temp; symlink/nested/seeded roots fail closed. Media/calendar/agent homes are empty fixtures; global input, hotkeys, login registration and live HUD feeds are disabled. Panels are offscreen; the installed app is left alone. See [isolated review](isolated-review.md). This cross-cutting change is proposed through a PR rather than pushed onto main.

Checks: `swift build`; debug/release **158 tests, 1 skipped, 0 failures**; release bundle/signature build passed. Actual debug smoke and release 60s run completed. Release baseline: CPU **0.00150%**, physical footprint **19.725 MiB**, interrupt wakeups **1.382/s**, AppDelegate setup **89.2 ms**. Raw data: `docs/measurements/app-shell-baseline-20261111.csv` and JSON. This is the baseline for subsequent feature changes with the same fixture, not a comparison with the older installed-app or stopped-service numbers. Offscreen compositing, absent providers, cold-start attribution, energy and visible frame-rate limits remain.

## Continuation: native file preview and sharing

`Windows/FilePreviewWindow.swift` embeds the public [QLPreviewView](https://developer.apple.com/documentation/quicklookui/) in a separate native window, built only on explicit preview, with autostart disabled and content released on close. Tray context menus and file/image clip menus offer Quick Look and native sharing; focused tray drag views handle Space and accessibility press without changing drag delivery logic. Missing/unreadable/non-file URLs show a plain-English error. Existing files and folders are validated without writes.

`FilePreviewTests` covers temp file/folder validation, missing/remote rejection, unchanged file bytes, and keyboard/accessibility focusability without opening a window or starting a drag. Debug/release: **160 tests, 1 skipped, 0 failures**; release bundle passes. Live preview presentation, VoiceOver speech and cross-app drag remain owner-run checks.

Same 60s offscreen release fixture: CPU **0.00150 → 0.00177%**, physical footprint **19.725 → 19.579 MiB**, interrupt wakeups **1.382 → 1.399/s**. The tiny CPU change is within the limits of these short observational windows; no improvement is attributed to preview support. Raw preview CSV/JSON are under docs/measurements. Preview was closed, so these do not measure active Quick Look cost or external preview helpers.

## Continuation: media permission recovery

`Services/MediaScriptRunner.swift` wraps scripts with a numeric error envelope. Automation errors -1743/-1744 are distinguished from player unavailability without parsing localized stderr. `NowPlayingService` has an injectable typed result executor; `MediaRecoveryRow` provides a clear explanation, Automation Settings and explicit retry. No additional permission is requested by the UI. Metadata/control scripts retain their original statements and execute off-main.

`MediaPermissionTests` covers denial → success recovery, fake error UI rendering, marker-like track names, process failures, and real osascript execution of pure local success/error expressions that never target a player. Debug/release **164 tests, 1 skipped, 0 failures**; release bundle passes. Actual OS permission denial/re-enabling remains unexercised. Same 60s offscreen fixture: CPU **0.00231%**, physical footprint **20.020 MiB**, interrupt wakeups **1.382/s**. Raw media CSV/JSON are under docs/measurements; compare with the app-shell baseline only. Empty media in this fixture does not measure live AppleScript/provider costs.

## Continuation: meeting links (rank 16)

`Services/MeetingLinks.swift` recognises Zoom, Google Meet, Teams and Webex links (including subdomains, case-insensitive, http(s) only) and finds one inside pasted invite text with trailing punctuation trimmed. Detection is pure; `NSWorkspace.open` is called only from a button or menu item the person clicked — nothing auto-opens. Schedule rows with a recognised `CalendarEntry.link` get a small Join pill, Clips get "Join <provider> meeting" in the clip menu for text containing a meeting link, and note link chips say "Join <provider> meeting". `MeetingLinksTests` covers providers, subdomains, lookalike hosts, non-web schemes and invite-text extraction. Debug/release **279 tests, 1 skipped, 0 failures**. Snapshot `calendar-day.png` seeds a Teams link so the Join pill is visible. Actual browser/app hand-off is an owner-run check.
