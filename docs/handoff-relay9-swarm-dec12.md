# Droppy 12 Dec swarm — final integration handoff

- Final integrator branch: `relay9/droppy-integrate-final-dec12`
- Integration worktree: `/Users/ops/.t3/worktrees/droppy/relay9-droppy-integrate-b1051e42ef2eaab0`
- Seed/base: `relay8d/droppy-dec12` at `09326de07338d2c5c23a998abb1379a66c142b48`
- Final integration commits: `0dd42f442`, `ea2d49436`, `b34e66ba9` (plus this handoff commit)
- Scope rule followed: local commits only; no push, no PR, no install, no launch of the real app, no fast-forward run.

## Chain and merge result

The swarm ran in sequential-chain mode, so this worktree was created from the tip of the last lane branch and already contained every completed lane. No lane merge command was necessary:

1. `relay9/droppy-services-seq-dec12` — ancestor of HEAD, tip `249583158`
2. `relay9/droppy-perf-energy-seq-dec12` — ancestor of HEAD, tip `2f6e88da2`
3. `relay9/droppy-transform-launcher-seq-dec12` — ancestor of HEAD, tip `22ba70e90`

The non-`-seq` branches `relay9/droppy-services-dec12`, `relay9/droppy-perf-energy-dec12` and `relay9/droppy-transform-launcher-dec12` are interrupted stubs only: each is one handoff-start commit (11–12 inserted lines) ahead of the seed and contains no lane work. They were deliberately not merged. `integrate1` is marked skipped in the manifest. `/Users/ops/.prompts/20261212/swarm/carry/droppy/` had no unapplied patch or `_untracked.tgz`, so there was no carry-over to apply.

Lanes **04 island-pages, 05 tests-tooling, 07 settings-design and 08 soak-regression never ran**: their queue entries remain `queued` and their branches do not exist. They are not missing merges; they are follow-up work for a later relay.

There were no merge conflicts. Whole-swarm diff versus the seed before this handoff: **89 files, +10,994/−1,251**, 42 commits.

## Lane outcomes

### 01 services (`relay9/droppy-services-seq-dec12`, SW01-1…8)

Key results:

- Strict-concurrency hardening: concurrent service result/state writes serialized with `OSAllocatedUnfairLock`, immutable Sendable providers, main-actor publication and cancellable tasks. Stress evidence included 1,000 concurrent drop completions, 100 interleaved note-provider loads and 1,000 concurrent localization/formatter accesses.
- Corrupted plaintext clipboard history is quarantined to `droppy.clipboard.v1.corrupted` instead of silently overwritten.
- Recursive share validation measures filesystem size off the main thread.
- `CalendarService` split into state/scheduling, entry classification and EventKit traversal; lap recorder SQLite ownership moved into a full-mutex handle box outside nonisolated actor `deinit`.
- Focused evidence in the lane handoff: ServicesConcurrencyTests 4/4, modified-seam suites 84/84, clipboard parity 10/10, share links 15/15, calendar split 32/32, lap/session tests 15/15.
- Strict audit remains a follow-up, not a failure of the normal gate: strict mode compiles with 0 errors; the final integrator measured 985 raw diagnostics but only **41 unique file/line/message diagnostics whole-package**, of which **12 are in the services lane's original scope**. Batch compilation repeats the same diagnostics many times.

### 02 perf-energy (`relay9/droppy-perf-energy-seq-dec12`, SW02-1…15)

Key results:

