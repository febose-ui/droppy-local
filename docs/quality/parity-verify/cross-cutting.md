# Cross-cutting verification — 2026-11-21

Scope: read-only audit of the parity worktree. No build, test, bundle, launch, pointer or keyboard action was taken; only `grep`/`read` and small `python3` source inspections. All paths are relative to `Sources/DroppyApp/` unless stated.

Method for Check 1: every user-facing control in `Views/Settings/**`, the `Windows/SettingsWindow.swift` sidebar and the `SettingsRoute` / `SettingsKey` registries was enumerated. Each control's stored key was resolved (literal, `SettingsKey.*`, or a service-owned constant such as `LiveActivityKeys.full`, `AgentVisibility.key`, `DropletKeys.*`, `ShelfTrayStore.retentionKey`). The key literal **and** its identifier were then searched across all of `Sources/DroppyApp`, with Settings UI hits separated from consumer hits. Actions/navigation targets were checked against their implementation. "WIRED" means a real consumer exists outside the settings UI; "COMING-LATER-LABELLED" means the control is disabled/annotated or is an explanatory row; "DEAD" means it stores a value nothing uses to drive behaviour and carries no honest label.

---

## Check 1 — Dead-switch sweep (all Settings)

### General, Appearance, Permissions

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| Launch at login | `store.launchAtLogin` (`launchAtLogin`) | `AppDelegate.swift:50`; `Models/DroppyStore.swift:52-55` | WIRED |
| Menu bar icon | `settings.general.menuBarIcon` | `AppDelegate.swift:192-194` | WIRED |
| Dock icon | `settings.general.dockIcon` | `AppDelegate.swift:197-200` | WIRED |
| Appearance (link) | route `.appearance` | `SettingsRootView.swift:137` → `AppearancePane` | WIRED |
| Permissions (link) | route `.permissions` | `SettingsRootView.swift:138` → `PermissionsPane` | WIRED |
| Right-click Notch (Open settings / Hide) | `settings.general.rightClickNotch` | `Windows/NotchPanel.swift:428` | WIRED |
| Right-click to reveal | `settings.general.rightClickReveal` | `Windows/NotchPanel.swift:425` | WIRED |
| Hold to reveal | `settings.general.holdReveal` | `Windows/NotchPanel.swift:417-418`, `:440-449` | WIRED |
| Haptic feedback | `settings.general.haptics` | `Windows/NotchPanel.swift:237` | WIRED |
| Hide in Mission Control | `settings.general.hideInMissionControl` | `Windows/NotchPanel.swift:351` | WIRED |
| Hide from screenshots | `settings.general.hideFromScreenshots` | `Windows/NotchPanel.swift:349` | WIRED |
| Hide in apps (app list) | `settings.general.hideInApps` | `Windows/NotchPanel.swift:360` | WIRED |
| Auto-remove | `settings.general.autoRemove` | `Views/Basket/BasketWindow.swift:480`; `Views/Shelf/TrayFileTile.swift:35` | WIRED |
| Protect originals | `settings.general.protectOriginals` | `Views/Shelf/ShelfTrayStore.swift:163` | WIRED |
| Show Quick Actions | `settings.general.quickActions` | `Views/Basket/QuickActionsBar.swift:14` | WIRED |
| Quick Action tiles editor | `settings.general.quickTiles` | `Services/FileActions.swift:44`; read by `QuickActionsBar` | WIRED |
| Copy text from images (auto OCR) | `settings.general.autoOCR` | `Services/FileActions.swift:106` | WIRED |
| Smart Export | `settings.general.smartExport` | `Services/FileActions.swift:169` | WIRED |
| Export folder (shown when Smart Export on) | `settings.general.smartExportFolder` | `Services/FileActions.swift:170` | WIRED |
| Tracked folders | `settings.general.trackedFolders` | `Services/TrackedFolders.swift:33`; `Services/AppRuntime.swift:72` | WIRED |
| Tracked folder list (shown when on) | `settings.general.trackedFolderList` | `Services/TrackedFolders.swift:34` | WIRED |
| Accent colour swatches | `store.accentHex` | `Models/DroppyStore.swift:13-14,159,181` | WIRED |
| Island surface | `store.finish` | `Models/DroppyStore.swift` (`IslandBackground(finish:)` used across views, e.g. `Design/SnapshotRenderer.swift:339`) | WIRED |
| Menu icon | `store.menuIcon` | `AppDelegate.swift:406`; `Models/DroppyStore.swift:37-38,165` | WIRED |
| Calendars → Open | system-settings URL action | `PermissionsPane.open()` → `x-apple.systempreferences:` | WIRED |
| Automation → Open | system-settings URL action | `PermissionsPane.open()` | WIRED |

