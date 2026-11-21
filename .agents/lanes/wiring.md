# Lane E — wiring sweep (pass 2)

Branch `pass2/wiring`, based at `8148536`. All edits inside the assigned
scope plus `.agents/i18n/lane-wiring.json`. No builds or tests run — the lead
serializes them (hard rule); every added check is pure or uses throwaway
defaults/temp folders.

## 1. Tray folder UI (ShelfTrayStore + Basket)

- `Sources/DroppyApp/Views/Shelf/ShelfTrayStore.swift`
  - `add(_:intoFolder:)` — files dropped on a folder header join that group;
    a directory still becomes its own folder; a target removed before the
    async load lands files loose.
  - `accept(_:intoFolder:)` — same routing for `NSItemProvider` drops.
  - `TrayFolderGrouping.sections(folders:items:)` — pure grouping: a section
    per non-empty folder then loose files; orphaned `folderID`s render loose.
- `Sources/DroppyApp/Views/Basket/BasketWindow.swift`
  - `BasketContent` renders `TrayFolderGrouping.Section`s: a folder header
    (name, member count, pin badge) per group, grid of members below.
  - Header context menu: "Keep folder"/"Stop keeping folder"
    (`togglePinnedFolder`), "Remove folder" (`removeFolder`).
  - Header is a drop target (`.onDrop` → `accept(_:intoFolder:)`) with a
    highlight while targeted.
- The island tray itself groups through the same store API; Clips file rows
  keep their flat rendering.

## 2. Floating-tray sync (the missing producer)

- `ShelfTrayStore.publishFloatingTray(from:in:)` — static; unions items,
  folders and pinned folders across the given stores and writes the three
  `shelf.floatingTray.v1*` keys. Returns false and writes nothing while
  `settings.shelf.traySync` is off.
- `ShelfTrayStore.onPersistedChange` — fired from the single `persist` choke
  point after every items/folders/pins save.
- `BasketController` installs the hook on each slot store; every basket
  mutation republishes the union, then `ShelfTrayStore.main
  .syncWithFloatingTray()` unions it into the island tray.
