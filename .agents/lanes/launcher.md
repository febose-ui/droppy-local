# Lane B — Pulse launcher (Area 2)

Branch: `pass2/launcher` · base `8148536` on `parity/finish-2026-11-21`
Scope: `Services/Launcher/*`, `Views/Launcher/LauncherView.swift`, `Services/HotKeyCenter.swift`, `Services/ShortcutCenter.swift`, `Tests/DroppyAppTests/{LauncherTests,HotKeyCenterTests}.swift`, `.agents/{lanes,i18n}`.

## Files touched

- `Sources/DroppyApp/Services/HotKeyCenter.swift` — `HotKeyRegistration` enum (`inactive`/`registered`/`alreadyTaken`/`failed(OSStatus)`, `of(_:)` maps `eventHotKeyExistsErr`+`eventHotKeyInvalidErr` → `.alreadyTaken`); `HotKeyAdvisory` value type + `HotKeyAdvisor` table (NBSP ⌥Space first, then Spotlight ⌘Space / ⌘⌥Space, Input Sources ⌃Space / ⌃⌥Space, Emoji viewer ⌘⌃Space); `registerDetailed(...)` returning the real status, `register` kept as `Bool` for existing callers.
- `Sources/DroppyApp/Services/Launcher/LauncherHotKeyCenter.swift` — same `registerDetailed` API, signature still `PULS`, IDs still from 9_000.
- `Sources/DroppyApp/Services/Launcher/LauncherCenter.swift` — `defaultHotkey` = **⇧⌥Space** (`kVK_Space`, `shiftKey|optionKey`), `legacyDefaultHotkey` = ⌥Space; `resolvedHotkey(from:)` migrates a stored ⌥Space to ⇧⌥Space **and persists it**, custom combos untouched; `hotkeyRegistration: HotKeyRegistration` + `registrationFailure: String?` published; `unregisterAll()` moved **before** the enabled/recording/isolated guard so disabling Pulse really releases the key (PR37 fix); `advisories(for:)` / `hotkeyAdvisories` / `conflictNote(for:)` / `defaultConflictNote`; `resultsVersion` publish counter; `searchDwell` (default 80 ms) test seam; `clipItems`/`windowEntries` live-provider seams; `runSearch` restructured — local candidates publish first, evaluator resolves independently, file hits merge on arrival (publish preserves an existing selection).
- `Sources/DroppyApp/Services/Launcher/LauncherSources.swift` — `clipRecords(_:limit:)` adapts real `ClipboardItem`s (`typeLabel` localized at this seam); settings candidates localize `route.title` + subtitle via `L10n.s`; **PR37 observer fix**: block-based `NotificationCenter.addObserver` tokens are now stored in `observers` and removed by token (the old `removeObserver(self,…)` removed nothing and observers piled up per search); `search(_:scopes:)` — scoped queries run `NSMetadataQuery` *and* a detached filesystem walk (`scanHits`, depth ≤ 4, ≤ 2 000 visited, cap `LauncherLimits.fileResults`, hidden/package skipped), deduped by path — Spotlight never indexes temp folders, so this is the test seam for real files.
- `Sources/DroppyApp/Services/Launcher/LauncherEvaluator.swift` — **PR37 format fix**: `format` is test-visible, keeps finite integers at `%.0f`, gives sub-1 values enough leading-zero precision (`0.000001`, `-0.00002346`), trims `\.?0+$` (`2.00004` → `2`); error/label strings localized (`L10n.s`), `currencyUnavailableMessage`/`currencyLabel` are now computed (same accessor shape).
- `Sources/DroppyApp/Services/Launcher/LauncherModels.swift` — `LauncherGroup.title` localized.
- `Sources/DroppyApp/Services/ShortcutCenter.swift` — `KeyCombo.keyName` resolves "Space" through `L10n.s` at display time; `ShortcutGroup.title`/`ShortcutAction.title` localized; `advisories(for:)` + `conflictNote(for:)` for the recorder; `ShortcutsSheet` shows the refusal note or the first advisory next to each row (localized, `l10n.revision` re-render); `ShortcutField` localized; Delete on `.launcher` resets to `LauncherCenter.defaultHotkey` instead of the hardcoded old default.
- `Sources/DroppyApp/Views/Launcher/LauncherView.swift` — every UI literal through `L10n.s`/`L10n.f`, incl. `L10n.f("No matches for “%@”", center.query)`; `l10n.revision` re-render.
- `Tests/DroppyAppTests/LauncherTests.swift` — updated + extended (below).
- `Tests/DroppyAppTests/HotKeyCenterTests.swift` — **new** file.
- `docs/open-latency.md` — `⇧⌘D` → `⌃⌥⌘D` (line 21).
- `.agents/i18n/lane-launcher.json` — manifest, scope `launcher` (below).
- `.agents/lanes/launcher.md` — this note.

## Hotkey default + migration

