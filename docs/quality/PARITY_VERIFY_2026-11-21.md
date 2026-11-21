# Parity verification — 2026-11-21 (post-parity pass, audit)

Lead + 5 review subagents (`opencode-go/hy4-flash-free`, disjoint worktrees, read-only).
Method: every DONE row in `docs/PARITY_PLAN_2026-11-21.md` re-checked against the
implementation and its tests; security properties verified line-by-line; one dead-switch
sweep across all 155 Settings controls; hotkey conflict table; LATER items re-checked
against public APIs on the macOS 14 floor (host: macOS 26.6.1, M4).

Suite state at `cb56cc8` (audit branch code-identical): `swift test` debug AND release
each **634 tests, 1 skipped, 0 failures** (17.5 s debug / 18.6 s release). Snapshot
evidence: 50 PNG surfaces rendered offscreen on the release build into
`docs/quality/parity-verify/snapshots/` — Home renders all six widget tiles with live
values, Clips page renders typed cards, Settings panes render.

Verdicts: **VERIFIED** = named XCTest(s) exercise the behaviour (or proven live
evidence). **WEAK** = plumbing exists but is unreachable or unproven end-to-end.
**PARTIAL** = a material part is absent/unusable → unticked in the plan, fixed on
`parity/finish-2026-11-21`. **LATER** = honestly labelled, confirmed still blocked.

Detail reports: `parity-verify/areas-01-03.md`, `areas-04-07.md`, `areas-08-10.md`,
`areas-11-14.md`, `cross-cutting.md` (155-control sweep + hotkey conflicts + LATER).

## Area 1 — Widget home

| Item | Evidence | Verdict |
| --- | --- | --- |
| Editable layout add/remove/reorder, ≤4/page | `HomeLayoutTests.testNoPageExceedsTheCap`, `testAddingAnAlreadyPlacedWidgetIsRejected`, `testFullPageSpillsToANewPage`, `testRemovingEveryWidgetThenAddingRefillsPages`, `testMoveWithinAndAcrossPages` | VERIFIED |
| Favorites bar | `testFavoriteToggleAndRemovalStaysValid`, `testStoreRoundTripsALayout`; favoritesStrip wired | VERIFIED |
| Six tiles became widgets | `IslandHomeOverview.tile(for:)` covers all six; snapshot `notch-home.png` shows Schedule/Homework/Agents/Notes + Now Playing live | VERIFIED (suite + snapshot) |
| Persist + migrate | `testDefaultLayoutIsTheLegacyGrid`, `testMigrationWritesDefaultOnceAndDoesNotOverwrite`, `testCorruptSavedLayoutFallsBackToDefault`, `testStoreRoundTripsALayout` | VERIFIED |

## Area 2 — Pulse launcher

| Item | Evidence | Verdict |
| --- | --- | --- |
| Global ⌥Space panel | `testLauncherNeverAutoEnablesAndReadsItsOwnKeys` (default combo + stored keys); no hotkey-registration or panel-open test | PARTIAL → pass 2 adds registration/live check |
| Six search sources | providers exist (`LauncherSources`, `LauncherFileSearch` NSMetadataQuery, `WindowList`); tests cover ranking/grouping only with synthetic candidates | PARTIAL → pass 2 real-source test |
| Inline calculator | `testArithmeticPrecedenceParenthesesDecimalsAndModulo`, `testDivideByZeroAndMalformedExpressionsReportErrors`, `testOrdinarySearchWordsAreNotEvaluated` | VERIFIED |
| Unit + currency (online-only, labelled) | `testUnitConversions`, `testUnknownUnitReportsHonestly`, `testCurrencyOfflineIsLabelledAndNeverInventsANumber`, `testCurrencySuccessCarriesLiveRateLabel` | VERIFIED |
| <50 ms query p95 | `testQueryP95OnFixtureListIsUnder50Milliseconds` times `LauncherRanking.ranked` only — measured **3.02 ms** in the run; keystroke→results adds 80 ms dwell + 450 ms file timeout, unmeasured | PARTIAL → pass 2 end-to-end measure |
| Configurable hotkey + conflict explained | recorder wiring + copy test exist; conflict row only renders after a failed registration | PARTIAL → pass 2 proactive note + ⇧⌥Space default |

## Area 3 — File Transform

