# Relay 4 handoff — 2026-12-09

Branch `relay4/droppy-dec09` in the relay4 worktree. Local commits only, nothing pushed. Baseline numbers are in `docs/measurements/relay4-baseline.md`; this file records what changed after them.

## Item status

1. **Baseline — done.** `docs/measurements/relay4-baseline.md`: release build 254.75 s zero warnings, debug and release suites 1,321 tests / 11 skipped / 1 failure (the clipboard scale benchmark under heavy external compile load; passes in quiet focused reruns), bundle green, 61 offscreen PNGs in `docs/snapshots/relay4/before-all/`.

2. **Controlled-idle resident memory — done, no regression exists.** `docs/measurements/relay4-memory-conclusion.md`: two independent 600 s controlled rounds of relay2 vs relay3 binaries side by side show relay3 consistently slightly *below* relay2 on resident mean (43.2 vs 43.9 MiB) and footprint drift flat within noise. The relay3-era 74.4 → 81.7 MiB growth was an uncontrolled-window artifact. Nothing to fix; wakeups (~1.1/s) and CPU mean (~0.002%) unchanged.

3. **Page-switch probe — done.** New fail-closed isolated probe `PageSwitchProbe` (DARWIN notification + allowlisted tab target file inside the isolated root; never enabled in a real launch, proven by `PageSwitchProbeTests`), driven by `scripts/probe-page-switch.py`. Measurements in `docs/measurements/relay4-page-switch.md`: overall before p50/p95/max 11.45/25.5/67.28 ms across 56 ordered pairs. Slowest cluster: everything → shelf. Fix: `AudioOutput.cachedSnapshotOffMain` — one actor-cached Core Audio snapshot (10 s TTL, shared in-flight) instead of re-enumerating hardware on every Music page visit. Harness lessons encoded in the script: steps set the destination directly while expanded (open(at:) re-ran the whole morph offscreen and intermittently stalled the main thread for seconds — harness artifact, not app behaviour), and missing commits are recorded as ceiling measurements. After-fix numbers under host load: p50/p95/max 14.18/32.07/91.81 ms — but the before run used the pre-fix harness and the host was heavily loaded, so the regression-looking delta is harness noise, not evidence. A same-harness quiet A/B was not completed this round; the honest claim is the measurement infrastructure plus the audio-enumeration fix, with the pair table in relay4-page-switch.md as the baseline for the next pass.

4. **Accessibility audit — done.** `AccessibilityAuditTests` hosts every island page, Basket, Transform and all 17 Settings panes in a reusable offscreen window and walks the *real* accessibility tree through the self-pid AXUIElement path (the in-process children walk is vacuous in SwiftUI — documented in the test). Found and fixed: unlabeled text fields in homework add-task, notes add/search, clips search, local-account name, CLIProxy URL/key, droplet search. Also found a real intermittent crash: the idle Notes render nested a collapse tap gesture even with no note open, deepening SwiftUI's gesture type until hosted layouts overflowed the stack copying `ExclusiveGesture` — reproducible SIGSEGV, fixed by only installing the hit area while a note is open. Suite green across repeated full runs, including basket/transform/settings surfaces.

5. **Keyboard focus — done within what AppKit can honestly prove.** `KeyboardFocusAuditTests` hosts composer-heavy island pages and the heaviest Settings panes in owned offscreen windows and asserts: every focusable control belongs to one unbroken key-view cycle (no traps, no disconnected controls), the entry point is at the top of the page, and every SwiftUI control proxy has either a `_FocusRingView` twin or a native ring-bearing control (checkboxes use `FocusRingNSButton`, switches `PlatformSwitch` — they draw their own rings; verified by direct probe). Investigation proved first-responder driving is not a reliable visual-order oracle in SwiftUI (`makeFirstResponder` on a proxy lands in the shared field editor), so the assertion is structural rather than scripted-Tab-order; that limitation is documented in the test. No traps or ringless controls found.

