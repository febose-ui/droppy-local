# Pass 3 — launcher + shortcuts + integrations regression (2026-11-22)

Lane `reg-launcher` on `pass3/reg-launcher`, branched from main `656ecc2`
(pass-2 release). Scope: `Services/Launcher/**`, `HotKeyCenter.swift`,
`ShortcutCenter.swift`, `Services/Integrations/**`, `LaunchAtLoginService`,
`WindowList`, `AppDelegate` shortcut/URL/termination paths and their Settings rows.
No app was launched, no pointer or keyboard driven, no shortcut registered
outside the test process's own probe combos (⌃⌥⇧⌘F17–F20).

Baseline before this lane: 729 tests, 1 skipped, 0 failures (debug and release).

## Findings

### 1. MCP stdio session is killed by opening Settings › Integrations — HIGH — FIXED

`MCPServer.startStdioSession()` (added in pass 2, commit `fe7127d`) runs the
server for the whole launch when `--mcp-stdio` / `DROPPY_MCP_STDIO=1` is set,
explicitly *even while the Settings switch is off*. The Integrations pane was
not updated with it: `SettingsIntegrationsPane.swift:75` did
`if enabled { startIfEnabled() } else { stop() }` on **every appear**. Opening
Settings (⌘,, a Settings URL, or a launcher settings result) while a pipe client
was actively using the app tore down its engine, token, listener and stdio
transport. The client saw its session die for no action of its own.

Evidence: `IntegrationsPane.onAppear` (before fix) called `MCPServer.stop()`
unconditionally when `enabled == false`; `MCPServer.swift:96-104` documents the
stdio opt-in as independent of the switch.

Fix: `MCPServer` now publishes `isStdioSession` (`MCPServer.swift:18`, set at
`:109`, cleared at `:91`) and exposes pure
`shouldStopOnPaneAppear(enabled:hasStdioSession:)` (`:117`). The pane consults it
(`SettingsIntegrationsPane.swift:75-78`); an explicit switch-off in `onChange`
still stops everything, so the only behaviour that changed is the passive
pane-appear path. Regression: `IntegrationsTests.testIntegrationsPaneAppearKeepsAliveStdioSession`
and the `isStdioSession` assertions added to
`testStdioSessionIsAnExplicitOptInThatStartsTheServer`
(`IntegrationsTests.swift:274,281,286,294-307`).

### 2. Hotkey conflict advisories were computed but never rendered — MEDIUM — FIXED

Pass 2 built `HotKeyAdvisor` and `LauncherCenter.hotkeyAdvisories` to warn
*before* registration (the whole reason the Pulse default moved off ⌥Space was
that ⌥Space types a non-breaking space system-wide). The launch lane's note
(`.agents/lanes/launcher.md:56-60`) explicitly left the row to the settings
lane; the merged pane only rendered `registrationFailure`, which is nil when
Carbon *accepts* the colliding key — the normal case for ⌥Space. So a user who
recorded ⌥Space got no warning anywhere: the generic refusal row did not show,
and `ShortcutsSheet` is never used for the Pulse row. The same gap hid
`ShortcutCenter.advisories(for:)` in the "All shortcuts" list, where every row
showed only its group name.

Fix: `ShortcutsPane` now shows a "Shortcut conflict" row with
`launcher.hotkeyAdvisories.first?.message`
(`SettingsLockPane.swift / SettingsShortcutsPane.swift:135-138`), and every all-shortcuts row
uses the new pure `ShortcutCenter.rowSubtitle(for:combos:refused:)`
(`ShortcutCenter.swift:249`, view at `:112`), which names the known rival on a
proactive collision and the full refusal reason when Carbon said no. New
catalog key "Shortcut conflict" with pt-PT ("Conflito de atalho").
Regression: `HotKeyCenterTests.testAllShortcutsRowSubtitleReportsAdvisoryAndRefusal`
and `LauncherTests.testStoredLegacyHotkeyExposesItsAdvisoryToTheSettingsRow`.