- `syncWithFloatingTray` now guards `key == mainTrayKey` — a Basket slot or
  the transient floating view never unions (PR #35 direction).
- `mirrorsToFloatingTray` — only the main tray, only when sync is on: each
  main-tray mutation also writes the floating keys, so a removal/unpin is
  not resurrected from stale floating data on the next publish (PR #35 fix).

## 3. PR review (`gh pr diff` against this base)

- **PR #29** — incorporated: `clearAfterDelivery` calls
  `clear(deleteCopies: false)` so a delivered drag leaves private copies on
  disk for the destination to finish reading (the launch-time orphan sweep
  reclaims them); the sweep now lists names via `contentsOfDirectory(atPath:)`
  and rebuilds each entry under the configured folder before the
  `ownedCopyDirectory` check (symlink-resolution guard). The rest of the PR
  (BasketView rename churn) was already covered or not needed.
- **PR #35** — incorporated: the `mirrorsToFloatingTray` mechanism and the
  "slots never join sync" guard above. The PR's own test shapes were folded
  into `BasketFeatureTests`.
- **PR #38** — incorporated: `DownloadObserver` ignores transient names
  (dotfiles, `.download`, `.crdownload`, `.part`, `~`-suffixes), and a new
  file is announced only after two equal size reads 0.6s apart
  (`DownloadFilter.sizeCheck`, bounded by `maxChecks = 200` — a file that
  never settles stops being polled). The same file's prune fix — a pinned
  item leaves once its file is gone — went into `ShelfTrayStore.prune`.

## 4. Meetings controls toggle

- `SettingsLiveActivitiesPane` — new "Meetings" section with an
  `SToggleRow` bound to `CallSettings.controlsEnabledKey`
  (`settings.meetings.controls`, default off). That is the exact key
  `CallControlExecutor` consults before sending a keystroke.
- `SettingsModel` — added "meetings call controls" to the Live Activities
  search keywords.

## 5. YouTube Music store row

- `DropletItem.Availability` gained `.comingLater(reason:)`; the Kaset row
  resolves to `MediaSourceSupport.youTubeMusicNote` ("Coming later — no
  public API to read browser playback") instead of "Not in this build".
  Not-offered rows share the dimmed, disabled rendering but show the real
  reason (max 2 lines).

## 6. Store toggle rows

- `DropletCatalog` gained Timer, Calculator, Translate and Cleaner rows.
- `availability` reworked: a `DropletRegistry`/`DropletsParityB` capability
  with no permission requirement resolves to `.toggle(key:note:)` — the row
  installs/uninstalls by writing the droplet's own `settings.droplet.*` key;
  capabilities that need consent keep `.pane(.dropletsParity)`; unavailable
  ones (Translate on macOS 14) resolve to `.comingLater` with the service's
  own reason.
- `DropletStoreInstall.set` — one write path: set the key, then notify
  (`LyricsService.settingsChanged` for Lyrics, else
  `DropletRegistry.settingsChanged(key)` + `DropletsParityB.settingsChanged()`).
  Injectable `notify` for tests.
- `ParityDropletsPane.setEnabled` bug fix: it notified the registry with the
  store *name* while services register by settings *key* — now passes `key`.

## 7. MCP stdio activation + honest approval copy

- `MCPServer.stdioRequested(arguments:environment:)` — pure gate:
  `--mcp-stdio` in argv or `DROPPY_MCP_STDIO=1`.
- `MCPServer.startStdioSession(input:output:)` — the launch flag is itself
  the opt-in: runs the same loopback engine even with the Settings switch
  off, persists nothing, then attaches stdio. `start()` still respects the
  switch.
- `AppDelegate` checks the gate once after `startIfEnabled()`; the
  `L10n.applyOverride` line is untouched.
- `SettingsIntegrationsPane` copy now says approval shows in a "small
  floating panel on screen" — matching `MCPApprovalController`'s real
  `LazyContentPanel` — instead of "in the notch". Comments in `MCPServer`
  updated to match.

## 8. ShareSheet presentation

- New `Sources/DroppyApp/Views/Share/SharePanelController.swift` — a
  floating `LazyContentPanel` hosting `ShareSheet`; records `lastPresented`
  for the wiring test.
- Call sites: tray tile context menu "Share with Droppy…" (`TrayFileTile`)
  and Clips file rows "Share with Droppy…" (`IslandClipboardView`), which
  hands every URL in the file group. The native `ShareLink` stays.

## 9. Shortcuts filter

- `ShortcutListFilter` — pure mapping for
  `settings.shortcuts.filter`: All/Assigned/Unassigned, unknown values show
  everything.
- `ShortcutsPane` reads the same `@AppStorage` key the toolbar writes and
  renders an "All shortcuts" section filtered by it — every `ShortcutAction`
  with a `ShortcutField`; the empty state says so honestly.

## 10. Wi-Fi audit record

- `SettingsControlAudit`: `wifiNetworkNames` is now `.works` with evidence
  naming `WifiReader`, `LiveActivityCenter`, the `LiveActivitiesPane` toggle
  and `NSLocationWhenInUseUsageDescription`.
- `WiFiNameStatus` — dropped the `noReaderInThisBuild` case (false now);
  remaining states: a name, or "Location access needed…".
- `ComingLater.wifiNetworkNames` removed — the feature is implemented, so it
  is no longer in the Coming-later list.

## i18n

`.agents/i18n/lane-wiring.json` covers every new/changed `L10n.s`/`L10n.f`
key in scope, including the `TrayFileTile` context-menu literals converted
alongside the new share action and the Integrations approval paragraph.

## Tests (added/changed, none run here)

- `TrayUpgradeTests`: `testFolderGroupingPutsFoldersFirstThenLoose`,
  `testAddIntoFolderGroupsMembersAndSurvivesReload`,
  `testDirectoryDroppedIntoFolderStaysItsOwnFolder`,
  `testPinnedItemLeavesOnceItsFileIsGone`.
- `BasketFeatureTests`: `testPublishFloatingTrayWritesNothingWhenSyncIsOff`,
  `testPublishFloatingTrayUnionsSlotsIntoTheMainTray`,
  `testSlotPersistHookFiresOnMutation`,
  `testBasketSlotsDoNotJoinTheFloatingTraySync`,
  `testSyncedRemovalAndUnpinSurviveTheNextLoad`,
  `testClearAfterDeliveryKeepsPrivateCopiesForTheReader`.
- `IntegrationsTests`: `testStdioActivationGateReadsTheFlagAndTheVariable`,
  `testStdioSessionIsAnExplicitOptInThatStartsTheServer` (loopback bind +
  a Pipe pair; stopped and closed in the test).
- `SettingsWiringTests`: `testShortcutListFilterDrivesTheSameKeyTheToolbarWrites`,
  `testMeetingsControlsToggleIsTheGateTheExecutorReads`,
  `testStoreRowsToggleEveryPermissionFreeDroplet`,
  `testYouTubeMusicRowCarriesTheRealReason`,
  `testStoreInstallWritesTheKeyAndNotifiesIt`; updated the two Coming-later
  tests to the two genuinely-unbuilt features.
- `SettingsTests`: `testWiFiNameStatusTextMapsHonestly` rewritten for the
  implemented reader (`.works` + WifiReader/plist evidence); the audit test
  now lists two notices.
- `ShareLinksTests`: `testSharePanelPresentsWhatTheCallSitesHandIt`.

## Open risks (runtime-only, for the lead's build)

- `BasketContent` folder headers rely on `.onDrop(of: [.fileURL])` inside the
  basket panel — compile is unverified; the perform closure returns
  `accept(...)`'s `Bool`.
- `SharePanelController` orders a real `NSPanel` in the wiring test — the
  test only asserts `lastPresented`, but if headless panel ordering is a
  problem the assertion can drop the `show` call.
- `DropletRow` seeds `toggledOn` in `init` from `UserDefaults.droppy` —
  deliberate: rows are recreated on every store refresh so external writes
  (consent pane, restart) still reflect.
- `publishFloatingTray` runs synchronously on basket saves — a few ms of
  JSON encode; bounded by the slot caps.
- The MCP stdio session shares the loopback engine — approval still gates
  writes over stdio exactly as over the socket.
