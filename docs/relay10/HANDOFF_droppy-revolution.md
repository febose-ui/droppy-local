# Relay 10 handoff — Droppy revolution

- Worktree: `/Users/ops/.t3/worktrees/droppy/relay10-droppy-revoluti-f8fcfe8172e1d378` (continuation r2; original worktree was `/Users/ops/.t3/worktrees/droppy/relay10-droppy-revoluti-bf4c45c777dd0de6`)
- Branch: `relay10/droppy-revolution-dec13-r2` (continuation; original branch `relay10/droppy-revolution-dec13` stopped at `3f9724eb2`)
- Base commit: `f2ce3c1a5` (`docs(board): release settings design lane claim`, tip of `relay9/droppy-settings-design-seq-dec12`)
- Start time: 2026-12-13 09:46 machine local (`+0000`)
- Host load at start: `6.07 5.86 4.83`; hardware `arm64`; macOS 26.6.1 (25G76)
- Carry-over: none pending — `/Users/ops/.prompts/20261212/swarm/carry/droppy/` contained no patch or archive outside `applied/` at 2026-12-13 09:45.
- Newer-chain check: `git for-each-ref` found no relay9/relay10 branch newer than the base with finished commits missing from HEAD; `relay10/droppy-revolution-dec13` and `relay9/droppy-settings-design-seq-dec12` both start at `f2ce3c1a5`, so no merge was needed.
- Scope rule: local commits only; no push, no PR, no install, no launch of the real app, no input driving, no fast-forward run.
- Continuation r2: carry re-checked at 2026-12-13 14:20; no patch or archive pending outside `applied/`. Newer-chain re-check found only the three ignored empty non-`-seq` relay9 stub handoff commits missing from HEAD; no merge needed.

Items are numbered `RD-<phase>-<n>` as evidence is added. Each completed item must record before, after, commit and log/artifact path.

## Previously done (relay1 to relay9)

The relay chain already established the foundations this revolution must preserve rather than redo:

- Relay1–relay5 built the island/state/accessibility/token infrastructure: shared `EmptyState`/`QuietLoadingState`, `DroppyLog`/`SecretRedactor`, Dynamic-Type-aware font tokens, Reduce Motion/Transparency enforcement, page probes, hosted self-pid AX audits, key-view-loop audits and the display-variant matrix.
- Relay8/relay8c/relay8d performed the major responsibility splits across Transform, Usage, Agents, Notes, Clips, Basket, Settings Usage and probe code; fixed data-loss and move-recovery defects; and brought the suite to three consecutive green full runs (then 1,440 tests, 11 skips, 0 failures).
- Relay9 services hardened concurrency with lock-owned slots, immutable Sendable providers, cancellable tasks, clipboard-corruption quarantine, off-main recursive share sizing and safer SQLite ownership.
- Relay9 perf-energy made pointer tracking event-driven, reduced ordinary open-page wakeups from about 24.7/s to 1.2/s, preserved collapsed idle at about 1.1/s, measured startup at 18.96 ms, open commit at 16.205 ms, page switch at 3.657 ms, and documented the deliberate 335.440 ms close boundary.
- Relay9 transform-launcher fixed hostile-input Transform data-loss paths and made Launcher ranking index-cached/top-k bounded, reducing 5,000-record keystrokes from roughly 49–68 ms to a few milliseconds.
- Relay9 island-pages added keyboard operation for Music volume, Clips rows/cards and Homework detail rows; fixed large-type clipping in Clips and Agents; indexed Notes search; split several island files; and further optimized Launcher negative/positive queries.
- Relay9 tests-tooling is present but explicitly incomplete: it added timing/assertion tooling, CPU/load-aware `PerfBudget` guards, matrix comparison tooling, `scripts/gate.sh`, and script self-checks; suite-wide speedup, repeated flake hunt, coverage work, two-pass 833-image determinism and the final sweep remain open.
- Relay9 settings-design moved Settings onto scalable tokens with a shrinking literal ratchet, enforced system accessibility behavior in Settings, added row-level Settings search and destructive confirmations, measured accessibility5 geometry, and finished green: 1,507 tests, 11 skips, 0 failures; 7×119 matrix rendered; bundle green.
- The final relay9 integrator fixed awake-timer registration, pointer-deadline rechecks after editing, and locked-screen hosted-AX skipping. Its explicit follow-ups are the unlocked AX rerun, strict-concurrency diagnostics, unfinished tests-tooling/soak work, preserving the close boundary, and preserving the Transform filename reserve.