### Shelf and Basket

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| Shelf size | `settings.shelf.size` | `Views/Shelf/ShelfPanel.swift:38`; `Windows/NotchPanelReview.swift:24` | WIRED |
| Auto-expand | `store.hoverToExpand` (`hoverToExpand`) | `Windows/NotchPanel+Pointer.swift:136` | WIRED |
| Auto-collapse | `settings.shelf.autoCollapse` | `Windows/NotchPanel.swift:324`; `NotchPanel+Pointer.swift:103` | WIRED |
| Collapse delay | `settings.shelf.collapseDelay` | `Windows/NotchPanel+Pointer.swift:164` | WIRED |
| Animation speed | `settings.shelf.animationSpeed` | via `SettingsKey.islandSpringResponse` → `Windows/NotchPanel.swift:243,290,473`; `Views/Shelf/ShelfPanel.swift:121,145,150` | WIRED |
| Show page dots | `settings.shelf.navigation` | `Views/Shelf/ShelfPanel.swift:37` | WIRED |
| File retention | `settings.shelf.retention` | `Views/Shelf/ShelfTrayStore.swift:81,142,497-498` | WIRED |
| Sync floating tray | `settings.shelf.traySync` | `Views/Shelf/ShelfTrayStore.swift:469` | WIRED |
| Tracked files go to tray | `settings.general.trackedFoldersToTray` | `Services/TrackedFolders.swift:112` | WIRED |
| Shelf shortcuts → Set up | sheet `.shelf` | `ShortcutsSheet` (`Services/ShortcutCenter.swift:227`) | WIRED |
| Shelf toolbar toggle | `settings.shelf.enabled` | `Views/NotchHUDView.swift:89` | WIRED |
| Instant appear | `settings.basket.instant` | `Views/Basket/BasketWindow.swift:314` | WIRED |
| Shake sensitivity | `settings.basket.shake` | `Views/Basket/BasketWindow.swift:313` | WIRED |
| Auto-hide | `settings.basket.autoHide` | `Views/Basket/BasketWindow.swift:153` | WIRED |
| Multi-Basket | `settings.basket.multi` | `Views/Basket/BasketWindow.swift:358` | WIRED |
| Basket shortcuts → Set up | sheet `.basket` | `ShortcutsSheet` | WIRED |
| Multi-Basket shortcuts → Set up | sheet `.multiBasket` | `ShortcutsSheet` | WIRED |
| Basket toolbar toggle | `settings.basket.enabled` | `Views/Basket/BasketWindow.swift:241,288,293` | WIRED |

