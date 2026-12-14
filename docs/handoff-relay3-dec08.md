# Relay 3 handoff — 2026-12-09

Branch/worktree: `relay3/droppy-ui-perf-dec08-retry1` in the T3 retry worktree. All work is local; nothing was pushed, no PR was opened or merged, and the installed `/Applications/Droppy Local.app` was not modified. The branch contains 29 relay3 commits ahead of `relay2/droppy-ui-perf-dec08` before this handoff commit. Overall diff at the time of writing: 356 files, +18,723/-17,493 lines; most binary additions are deliberate before/after snapshot evidence.

## Final gate results

| Gate | Result |
| --- | --- |
| `swift test` | **1,321 tests, 11 skipped, 0 failures** in 168.459 s (`/tmp/relay3-final-debug-test3.log`) |
| `swift test -c release` | **1,321 tests, 11 skipped, 0 failures** in 137.894 s (`/tmp/relay3-final-release-test2.log`) |
| `scripts/bundle.sh release` | passed; final optimized build completed in 283.81 s and produced `build/Droppy Local.app` |
| strict bundle signature | `codesign --verify --deep --strict` exit 0 |
| `git diff --check` | clean before each commit; final tree expected clean except this handoff/board update |
| `scripts/review-tray-move.sh pinned` | PASS, two isolated offscreen launches resolved the moved original, never activated |
| `scripts/review-tray-move.sh unpinned` | PASS, same result while staying unpinned |
| `scripts/review-tray-move.sh unpinned-gone` | PASS, both launches blocked missing content without previewing the replacement |

Snapshot evidence remains under `docs/snapshots/relay3/`; the UI passes rendered complete fixture sets rather than relying on simulator/screen captures.

## Item-by-item status

1. **Baseline — done.** `docs/measurements/relay3-baseline.md` records relay2's unchanged end state and relay3's starting point: optimized build 0 warnings; optimized tests 1,310/11/0; debug tests 1,310/11/1 because the 5,000-clip search took 506.774 ms against a 500 ms budget; controlled idle CPU mean 0.001785%; startup-ready 35.406 ms; open p95 9.87 ms/18.96 ms; 58 baseline snapshots. `docs/handoff-relay2-dec08.md` was filled with those real final numbers.

2. **SnapshotRenderer split — done.** The renderer is split by screen family (`SnapshotRenderer+Core`, `+Island`, `+Calendar`, `+Notes`, `+Agents`, `+ClipsFiles`, `+Settings`, `+Transform`, etc.). Baseline and after snapshot sets are under `docs/snapshots/relay3/`, including light/dark transform validation states. Final render runs reported complete sets (58/58 early, 60/60 after transform additions).

3. **Design system — done.** `934266228` finished the folder-by-folder migration. Views now use consolidated type/status/spacing tokens, stale/near-duplicate tokens were removed, and `DesignTokensTests` hard-fails on new hard-coded color literals or numeric font sizes in `Views/` outside the explicit exemption list. Evidence and migration details are in `docs/measurements/relay3-design-tokens.md` plus the token snapshot set.

4. **Calendar and Notes — done.** Event typography is quieter, notes use shared spacing/radius tokens, empty states remain explicit, and Schedule gained plain-arrow keyboard navigation. Focused tests passed 7/7. Snapshot drift was intentional and documented in `docs/measurements/relay3-calendar-notes.md` (notes list 17.87% because more content is visible; empty notes 2.24%; calendar day 1.71%).

5. **Settings second pass — done.** `SettingsComponents` and the lock/shortcuts/usage panes are split by responsibility, duplicate row text layout is shared through `SRowText`, and card/chip radii are centralized. Existing settings search was verified rather than duplicated. Focused Settings tests: 75/0 failures; five key panes rendered byte-identical where the pass was structural. See `docs/measurements/relay3-settings.md`.