- Runtime energy probing is fail-closed and isolated-only; the cross-process action parser accepts only the small probe allowlist.
- Pointer tracking became event-driven. Median external interrupt wakeups on ordinary open pages fell from **24.62–24.89/s to 1.13–1.23/s** (about **95.0–95.4%**); main-run-loop wakeups fell from **25.42–25.75/s to 0.67–1.10/s**. Collapsed idle stayed at the service floor (~1.1/s), and agents/usage remain higher because their visible MoodOrb animation intentionally renders.
- Rapid destination cleanup is generation-guarded so a delayed cleanup cannot erase a newer equal page request.
- Cycle medians across process medians: open commit **16.205 ms**, close commit **335.440 ms**, page-switch commit **3.657 ms**. The close number is the deliberate animation boundary, not a regression to “optimize”.
- Memory checkpoints were flat after warm-up: open/close second hundred +0.297 MiB, page-switch +0.047 MiB, Basket +0.156 MiB. The earlier 4–5 MiB rise is bounded first-use/view-graph/cache materialization plus an expanded-endpoint artifact, not a linear leak.
- Startup median **18.96 ms** versus the **35.70 ms** relay8c reference; remaining cost is the real first panel's window creation/order and was deliberately not moved after readiness just to game the metric.
- 500 distinct large-image thumbnails stayed bounded at 23 entries / 12,323,584 bytes with 0.2–7.5 MiB peak increases in lane/integrator runs.

### 03 transform-launcher (`relay9/droppy-transform-launcher-seq-dec12`, SW03-1…6)

Key results:

- Hostile-input Transform fixes: deleted/unreadable inputs fail closed and are named; partial archives/extraction folders are removed on failure/cancellation; zip cancellation is checked; multi-image/PDF combination no longer drops unreadable members; output names are collision-safe and bounded in UTF-8 bytes.
- `TransformOutputNaming` intentionally reserves 6 bytes below the nominal 255-byte component limit for ImageIO/PDFKit sibling files. Do not “optimize” it upward.
- Transform hostile-input evidence: 9/9 tests, including zero-byte, Unicode/emoji/maximum-length names, read-only inputs, output collisions, deterministic cancellation, a 2 GB sparse input and 500-file archive round trips.
- Launcher ranking now caches normalized candidates and materializes only the bounded top-72 pool. Lane medians at 5,000 records were **4.813/4.850/4.485/2.437/2.446 ms** for progressive queries and **7.797 ms** for no-match, versus **49.318–68.510 ms** before candidate caching. In the final integrator's loaded full-suite run the same medians were 6.091/6.188/5.708/3.048/3.197/9.924 ms, still under one frame and consistent with higher host load.
- File splits without behavior churn: `CommandCenterTiles` 543→77, `CommandCenterBoard` 483→373/374, `DropletChrome` 483→200/201 lines.
- Lane final suite with the two hosted AX classes manually skipped: **1,464 tests, 11 skipped, 0 failures in 141.989 s**. Lane bundle: green in **119.93 s**. Lane a11y matrix: **7 × 119 = 833 non-empty PNGs** rendered in that lane's worktree.

## Integrator baseline before fixes

- `swift build` on the chained base: green, **0 warnings/errors**, `Build complete! (66.38s)`; load 11.33/7.57/7.00 before and 20.50/11.46/8.52 after.
- Unfiltered full `swift test`: **1,471 tests, 11 skipped, 3 failures in 1,095.801 s** (`real 1129.89s`), load 16.28/11.20/8.51 before and 27.23/12.69/9.10 after.
- All three failures were hosted self-pid AX audits and nothing else:
  - `AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl`: 435.201 s, every hosted surface reported no AX windows.
  - `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`: 304.129 s.
  - `Relay5AccessibilityAndKeyboardTests.testSettingsPanesExposeAccessibilityLabels`: 176.100 s.
- Direct session inspection showed `CGSSessionScreenIsLocked 1`. This is the same WindowServer lockout documented in `docs/handoff-relay5-dec10.md`: while the console session is locked, offscreen window AX objects are withheld. A minimal probe showed the application's AX element recursively replacing real windows, so this was environmental, not evidence of a product accessibility regression.

## Integration fixes committed

1. `0dd42f442 integrate: correct awake timer probe registration`
   - The energy-lane instrumentation accidentally registered the timed Stay Awake expiry timer twice (`timer.awake.power-source` and `timer.awake.end`) and never registered the lid-closed safety timer.
   - The expiry timer now registers once as `timer.awake.end`; the lid timer once as `timer.awake.lid-safety`; the registry is injectable for verification.
   - Focused verification: `StayAwakeDurationTests`, **5 tests, 0 failures in 0.198 s** after compilation.