### Clipboard

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| Locations: Menu bar | `settings.clipboard.locationMenuBar` | `AppDelegate.swift:493` | WIRED |
| Locations: Shelf right-click menu | `settings.clipboard.locationShelf` | `Views/Shelf/ShelfPanel.swift:203` | WIRED |
| Clipboard layout | `settings.clipboard.layout` | `Views/IslandClipboardView.swift:18` | WIRED |
| Show: Type filters | `settings.clipboard.showFilters` | `Views/IslandClipboardView.swift:19` | WIRED |
| Show: Titles | `settings.clipboard.showTitles` | `Views/IslandClipboardView.swift:20` | WIRED |
| Show: Source app icon | `settings.clipboard.showSource` | `Views/IslandClipboardView.swift:21` | WIRED |
| Animation speed | `settings.clipboard.animationSpeed` | `Views/IslandClipboardView.swift:59` | WIRED |
| Keyboard shortcuts → Set up | sheet `.clipboard` / `ShortcutCenter.summary(for:)` | `Services/ShortcutCenter.swift:220-224` | WIRED |
| Tags | `settings.clipboard.tags` | `Views/IslandClipboardView.swift:22` | WIRED |
| Star when copied again | `settings.clipboard.copyFavorite` | `Services/ClipboardService.swift:573` | WIRED |
| Focus search when opened | `settings.clipboard.autoFocus` | `Views/IslandClipboardView.swift:23` | WIRED |
| History limit | `settings.clipboard.historyLimit` | `Services/ClipboardService.swift:347-359` | WIRED |
| No entry limit | `settings.clipboard.noEntryLimit` | `Services/ClipboardService.swift:348` | WIRED |
| Keep entries for | `settings.clipboard.keepFor` | `Services/ClipboardService.swift:304` | WIRED |
| Size cap | `settings.clipboard.sizeCapMB` | `Services/ClipboardService.swift:132,368,378` | WIRED |
| Pinned entries sort | `settings.clipboard.pinnedOrder` | `Services/ClipboardService.swift:228` | WIRED |
| Skip duplicates | `settings.clipboard.rejectDuplicates` | `Services/ClipboardService.swift:570` | WIRED |
| Sync clipboard history | `settings.clipboard.icloudSync` | `Services/ClipboardSync.swift:14`; `Services/AppRuntime.swift:71` | WIRED |
| Import from another app | `ClipboardService.parseImport` / `importTexts` | `Services/ClipboardService.swift:713,740` | WIRED |
| Clear all except pinned | `clipboard.clearAll()` | `Views/IslandClipboardView.swift:78`; `Services/ClipboardService.swift` | WIRED |
| Maccy importer | `ClipImporters.parseMaccy` → `importClips` | `Services/Clipboard/ClipImporters.swift:6`; `ClipboardService.swift:750` | WIRED |
| Raycast importer | `ClipImporters.raycastDatabaseTexts` / `parseRaycastExport` | `Services/Clipboard/ClipImporters.swift` | WIRED |
| Encrypt history | `settings.clipboard.encryptHistory` | `Services/Clipboard/ClipboardEncryption.swift:21`; `ClipboardService.swift:638` | WIRED |
| Skip passwords | `settings.clipboard.skipPasswords` | `Services/ClipboardService.swift:534` | WIRED |
| Clear history on quit | `settings.clipboard.clearOnQuit` | `AppDelegate.swift:290-291,308` | WIRED |
| Excluded apps | `settings.clipboard.excludedApps` | `Services/ClipboardService.swift:522` | WIRED |
| Clipboard toolbar toggle | `clipboard.isPaused` | `Services/ClipboardService.swift`; `Views/IslandClipboardView.swift:39,71` | WIRED |

### Lock screen (whole page disabled + annotated)

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| Lock screen notice | `ComingLater.lockScreen` | `SettingsComponents.swift:131`, text names private SkyLight | COMING-LATER-LABELLED |
| Lock screen toolbar toggle | `settings.lock.enabled` | `.disabled(true)` + help/hint with notice text (`SettingsRootView.swift:174-186`) | COMING-LATER-LABELLED |
| High Alert | `settings.lock.highAlert` | none; group is `.disabled(true)` (`:58-59`) and page carries notice | COMING-LATER-LABELLED |
| Fullscreen animated artwork | `settings.lock.artwork` | none; same disabled group + notice | COMING-LATER-LABELLED |
| Now Playing (link) | no route/action | `SLinkRow` renders nothing when both are nil (`SettingsComponents.swift:632`) — not drawn | COMING-LATER-LABELLED |
| Volume slider | `settings.lock.volume` | none; disabled group + notice | COMING-LATER-LABELLED |
| Brightness slider | `settings.lock.brightness` | none; disabled group + notice | COMING-LATER-LABELLED |
| Keep visible during screensaver | `settings.lock.screensaver` | none; disabled group + notice | COMING-LATER-LABELLED |
| Keep screen awake | `settings.lock.awake` | none; disabled group + notice | COMING-LATER-LABELLED |
| Darker timer background | `settings.lock.darkTimer` | none; disabled group + notice | COMING-LATER-LABELLED |
| Darker high alert background | `settings.lock.darkAlert` | none; disabled group + notice | COMING-LATER-LABELLED |
| Status widgets row | `settings.lock.statusRow` | none; disabled group + notice | COMING-LATER-LABELLED |

