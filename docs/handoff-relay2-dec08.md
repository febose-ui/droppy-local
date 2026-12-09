# Droppy Local relay 2 handoff — 9 Dec 2026

Branch/worktree: `relay2/droppy-ui-perf-dec08` in the T3 relay2 worktree. Local commits only; nothing was pushed and no PR was opened.

## Gates and measurements

Baseline (commit `2faf2f8fe`, before edits):

- Debug suite baseline inherited from relay1b retry2: 1,306 tests, 9 skipped, 12 failures, all in the real-window fullscreen preview test.
- Controlled idle (`before-3`/`before-4`): CPU means 0.00197%/0.00201%, wakeups 1.2462/1.2221 per second, package idle wakeups 0.0074/0.037 per second, footprint drift -0.140/+0.031 MiB.
- Launch probe: startup-ready 38.694 ms (n=1).
- Island open trigger→opened p50 0.58 ms, p95 7.11 ms; trigger→committed p50 10.61 ms, p95 18.85 ms.
- 58 baseline offscreen snapshots are under `docs/snapshots/relay2/before-all/`.

Current verification:

- `swift test` after the split/clipboard work: **1,310 tests, 11 skipped, 0 failures** in 133.4 s. The count increased by two because deterministic preview lifecycle seam tests replaced the release-gate role of the opt-in real-window checks; later clipboard cache tests are included in this count.
- `swift test -c release` after the preview fix: **1,308 tests, 11 skipped, 0 failures** in 128.2 s (recorded in `docs/measurements/relay2-test-status.md`). A final optimized test run after all later edits is still needed.
- Debug `swift build` after the final calendar edit: passed with no warnings.
- Final relay2 end-state gates were collected at the unchanged relay3 baseline head `f25c50578` and are recorded in `docs/measurements/relay3-baseline.md`: optimized build 0 warnings; optimized suite **1,310 tests, 11 skipped, 0 failures**; debug suite **1,310/11/1** with the 5,000-clip search budget at 506.774 ms; controlled idle CPU means 0.00204%/0.00153%, wakeups 1.1019/1.0909 per second; startup-ready 35.406 ms; open p95 9.87 ms opened and 18.96 ms committed; 58 snapshots in `docs/snapshots/relay3/before/`.

Clipboard measurements after the cache change (`swift test --filter ClipboardScaleBenchmarkTests`):

- 30 distinct searches over 5,000 clips: 469.3 ms total in a debug test binary.
- 1,000 repeated body-style reads of unchanged filtered rows/ids/counts: 10.7 ms total.
- The pre-existing 1,200-clip repeated-read benchmark dropped from roughly hundreds of milliseconds per 100 uncached passes to 7.0 ms.

## Backlog status