2. `ea2d49436 integrate: recheck pointer deadlines when editing ends`
   - The event-driven pointer lane removed the repeating active poll, but `IslandState.isEditingText` transitions did not notify the panel's one-shot interaction recheck path. A pointer already outside the island could wait for an unrelated mouse/timer event after text focus ended.
   - The new regression first failed with 0 notifications; after the fix `PanelStateAuditTests` passed **4 tests, 0 failures in 0.015 s**.

3. `b34e66ba9 integrate: skip hosted AX audits while the screen is locked`
   - Added a shared environmental precondition using the public `CGSessionCopyCurrentDictionary` flag. When the session is locked, the three impossible self-pid AX audits now record explicit `XCTSkip`s immediately instead of spending 915.430 s polling WindowServer and failing every surface.
   - This is not a product-coverage change on an unlocked host: the same real AX-tree audits still run whenever WindowServer can materialize them. The skip count is visible in the suite summary.
   - Locked-host verification: `AccessibilityAuditTests` skipped in 0.002 s; both Relay5 AX audits skipped in 0.003 s; parser test passed.

## Final gate on the integrated tree

- `swift build`: green, **0 warnings/errors**, `Build complete! (9.75s)`; load 7.46/11.58/9.44 before and 7.45/11.44/9.42 after.
- Full unfiltered `swift test`: **1,474 tests, 14 skipped, 0 failures in 175.151 s** (`real 180.80s`); load 6.93/11.27/9.37 before and 6.11/9.04/8.80 after.
  - 11 skips are the pre-existing opt-in/environmental skips.
  - 3 additional skips are the explicit locked-screen AX audits named above. `CGSSessionScreenIsLocked` was still 1 at the end of the run.
- `scripts/bundle.sh`: green in this worktree only; output included `Build complete! (202.62s)` and `built build/Droppy Local.app (release)`, exit 0, `real 204.94s`; load 5.48/8.81/8.72 before and 15.82/10.81/9.45 after. Nothing was installed or launched. `build/Droppy Local.app` is generated output and remains untracked/ignored.
- Accessibility matrix: not rerun by the integrator because no integration commit changed a visual scene or styling; the transform-launcher lane had already rendered the full 7×119 matrix for its lane. The locked-screen test change affects test harness control flow only.

## Follow-ups for the next relay

1. Unlock the console session and rerun the three hosted self-pid AX audit tests (`AccessibilityAuditTests.testEverySurfaceExposesLabelsForEveryControl`, `Relay5AccessibilityAndKeyboardTests.testPopulatedIslandPagesAndModalsExposeAccessibilityLabels`, `Relay5AccessibilityAndKeyboardTests.testSettingsPanesExposeAccessibilityLabels`). They must pass before calling accessibility fully verified on that host.
2. Lanes 04 island-pages, 05 tests-tooling, 07 settings-design and 08 soak-regression never ran; schedule them if still wanted.
3. Strict-concurrency hardening remains: strict build has 0 errors but 41 unique whole-package diagnostics (12 in the original services scope), including nonisolated deinit ownership and cross-executor completion captures. Do not paper over them without preserving behavior.
4. Keep the close-cycle 335 ms median as an intentional animation boundary; do not treat it as a latency regression without a product decision to change animation.
5. Preserve the conservative `TransformOutputNaming` byte reserve.
6. Consider adding the missing probe-script self-test coverage and further reducing duplicated hosted-AX harness code only when the screen is unlocked enough to prove the real audits still pass.

## Owner fast-forward command — written only, not run

```sh
git -C /Users/ops/droppy merge --ff-only relay9/droppy-integrate-final-dec12
```

This command was not executed. `/Users/ops/droppy`, the installed app, the real Desktop, real clipboard/settings/hooks, and every other worktree were left untouched.