6. **Transform/drop recipes — done.** `DropRecipesQuickView` is split into shell/run/recent/support pieces; validation messages are now scannable rows with clear action hierarchy; workflow radii are centralized. Focused visual/surface tests passed and light/dark validation snapshots were added. See `docs/measurements/relay3-transform.md`.

7. **ClipboardService split — done.** Capture, persistence, filtering/search and pasteboard concerns are separated with behavior-preserving tests. The split is recorded in `docs/measurements/relay3-clipboard-split.md`; subsequent cache work built on those seams.

8. **Clipboard memory and row reuse — done.** `docs/measurements/relay3-clipboard-memory.md`: retaining 24 large image thumbnails through the old path increased peak memory by **74.8 MiB**; the bounded thumbnail path on a 5,000-image history peaked at **19.6 MiB** in the focused debug proof and **15.5 MiB** in the final optimized suite (**-73.8%/-79.3%** versus the original 24-image probe; the probes are harness measurements, not exact like-for-like whole-app totals). Full images are still loaded only for explicit copy/paste. The hosted row proof inserted one clip into an 8-visible-row Classic list with **0 existing rows rebuilt** and exactly one inserted row build.

9. **Recipe-history and Basket probe splits — done.** `DropRecipeHistoryStorage` and `DropRecipeRelaunchProbe+BasketRoundtrip` are split by job. The storage/search/verification and roundtrip responsibilities now live in focused files rather than one large mixed file.

10. **UsageReport split/precompute — done.** Collection, aggregation and formatting are separated; aggregation has tests. The usage pane consumes precomputed presentation data rather than recomputing report rows in SwiftUI view bodies.

11. **NotchPanel split — done.** Window setup, interaction/hit-testing and geometry/animation are separated. The inclusive-edge `pointerHolds` behavior documented in AGENTS.md remains pinned, with tests scanning the split sources so future moves do not silently lose those guards.

12. **SessionLapReader split — done.** File reading and parsing are separated, parsing is fixture-tested in temporary folders, and reading is incremental rather than rereading whole logs each poll where the format permits.

13. **Large test-file split — done.** The named suites were split by behavior with shared fixtures while preserving coverage. The full-suite count rose from the 1,310 baseline to **1,321** because new regression/proof tests were added; no test was deleted or weakened.

14. **Timer audit/idle — done with honest noise caveat.** `docs/measurements/relay3-timer-audit.md` found no remaining fixed five-second hidden calendar timer: calendar refresh is adaptive (5 s expanded/60 s collapsed), panel pointer work is adaptive, one-shots are cancellable work items/tasks, and the unavoidable clipboard pasteboard tick is feature-scoped. Controlled idle mean CPU changed **0.00179% → 0.00115%**; footprint first **28.8445 → 28.5715 MiB**. Resident mean rose 74.442 → 81.6875 MiB and package wakeups rose slightly, but the document records the uncontrolled desktop/test noise and does not overclaim a power improvement.

15. **Old bug audit — done.** `docs/relay3-bug-audit.md` reread the 2026-11-17/18/20 audits, follow-ups and gap analysis. No previously confirmed defect remained reproducible. It lists the regression tests now pinning each area, including the two formerly “not changed” agent behaviors and the Settings close/reopen race. Focused regression proof: 160 tests, 0 failures.

16. **Accessibility second pass — partly done.** Basket chrome now exposes explicit VoiceOver labels/hints/selected state for undo-clear, close, drag-all and clear-after-drop. Existing `IslandAccessibilityTests` cover contrast, done/star, pin/pause/pager, clip state, speed/seek, suggested-due and handoff labels. Ten focused tests passed. A full physical VoiceOver/focus-order pass remains owner validation; I did not drive the real keyboard or VoiceOver.

17. **Localization — done.** The catalog now has **2,186 keys**, a net reduction of **101** from 2,287 before the cleanup. Across the cleanup commits 105 unused keys were removed and 4 new basket-accessibility keys were added; the first pruning commit alone removed 84 keys while adding those accessibility strings, and the exact audit removed the final 21 stale keys. `testCatalogHasNoUnusedKeys` scans exact Swift string literals and uses a residual source scan only for multiline/dynamic cases; the focused hygiene test passes in 9.69 s. The final full debug suite includes it green.

