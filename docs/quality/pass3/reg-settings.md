# Pass 3 regression — Settings + i18n (2026-11-22)

Branch `pass3/reg-settings`, based on `main` @ `656ecc2` (pass-2 release).
Method: static dead-switch and key sweep over `Sources/DroppyApp`, offscreen
pane renders in English and pt-PT, and the existing XCTest suites. No app was
quit and no real pointer/keyboard input was used.

Suite: `swift test` and `swift test -c release` — **735 tests, 1 skipped,
0 failures** each. Release build clean.

## Findings

| # | Severity | Location | Evidence | Status |
| --- | --- | --- | --- | --- |
| 1 | High | `Views/Settings/SettingsAboutPane.swift:125-161` (`SettingsTransfer.export`) | Export serialises `UserDefaults.dictionaryRepresentation()` straight to JSON. Real installs hold `Data` preferences — `settings.home.widgetLayout.v1` (written the first time Home renders), `settings.launcher.snippets`, `settings.droplet.obsidian.bookmark`. `JSONSerialization` throws on `NSData`, so Export… reports "Couldn't export settings" on an ordinary configured install. Reproduced by reasoning from `HomeLayoutStore.save` + `LauncherSnippets.save` + `ObsidianDroplet.bookmarkKey`; new `SettingsTests.testTransferRoundTripsDataPreferences` exports bytes and imports them into a fresh domain. | **FIXED** — Data is wrapped as `{"$droppy.data.v1": "<base64>"}` on export and decoded on import, with the whole payload validated before a single key is written. Corrupt wrappers are rejected (`testImportRejectsACorruptDataWrapperWithoutChangingAnything`). |
| 2 | Medium | `Services/L10n.swift:26-38`, `Views/Settings/SettingsPanes.swift:193-203` | The picker offered only "en" and "pt-PT", its help said "Uses your system language by default", but `activeLocale` read only the app's own `AppleLanguages` and returned `"en"` when absent. A Mac set to Portuguese still rendered English, and there was no way to return to system language. | **FIXED** — `resolveLocale(override:stored:preferred:)` falls back to `Locale.preferredLanguages` (pt-BR → pt-PT), the picker gained a "System" option, and "English"/"Português (Europeu)"/"System" are catalog keys. Covered by `LocalizationTests.testSystemLanguageFallsBackToPortugueseCatalog`. |
| 3 | Medium | `Resources/Localizable.xcstrings`, `Views/Settings/SettingsPanes.swift:30-33`, `Views/Settings/SettingsRootView.swift:65` | The pass-2 language picker and search prompt called `L10n.s("Language")`, `L10n.s("App language")`, `L10n.s("Applies to the island, Settings and menus. Uses your system language by default.")` and `L10n.s("Search settings")`; none existed in the 1492-key catalog. `L10n.s` falls back to the English key, so those four strings stayed English in pt-PT and the integrity tests never noticed. | **FIXED** — six keys added (catalog now 1498, all with pt-PT values), plus `LocalizationTests.testEveryL10nLiteralHasACatalogEntry` which scans every `L10n.s/text/f` literal in `Sources/` (decoding `\u{...}`) and fails on any key missing from the catalog. |
| 4 | Medium | `Views/Settings/SettingsModel.swift:14`, `SettingsRootView.swift:74,116`, `SettingsComponents.swift:71` | Sidebar rows, the navigation title and pane headers drew `SettingsRoute.title` (the raw English catalog key) directly. In pt-PT the panes were translated but their titles and the sidebar search were not: searching "geral" found nothing. | **FIXED** — `SettingsRoute.localizedTitle` resolves the key; sidebar, nav title, hero and `matches` use it. `LocalizationTests.testSettingsTitlesAndSearchFollowTheChosenLanguage` pins pt-PT titles and search. |
| 5 | Low | `Views/Settings/SettingsModel.swift:125`, `Views/Settings/DropletStorePane.swift:177` | The store's All / By Droppy / Community filter was pane-local `@State`, while the query and sort lived in `SettingsModel`. Leaving the store and coming back silently reset the filter. | **FIXED** — `storeFilter` lives in the model next to `storeQuery`/`storeSort`; `SettingsTests.testStoreFilterSurvivesLeavingAndReturningToTheStore` covers it. |
| 6 | Low | `Views/Settings/SettingsControlAudit.swift:54` | The audit's authoritative Wi-Fi row cited `LiveActivitiesPane.swift`, a file that does not exist (renamed `SettingsLiveActivitiesPane.swift`). The row otherwise told the truth: `WifiReader` + `userDidEnable()` are called from the row and `Info.plist` carries the Location key. | **FIXED** — evidence corrected; `SettingsTests.testDeadControlAuditIsCompleteAndLabelled` now extracts every `*.swift` token from audit evidence and asserts the file is in the tree. |