- Fresh install → `settings.launcher.hotkey` unset → `⇧⌥Space`.
- Stored value equal to the old default (`"49:2048"`, ⌥Space) → upgraded to `"49:10240"` on load and **persisted** so it migrates once. A deliberately re-recorded ⌥Space also migrates — indistinguishable by design, and keeping it would keep the NBSP collision.
- Any other stored combo → untouched.
- Pulse stays opt-in: no auto-enable anywhere.

## Conflict-status API (for the settings lane — `Views/Settings/**` untouched)

```swift
// Services/HotKeyCenter.swift
enum HotKeyRegistration: Equatable, Sendable {
    case inactive, registered, alreadyTaken, failed(OSStatus)
}
struct HotKeyAdvisory: Equatable, Sendable { let combo: KeyCombo; let owner: String; let message: String }
enum HotKeyAdvisor {
    static func advisories(for combo: KeyCombo) -> [HotKeyAdvisory]  // proactive, pre-registration
    static func refusalNote(for combo: KeyCombo) -> String            // names the rival when known
}
func registerDetailed(keyCode:modifiers:action:) -> HotKeyRegistration  // HotKeyCenter + LauncherHotKeyCenter

// Services/Launcher/LauncherCenter.swift
@Published private(set) var hotkeyRegistration: HotKeyRegistration
@Published private(set) var registrationFailure: String?        // existing consumer keeps working
static func advisories(for combo: KeyCombo) -> [HotKeyAdvisory]
var hotkeyAdvisories: [HotKeyAdvisory]                          // for the stored combo
static func conflictNote(for combo: KeyCombo) -> String
static var defaultConflictNote: String

// Services/ShortcutCenter.swift (other shortcuts)
func advisories(for action: ShortcutAction) -> [HotKeyAdvisory]
func conflictNote(for action: ShortcutAction) -> String?        // nil unless refused
```