18. **Dead probes/code/settings keys — done, zero lines removed.** `docs/relay3-dead-code-audit.md` proves the pass3 keyboard probes are still linked evidence, live probe wrappers are referenced, all 36 `SettingsKey` constants are used, all bundled resources are referenced, and no zero-length/dead production type was found. Lines removed for this item: **0**, intentionally.

19. **Performance second look — partly done.** Clipboard search was the proven hotspot. Baseline focused benchmark: 5000-clip distinct passes **742.754 ms**, 1000 repeated reads **18.361 ms**, 1200-clip passes **12.420 ms**. After folding-cache key refinement: **363.574 / 10.862 / 10.056 ms**; final debug-suite confirmation **360.523 / 10.735 / 6.989 ms**; optimized-suite confirmation **310.358 / 8.312 / 4.891 ms**. Island open in a real isolated offscreen release app, 50 opens: p95 **3.14 ms** to opened and **7.89 ms** to first committed frame (`docs/measurements/open-latency-relay3-isolated.json`). Page-switch timing is honestly blocked: no existing script exposes a page-switch trigger, pager state is private SwiftUI state, and adding production-only probe surface just for a number was not justified. This is documented in `docs/measurements/relay3-performance-second-look.md`.

20. **Docs — done.** `AGENTS.md`, `README.md` and `docs/CHANGELOG.md` were updated for the relay3 layout/behavior, including clipboard architecture, token enforcement, split ownership and measurement/probe rules.

21. **Second pass/final gates — partly done.** I re-audited the riskiest second-pass edits (probe gating, localization scanning, search cache key correctness) and simplified the localization hygiene implementation after measuring it. The final debug suite, optimized suite, bundle/signature and tray gates are recorded above. I did not literally reread all 356 changed files line-by-line; that is stated honestly rather than claimed.

## Additional substantive work beyond the mechanical backlog

- Clipboard search document caching was further keyed by immutable clip identity plus editable tag rather than hashing every searchable string on every lookup. This is a real algorithmic reduction, not just a cache-size tweak.
- Open-latency probing was made fail-closed and isolated (`DROPPY_OPEN_PROBE=1`, validation log required, plus `DROPPY_OPEN_PROBE_ISOLATED=1` in isolated review), preventing accidental writes into real user state while preserving real-panel measurements.
- The localization scanner was rewritten away from substring false positives and then kept bounded after measurement, instead of weakening the catalog hygiene assertion.

## Owner follow-ups / honest limits

- Do not install or replace `/Applications/Droppy Local.app` without a separate owner decision.
- Physical VoiceOver, real keyboard focus order, Finder drag, fullscreen/Spaces/Stage Manager, sleep/wake and hotplug validation remain owner-run. I did not drive the real input devices or capture the full screen.
- Page switching needs a dedicated safe probe seam if a precise number is wanted. I recommend a test-only review route that hosts the real panel and posts scripted tab destinations in an isolated app rather than exposing production IPC.
- Controlled-idle process counters are noisy on a live desktop. CPU did not regress, but resident-memory/package-wakeup deltas should be rechecked in a quiet window before drawing power conclusions.
- Distribution signing/notarization/update hosting, uninstaller policy, private media/brightness APIs and other owner-decision items remain outside this relay, as documented in the bug audit.

## Files of record

- `docs/measurements/relay3-baseline.md`
- `docs/measurements/relay3-clipboard-memory.md`
- `docs/measurements/relay3-performance-second-look.md`
- `docs/measurements/open-latency-relay3-isolated.json`
- `docs/measurements/relay3-timer-audit.md`
- `docs/relay3-bug-audit.md`
- `docs/relay3-dead-code-audit.md`
- `/tmp/relay3-final-debug-test3.log`
- `/tmp/relay3-final-release-test2.log`
- `/tmp/relay3-tray-review.log`
