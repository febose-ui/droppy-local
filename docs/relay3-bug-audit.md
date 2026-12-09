# Relay 3 bug-audit reread — 2026-12-09

Scope: reread `docs/bug-audit-2026-11-17.md`, `docs/bug-audit-2026-11-18.md`, `docs/bug-audit-2026-11-18-followups.md`, `docs/bug-hunt-2026-11-20.md`, `docs/bugfix-review.md`, and `docs/GAP_ANALYSIS.md`; compare every recorded defect or audit follow-up with current source and tests. This is a regression audit, not a new line-by-line certification.

## Result

No previously confirmed defect was found still reproducible in this worktree. The items that the older documents explicitly marked as fixed now have named regression coverage, and the two behaviour concerns recorded as “not changed” in the 2026-11-18 agent audit are also fixed in current source:

- `AgentAnnouncer.next` marks only the waiter it actually announces. `AgentsPolishTests.testAnnouncerGivesEverySamePollWaiterItsTurn` proves a second same-poll waiter gets the next turn instead of being silenced.
- `IslandAgentsView.tool(of:)` now falls back through the hook session kind to `sessionTool`, so hook-only rows can be handed to the correct agent instead of producing a nil exclusion.

The Settings close/reopen race listed in later audit notes is covered as fixed behavior by `SettingsWindowLifecycleTests.testImmediateReopenBeforeDeferredCloseCleanupUsesReplacementAndKeepsModel` and `testStaleCloseCleanupCannotDetachReopenedWindow`: cleanup is tied to the closed window object and cannot detach the replacement.

## Regression proof by audit area

| Area | Current proof |
| --- | --- |
| Probe wrappers and clipboard retention | `ClipsAuditTests` covers count/bytes positional handling, `dragBoard`, and presentation-time expiry without a new idle timer. |
| Clipboard ordering, groups, RTF, encryption, and copy-back | `DropAutomationTests`, `ClipboardFileGroupTests`, and `ClipboardParityTests` cover ordered multi-file capture, file identities, sanitized bounded RTF with plain fallback, and opt-in encryption migration/tamper behavior. |
| Clipboard sync | `ClipboardSyncLifecycleTests` and `SettingsWiringTests` cover cancellation, epoch/merge ordering, watermarks, and one-time import of older clips. |
| Notes persistence and focus | `NotesTests` covers duplicate legacy identities, damaged scalar fields, unencodable values, invalid dates, capture ordering, and keeping the island open when focus moves. |
| Basket/file actions | `BasketAuditTests`, `BasketFeatureTests`, and `TrayRelinkHarnessTests` cover failed protected copies, placeholders, relinks, missing/replaced files, clear/copy races, and exact identity behavior. |
| Agents | `AgentsAuditTests`, `AgentBoardTests`, `AgentHookInstallerTests`, and `AgentsPolishTests` cover running-command status, hook matcher/timeout validation, disconnect repair, announcement batching, redaction, and board state. |
| Settings/window lifecycle | `SettingsTests`, `SettingsWindowLifecycleTests`, and `PanelStateAuditTests` cover malformed values, import atomicity, settings transfer, close/reopen cleanup, and encrypted-history panel state. |
| Schedule/meetings | `SchoolAuditTests`, `MeetingLinksTests`, and `MeetingsTests` cover reviewed calendar/homework invariants and explicit-only HTTPS meeting joins. |
| Island shell | `DropAutomationTests`, `Pass4Tests`, `Pass5Tests`, `ResponsivenessTests`, `MotionPolishTests`, and `BugHistoryAndInvariantProofsTests` cover inclusive hit-testing, hover width, hidden-pill reopen rules, and geometry invariants. |
| Market/media lifecycle | `MarketLifecycleTests`, `MediaLifecycleTests`, and `RegressionTests` cover cancellation, partial quotes, invalid numbers, empty playback recovery, and source-switch volume races. |

## Gap-analysis dispositions rechecked

Already implemented in current source and therefore no longer open as bugs: protected-copy containment, atomic settings-import validation, misleading-control removal, transport accessibility and Reduce Motion, release notes, duplicate-drop handling, Quick Look/sharing, media-permission recovery, multi-file clipboard groups, meeting joins, idle clipboard expiry on presentation, sanitized RTF, and opt-in encrypted clipboard history.

Still open but not reproducible defects in the sense of the bug audits: distribution signing/notarization/update hosting, uninstaller/data-retention policy, direct paste/accessibility workflow, group-selection shelf design, universal private media/brightness APIs, system notification mirroring, first-run redesign, light-mode redesign, and owner-run physical validation (Finder drags, real shortcuts, VoiceOver speech, fullscreen/Spaces/Stage Manager, sleep/wake, hotplug). These require owner decisions or physical validation and must not be silently “fixed” by an agent.

Recorded engineering follow-ups rather than user-visible reproducible bugs: clipboard history persistence still JSON-encodes the in-memory history on the main actor; file-backed incremental storage is a feature-sized performance design, not a correctness regression. Clipboard sync write failures are not surfaced as a dedicated UI state. Those are carried into the performance/pass-2 review rather than represented as fixed here.

## Focused verification

Focused regression suites were run after the reread: 160 tests, 0 failures, 0 skipped in the selected bug-audit regression filter. No test was skipped, deleted, or loosened for this audit.