Suggested settings-row copy (the row lives in the settings lane's files):
- row label: `L10n.s("Pulse shortcut")`; value `center.hotkey.display` ("⇧ ⌥ Space").
- subtitle while `.registered` and `hotkeyAdvisories` is empty: `L10n.s("Opens the Pulse launcher anywhere")`.
- subtitle when `hotkeyAdvisories.first` exists (proactive, amber): `advisory.message` — e.g. *"⌥ Space types a non-breaking space in every app."*
- subtitle when `hotkeyRegistration != .registered`/`.inactive` (red): `registrationFailure` — e.g. *"⌘ Space opens Spotlight search. Pick a different shortcut — Spotlight keeps it."*

## Tests added/changed

`LauncherTests.swift` (all `@MainActor`):
- `testDefaultHotkeyIsShiftOptionSpace` — default is ⇧⌥Space; legacy constant pinned.
- `testStoredOldDefaultMigratesToShiftOptionSpace` — stored `"49:2048"` upgrades and persists.
- `testUserChosenHotkeySurvivesMigration` — custom combo preserved byte-for-byte.
- `testNewDefaultRegistersAdvisoryFreeWhileOldOneIsFlagged` — ⇧⌥Space has zero advisories.
- `testEnabledCenterRegistersAndReportsTheRealHotkey` — real Carbon register via `setEnabled(true)`, `.registered` published; disabling unregisters (proven by a second center taking the combo immediately).
- `testSuspendAndResumeFlipRegistrationState` — recorder suspend/resume flips `.inactive`/`.registered`.
- `testDiscoverAppsReturnsRealApplications` — real `/Applications` + running apps, deduped, ranked.
- `testSettingsCandidatesCoverEveryRealPane` — every `SettingsRoute` produces a candidate; "battery" → Live Activities, "history limit" → Clipboard (keyword queries, locale-proof).
- `testClipProviderReadsASeededClipboardService` — real `ClipboardService` on isolated pasteboard/defaults → `clipRecords` → ranked.
- `testWindowListSeamParsesRealShapedRows` — CGWindowList-shaped dicts → filter rules; live `onScreen()` must answer.
- `testFileSearchScopedToTempDirFindsRealFiles` — real files in a temp dir via scoped search + `scanHits` (case-insensitive).
- `testFileSearchAnswersTheRealIndexWithinItsTimeout` — unscoped index query resolves < 2 s, capped.
- `testEndToEndPipelineP95WithoutDwell` — 40 runs, keystroke→first-publish, `searchDwell=0`; prints wall+CPU p95; asserts CPU p95 < 50 ms.
- `testEndToEndKeystrokeToResultsIncludesDwell` — 10 runs with the real 80 ms dwell; asserts 50 < p95 < 400 ms (dwell must be counted).
- `testSeededSnippetSurfacesThroughTheCenter` — persisted snippet ranked through the center.
- `testSmallAndNearWholeResultsKeepTheirDigits` — PR37 formatter cases.
- Updated: `testLauncherNeverAutoEnablesAndReadsItsOwnKeys` (new default), `testConflictCopyIsPlainEnglishAndNamesTheShortcut` (generic note names the combo, "stays with its owner").

`HotKeyCenterTests.swift` (new, real Carbon calls — probes are ⌃⌥⇧⌘+F17–F20, always unregistered):
- `testRealCarbonRegistrationReportsTakenThenCleansUp` — register OK → same combo on a second center → `.alreadyTaken` → re-register on the owner → not registered → unregister → registers cleanly again.
- `testLauncherCenterSharesTheSameEventTargetHonesty` — PULS and DRPY centers share `GetApplicationEventTarget`, so a combo held by one is honestly refused by the other and freed by unregister.
- `testStatusMappingKeepsRealOSStatus` — `noErr`/`eventHotKeyExistsErr`/`eventHotKeyInvalidErr`/`paramErr` mapping.
- `testAdvisorFlagsTheKnownSpaceCombos` — NBSP headline + Spotlight/Input Sources table; every shipped default (incl. ⇧⌥Space) advisory-free.
- `testRefusalNoteNamesTheKnownRival` — rival-named vs generic refusal copy.

## End-to-end p95 (keystroke → first results)

**Not run here — the lead holds the build/test lock; the numbers below are what the tests are built to print, not measurements.** The measurement is real, not the ranking-only 3 ms:

- `testEndToEndPipelineP95WithoutDwell` (40 runs, `searchDwell=0`) → printed `wall p95` and `cpu p95` of `setQuery` → first results publish (apps+settings+snippets+Clips+windows ranked + grouped). The assertion is CPU p95 < 50 ms; expected a few ms given the ranking p95 already measured ≤ ~3 ms on 400 fixtures.
- `testEndToEndKeystrokeToResultsIncludesDwell` (10 runs, real 80 ms type-ahead dwell) → printed wall p95; expected ≈ 80–120 ms. **Honest claim copy: "first results ~90 ms after the last keystroke" — a <50 ms keystroke→results claim is impossible by design while a deliberate dwell exists; first results do not wait for the file index (it merges ≤ 0.45 s later).** If the lead's run says otherwise, the printed numbers are the correction.

## PR 37 — verdicts (from `gh pr diff 37`)

- `LauncherCenter`: `unregisterAll()` before the enabled guard → **kept** (still valid — disabling left the key registered).
- `LauncherEvaluator.format` small-value/near-whole fix + its test → **kept verbatim**.
- `LauncherSources`/`LauncherFileSearch` block-observer token removal → **kept** (the old code leaked observers).
- `LauncherTests` additions → **kept** (formatter test merged; the rest superseded by the broader suite above).
- Anything in PR 37 outside `Launcher*` files → **out of scope, not touched**. Its `conflictNote`-era string (if it predated the advisor) is superseded by `HotKeyAdvisor.refusalNote`.

## Docs mismatches

- Fixed: `docs/open-latency.md` line 21 `⇧⌘D` → `⌃⌥⌘D` (matches README + `ShortcutAction.defaultCombo`).
- Stale but forbidden for me: `AGENTS.md` line 58 "(⇧⌘D island, ⇧⌘P floating player)" — should be ⌃⌥⌘D / ⌃⌥⌘P per line 78 + README; `docs/CHANGELOG.md` lines 23/158 same `⇧⌘D`/`⇧⌥D` typo — lead to decide; `docs/PARITY_PLAN_2026-11-21.md` mentions `⇧⌥Space` (now actually true after this change — no fix needed).
- No editable doc claimed `⌥Space` as the Pulse default; `⇧⌥Space` mentions are now correct.

## i18n

`.agents/i18n/lane-launcher.json`, scope `launcher`: all new keys with pt-PT values. Dynamic keys documented: `ClipboardItem.typeLabel` (`Text`/`Image`/`File`/`Code`), `SettingsRoute.title` (16 keys — shared with the settings surface; dedupe on merge if its manifest lists them), the six `HotKeyAdvisor` "%@ …" advisory patterns and two `refusalNote` patterns. Proper nouns kept: `Clips`, `Pulse`, glyphs.

## Open risks

- **Uncompiled** — no `swift build`/`swift test` per lane rules. Compile-risk spots the lead should hit first: `async let` + `Task.detached` mix in `LauncherFileSearch.search`, the `L10n.f` variadic call in `HotKeyAdvisor.refusalNote`, `XCTSkip` throws in `@MainActor` tests.
- Real Carbon probes use ⌃⌥⇧⌘+F17–F20 — effectively unbindable, but if a host tool claims one, `claimableCombo` skips honestly rather than failing.
- `LauncherCenter` real-registration test registers ⌃⌥⇧⌘F18/F17 — same caveat.
- `hotkeyAdvisories`/`advisories` cover the known system table only; a custom combo colliding with another *user app's* hotkey is reported honestly by `.alreadyTaken`/`registrationFailure`, just without a named rival.
- `publish` now preserves selection across the file merge — behaviour change worth a glance.
- If the test host runs Droppy with `settings.language=pt-PT`, `L10n.s` returns translations and English-literal assertions (e.g. evaluator error copy) can fail — the suite already shared this exposure; `TestDefaults` isolates `settings.*` but `AppleLanguages`/`settings.language` read `UserDefaults.standard`.
