# Bug-audit follow-ups — 2026-11-18 (evening)

## Scope

Continuation of [bug-audit-2026-11-18.md](bug-audit-2026-11-18.md). That pass
merged as PR #6; main then gained the Step 2 features (PRs #13–#15: Homework
Tonight, Basket drag-all/clear-after-drop, Clips size cap). This pass works
from the latest main (`78d6e10`) on `fix/audit-followups-2026-11-18` and fixes
the defects the morning audit **confirmed but recorded as not fixed**, plus
one sibling of a recorded defect found by tracing the same pattern. Each fix
carries a regression test written and run red first; no existing test was
skipped, deleted or loosened (one test was rewritten in place to pin the same
intent through the new flow, noted below).

Also reviewed: the three Step 2 feature diffs (`1b6e445`, `7e7fbc5`,
`da9f4a2`), the least-reviewed code on main. No confirmed defect found there:
the tonight filter's midnight bound and chip-off-at-zero, the drag-all
assembly (distinct, existing, non-failed, stable order) and copy/move-only
delivery predicate, and the size cap's newcomer protection (`touched` keeps
the clip id), pinned exemption and own-image-only deletion all check out
against their tests and source.

## Baseline

- `swift test` on main before fixes: **410 tests, 1 skipped, 0 failures**.
- The one skipped test is the existing opt-in idle benchmark.

## Confirmed defects and fixes

Priority: P0 crash/data loss/hang, P1 wrong behaviour, P2 polish/hardening.
IDs continue the morning audit's sequence.

| ID | Priority | Defect | Fix / coverage |
| --- | --- | --- | --- |
| A-13 | P2 | `DroppyStore.addNote` derived the new note's `sortIndex` from `notes.map(\.sortIndex).max() + 1` with no finite guard (recorded by Area 2 as hardening). A non-finite value from an unsaved source poisoned every later note: unencodable, and it breaks ordering. Lenient decoding already keeps such values off disk; this closes the programmatic door. The other derivation sites (`moveNote`, `NotesDatabase` renumber) use array indices and are finite by construction. | The max is taken over finite values only. `NotesTests.testAddNoteDoesNotInheritANonFiniteSortIndex` (infinity and NaN). |
| A-14 | P2 | `IslandAgentsView.tool(of:)` resolved a hook-only row's tool through `AgentKind.displayName`, which is sentence text, not the tool's raw value: "Cursor" ≠ "Cursor Agent", "Copilot" ≠ "Copilot CLI", "Agent" matches nothing. The Hand-to chooser's `excluding:` filter was nil for those rows, so it could offer handing an agent's work back to the same tool (recorded by Area 4). | `AgentKind.sessionTool` maps every kind the monitor knows; `.other` maps to nil. The view uses it. A no-caller grep confirmed this was the only displayName→Tool conversion. `AgentsAuditTests.testHookKindResolvesToTheMonitorToolForHandOff`. |
| A-15 | P2 | `RevisionSource.load` stamped `lastLoaded` before reading, so a transient sqlite3 failure cached an empty deck snapshot for the whole 60 s window (recorded by Area 5 as a judgment call). | `StudyEnhancedStorage.readValues` now reports read success separately from the values (`values` stays as a wrapper for other callers); only a successful read starts the cache clock, a failed one keeps the last good snapshot and retries on the next call. `RegressionTests.testRevisionRetriesAfterAFailedReadInsteadOfCachingEmptiness` (damaged file → repair → immediate pickup; a good read still caches). |
| A-16 | P1 | `AgentAnnouncer.next` marked **every** simultaneously waiting agent as announced while returning only the first, and `AgentMonitor.apply` fed it only *newly* waiting sessions — so a second approval arriving in the same poll was never announced at all (recorded by Area 4 as needing its own pass). | The announcer marks only the agent it announced; `apply` passes every waiting session each poll, so the second waiter gets its turn on the next poll (3–10 s later, each with its own 3 s pill). The per-agent five-minute repeat clock is unchanged and now actually applies to persistent waits, as its documented contract and existing test already assumed. Launch stays quiet: first-load waiters are seeded via `markWaiting` without announcing. The now-unused `newlyWaiting` helper was removed after a no-caller grep; `AgentsPolishTests.testNewlyWaitingSessionsAreAnnouncedOnce` was rewritten in place to pin the same intent ("announced once, still waiting isn't news") through the announcer. New: `testAnnouncerGivesEverySamePollWaiterItsTurn`, `testTwoApprovalsInTheSamePollBothReachThePill` (observes the real Live Activity posts), `testWaitingAtLaunchIsNotAnnounced`. |
| A-17 | P2 | `ClipboardSync` storage writes used `try?` throughout, so a persistently failing sync (iCloud Drive off, full disk, unwritable folder) was invisible (recorded by Area 1). | `ClipboardSyncStorage.write` returns whether the file was written; the real file storage uses do/catch instead of `try?`. `ClipboardSync.writeProblem` publishes the failure sentence until a later write succeeds (cancelled writes are superseded on purpose, not failures). Settings › Clipboard shows a `SyncProblemNotice` under the sync toggle while sync is on and the last write failed — an honest notice, not a control, in the `SComingLaterNotice` visual language. `ClipboardSyncLifecycleTests`: `testAFailedSyncWriteIsVisibleUntilItSucceeds` (failing fake storage), `testRealStorageWriteFailureIsVisible` (real storage, parent path is a file), `testSyncProblemNoticeRenders` (offscreen ImageRenderer, as MediaRecoveryRow is covered). The two existing fake storages were updated for the protocol's return type; their assertions are unchanged. |
| A-18 | P1 | Sibling of A-15, found by tracing the pattern: `TimetableSource.reloadIfNeeded` also stamped `lastLoaded` before reading, and a failed sqlite3 run (WebKit holding the lock past the 1 s timeout) set `available = false, events = []` for the whole 20 s window — wiping a good timetable and pushing CalendarService into its EventKit fallback over a transient lock. | Same shape as A-15: the query reports success, a missing file is a real absence (StudyEnhanced not installed) while an existing-but-unreadable file is a failure; a failed read keeps the last good timetable and retries next call, only a successful read starts the cache clock. `reloadIfNeeded(maxAge:)` gained the injectable window RevisionSource already had (production callers keep the 20 s default). `RegressionTests.testTimetableSurvivesATransientReadFailureAndRetries` (good → corrupted → repaired, with `maxAge: 0`). |

