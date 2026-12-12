# Relay 8D handoff — 2026-12-12

Branch `relay8d/droppy-dec12`, continuing directly from `relay8c/droppy-dec11b` at `cb2d215b1`. Local commits only: no push, no PR, nothing installed, and `/Users/ops/droppy` is not updated by this thread.

Read first:

- `docs/handoff-relay8c-dec11.md` — R8C-1 through R8C-31 are complete; do not redo them.
- `docs/handoff-relay8-dec11.md` — R8-1 through R8-39 are complete; do not redo them.
- `docs/handoff-merge-main-into-relay8b.md` — merge direction and continuation guide. Main wins product/UI surfaces; relay's orthogonal accessibility, Dynamic Type, performance, cache and memory work sits on top as small patches.

Items are numbered R8D-1, R8D-2, … with evidence.

## Starting state

- Required start command: `git merge --no-edit relay8c/droppy-dec11b` returned **Already up to date**; `git status --short --branch` was clean on `relay8d/droppy-dec12`; `git log -10` began at `cb2d215b1 fix(usage): distinguish failed connections and render nine recovery and scale scenarios`.
- No `.agents/inbox/` directory exists in this worktree, so there was no inbox to read.
- Applied `/Users/ops/.prompts/20261212/droppy_carry.patch` with `git apply --3way`; the pre-application `git apply --check` was clean. Verification is recorded in R8D-1.
- Board: the `Codex relay8c solo` claim is marked released at 2026-12-11 23:26; relay8d claimed this branch/worktree in `.agents/board.md`.

## Items

- **R8D-1: relay8c carry-over applied, repaired and verified.** `/Users/ops/.prompts/20261212/droppy_carry.patch` applied cleanly with `git apply --3way`; nothing in the old worktree was modified. The carry was not assumed sound: the first full run exposed one real carry integration defect, a stale dead-control citation to renamed `SettingsLockAndShortcutsPanes.swift`; it now cites `SettingsLockScreenPane.swift`. No part of the split was dropped. Line-count evidence (before → after):

  | Split source | Lines |
  |---|---:|
  | `DropRecipesView.swift` | 4,920 → absent |
  | `DropRecipesWindowController.swift` | 3,429 → 123 |
  | `CLIProxyService.swift` | 1,633 → 255 |
  | `BasketWindow.swift` | 1,427 → 569 |
  | `IslandNotesView.swift` | 1,291 → 840 |
  | `IslandAgentsView.swift` | 1,239 → 642 |
  | `IslandClipboardView.swift` | 1,111 → 1,041 |
  | `AgentMonitor.swift` | 942 → 145 |
  | `IslandCalendarView.swift` | 938 → renamed/split as `IslandDayList.swift` (889) |
  | `UsageReport.swift` | 869 → 281 |
  | `SettingsComponents.swift` | 849 → 171 |
  | `DroppyDesign.swift` | 762 → 404 |
  | `SettingsLockAndShortcutsPanes.swift` | 745 → split as `SettingsShortcutsPane.swift` (652) + `SettingsLockScreenPane.swift` (96) |

  Destination seams now carry the extracted responsibilities: design controls/states/player bits/utilities (151/59/118/38), agent reading and rows (797/336/263), proxy client/store (1,020/360), usage reader (589), basket view/review (832/32), clip artwork (72), note rows (453), Settings row families (282/402), and Transform session/search/preview/report/status/summary/workflow/quick-view/section/relaunch-probe files (1,606/1,283/600/124/280/402/175/1,045/471/2,267). The full carried inventory is in `docs/relay8c-swift-inventory.md`.

  The carry also included two deliberate non-cosmetic changes that were verified rather than hidden in the file move: Transform Recent search still uses literal folded matching but now scans UTF-8 bytes with `memmem`, with a new Unicode/hidden-output-count regression test; and four load-sensitive layout benchmarks now report wall time while asserting current-thread CPU time, because preemption rather than app work had been failing them. Their explicit probe counters still fail main-thread filesystem access.

  Evidence: `swift build` green (host load 9.17/6.79/9.70). Focused final runs after the citation repair: core design/source-scan seams **38 tests, 0 failures**; proxy/usage/agent seams **36 tests, 0 failures**; Transform/Drop Recipe seams **137 tests, 2 skipped, 0 failures**; basket/notes/schedule/settings/clips seams **254 tests, 0 failures**. Logs: `/tmp/relay8d-focused-carry-1.log`, `/tmp/relay8d-focused-carry-transform.log`, `/tmp/relay8d-focused-carry-2-final.log`. Full suite after repair: **1,440 tests, 11 skipped, 0 failures in 187.142 s**; host load moved from 11.51/11.42/11.81 to 8.99/10.67/11.44. Log: `/tmp/relay8d-swift-test-carry-full2.log`.

