# Pass 3 regression — clipboard + notes (`pass3/reg-clips`)

Fresh-eyes hunt for pass-2 merge breakage in the clipboard, Clips, Notes,
Homework and persistence areas. Baseline: main `656ecc2` (pass-2 release, 729
tests, 1 skipped, 0 failures in debug and release). Worktree:
`/Users/ops/droppy-pass3-clips`, branch `pass3/reg-clips`. No app was quit and no
real pointer/keyboard or live pasteboard/iCloud data was used: verification is
`swift test` with isolated domains, named pasteboards and temp files only.

Suite after the fixes: **733 tests, 1 skipped, 0 failures** in debug **and**
release (729 baseline + 4 new `Pass3RegClipsTests`).

## Findings

### C-1 — Imported batch thrown away by the next file drop (FIXED)

- **Severity:** high — silent data loss; the import reports success and a sync
  merge marks the peer clip as seen, then both are evicted.
- **Location:** `Sources/DroppyApp/Services/ClipboardService.swift:358`
  (`trim`), before the fix; interaction with `importClips` at line 750 and
  `addFiles`/`addItem` at lines 255–281.
- **Evidence:** `importClips` appends imported clips at the tail of `items` so
  they keep their place on the page, but stamps them with the newest date. The
  pass-2 fix protected that batch only during the import call itself. `trim()`
  removed from the array tail, so the next unrelated `addFiles`/`addItem`
  (which inserts at index 0 and trims without `protecting`) deleted the freshly
  imported batch first while an older clip survived. Reproduced with a full
  history (limit 3), import of two clips, then one file drop: the two imports
  disappeared and a clip with an older date remained.
- **Fix:** `trim` now evicts the oldest clip **by `date`** instead of by array
  position; the existing `protecting` set still shields the current newcomer.
  Pinned clips remain exempt.
- **Test:** `Pass3RegClipsTests.testLaterFileDropKeepsTheImportedBatchAndEvictsTheOldestClip`.

### C-2 — Import dedup false positive across text and file clips (FIXED)

- **Severity:** medium — an incoming text clip is silently skipped when a file
  clip's `text` is the same path.
- **Location:** `Sources/DroppyApp/Services/ClipboardService.swift:768`
  (`importClips`), before the fix.
- **Evidence:** `hasSameContent` (line 37) defines a clip's identity as
  `type + text + filePaths`, but `importClips` deduped on `text` alone. A file
  clip at `/tmp/report.pdf` (type `.files`, `filePaths == nil`, `text` = path)
  caused an imported text clip of the literal string `/tmp/report.pdf` (type
  `.all`) to be dropped. Reproduced: `addItem(file clip)` then
  `importTexts([path])` returned `0` and left one clip.
- **Fix:** dedup key is now `type + \0 + text`, matching `hasSameContent`'s
  distinction. Importers and sync still produce text/code clips only, so this
  only stops file entries from swallowing text entries.
- **Test:** `Pass3RegClipsTests.testImportDoesNotSwallowATextClipWhoseTextIsAFilePath`.

### C-3 — Genuine imports/syncs of old demo strings deleted on relaunch (FIXED)

- **Severity:** medium — persistent data loss on every launch (and on the next
  save) for a small set of texts.
- **Location:** `Sources/DroppyApp/Services/ClipboardService.swift:622–629`
  (`loadItems`), before the fix.
- **Evidence:** earlier builds seeded three demo clips with details
  `"Terminal command"`, `"Design link"` and `"Study notes"` (confirmed in
  commit `b2f539c`). `loadItems` filtered by text alone with
  `detail != "Copied text"`, so a clip with the same text imported from Maccy
  (`detail: "Imported from Maccy"`) or merged from iCloud (`"From another Mac"`)
  was silently removed in memory on every launch. Reproduced: saving a clip
  with demo text and detail `"Imported from Maccy"` to `droppy.clipboard.v1`,
  then constructing a service — `items` was empty.
- **Fix:** match the exact seeded `(detail, text)` pair; a real copy
  (`"Copied text"`), an import, a sync or a pinned clip now survives.
- **Tests:** `Pass3RegClipsTests.testImportedOrSyncedDemoTextSurvivesRelaunch`
  and `testCopiedAndPinnedDemoTextsStillSurvive`.

### C-4 — CSV importer cannot keep a newline inside a quoted field (OPEN, low)