## Phase status

| Phase | Status | Acceptance/evidence |
|---|---|---|
| R0 truth, handoff and baseline | done+verified | `docs/relay10/baseline.md`; full gate, probes, strict diagnostics and static inventory recorded |
| R1 test/tooling foundation | done+verified | 3 consecutive full suites green; suite median 156.768 s; matrix 833/833 identical twice; full gate green |
| R2 strict concurrency to zero | done+verified | strict unique=0 in gate; unchecked sites 38→17; full gate green |
| R3 trustworthy hosted AX harness | in progress | probe/precondition implemented; focused audits pass; three full-suite verification runs pending |
| R4 Swift 6 forecast | todo | pending |
| R5 structured async and crash-proofing | todo | pending |
| R6 no leaks, bounded everything | todo | pending |
| R7 soak, corruption fuzz and hostile environments | todo | pending |
| R8 every flow works | todo | pending |
| R9 design revolution | todo | pending |
| R10 accessibility with no exceptions | todo | pending |
| R11 performance and energy | todo | pending |
| R12 readable code | todo | pending |
| R13 final sweep, before/after book and handoff | todo | pending |

## Running evidence log

| Item | Before | After | Commit | Evidence |
|---|---|---|---|---|
| RD-R0-1 worktree/chain/carry disposition | dedicated worktree at base; no carry patch; no newer chain merge needed | recorded; board claim added | this commit | `git status`, `git for-each-ref`, carry directory listing |
| RD-R0-2 reproducible inventory tooling | strict/static counts only in prose in prior relays | `scripts/strict-diagnostics.py` and `scripts/code-inventory.py` added with fixture self-tests wired into `check-scripts` | 98f39181 | `/tmp/relay10-droppy-r0/check-scripts-after-inventory.log` — `check-scripts: PASS` |
| RD-R0-3 open-latency runner | open probe required manual process orchestration | `scripts/probe-open-latency-run.sh` added, isolated and fail-closed like the page-switch runner | 640479be | `bash -n scripts/probe-open-latency-run.sh`; docs index updated |
| RD-R0-4 full-gate summary defect | baseline gate detail reported `Executed 2 tests` and `skips=0` because it chose the last small-suite line | `scripts/parse-test-summary.py` chooses the maximum whole-suite row; baseline log now parses as 1,507 tests / 11 skips / 1 failure / 256.457 s | acf55a7d | fixture self-test plus `scripts/parse-test-summary.py build/gate-logs/latest/test-full.log` |
| RD-R0-5 truthful baseline | scattered relay9 numbers, no current-tree consolidated baseline | consolidated gate/startup/open/page/cycles/idle/scale/static/strict baseline with commands, load and artifact paths | 3b7c728f | `docs/relay10/baseline.md`; artifacts under `docs/measurements/`; logs `/tmp/relay10-droppy-r0/` |
| RD-R1-3b low-coverage behaviour tests | ten logic-bearing production files were at or near zero coverage in the first table | `CoverageBehaviorTests` adds 10 real-input tests across Live Activity watchers/audio, capture geometry/outcomes, EventKit projection, MCP approval replacement, hot-key validation, logging redaction and agent-menu copy; all 9 targeted production mutations failed as expected after replacing the tautological CoreAudio main-element mutation with a selector mutation | c86942f92 | `/tmp/relay10-droppy-r1/coverage-behavior-final.log`; `docs/relay10/coverage-mutations.txt` |
| RD-R1-3 coverage table | no current committed line-coverage table | `docs/relay10/coverage.md` committed: DroppyApp 75,138/114,137 lines = 65.83%; full instrumented suite executed all 1,507 tests (11 skips, 3 load/instrumentation-amplified timing failures) at load 68.55→72.74 | 30dfc0c54 | `docs/relay10/coverage.md`; `/tmp/relay10-droppy-r1/coverage-test.log`; `/tmp/relay10-droppy-r1/coverage-export.json` |
| RD-R1-2b fixture and debug-only measurement reductions | Clipboard 1,200 search 7.072 s in post-speed gate; Settings pane switch 6.249 s; watchdog stall 4.202 s | direct search fixture plus op-count guard: focused 0.257 s; watchdog now has explicit stop ownership and passes in 2.322 s; debug Settings smoke is 1.783 s while release still performs the full pane matrix and steady-state assertions | 30dfc0c54 | `/tmp/relay10-droppy-r1/suite-speed-focused2.log`, `/tmp/relay10-droppy-r1/settings-debug-smoke.log` |
| RD-R1-2c accessibility harness settling and matrix count tooling | post-speed gate: key-view loop 17.685 s, AccessibilityAudit 9.702 s, Settings geometry 4.194 s; first matrix manifest counted 834 entries because `snapshot-support` fixture input was treated as a scene | key-view loop focused 1.241 s after removing the fixed 50 ms-per-surface delay while keeping a settling retry; AccessibilityAudit 6.946 s and geometry 3.544 s with the same AX budgets at 25 ms polling granularity; Relay5 populated/settings AX remained about 15 s each because HIServices tree materialisation dominates, root-caused in R3 rather than weakened; matrix manifest now counts exactly 7×119=833 canonical scenes; assertions 8,408 unchanged | pending commit | `/tmp/relay10-droppy-r1/ax-speed-focused.log`; `/tmp/relay10-droppy-matrix-a/manifest.json` |
| RD-R1-2a post-speed full gate | pre-change flake-hunt green run: 1,507/11/0 in 287.071 s XCTest at load start 32.70/end 12.14 | post-change full gate green: 1,507/11/0 in 244.308 s XCTest at load start 45.15/end 36.57; build 3 s warnings=0; bundle green 284 s; not yet a comparable-load 25% proof | working tree at c6fb0d9c | `/tmp/relay10-droppy-r1/gate-after-speed.log`; `build/gate-logs/20261213-111851.82207/` |
| RD-R1-1b watchdog flake root fix | post-matrix full gate failed `testWatchdogLogsAStall` 20/20 focused runs because the shortened 0.6 s main-thread block normally ended before the watchdog's next one-second tick, so no ping was outstanding and no stall was written | event-probed manual ping seam: the test proves a responsive answer, places exactly one ping inside a deliberate main block from a helper thread, and waits for `wrote`; focused 20/20 green in about 0.03 s each with 0 warnings | pending commit | `/tmp/relay10-watchdog-hammer-final/`; failed gate `build/gate-logs/20261213-165550.37823/test-full.log` |
| RD-R1-2 suite speed, first reductions | Localization unused-key scan 6.540 s in baseline green run (16.540 s under contention); image-thumbnail stress 7.369 s quiet/27.006 s loaded with 500 paths | scanner now linear and 2.616 s in focused run; image fixture uses 100 paths (>2× the 48-entry cache bound) and uniform pixel generation, 12.463 s under load versus 27.006 s in the loaded baseline; assertion-counter fixed for Swift raw strings; corrected count 8,332 baseline → 8,339 now | 689520a3 | `logs /tmp/relay10-droppy-r1/localization-speed.log`, `/tmp/relay10-droppy-r1/image-fixture-speed.log` |
| RD-R1-1 flake hunt and contention-proof guards | baseline runs: 594.175 s/6 failures, 287.071 s/0 failures, 381.513 s/5 failures; failures were load-sensitive CPU probes | Launcher, Notes, Drop Recipe search, Clipboard search/frame and Clip availability guards now use operation-count/complexity assertions or load-aware CPU budgets; focused 7/7 green in 1.364 s; assertion sites 8,298→8,305 | 4245955e | logs `/tmp/relay10-droppy-r1/run{1,2,3}.log`, `/tmp/relay10-droppy-r1/opcount-focused.log` |
| RD-R3-1 hosted AX precondition and root-cause probe | three classes skipped only on screen lock and each duplicated 4-10 s materialisation polling; empty AX could be caused by lock, trust, registration/ordering or server lag | one cached bounded `HostedAXPrecondition` returns ready/unavailable(reason); real probe logs policy rawValue 2, locked=false, trusted=true, one AX window, two descendants and a control; shared `HostedAXPolling` removed the three copied timing loops; focused four hosted audits pass with every real surface audit reporting issues=0 | pending commit | `docs/relay10/hosted-ax-harness.md`; `/tmp/relay10-r3-precondition-test2.log`; `/tmp/relay10-r3-focused-audits2.log` |
| RD-R2-1 verified Sendable conversions and ratchet | baseline 41 unique strict diagnostics and 35+ undocumented `@unchecked Sendable` sites; count had grown to 38 during interim fixes | strict-concurrency build raw=0/unique=0; simple lock-protected probes, counters, approval gates, loaders, ticker state, loopback listener and transform progress now use verified `Sendable` + `OSAllocatedUnfairLock`; duplicate immutable boxes consolidated; unchecked count 17; gate runs strict ratchet and fails on any nonzero diagnostic | 1387d7bef | `/tmp/relay10-r2-full-gate2.log`; gate `build/gate-logs/20261213-175026.98997`: 1,517/11/0, strict unique=0, warnings=0 |
| RD-R2-2 duplicate-stem performance guard conversion | full gate failed one CPU probe at 23.85 ms versus 20 ms even though the O(N) probe count was the intended proof | removed the redundant filesystem-cache-sensitive CPU ceiling and kept the stronger single-pass operation-count assertion; focused test green | pending commit | `/tmp/relay10-dupstems-fixed2.log`; failed gate `build/gate-logs/20261213-173700.88412/test-full.log` |
| RD-R1-5 final acceptance evidence | baseline flake-hunt median 381.513 s with load-sensitive failures; green baseline 287.071 s; matrix initially nondeterministic | post-fix full gate plus two consecutive full suites all green: 1,517 tests / 11 skips / 0 failures in 156.768, 150.125 and 177.138 s (median 156.768, 59% below baseline median and 45% below the green baseline); assertion sites 8,410 versus 8,408 before; full gate build warnings=0 and bundle PASS; matrix proof 833/833 twice byte-identical | pending evidence commit | `/tmp/relay10-r1-final-gate2.log`; `/tmp/relay10-r1-suite-run2.log`; `/tmp/relay10-r1-suite-run3.log`; `/tmp/relay10-droppy-r1final-matrix-pair.log` |
| RD-R1-4 matrix determinism | two clean pre-fix 7×119 passes differed in 332/833 entries across 54 unique scenes; AGENTS.md documented an accepted ~34-scene noise floor | root causes fixed through fixed clock/frozen stats/caret suppression/animation freezing, byte-stable capture, pinned single-line text-field heights and snapshot prewarm disablement; final sequential passes both had 833 entries and compared `added=0 removed=0 changed=0` | pending evidence commit | `/tmp/relay10-droppy-r1final-matrix-pair.log`; passes `/tmp/relay10-droppy-r1final-matrix-a` and `-b`; details in `docs/relay10/R1-matrix-run-state.md` |

## Notes for the owner

- The owner fast-forward command will be written here at the end and must not be run by the agent.
- Cross-area risks and follow-ups will be recorded as they are found.

STATUS: IN PROGRESS

`scripts/coverage-summary.py` is the R1 coverage-table generator; the generated table lands in `docs/relay10/coverage.md`.