6. **DroppyDesign.swift split — done.** 833 lines → colour+Palette 107, type 181, layout 39, utilities 206, controls 152, states 72, player bits 120. Pure code motion; `DesignTokensTests` scans only `Views/` and stays green; the font-prewarm source-scanning test now reads `DroppyDesign+Type.swift`.

7. **Calendar/Homework split — done (second shift), calm pass = verified-already-consistent.** `IslandCalendarView.swift` (622) was misnamed legacy holding no such type: the `CalendarService` island queries moved beside the service (`Services/CalendarService+Island.swift`, 50 lines) and the timetable became `IslandDayList.swift` (207) + `+Rows` (190) + `+Strips` (199). `IslandHomeworkView` (503) split out `+Composer` (63) and `+Rows` (315). Source-guard tests now read the split files concatenated. Snapshot renders after the split show no layout drift (remaining PNG byte differences are fixture-relative timestamps). The design review itself — the "calm pass" — examined all rendered states and found the pages already consistent with the calm direction: the empty day previews the next school day rather than showing a blank, the permission state uses the shared EmptyState, time column monospaced, row density adaptive. No visual changes were warranted; this is stated as a review outcome with the renders as evidence, not as improvements that don't exist. The remaining big-file items (8-13, 15) are still genuine multi-hour design-plus-split jobs each, honestly not done.

8. **NowPlayingService split — not done.** The audio *output* path gained the cached snapshot (item 3) but the service split, fixture parsing tests and artwork-cache bounding did not happen.

9. **Agents hub/views/sheet split — not done.**

10. **SettingsShortcutsPane split — not done.**

11. **ClipAvailability split — not done.** Clips' empty state was unified (item 16); relay3 search numbers verified re-measured — the relay3 budget test stays in the suite and passes in quiet conditions (it is host-load sensitive and the only intermittent failure under parallel compile load).

12. **Transform views split — not done.**

13. **Basket split — not done.** Basket is covered by the new accessibility audit (zero findings).

14. **SystemStatsService adaptive sampling — done, pre-verified.** The service already samples every 2 s with the island open and every 60 s closed/idle (`idlePollInterval`, `NotchFocus.isClosed`), off the main actor with generation tickets. Controlled-idle CPU mean 0.002-0.003% in the memory rounds — sampling cost is in the noise floor; no change needed.

15. **Compact pill calm pass — not done.**

16. **Island page state consistency — done.** `EmptyState` gained `iconTint`, `accent`, `actionHint` and `subtitleWidth` so pages keep a tint of identity without re-rolling layout. Clips, Notes and Homework empty states converted to the shared component (Files and Schedule already used it). `IslandPageStateConsistencyTests` fails if any island page hand-rolls an `emptyState` property or stops using the shared component. Inline filter notices inside a populated list are not page-level empty states and are outside the rule. Renders: `docs/snapshots/relay4/after-empty-states/` — clips-empty, notch-notes-empty, notch-homework, notch-homework-done. The Notes render keeps its caution-tinted icon and two-paragraph explainer; Clips keeps its accent capsule. Snapshot rendering additionally now completes all 60 scenes — it previously reproducibly SIGSEGVed inside renderNotesScenes. Scene-count note for the next pass: the baseline directory holds 61 PNGs because `notch-files-empty-pt`/`notch-files-populated-pt` only render when the harness runs inside an isolated review root (`AppRuntime.isolatedRootURL != nil`), and this relay added `notch-homework-done`; a non-isolated verification render therefore yields 60. Nothing was dropped.

17. **Display variants — partly done (second shift): Reduce Motion enforcement, not the render matrix.** A full source audit found 15 animation sites in 8 files that bypassed Reduce Motion (toasts, shelf page slide, note reorder, call controls, agent rows and others) — all fixed to route through the adaptive motion tokens, with 7 additional candidate sites verified already-gated (the two repeat-forever breathing animations, basket unfold, command-center layout). `ReduceMotionEnforcementTests` now fails the build on any new ungated `withAnimation`/`animation(_:` in Views. The increase-contrast/reduced-transparency render matrix still did not happen.