### Shortcuts

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| Shelf shortcuts (link) | sheet `.shelf` | `ShortcutsSheet` | WIRED |
| Basket shortcuts (link) | sheet `.basket` | `ShortcutsSheet` | WIRED |
| Clipboard shortcuts (link) | sheet `.clipboard` | `ShortcutsSheet` | WIRED |
| Enable Pulse | `settings.launcher.enabled` | `Services/Launcher/LauncherCenter.swift:61,68-72` | WIRED |
| Open Pulse | `settings.launcher.hotkey` | `LauncherCenter.swift:62-64,75-79,92-100`; `ShortcutField` | WIRED |
| Shortcut unavailable (notice) | `launcher.registrationFailure` | `LauncherCenter.swift:100,105-107` | WIRED |
| Toolbar filter All / Assigned / Unassigned | `settings.shortcuts.filter` | **only its own menu label** (`SettingsRootView.swift:15,188-193`); no list or action reads it, and `ShortcutsSheet` has no filter | **DEAD** |

### Live Activities, agents, privacy, display

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| Volume | `settings.live.volume` | `LiveActivityCenter.swift:500` (`post("volume")` → `LiveActivitySettings.enabled`) | WIRED |
| Brightness | `settings.live.brightness` | `LiveActivityCenter.swift:111` | WIRED |
| Battery status | `settings.live.battery` | `Services/SystemStatsService.swift:354` | WIRED |
| Caps Lock | `settings.live.capsLock` | `LiveActivityCenter.swift:396,418` | WIRED |
| Recording status | `settings.live.recording` | `LiveActivityCenter.swift:528` | WIRED |
| AirPods & headphones | `settings.live.airpods` | `LiveActivityCenter.swift:478` | WIRED |
| No internet | `settings.live.offline` | `LiveActivityCenter.swift:348` | WIRED |
| VPN | `settings.live.vpn` | `LiveActivityCenter.swift:351` | WIRED |
| Wi-Fi | `settings.live.wifi` | `LiveActivityCenter.swift:353` | WIRED |
| External drives | `settings.live.drives` | `LiveActivityCenter.swift:434` | WIRED |
| Drive card duration | `settings.live.driveDuration` | `LiveActivityCenter.swift:433` | WIRED |
| Downloaded file | `settings.live.downloads` | `LiveActivityCenter.swift:210-219` | WIRED |
| Bluetooth battery | `settings.live.bluetoothBattery` | `LiveActivityCenter.swift:228-251` | WIRED |
| Screen recording | `settings.live.screenRecording` | `LiveActivityCenter.swift:257-279` | WIRED |
| Wi-Fi network name | `settings.live.wifiName` | `LiveActivityCenter.swift:283-326`; `WifiReader.shared:286,303` | WIRED |
| Keyboard brightness (info row, no switch) | `KeyboardBrightnessReader.unsupportedText` | `Services/Live/KeyboardBrightness.swift:6-10` returns `nil`; row text says Coming later | COMING-LATER-LABELLED |
| Show agent menu bar item | `settings.agents.menuBarItem` | `Services/AgentMenuBarItem.swift:9` | WIRED |
| Show task in menu bar title | `settings.agents.taskInMenuBar` | `Services/AgentMenuBarItem.swift:28,60` | WIRED |
| Source: Claude Code | `settings.agents.show.claude` | `Services/AgentVisibility.swift:6` | WIRED |
| Source: Codex | `settings.agents.show.codex` | `Services/AgentVisibility.swift:7` | WIRED |
| Source: T3 | `settings.agents.show.t3` | `Services/AgentVisibility.swift:8` | WIRED |
| Source: Grok Bot | `settings.agents.show.grok` | `Services/AgentVisibility.swift:9` | WIRED |
| Source: Gemini CLI | `settings.agents.show.gemini` | `Services/AgentVisibility.swift:10` | WIRED |
| Source: Cursor Agent | `settings.agents.show.cursor` | `Services/AgentVisibility.swift:11` | WIRED |
| Source: Copilot CLI | `settings.agents.show.copilot` | `Services/AgentVisibility.swift:12` | WIRED |
| Source: OpenCode | `settings.agents.show.opencode` | `Services/AgentVisibility.swift:13` | WIRED |
| Source: Antigravity | `settings.agents.show.antigravity` | `Services/AgentVisibility.swift:14` | WIRED |
| Checkpoint before approved commands | `settings.agents.checkpoints` | `AppDelegate.swift:91` | WIRED |
| Agent hook Connect/Repair/Disconnect (Claude, Codex) | `AgentHookCenter` actions | `Services/Agents/AgentHookCenter.swift`, `AgentHookInstaller.swift` | WIRED |
| Hidden folders add/remove | `privacy.hiddenFolders.v1` | `Services/Agents/SessionLapReader.swift:319`; `LapPrivacy.setHiddenFolders` | WIRED |
| Delete old lap data | file/key removal action | `SettingsLiveActivitiesPane.swift:176-194` (explicit named files) | WIRED |
| Show on external displays | `settings.live.external` | `Windows/NotchPanel.swift:394` | WIRED |
| Show the island on | `settings.island.display` | `Windows/IslandDisplays.swift:7` | WIRED |
| Hide physical notch | `settings.live.hideNotch` | `Windows/NotchCover.swift:10` | WIRED |
| Show alerts on | `settings.live.hudDisplay` | `LiveActivityCenter.swift:186` | WIRED |
| In fullscreen | `settings.live.fullscreen` | `LiveActivityCenter.swift:197` | WIRED |