All rows: implementation exists and is honest about labels (7z/RAR dimmed when no
tool; applicability rules; "images re-encoded · text becomes an image" disclosure),
but `FileTransformTests` exercises only pure builders/maths — **no real archive,
image, GIF, PDF or video is ever produced** (the file's own header says so).

| Item | Evidence | Verdict |
| --- | --- | --- |
| Zip/unzip (7z/RAR labelled) | `testZipArguments…`, `testUnzipArguments…`, `testTarArguments…`, `testArchiveToolLabelAppearsOnlyWhenNoExtractorIsInstalled` — arg vectors only | PARTIAL → pass 2 `TransformLiveRunTests` real zip/unzip/tar |
| Compress to target size | `testQualitySearch…`, `testTargetBitrateIsClamped…` | PARTIAL → real output ≤ target |
| Resize / rotate | `testFitFillAndRotationGeometry` | PARTIAL → real pixel dims |
| Trim video | `testTimeClamping…` | PARTIAL → real export duration |
| Make GIF | `testGifFrameAndSizeBounds` | PARTIAL → real animated GIF |
| PDF combine/split/compress | `testPageRangeParsing…` | PARTIAL → real PDF ops |
| Strip metadata | `testMetadataFieldLists…` | PARTIAL → real EXIF strip |
| Remove background | `testBackgroundRemoverAvailabilityLabel` | PARTIAL → real mask or honest unavailability |
| Tiles + sheet + originals + progress | `testTransformQuickActionRoundTrips…`, `testUniqueDestinationNeverOverwrites…` | PARTIAL → sheet→run flow check |

## Area 4 — Tray upgrades

| Item | Evidence | Verdict |
| --- | --- | --- |
| Pin survives cleanup | `testPinnedItemsSurvivePruneWithTheirPrivateCopies` + pin control reachable (`TrayFileTile:41,63`) | VERIFIED |
| Retention menu | `SMenuRow` 1h/1d/1w/Forever + `testLegacyTrayJSONLoadsWithNewFieldsDefaulted` | VERIFIED |
| New/gather folder, folder drops, pinned folders | drops+pins tested; `newFolder`/`gather`/`items(inFolder:)`/`removeFolder` have **zero view call sites** — no folder UI | PARTIAL → pass 2 tray folder UI |
| Island⇄floating-tray sync | union tested, off-by-default verified; but `shelf.floatingTray.v1` has **no producer** — dead switch | PARTIAL → wire to Basket (or relabel) in pass 2 |
| Tracked folders feed tray, downloads ignored | `testTrackedFoldersCanFeedTheTrayWhenEnabled`, `testDownloadSuffixFilterIsPreserved` | VERIFIED |

## Area 5 — Live activities

All rows VERIFIED by named tests + honest labelling: download card
(`testSizeFormattingUsesBinaryUnits`, `testDisabledKeyPostsNothing`), BT battery
public-only (`testBluetoothBatteryParsingUsesOnlyPublicPropertyNames`),
keyboard-brightness correctly switchless + "Coming later — macOS does not expose
keyboard backlight brightness publicly" (`testKeyboardBrightnessReportsUnsupported…`),
recording indicator gated stop (`testScreenRecordingDetectionIsHintNotProofAndStopIsGated`),
Wi-Fi name Location-gated honest denial (`testDeniedPermissionCopyIsHonestAndOffersSettings`),
multi-activity primary+pills (`testPriorityPutsDownloadsRecordingAndApprovalsFirst`,
`testQueueCapsAtFour…`). Live-check candidates for Phase 4 smoke only — nothing unticked.

## Area 6 — Command Center

VERIFIED: layout×page metadata (`testLayoutAndPageMetadataAreComplete`),
`testEveryTileHasAnHonestCapability` + `testUnsupportedTilesAreLabelledNotSwitched`
(timers "No timer service in this build", brightness read-only + private-API note,
connectivity "Bluetooth needs a private API"). Needs only the Phase-4 popup live check.

## Area 7 — Capture studio

| Item | Evidence | Verdict |
| --- | --- | --- |
| Area/window capture (SCK) | `captureArea`/`captureWindow` implemented, geometry tested — **zero call sites; dead code** | PARTIAL → marquee + window picker in pass 2 |
| Markup arrow/box/text/highlight | `testArrowHeadSitsBehindTheTip…`, `testRectangleNormalises…`, `testHighlightBandHasMinimumThickness`, `testRendererKeepsImageSizeForEveryTool` | VERIFIED |
| Blur / pixelate | `testOnlyBlurStrokesContributeRegions`, `testPixelationBlockSizeHasAFloor` | VERIFIED |
| Copy / save / pin | wired in HUD (`ScreenshotHUDView:50-83`); needs only Phase-4 live check | VERIFIED |
| Screen recording MP4 + trim | writer/trim logic + permission-on-Start verified; **Start can never run**: display id resolved from `capture.catalog` which is empty until permission granted inside `start` → early bail | PARTIAL → pass 2 fix gate order |

## Area 8 — Meetings

| Item | Evidence | Verdict |
| --- | --- | --- |
| In-call controls | executors + 6 tests verified; **`settings.meetings.controls` defaults false and has NO Settings UI** → unreachable | PARTIAL → pass 2 adds the toggle |
| Detect active call | `testDetectsNativeZoomWindow…`, `testDetectsBrowserMeet…`, `testRunningProcessAloneIsNotClaimed…` | VERIFIED |
| Undrivable labelled | `testUnknownAndWebexAreLabelledNotControllableWithAReason` | VERIFIED |

## Area 9 — Media

AirPlay picker (Core Audio `AudioOutput.setDefault`), Spotify "Playing Next" honest
note (`testSpotifyQueueKeepsShortLabelAndAddsHonestDetail`), lyrics cache 0600 bounded
(`testCacheRoundTripWritesPrivateFileAndSafeKey`), unsynced fallback tag — all
VERIFIED. YouTube Music: correct "Coming later — no public API" text exists in
`MediaSourceSupport` but the store row renders a bare "Not in this build" instead —
store-row honesty fix in pass 2 (stays LATER).

## Area 10 — Droplets

| Item | Evidence | Verdict |
| --- | --- | --- |
| Pomodoro island countdown | `onTick` declared, never assigned → countdown never leaves its sheet | PARTIAL → pass 2 wires pill |
| Weather | `testWeatherParsesOpenMeteoAndRejectsGarbage`, `testWeatherCacheIsBoundedAndExpires`; location opt-in on enable | VERIFIED |
| Calculator | `testCalculatorPrecedenceAndErrors` (no eval) | VERIFIED |
| Window Snap | geometry tested; `snap()`/`handleDrag()`/`maximize()` never called | PARTIAL → pass 2 shortcut wiring |
| Voice Transcribe | `toggleRecording()` never called; no view | PARTIAL → pass 2 view + trigger |
| Action Ring | `show()` never called; `onSelect` unassigned | PARTIAL → pass 2 shortcut + actions |
| Emoji picker | `testEmojiSearchAndSkinTonesAreLocal` | VERIFIED |
| Quick Translate | no `#available`/import; on macOS 15+ shows "ready" while `translate()` can never output — inverted honesty | PARTIAL → pass 2 real gated impl |
| Camera mirror | session+preview verified; **no mirror transform** | PARTIAL → pass 2 mirror |
| Breather | scheduling tested; `onReminder` unwired — nothing notifies | PARTIAL → pass 2 notification |
| Batteries | public IOKit parsing tests; note: `start()` creates a timer even when disabled | VERIFIED (+ pass-2 timer gate) |
| Teleprompter | `testTeleprompterSpeedMath`, `testTeleprompterRateIsMonotonicInWPM` | VERIFIED |
| Text Capture | OCR + grouping tested; whole-display only, PDF page 1; marquee honestly labelled | PARTIAL → marquee built in pass 2 |
| Obsidian | vault containment incl. symlink/traversal rejection — `testVaultPathRejectsTraversalAbsoluteAndEmpty` etc. | VERIFIED |
| Cleaner | strict allowlist + confirm + no system files tested; **no Trash measured** | PARTIAL → pass 2 Trash |
| Toggleable in store | 15 toggles in Settings › Droplets tested; Timer/Calculator/Translate/Cleaner missing `DropletCatalog` rows | PARTIAL → pass 2 store rows |

## Area 11 — Integrations

| Item | Evidence | Verdict |
| --- | --- | --- |
| Finder Services | `NSServices` plist + `NSRegisterServicesProvider` + provider reads file URLs; `testServiceConfigurationConstantsMatchThePropertyList`, `testServiceExtractsOnlyRealFileURLs` | VERIFIED |
| URL scheme | `droppy-local` + strict parser, 5 commands, rejection tests | VERIFIED |
| MCP server | **Security: PASS × 4** — off by default (`?? false` + `testMCPServerIsDisabledByDefault`); binds `127.0.0.1` via `inet_addr` (`MCPLoopbackListener.swift:36`); per-launch `SecRandomCopyBytes` 32-byte token, memory-only, constant-time compare (`MCPProtocol.swift:126-139`), `-32001` reject, `testWrongTokenIsRejectedBeforeAnyToolRuns`; write tools gated `readOnly:false` → `onWriteApproval` → approval panel, deny/timeout proven (`testDeniedApproval…`, `testTimedOutApproval…`, `testApprovedWriteRuns`) | PARTIAL — loopback+security DONE; `startStdio()` never activated (no launch arg); approval surfaces as a floating panel while Settings copy says "in the notch" — pass 2 wires stdio + fixes copy |

## Area 12 — Clipboard

All VERIFIED incl. **encryption security: PASS × 4** — opt-in off by default
(`testEncryptionIsOptInAndMigratesBothWays`), AES-256-GCM key in Keychain only
(`SecItemAdd` + `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, no plaintext key
anywhere — grep-clean), round-trip/tamper/wrong-key tests, migration both ways,
lost-key keeps ciphertext. Rich text capture+paste, Maccy + Raycast real parsers
(read-only sqlite3 `-readonly` `.timeout` `-json` with kill switch) — all tested.

## Area 13 — Localization

Catalog exists: 45 keys, `sourceLanguage: en`, all have `pt` values + integrity tests.
**Two deeper problems the first pass missed:** (a) coverage ≈ 4–5% of ~933
user-facing literals; helper surfaces take plain `String` (CapsText, SSection, SRow,
IslandNavItem) rendering verbatim; (b) **the catalog is inert at runtime** —
`.process` ships raw `Localizable.xcstrings` JSON inside `DroppyApp_DroppyApp.bundle`;
verified on this host that `Bundle.localizedString`/`String(localized:)` return the
English fallback — nothing ever renders Portuguese today. Also locale is `pt`, not
`pt-PT` as required. PARTIAL — pass 2 ships `L10n` resolver + full extraction +
pt-PT + coverage test + language picker.

## Area 14 — Cloud share

| Item | Evidence | Verdict |
| --- | --- | --- |
| Zip-and-copy share sheet | `ShareLinks`+`LocalZipArchiver` real `/usr/bin/zip`, validated/unique destinations, tested; **but `ShareSheet` is instantiated only by its own `snapshot()` fixture — no presentation site** | PARTIAL → pass 2 entry point |
| Hosted part labelled | `HostedShare.label`/reason + `testHostedLabelIsHonestAndShowsNoFakeLink`, `testDefaultUploaderNeverProducesALink`, `testRequestHostedLinkNeverReturnsALink` | VERIFIED |

## Cross-cutting

- **Dead switches: 1 of 155 controls** — `settings.shortcuts.filter`
  (All/Assigned/Unassigned toolbar menu) reads only its own label. → wire or remove, pass 2.
- **Stale internal record** — `SettingsControlAudit.swift:50-55` still calls Wi-Fi
  network names `.comingLater` with false evidence (implemented now). → fix, pass 2.
- **Hotkey conflicts:** 6 findings — worst: **⌥Space Pulse blocks NBSP typing
  system-wide**; docs claim ⇧⌥Space while code registers ⌥Space (docs mismatch
  also ⇧⌘D vs ⌃⌥⌘D); Notes ⌘Z view-scoped overlaps Edit-menu ⌘Z; bare F-keys
  recordable without a system-key warning; target-app ⌘W/⌘D/⌘E low risk.
  → ⇧⌥Space default + proactive conflict copy + docs fix in pass 2.
- **LATER re-check:** DOABLE NOW → on-device Translation (`#available(macOS 15)`),
  interactive marquee (ScreenCaptureKit + Vision on macOS 14 floor), full extraction.
  STILL BLOCKED → keyboard-brightness HUD (no public API), browser playback metadata,
  Spotify true queue (needs account), hosted links (needs server), lock-screen
  widgets (private SkyLight), PROLED (no hardware), signing (needs Developer ID),
  paid droplets (owner scope).

## Untick summary

Unticked in `docs/PARITY_PLAN_2026-11-21.md` (DONE → PARTIAL): 5 launcher items,
9 transform items, tray folders + tray sync, capture area/window + screen recording,
meetings controls, YTM store-row honesty (stays LATER), 8 droplet items, MCP stdio,
share-sheet entry. Localization stays PARTIAL with the stronger finding (inert catalog).
Everything else VERIFIED — suite evidence cited per row above; security checks PASS.