- **Location:** `Sources/DroppyApp/Services/Clipboard/ClipImporters.swift:127`
  (`parseCSV`).
- **Evidence:** `parseCSV` splits the whole string on `\n` *before*
  `splitCSV` understands quoting, so a quoted multi-line clipboard value is
  read as two clips. Maccy exports JSON and Raycast's main path is JSON or the
  read-only SQLite query; the CSV fallback is the only route that could hit
  this. It is a pre-existing limitation of the deliberately "minimal RFC 4180
  reader", not pass-2 merge breakage, and no test exercises it. Left OPEN
  rather than widening the importer's scope inside a regression lane.

## Checked, clean

| Area / concern | Evidence |
| --- | --- |
| Pass-2 merge diff in this area | `git diff 4e531e8^1 4e531e8` touched only `NoteReminders.swift`, `IslandClipboardView.swift`, `IslandNotesView.swift`, `TrayFileTile.swift` — all L10n wrapping plus the intentional "Share with Droppy…" entry point. No logic change in clipboard storage, sync or notes. |
| Drop order (dropdown → Clips) | `NSItemProvider.loadFileURLs` uses indexed slots (`FileActions.swift:260`), `ClipboardService.acceptDrop` preserves them, `addFiles` reverses and inserts at 0 → drop order at top. `RegressionTests.testClipsTakeDroppedFilesAndFlagMissingOnes` green. |
| Tray → Clips bucket routing | `ShelfPanel.acceptDrop` sends Notes drops to `NoteCapture` and everything else to `ClipboardService.acceptDrop`; closed notch sends clips. `NotchHUDView` closed-pill drop uses the same service. |
| File groups keep every member | `ClipboardItem.groupPaths` dedups paths and keeps groups ≥2; `hasSameContent` compares whole `filePaths`; copy/drag/share use all `fileURLs`; a group with a missing member refuses to copy. `ClipboardFileGroupTests` (10 tests) green. |
| Retention keeps pinned clips | `pruneExpired`, `trim`, `enforceSizeCap`, `clearAll` all exempt pinned clips. `Hunt1120ClipsTests`, `ClipsFeatureTests` green. |
| Size cap oldest-first + newcomer protection | `enforceSizeCap(protecting:)` and `newestIDs` keep the newest arrival/import batch; `ClipsFeatureTests` (7 tests) + `Hunt1120ClipsTests` cap tests green. |
| Sync watermark / `clipboard.sync.seen` | `readOthers` keys identity by millisecond+text, keeps exactly the peer's current identities, and never lets the legacy watermark decide newness; disable cancels queued write/merge tasks and invalidates the epoch. `ClipboardSyncLifecycleTests` + `Hunt1120ClipsTests.testSyncMergeKeepsPeerClipWhenHistoryIsFull` green. |
| Encryption toggle wired and honest | Settings binding calls `setEncryptionEnabled`; opt-in off by default, AES-256-GCM key in Keychain only, migration both ways, lost key keeps ciphertext and shows the notice. `ClipboardParityTests` encryption tests green. |
| Importers (JSON/CSV/SQLite) | Read-only argv (`-readonly`, `.timeout 2000`, `-json`), per-element legacy note decode, and Maccy/Raycast parsers covered by `ClipboardParityTests.testMaccyAndRaycastParsersAndDedupe`. |
| notes.db migration / corruption | Legacy import marker written in the same transaction, backup file 0600, per-element lenient decode, non-finite sortIndex cannot delete a row, every field round-trips. `NotesTests` (31 tests) green. |
| Homework local tasks | `localTasks.v1` decoded element by element; `HomeworkBoard` bucketing, tonight/due-soon math and quick-add parsing covered by `HomeworkScheduleTests` and `HomeworkTonightTests`. |
| UI states / new share entry point | `SharePanelController.shared.show(urls:)` exists and is called from both the Clips row menu and the tray tile menu; `ShareLinksTests.testSharePanelPresentsWhatTheCallSitesHandIt` green. Clips filters/search, empty state and drop hint all reachable. |

## Verification commands

```
swift test --filter Pass3RegClipsTests    # 4/4, 0 failures
swift test                                # 733 tests, 1 skipped, 0 failures (debug)
swift test -c release                     # 733 tests, 1 skipped, 0 failures (release)
```

Heavy-command lock, disk and memory preconditions were checked before each run;
the shared `/tmp/droppy-pass3-heavy.lock` was released after each.