### About, Local Account, Converter, Integrations

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| App updates value "Manual" | static text | no action by design (documented as manual install) | WIRED (informational) |
| Tracking / Clipboard sync / Lyrics values | static text | accurate descriptions of shipping behaviour | WIRED (informational) |
| Transfer settings Export… | `SettingsTransfer.export` | `SettingsAboutPane.swift:85-96,126-131` | WIRED |
| Transfer settings Import… | `SettingsTransfer.importSettings` | `SettingsAboutPane.swift:98-108,133-142` | WIRED |
| Reset panel size | removes `settings.shelf.size` | `SettingsAboutPane.swift:53-56` | WIRED |
| Hard reset | `SettingsTransfer.reset()` | `SettingsAboutPane.swift:57,144-146` | WIRED |
| Introduction Replay | `onReplayIntro` callback | `SettingsWindowController(store:onReplayIntro:)` | WIRED |
| Local account Name / Save | `localAccount.v1` | `Services/LocalAccount.swift:7`; `LocalAccount.save` | WIRED |
| Local account Delete | `LocalAccount.delete()` | `Services/LocalAccount.swift` | WIRED |
| Sync clipboard history (account pane) | `settings.clipboard.icloudSync` | `Services/ClipboardSync.swift:14` | WIRED |
| Clipboard sync settings → Open | route `.clipboard` | `SettingsModel.go(.clipboard)` | WIRED |
| Images become | `settings.converter.format` | `Services/FileActions.swift:167` | WIRED |
| Quality (when JPEG/HEIC) | `settings.converter.quality` | `Services/FileActions.swift:168` | WIRED |
| Drop files here / Choose files… | `FileConverter.convert` | `Services/FileActions.swift:84-87,133` | WIRED |
| Enable local MCP server | `settings.integrations.mcpEnabled` | `Services/Integrations/MCPServer.swift:5,11`; `IntegrationSettings.swift:8` | WIRED |
| Address / Session token (when running) | `MCPServer.port/token` | `Services/Integrations/MCPServer.swift` | WIRED |
| URL scheme row | info + `droppy-local://` handler | `AppDelegate.swift:460` (URL handling) | WIRED (informational) |
| Finder Service row | info + `IntegrationServiceConfiguration` | `Services/Integrations/ServiceProvider.swift` | WIRED (informational) |
| Per-app volume sliders (Audio Control note) | `ComingLater.audioControl.detail` | `ComingLater.swift:21`; `DropletDetail.audioControl.summary` | COMING-LATER-LABELLED |
| System output "Use" buttons | `AudioOutput.setDefault` | `Services/AudioOutput.swift`; also `Views/CommandCenter/CommandCenterTiles.swift:217` | WIRED |

### Droplet panes and store