- **R8D-2: Shortcuts pane split along composition and row-control seams.** `SettingsShortcutsPane.swift` **652 → 127 lines**; the extracted composition is `SettingsShortcutsPane+Content.swift` (**289**) and reusable row controls are `SettingsShortcutsPane+Rows.swift` (**240**). Only the row types now shared across those files lost `private` narrowness; they remain internal to the app module. Evidence: `swift build` green in 12.38 s; focused `ShortcutSettingsPaneTests|SettingsWiringTests|SettingsTests/testDeadControlAuditIsCompleteAndLabelled` **30 tests, 0 failures**. Log: `/tmp/relay8d-focused-shortcuts-split.log`.

- **R8D-3: CLI proxy client split by transport, enrichment and parser family.** `CLIProxyClient.swift` **1,020 → 337 lines**; enrichment is `CLIProxyClient+Enrichment.swift` (**196**), general auth/quota parsing is `+Parsing.swift` (**246**), provider-specific upstream parsing is `+ProviderParsing.swift` (**191**), and primitive/normalization helpers are `+ParsingSupport.swift` (**68**). `transport` remains private in the actor file; only methods/helpers that genuinely cross the new file boundaries became module-internal. Evidence: `swift build` green in 9.69 s; focused `CLIProxyParserFixtureTests|CLIProxyServiceTests|UsageReportTests|UsageScaleTests` **38 tests, 0 failures**. Log: `/tmp/relay8d-focused-cliproxy-split.log`.

- **R8D-4: UsageReader split by discovery/cache, transcript parsing and aggregation.** `UsageReader.swift` **589 → 282 lines**; JSONL parsing is `UsageReader+Parsing.swift` (**195**) and report aggregation is `UsageReader+Aggregation.swift` (**121**). No visibility widening was needed: parser needles and mutable buckets remain private inside their own seam. Evidence: `swift build` green in 17.52 s; focused `UsageReportTests|UsageScaleTests` **10 tests, 0 failures**. Log: `/tmp/relay8d-focused-usagereader-split.log`.

- **R8D-5: AgentActivityReader split by provider transcript family.** `AgentActivityReader.swift` **797 → 184 lines**; Claude parsing is `+ClaudeParsing.swift` (**149**), Codex parsing is `+CodexParsing.swift` (**142**), T3 parsing/querying is `+T3Parsing.swift` (**217**), and shared tail/redaction/cache helpers are `+ParsingSupport.swift` (**125**). Only provider entry points and genuinely shared parsing helpers became module-internal; line-tail parsers remain private to their provider files. Evidence: `swift build` green in 22.69 s; focused agent reader/store/page suites **36 tests, 0 failures**. Log: `/tmp/relay8d-focused-agentreader-split.log`.

- **R8D-6: Island day list split into shell, strips and rows.** `IslandDayList.swift` **889 → 286 lines**; notes/now-next/done strips are `IslandDayList+Strips.swift` (**295**) and category chips/section rows are `IslandDayList+Rows.swift` (**317**). Layout constants and the two pieces of view state shared by those extensions are module-internal; row/strip implementation helpers remain private to their seam. Evidence: `swift build` green in 10.77 s; focused schedule/today suites **46 tests, 0 failures**. Log: `/tmp/relay8d-focused-daylist-split.log`.

- **R8D-7: Clips render guard measures main-thread CPU, not preemption.** `ClipLocateOriginalTests.testConfigurePanelAndNoRenderScrollRegressionWithMissingClips` now uses `LayoutTimer` and asserts CPU time, matching the relay8c layout-benchmark policy. The decisive anti-regression proof remains the explicit zero-main-thread probe counter; the CPU budget catches real synchronous layout work without failing merely because a loaded host preempted the test thread. Evidence: the first post-split full run failed this test only on wall time (**620.9 ms wall** under load averages **5.87 10.54 12.03**); after the fix the focused test passes with **New clipboard 326.0 ms wall / 259.1 ms CPU** and **Classic 96.9 ms wall / 91.9 ms CPU**. Log: `/tmp/relay8d-focused-clip-timer.log`.