### 3. File-search merge deduped on raw path strings — MEDIUM — FIXED

The pass-2 merge fix (`b548e8a`) tried to canonicalise only the filesystem-walk
side with `URL.resolvingSymlinksInPath()` and assumed Spotlight's `kMDItemPath`
was always canonical. Both halves are wrong on this host: measured with a
one-line Swift probe, `resolvingSymlinksInPath()` leaves `/var/…` untouched
even though `/var` is a symlink to `/private/var` (`realpath` resolves it).
The merge itself deduped by the literal path string (old `:295-298`), so
`/var/…` and `/private/var/…` spellings of one file both survived, and
unscoped index results were published un-canonicalised.

Fix: both sources now go through `LauncherFileSearch.canonicalPath` (`:302`);
`mergeHits` (`:308`) dedupes and caps on the canonical spelling, and `collect`
canonicalises the index path too (`:405`). Regression:
`LauncherTests.testFileHitsDedupeAcrossVarAndPrivateVarSpellings`, which proves
the alias and target collapse to one row and the cap is applied after dedup.
`canonicalPath` uses POSIX `realpath` (falling back to a standardised spelling
only for a vanished path); symlink resolution needs the hit to exist, which is
always true for a real index/walk result. The scoped-search test's prefix
assertion now uses the same canonical spelling. No live duplicate was
reproduced through `NSMetadataQuery` on this host (Spotlight does not index the
temp folders the scoped test uses), but the failed canonicalisation itself was
measured directly.

### 4. URL / Finder "add files to tray" has no visible surface post-declutter — LOW — OPEN

`DroppyURLActionHandler.handle(.addToTray)` (`DroppyURLRouter.swift:129-133`)
and the Finder service (`DroppyServiceProvider.swift:22-27`) write to
`ShelfTrayStore.main` (`shelf.tray.v1`). Pass 1 removed the island Tray page;
the only remaining reader is `BasketWindow.publishFloatingTray` (`:244`), and
that is gated by `settings.shelf.traySync`, off by default
(`ShelfTrayStore.swift:520`). With default preferences the accepted files land
in a store no visible surface shows. Not changed: routing these commands into a
Basket slot (or relabelling them as "remember files") is a product decision,
not a merge breakage, and the strict parser/Info.plist wiring itself is sound.

### 5. MCP stdio replies can interleave under concurrency — LOW — OPEN

`MCPStdioTransport.swift:50-56` spawns one detached task per request line and
each writes its reply to the same `FileHandle` without serialisation or
request-order guarantees. Small replies on a pipe are usually atomic, but a
large response can interleave with another. Not reproduced deterministically;
left open rather than changing the transport's concurrency model in a
regression lane.

## Checked, clean

- **Hotkey registration / double registration.** `HotKeyCenter` ("DRPY",
  1-based ids), `LauncherHotKeyCenter` ("PULS", 9 000-based ids) and
  `DropletHotKeyCenter` ("DRPD", 5 000-based ids) use distinct Carbon
  signatures; `HotKeyRegistration.of` maps `eventHotKeyExistsErr` /
  `eventHotKeyInvalidErr` to `.alreadyTaken`. `LauncherCenter.registerHotkey`
  unregisters before the enabled/recording guard, so switching Pulse off frees
  the key. `ShortcutCenter.registerAll` unregisters before re-registering and
  `reloadIfChanged` only re-registers on an actual change. Real Carbon probes
  (`HotKeyCenterTests.testRealCarbonRegistrationReportsTakenThenCleansUp`,
  `testLauncherCenterSharesTheSameEventTargetHonesty`,
  `LauncherTests.testEnabledCenterRegistersAndReportsTheRealHotkey`,
  `testSuspendAndResumeFlipRegistrationState`) cover taken/freed/re-registered.