| Control | Key/route | Consumer (file:line) | Verdict |
| --- | --- | --- | --- |
| 15 droplet toggles + Open (Timer, Weather, Calculator, Window Snap, Voice Transcribe, Ring, Emoji, Translate, Camera, Breather, Batteries, Teleprompter, Text Capture, Obsidian, Cleaner) | `DropletKeys.*` + service keys | `Services/Droplets/DropletRegistry.swift:10-19,165-167`; each service's `enabledKey` (e.g. `CleanerDroplet.swift:76`, `ObsidianDroplet.swift:81`) | WIRED |
| Translate droplet availability note (macOS 14) | `TranslateDroplet.availabilityLabel` | `Services/Droplets/TranslateDroplet.swift:44-45,64-73`; `DropletRegistry.swift:135-139` | COMING-LATER-LABELLED |
| Droplet Store filter / sort / search | local `@State` + `model.storeSort/storeQuery` | `SettingsRootView.swift:51-57,142-164` | WIRED |
| Store rows → Open page/pane (Calendar, Agents, Music, Spotify, Notes, Converter, OCR, Weather, Camera, Meetings, etc.) | `.page` / `.pane` availability | `DropletStorePane.swift:47-53,265-280` → `model.openIsland` / `model.go` | WIRED |
| Store rows → Install/Remove (Lyrics, Markets) | `.toggle` availability | `DropletStorePane.swift:54,271-274`; `Services/LyricsService.swift:16`, `MarketService.swift:73` | WIRED |
| Store rows → Details (AI Stats, Markets, Audio Control, Thaw, DockDoor, LocalSend) | `.detail` availability | `DropletDetail.swift`, `DropletDetailSheet.swift:69-78` | WIRED |
| Store rows "Not in this build" (e.g. Notifications, Sales, Devly, Pixpaw, Stocks & Crypto, OpenRouter, Plane) | `.unavailable` availability | dimmed + disabled + literal label (`DropletStorePane.swift:261,310-313,336`) | COMING-LATER-LABELLED |
| DockDoor / LocalSend detail explanations | honest reason text | `DropletDetail.swift:40-42`; `DropletDetailSheet.swift:275-310,314-331` | COMING-LATER-LABELLED |
| Thaw detail (Droppy icons only) | existing icon keys | `DropletDetailSheet.swift:255-270`; macOS-has-no-public-API note | COMING-LATER-LABELLED |

**Check 1 conclusion:** the sweep found exactly one genuinely dead control — the Shortcuts toolbar filter (`settings.shortcuts.filter`, `SettingsRootView.swift:188-193`). Every other stored key has a real reader, an explicit action, or an honest "Coming later" label. The older `SettingsControlAudit`/`ComingLater` markers are stale in one place: the Wi-Fi network-name switch is now implemented and wired (`LiveActivityCenter.swift:283-326`), while the current audit file still calls it "coming later" at `SettingsControlAudit.swift:51-55`. That is a documentation inconsistency, not a dead switch. Also note the Action Ring "hold shortcut" claimed in the parity plan has no registration: `ActionRingService.show()` (`ActionRingDroplet.swift:78-82`) has no caller, so the radial menu can only be opened from its Settings "Open" button.

---

## Check 2 — Hotkey conflicts

### Registered and documented shortcuts

| Shortcut | Where registered | Purpose |
| --- | --- | --- |
| ⌃⌥⌘D (Control-Option-Command D) | `ShortcutCenter.swift:129`; registered at `:207` via `HotKeyCenter.swift:22` (signature `DRPY`) | Open/close the island (default) |
| ⌃⌥⌘P | `ShortcutCenter.swift:130`; same registration path | Toggle floating player (default) |
| ⌃⌥⌘Space | `ShortcutCenter.swift:131`; same registration path | Open clipboard history (default) |
| ⌥Space (Option-Space), configurable | `LauncherCenter.swift:21,92-100`; `LauncherHotKeyCenter.swift:29` (signature `PULS`, IDs 9000+) | Open Pulse launcher — opt-in, nothing registered until enabled |
| 8 further `ShortcutAction`s (shelfNowPlaying, callBasket, closeBaskets, newBasket, gatherBaskets, pauseClipboard, clearClipboard, newNote) | `ShortcutAction.defaultCombo == nil` (`ShortcutCenter.swift:127-134`); recorded via `ShortcutField` (`ShortcutCenter.swift:271-341`) | User-assigned shortcuts; no default |
| ⌘, (comma) | `AppDelegate.swift:223` main menu | Open Settings |
| ⌘Q / ⌘W / ⌘Z / ⇧⌘Z / ⌘X / ⌘C / ⌘V / ⌘A / ⌘S / ⌘M | `AppDelegate.swift:225-237` main menu | Quit, Close, Undo, Redo, Cut, Copy, Paste, Select All, Toggle Sidebar, Minimize |
| ⌘Z, ⌘N, ⌘F | `Views/IslandNotesView.swift:159,162,168` `.keyboardShortcut` | Notes Undo / new note / search (view-scoped) |
| Enter / Escape (defaultAction / cancelAction) | `ShortcutCenter.swift:256`; `MarkupEditorView.swift:57`; `AgentLaunchSheet.swift:54,120`; `AgentSessionSheet.swift:134`; `IslandNotesView.swift:1054,1130` | Sheet confirm / cancel (local) |
| Notes onKeyPress keys (↑↓, Return, Space, S, ⌘⌫, Esc) | `Views/IslandNotesView.swift` (handlers, not registrations) | Notes list navigation/editing while Notes shows |
| Zoom: ⌘⇧A / ⌘⇧V / ⌘⇧S / ⌘W; Teams: ⌘⇧M / ⌘⇧O / ⌘⇧E / ⌘W; Google Meet: ⌘D / ⌘E / ⌘⇧S / ⌘W | `Services/Meetings/CallControls.swift:18-37` | Sent via System Events to the call app on an explicit click — not globally registered |
| Action Ring "hold shortcut" | No registration found (`ActionRingDroplet.swift:78-82` has no caller) | Documented in parity plan only |
| Window Snap keyboard shortcuts | No registration found (`WindowSnapDroplet.swift` implements edge-drag geometry only) | Documented in parity plan only |
| ⇧⌘D / ⇧⌘P / ⇧⌥D / ⇧⌥Space | Docs only: `AGENTS.md:58`, `CHANGELOG.md:8,23,66,158` | Stale documentation; does not match any registered default |