- **R8D-8: Find in Recent split by lifecycle, scope, rows, Basket selection and labels.** `DropRecipeRecentSearchView.swift` **1,283 → 335 lines**; lifecycle/indexing is `+Lifecycle.swift` (**117**), empty/job-scope/remainder presentation is `+JobScope.swift` (**268**), result rows are `+Rows.swift` (**291**), verified-output selection is `+BasketSelection.swift` (**252**), and small labels/tints are `+Presentation.swift` (**54**). This follows the proven relay extraction seam, adapted to the current merged UI rather than copied back wholesale; members shared by the extensions are module-internal while the view itself remains internal to the app module. Evidence: `swift build` green in 15.32 s; focused Drop Recipe suites **137 tests, 2 skipped, 0 failures**. Log: `/tmp/relay8d-focused-recentsearch-split.log`.

- **R8D-9: DropRecipeSession split along the proven workflow seams.** `DropRecipeSession.swift` **1,606 → 429 lines**; Basket/file-tray review is `+BasketReview.swift` (**219**), staging/draft/transfer coordination is `+Staging.swift` (**254**), durable multipart remainders are `+Remainders.swift` (**228**), retry preparation is `+RetryPreparation.swift` (**149**), execution is `+Run.swift` (**177**), history removal/reveal actions are `+HistoryActions.swift` (**165**), and native pickers are `+Pickers.swift` (**35**). Stored workflow state remains in the core class because Swift extensions cannot declare stored properties; published/private coordination members used by those extensions are module-internal, matching the proven relay extraction. Evidence: `swift build` green in 26.94 s; focused Drop Recipe suites **137 tests, 2 skipped, 0 failures**. Log: `/tmp/relay8d-focused-session-split.log`.

- **R8D-10: Quick View split into shell, Run, Recent and support cards.** `DropRecipesQuickView.swift` **1,045 → 314 lines**; the Run tab is `+Run.swift` (**102**), Recent batch inspection is `+Recent.swift` (**434**), and shared warning/recipe/setup guidance cards are `+Support.swift` (**216**). State and small computed dependencies shared across those extensions are module-internal; the view remains app-module internal. Evidence: `swift build` green in 10.67 s; focused Drop Recipe suites **137 tests, 2 skipped, 0 failures**. Log: `/tmp/relay8d-focused-quickview-split.log`.

- **R8D-11: Drop Recipe relaunch probe split by verification scenario.** `DropRecipeRelaunchProbe.swift` **2,267 → 207 lines** and is now only launch setup, menu-open measurement and a phase dispatcher. Scenario families are `+BasketEvidence.swift` (**152**), `+BasketReview.swift` (**244**), `+BasketAdd.swift` (**135**), `+SearchAndReceipt.swift` (**445**), `+FileTrayDraft.swift` (**158**), `+DraftRecovery.swift` (**139**), `+OriginalRelaunch.swift` (**155**) and `+InterruptionRecovery.swift` (**303**). The multipart Basket roundtrip is further split into dispatcher/report writing (**43**), seeding (**73**), first process (**66**), resume orchestration (**142**) and job/evidence validation (**399**). This was carved from the current merged probe rather than copied from the pre-merge blueprint; extracted probe functions are explicitly `@MainActor` because they no longer sit lexically inside the actor-annotated enum. Evidence: `swift build` green in 5.89 s; focused Drop Recipe suites **137 tests, 2 skipped, 0 failures**, including the two-process relaunch, Basket roundtrip, interruption and evidence probes. Scale output in that run was host-contended (`run_30_items_ms=1603.7` at load averages about **9.36 7.79 8.76** versus about 156-206 ms in the immediately preceding quieter focused runs) and is recorded as load noise, not a split regression. Log: `/tmp/relay8d-focused-probe-split.log`.

- **R8D-12: Settings Usage split into quota accounts, local-report sections and rows/actions.** `SettingsUsagePane.swift` **1,304 → 306 lines**; provider/account quota presentation is `+Accounts.swift` (**377**), local activity sections are `+Sections.swift` (**310**), and quota rows/generic report rows/export/connect/reload actions are `+RowsAndActions.swift` (**328**). Shared pane state and helper members used across the extensions are module-internal; `ProviderGroup` is module-internal because Swift cannot use a file-private parameter type in cross-file extension methods. Evidence: `swift build` green in 5.35 s; focused Usage/Settings suites **146 tests, 0 failures**. Log: `/tmp/relay8d-focused-settingsusage-split.log`.