- **⌥Space migration.** `LauncherCenter.resolvedHotkey` (`:97`) upgrades a
  stored legacy combo and persists it once; custom combos are untouched; the
  new default ⇧⌥Space has no advisories. Covered by `testStoredOldDefaultMigratesToShiftOptionSpace`,
  `testUserChosenHotkeySurvivesMigration`, `testNewDefaultRegistersAdvisoryFreeWhileOldOneIsFlagged`.
- **Conflict copy truth.** `HotKeyAdvisor` flags NBSP/Spotlight/Input Sources/
  Emoji combos before registration; `refusalNote` names the rival or says
  plainly the owner keeps it. Probe statuses are real Carbon answers, not
  guesses (`testStatusMappingKeepsRealOSStatus`).
- **performShortcut dispatch.** `AppDelegate.performShortcut` (`:484-499`)
  switches over all 11 `ShortcutAction` cases; no `shelfTray`/`shelfWidgets`
  leftovers in the enum, defaults, rows or dispatch. Command Center's Pulse
  tile announces "Pulse is off" instead of silently failing
  (`AppDelegate.swift:128-136`).
- **Currency honesty.** `LauncherEvaluator.evaluateConversion` only emits
  `.currency` with a live, finite, positive rate; offline returns the explicit
  "no exchange rate shown offline" error, and `display` labels a fetched rate
  "live rate, online only". Covered by `testCurrencyOfflineIsLabelledAndNeverInventsANumber`
  and `testCurrencySuccessCarriesLiveRateLabel`.
- **Search ordering and caps.** `LauncherRanking` folds once per candidate,
  scores prefix/word-start/substring/keyword/initial/subsequence in that order,
  sorts by score then a pre-folded key, caps at 12 after grouping gives each
  source a fair slice; `publish` preserves an existing selection across the
  file merge. Covered by ranking, grouping, cap and p95 tests.
- **Shortcut rows vs registered keys.** `ShortcutField` displays
  `center.combos[action]` / `launcher.hotkey`, the same state `registerAll`
  uses; the toolbar All/Assigned/Unassigned menu writes the exact key
  `ShortcutListFilter` reads (`settings.shortcuts.filter`); defaults are
  ⌃⌥⌘D / ⌃⌥⌘P / ⌃⌥⌘Space per README and AGENTS.
- **URL scheme.** Strict parser rejects wrong scheme, user info, port, fragment,
  unknown host/path, duplicate/extra/missing keys, oversized text and >16 files.
  All five commands have a main-actor handler; the three notification names are
  observed in `AppDelegate.swift:109-124`; the scheme and Finder service in
  `Info.plist` match `IntegrationServiceConfiguration` (named tests).
- **MCP gate.** Off by default (`IntegrationSettings.isMCPEnabled`), loopback
  bind via `inet_addr("127.0.0.1")`, per-launch token memory-only and
  constant-time compared, write tools gated by `onWriteApproval` with deny and
  timeout proven. `stop()` is called on quit (`AppDelegate.swift:315`).
- **Window-list / app enumeration.** `WindowList.entries(from:)` filters to
  layer 0, titled, owned windows and tolerates a nil/empty CGWindowList;
  `discoverApps` unions running regular apps with `/Applications` and
  `~/Applications`, deduped by path, and tolerates unreadable folders. Both are
  tested with real or real-shaped input; no permission prompt is triggered.
- **Launch at login.** `LaunchAtLoginService.isSupported` requires an installed
  bundle identity; registration only happens there (`--register-login-item`
  from an installed copy), matching the release note. In an unsupported build
  the stored preference can still read On — known and intentional, not changed.

## Test plan

- `swift test --filter 'LauncherTests|HotKeyCenterTests|IntegrationsTests'`
  (debug, isolated temp domains/pasteboards; real Carbon probes on F17–F20 only)
  — passed after the `realpath` correction, including all four new tests.
- Full `swift test`: **733 tests, 1 skipped, 0 failures** in this worktree.
- `swift test -c release`: **733 tests, 1 skipped, 0 failures** in this worktree.
  The lead re-runs both configurations at integration.