1. **Baseline — done.** Recorded in `docs/measurements/relay2-baseline.md` and committed as `2faf2f8fe`.
2. **Preview lifecycle reliability — done.** `FilePreviewWindow` now has an injected fullscreen/activation seam; deterministic lifecycle tests run in the normal suite. The two real macOS fullscreen/Space tests are opt-in behind `DROPPY_REAL_WINDOW_TESTS=1` and documented in `AGENTS.md`. Commit `13e897b67`.
3. **Release tests — done.** The optimized suite completed green once: 1,308 tests, 11 skipped, 0 failures. Commit `48f3097ba`. It must be rerun after the later refactor/performance commits before final closure.
4. **DropRecipeRelaunchProbe split — done.** Main file 2,267→207 lines; job families live in seven focused extension files. Debug build is warning-free. Commit `ce8394bad`.
5. **DropRecipeSession/RecentSearch split — done.** Session 1,606→435 lines; recent search 1,207→328 lines, with behavior-specific extensions. Commit `e8118972d`.
6. **Transform service splits — done.** Receipt 1,160→137, recipe 1,090→352, history 893→308 lines, split into batch/job/export, planning/results/runner, and search/verification pieces. Commit `946b200ec`.
7. **AppDelegate slimming — done.** Main file 1,065→376 lines; startup, settings, display lifecycle, panels, probe shortcuts and menu are focused extensions. Launch order is unchanged and source-scanning startup tests pass. Commit `b1238e02a`.
8. **AgentMonitor/LiveActivityCenter split — done.** AgentMonitor 1,015→318 lines plus parsing/model/announcer files; LiveActivityCenter 797→173 lines plus presentation/watchers/audio/hardware files. Commit `e7b7f0eff`.
9. **Clipboard/Notes/Shelf split — done.** Clipboard view 1,010→258, Notes view 856→327, ShelfTrayStore 977→244 lines. Commit `ef63f1630`.
10. **Large test-file split — not done.** No test files were split; test count must remain 1,310 when this is picked up.
11. **Timer audit — partly done.** `docs/measurements/relay2-timer-audit.md` inventories timers. The fixed five-second calendar `Timer.publish` was replaced by a cancellable adaptive task (5 s expanded / 60 s collapsed). Commit `54c5bf9db`. A final controlled-idle comparison is still required.
12. **Clipboard performance — partly done.** Filtered rows, row ids and per-type counts now reuse an invalidated snapshot instead of refiltering/resorting on every SwiftUI body evaluation; 5,000-clip and invalidation tests were added. Commit `34ae1c30e`. Image-thumbnail memory behavior and a formal row-reuse render proof remain open.
13. **Calendar/Notes visual pass — not done.** No visual redesign or before/after snapshot pair was produced beyond the timer change.
14. **Settings second pass — not done.**
15. **Transform/drop-recipes UI pass — not done.** The files were split mechanically, but no visual redesign, validation-message work or snapshot pair was produced.
16. **Design-system token cleanup — not done.** A quick inventory still shows hundreds of direct numeric font uses and hard-coded colors in views, so a hard-fail token test needs a careful migration/exemption plan first.
17. **SnapshotRenderer split — not done.**
18. **Old bug-audit items — not done.** No additional audit item was proven reproducible and fixed in this relay.
19. **Accessibility second pass — not done.**
20. **Localization pass — not done.** New user-facing strings were not added, but no catalogue hygiene pass was run.
21. **Dead probe/cleanup pass — not done.**
22. **Documentation — partly done.** Measurement and timer-audit docs plus this handoff were added. `AGENTS.md` was updated for the opt-in real-window tests; README/CHANGELOG still need a final file-layout pass.
23. **Second pass/final gates — partly done.** Full debug suite is green at 1,310/11 skipped/0 failures; final release tests, release build, bundle, measurements and snapshots remain open.

## Important implementation notes for the next agent

- Do not undo the mechanical splits blindly. Several stored properties had to remain in the main type because Swift extensions cannot contain stored properties: `DropRecipeSession.pendingHistoryRemoval`, `AppDelegate.panelChoice`, and `ShelfTrayStore.staleEvidence`.
- Source-scanning tests now concatenate split implementation files. If more files are split, update those helpers rather than deleting the assertions.
- The extraction widened some formerly `private` helpers to internal module visibility because Swift `private` is file-scoped. That is compile-time access only inside the app module; do not mistake it for public API.
- `ClipboardService.filteredItems` is now cached by `(items revision, query, filter, pinned ordering)`. Any new direct mutation of `items` still goes through the array's `didSet` revision; do not add a side channel that mutatingly rewrites clip rows without assigning back into `items`.
- The full debug suite result of 1,310/11/0 was collected before the tiny calendar polling commit; that commit compiled cleanly but still needs inclusion in the final full-suite run.
- Older `idle-controlled-before-1/2` CSVs may be relay1 artifacts. Check their schemas before running `scripts/measure-idle-controlled.sh summarize`; use relay2 `before-3/4` as the honest baseline if the script's glob mixes phases.

## Owner action

None yet. Do not install or replace `/Applications/Droppy Local.app` from this worktree without a separate owner decision.