### Conflicts

1. **⌥Space (Pulse) vs macOS non-breaking space — worst offender.** Option-Space is the standard macOS text-entry sequence for NBSP in *every* text field. A global Carbon hotkey registered for bare ⌥Space intercepts it system-wide while Pulse is on, so users cannot type NBSP in any app. `LauncherCenter.defaultConflictNote` (`LauncherCenter.swift:109-111`) names this combo, but it is only surfaced as `registrationFailure` when macOS *refuses* the key (`ShortcutsPane` shows the "Shortcut unavailable" row); there is no standing explanation while registration succeeds. Worse, the shipped docs say the default is ⇧⌥Space (`CHANGELOG.md:8,23,66`) while the code registers ⌥Space with no Shift (`LauncherCenter.swift:21`) — adding Shift would avoid the NBSP collision. This is the single most consequential finding of Check 2.
2. **Docs vs code shortcut mismatch.** `AGENTS.md:58` and `CHANGELOG.md:158` say island/floating player are ⇧⌘D / ⇧⌘P; `CHANGELOG.md:23,74` says ⇧⌥D; the code registers ⌃⌥⌘D / ⌃⌥⌘P / ⌃⌥⌘Space. No runtime duplicate, but the documentation contradicts the registration and the acceptance notes.
3. **⌘Z double-binding in Notes.** The view-scoped `.keyboardShortcut("z", modifiers: .command)` on the Notes Undo button (`IslandNotesView.swift:159`) overlaps the main-menu Edit → Undo ⌘Z (`AppDelegate.swift:228`) while Notes has focus; depending on responder-chain ordering both handlers can run. ⌘N/⌘F do not collide with the main menu.
4. **Bare F1–F12 are recordable.** `KeyCombo.event` accepts function keys with no modifier (`ShortcutCenter.swift:32,48-51`), so a user can assign F1 (brightness), F2, F3 (Mission Control), F10/F11/F12 (volume) etc. to a Droppy action. Carbon will normally refuse a key the system owns, but the recorder gives no explicit "this is a system key" warning; refusal is shown only after the fact via the "Shortcut unavailable" row.
5. **Meeting control ⌘W / ⌘D / ⌘E.** These are sent to Zoom/Teams/browser apps, not registered by Droppy, so they do not collide with Droppy's own hotkeys. ⌘W "leave call" also closes the meeting window/tab in the target app, and Google Meet's ⌘D/⌘E assume default browser bindings; `CallControls.swift:8-9,167` reports a failure honestly if remapped. Low severity, noted for completeness.
6. **No internal duplicate registrations.** `ShortcutCenter.set()` clears a previously identical combo from another action (`ShortcutCenter.swift:171-179`), all ShortcutActions share one `HotKeyCenter` with unique 1-based IDs and one `DRPY` signature, and Pulse uses a separate `PULS` signature with IDs from 9000 and a signature check in its handler (`LauncherHotKeyCenter.swift:15,20,68`). The two centers cannot cross-fire. ⌃⌥⌘Space and ⌥Space are exact-modifier matches in Carbon, so they coexist without intercepting one another.