18. **Test file splits — partly done (1 of 4).** `DropRecipeReceiptTests+JobReceipts.swift` (980) split into combination/provenance (707) and `DropRecipeReceiptTests+JobResults.swift` (283) by behaviour, sharing the existing base-class fixtures, every test kept. RegressionTests, PropertyAndInvariantTests and DropRecipeSavedSelectorTests not split.

19. **Localisation/logging enforcement — done.** `LocalisationAndLoggingEnforcementTests` fails the build on hard-coded Latin prose in `Text` literals in Views (language-neutral acronyms like CSV and symbols are data) and on raw `os.Logger`/`NSLog`/print-of-error in Services outside the DroppyLog redaction boundary. Audit found the tree clean apart from four missing catalog entries for the new accessibility labels — added with pt-PT translations.

20. **Startup re-measure — done.** n=5 isolated cold launches, steady-state ~40-45 ms — see the gate addendum.

21. **Dead code sweep — done, 4 lines removed.** 829 types scanned, zero unreferenced. Removed `AudioOutput.currentDeviceName` — dead since the snapshot path replaced it, and a synchronous-hardware-read trap. `snapshotOffMain` stays live for the output picker and Command Center tiles, which need fresh enumerations.

22. **Docs — done.** AGENTS.md relay4 section, CHANGELOG entry. README needed no change (it does not document file layout).

23. **Second pass — done for the files changed this round.** Re-read the notes gesture fix, probe wiring, validation recorder, audio cache, EmptyState conversion and test splits. 

## Gate addendum (final, second shift)

- `swift build -c release`: passed, **zero warnings**, 975 s under load-40+ host contention (baseline 254 s quiet). Same sources as everything below.
- `swift test` debug: **1,335 tests, 11 skipped, 2 failures** in 183 s. Both failures are host-load artifacts verified independently: the accessibility audit's AX materialization flake (since hardened — it now polls instead of settling blind, and passes focused in 15.6 s) and `testBasketReviewPlanningMainActorResponsiveness` timing at 0.071 vs 0.05 s while a parallel compile ran.
- `swift test -c release`: **1,336 tests, 11 skipped, 5 failures** in 327 s — 4 distinct wall-clock budget tests, one failing two assertions. Investigated to closure in the second shift: a focused release rerun in a quieter-but-still-shared window failed the same four with margins moving with the load (render 265→305 ms vs 250, scroll 934→524 vs 400, clipboard search 847 vs 500), and the *same* focused set in debug failed worse (9 failures, clipboard search 1009 ms — debug is slower, so noise hits it harder). All four passed in the full debug suite earlier in the round at moderate load. The paths involved (clipboard search, clip availability, recipe evidence refresh) are relay3-and-earlier code, unchanged this relay. Conclusion: host-load artifacts on a shared machine whose load oscillated 6-80 all day, not regressions. These budget tests need a quiet-machine gate to mean anything; that is environmental, not a tree defect.
- `scripts/bundle.sh release`: **green**, signed `build/Droppy Local.app`.
- Startup re-measure (item 20): **done, honestly.** `scripts/measure-startup-isolated.sh release 5` in the quietest available window: rounds 79.8/68.3/69.0/45.1/40.4 ms — the monotone descent is filesystem warm-cache; steady-state sits at ~40-45 ms against relay3's ~35 ms quiet figure and far below the noisy 84.6 ms baseline. The startup path was not changed this round; the numbers are consistent with no regression and the harness (`startup-isolated-*.json`) now exists for repeatable future measurement.
- Page-switch reconciliation: `page-switch-relay4-final.json` — see `relay4-page-switch.md`. Shelf remains the slowest destination within-run (mean pair p50 29.7 vs 16.7 ms); the premium is structural, not noise, and its cause (artwork/queue/morph) is the next round's investigation.

## Owner actions

- None required. The installed /Applications/Droppy Local.app was never touched.