Also fixed while integrating: a Swift 6 concurrency warning the Step 2 size-cap
commit left on main — `SettingsKey.sizeCapMB` aliases `ClipboardService.sizeCapKey`
from a nonisolated context. The constant is now `nonisolated`, like its
neighbour `copiedImageDetail`; no behaviour change, and the release build is
warning-free again.

## Still open (unchanged from the morning audit)

- `ClipboardCaptureReader` whole-string storage and main-thread `saveItems()`
  encoding: needs file-backed storage (feature-sized, breaks copy-back
  fidelity if truncated).
- The closed pill's next-event wing showing Tutor Time while Schedule hides
  it: owner decision.
- Physical-input, permission-prompt, signing/notarization and live
  multi-Mac sync checks remain owner-run, as in the morning audit's Limits.

## Verification

_(lead-run; the one skipped test is the existing opt-in idle benchmark)_

| Step | Result |
| --- | --- |
| Baseline `swift test` (main, before fixes) | **410 tests, 1 skipped, 0 failures** |
| Final `swift test` (debug) | **420 tests, 1 skipped, 0 failures** |
| Final `swift test -c release` | **420 tests, 1 skipped, 0 failures** |
| `scripts/bundle.sh` + `codesign --verify --deep --strict` + `git diff --check` | pass |
| Warning count in either build | 0 |

Net new regression coverage: +10 tests across `NotesTests`,
`AgentsAuditTests`, `AgentsPolishTests`, `RegressionTests` and
`ClipboardSyncLifecycleTests` (one existing test rewritten in place, none
removed).

## Limits

- No physical pointer/keyboard input, no owner-app control, no changes to
  the owner's hook configuration; tests used temporary folders, named
  pasteboards and `TestDefaults` domains only.
- The announcer's pill posts were observed through `LiveActivityCenter`'s
  published state in-process, not on a rendered notch.
- The sync notice was rendered offscreen; the live Settings window with a
  real failing iCloud folder was not exercised (needs the owner's iCloud).