**Conflict count:** 6 findings (1 severe: ⌥Space/NBSP; 1 documentation mismatch; 1 local ⌘Z duplicate; 1 F-key reservation risk; 1 low-severity target-app assumption; 1 explicit no-duplicate confirmation).

---

## Check 3 — LATER re-check (public API availability on the macOS 14 floor / macOS 26 host)

`Package.swift:6` sets the deployment target to macOS 14, so anything gated with `#available(macOS 15, *)` is buildable against the current SDK.

- **Keyboard-brightness HUD** — STILL BLOCKED: no public API reads keyboard-backlight brightness; `KeyboardBrightnessReader.level()` returns `nil` and the row is honestly labelled (`Services/Live/KeyboardBrightness.swift:3-10`). The screen-brightness reader uses private DisplayServices via `dlsym` (`LiveActivityCenter.swift:546-562`), which is not a public API either.
- **YouTube Music in browsers** — STILL BLOCKED: no public API reads another app's Now Playing metadata (Apple's MediaRemote is private); browser tabs expose nothing public through `MPNowPlayingInfoCenter`, which is a *publish* API.
- **Spotify true queue without an account** — STILL BLOCKED: the Web API queue endpoint requires OAuth/account; local scripting exposes the current track only. Playlist successors remain the honest fallback.
- **On-device Translation** — DOABLE NOW: Apple's **Translation framework** (`Translation`, `Translators`) is public from macOS 15 and can be used behind `if #available(macOS 15, *)` while keeping the macOS 14 floor. `TranslateDroplet.swift:64-73` already injects `TranslateService.translator` and gates on major version; only the gated framework import/call is missing. The plan's "LATER on macOS 14" rationale is no longer valid.
- **Interactive text-capture marquee** — DOABLE NOW: **ScreenCaptureKit** (macOS 13+) plus **Vision** `VNRecognizeTextRequest` and an AppKit transparent overlay/drag tracker are all public on the macOS 14 floor. Current code captures the whole display instead; a crop-to-marquee UI needs no private API or new availability guard.
- **Full string-catalog extraction beyond core strings** — DOABLE NOW: String Catalogs (`Localizable.xcstrings`) are public tooling; this is authoring work, not an API block.
- **Hosted share links** — STILL BLOCKED: an expiring hosted link needs a backend and/or account; no public Apple API provides that service. The local zip/copy half is already shipped.
- **Lock-screen widgets** — STILL BLOCKED: drawing on the macOS lock screen requires private SkyLight; WidgetKit has no third-party lock-screen surface on macOS.
- **PROLED camera wrapping** — STILL BLOCKED: no such hardware on this Mac; no API can synthesise a physical LED ring.
- **Signed auto-updates / notarization** — STILL BLOCKED: needs the owner's Developer ID and notarization credentials, not an API.
- **Paid third-party droplets (Sales, Plane, OpenRouter, Pixpaw, etc.)** — STILL BLOCKED: owner scope decision; no public-API question.

---

## Summary counts

- **Controls checked:** 155 table rows (including 9 agent-source toggles, 15 droplet toggles, 11 lock-screen rows, and the grouped Droplet Store catalog).
- **WIRED:** 136 · **COMING-LATER-LABELLED:** 18 · **DEAD:** 1 (`settings.shortcuts.filter` — Shortcuts toolbar All/Assigned/Unassigned filter).
- **Shortcuts listed:** 14 rows (4 registered Carbon defaults, 8 recordable-with-no-default actions, main-menu and view-scoped keys, meeting/target-app keystrokes, and documented-only or stale entries).
- **Conflicts found:** 6 (worst offender: ⌥Space Pulse vs NBSP; then the docs-vs-code ⇧/⌃⌥⌘ mismatch and the Notes ⌘Z double-binding).
- **LATER items rechecked:** 11 · **DOABLE NOW:** 3 (on-device Translation behind `#available(macOS 15, *)`; interactive text-capture marquee via ScreenCaptureKit + Vision; full string-catalog extraction) · **STILL BLOCKED:** 8.