## pt-PT fit

Rendered all 16 routes offscreen at 704 × 2000 with
`DROPPY_SETTINGS_SNAPSHOT_DIR=… .build/release/DroppyApp -settings.language pt-PT`
and again with `-settings.language en`. The review hook lives in
`Windows/SettingsWindow.swift` (`SettingsReview.renderEveryRoute`), is
env-gated, uses a temporary preference domain and never takes focus.

Snapshots (pt-PT):
[settings-general.png](/Users/ops/droppy-pass3-settings/docs/quality/pass3/shots/ptPT/settings-general.png),
[settings-shelf.png](/Users/ops/droppy-pass3-settings/docs/quality/pass3/shots/ptPT/settings-shelf.png),
[settings-liveActivities.png](/Users/ops/droppy-pass3-settings/docs/quality/pass3/shots/ptPT/settings-liveActivities.png),
[settings-store.png](/Users/ops/droppy-pass3-settings/docs/quality/pass3/shots/ptPT/settings-store.png),
[settings-shortcuts.png](/Users/ops/droppy-pass3-settings/docs/quality/pass3/shots/ptPT/settings-shortcuts.png),
[settings-about.png](/Users/ops/droppy-pass3-settings/docs/quality/pass3/shots/ptPT/settings-about.png).
Full set in `docs/quality/pass3/shots/ptPT/`; English controls in `…/shots/en/`.

Result: **no truncated or clipped pt-PT strings found** — the longest compounds
("Clique com o botão direito no notch", "Tocar num mosaico para alterar ou
remover…", "Ficheiros observados vão para o tabuleiro", "Nome da rede Wi-Fi")
fit their rows and wrap where the row allows it. The language picker's
"Português (Europeu)" fits its fixed menu width. Earlier blank captures were a
review-hook layout issue (a `NavigationSplitView` does not paint into a bitmap
without window chrome); the hook now renders the same pane map as the real
window through `SettingsRootView.pane`.

## Open (not changed)

- **Sidebar keyword search remains English-only.** `SettingsRoute.keywords`
  (e.g. "haptic", "screen recording") is a plain English string. pt-PT now
  matches translated *titles*, so "geral" and "prateleira" work, but "háptico"
  does not. Translating 16 keyword manifests was outside a regression fix.
- **Hard reset scope.** `SettingsTransfer.reset` clears `settings.*` only, so
  accent, surface and menu icon (stored as `accentHex`, `islandFinish`,
  `menuIcon`) survive. That matches AGENTS.md's documented scope but is wider
  than the confirmation's "every setting in this window". Copy change only.
- **Import does not re-apply the language immediately.**
  `SettingsTransfer.importSettings` writes `settings.language`, but
  `L10n.overrideLocale` is cached until the next launch; the picker's
  `@AppStorage` also reads the key when the pane opens. Export/import of all
  other settings takes effect on the next read as before.
- **Menu rows and popovers are not in the bitmap review.** Pt-PT fit of the
  language picker's menu items and the store filter menu was checked from the
  resolved strings and catalog lengths, not from a rendered menu.

## Checked, clean

- Dead-switch sweep: 66 keys written by Settings views were traced to readers
  or to the two honestly-disabled pages (`lockScreen.*`, `settings.lock.enabled`
  in `SettingsControlAudit`). No key written with no reader outside that set;
  no prefixed-twice keys (`testStorageKeysAreNeverPrefixedTwice`).
- `settings.shortcuts.filter` drives the All / Assigned / Unassigned list;
  the Wi-Fi row calls `WifiReader.shared.userDidEnable()`; audio output is
  real through `AudioControlDetail`; both are consistent with the audit.
- Every route in `SettingsRoute.allCases` renders a non-empty pane; no
  `SLinkRow`/`SSetUp` without an action or route is drawn, and no dead
  "isn't connected yet" toast exists.
- Search/filters: sidebar groups and the store filter search resolve against
  the same model values the toolbar writes; the store count matches the 51
  catalog entries; foreign imports and JSON `null` still fail closed.
- Catalog integrity: 1498 keys, every one with a `translated` non-empty pt-PT
  value, no generic `pt`/`pt-BR`, placeholders preserved, product name kept;
  the literal scanner is green.
- `SettingsModel` navigation history, subpage highlighting, shake clamping,
  transfer marker, reset isolation, and `ComingLater` classification all
  retain their existing passing tests.
