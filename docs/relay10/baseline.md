# Relay10 baseline — truthful starting measurements

Measured in worktree `/Users/ops/.t3/worktrees/droppy/relay10-droppy-revoluti-bf4c45c777dd0de6` on branch `relay10/droppy-revolution-dec13`, before any production-source edit. Unless a row says otherwise the commit under test is `acf55a7da01b58ebf76be079cfc07b063c1e525d` (`R0.3 Correct full gate test summary parsing`). Hardware/OS: arm64 Mac, macOS 26.6.1 (25G76). The host is shared; every timing row records the one-minute load average context and the artifact/log path.

## Gate and suite

| Measurement | Baseline | Command / evidence |
|---|---:|---|
| `swift build` | PASS, **119.80 s**, **0 warnings** | part of `scripts/gate.sh --json`; `build/gate-logs/20261213-094906.78153/build.log`; gate load start `2.19 4.32 4.40`, end `17.06 15.50 11.89` |
| full test suite | **1,507 tests, 11 skipped, 1 failure in 256.457 s XCTest wall** | `swift test --no-parallel` inside `scripts/gate.sh --json`; `build/gate-logs/20261213-094906.78153/test-full.log`; same load context |
| baseline failure | `ClipboardScaleBenchmarkTests.testClipsPageFirstFrameAtFiveThousandItems`: **157.347 ms** vs load-scaled **121.838 ms** | line 240 of the test in `test-full.log`; this is the R1 flake/performance starting point |
| bundle | PASS, `Build complete!`, release compile **239.19 s** | `scripts/bundle.sh` inside gate; `build/gate-logs/20261213-094906.78153/bundle.log`; nothing installed or launched |
| gate wall | **644 s**, FAIL only because of the one load-sensitive Clipboard frame test | driver `/tmp/relay10-droppy-r0/gate-full-baseline.log` |

Note: the gate table in that first run displayed the wrong one-line test detail (`Executed 2 tests`) because the summary parser chose a trailing zero-test Swift-testing row. The committed parser fix is part of R0; the authoritative parse above is from `python3 -I scripts/parse-test-summary.py build/gate-logs/20261213-094906.78153/test-full.log`.

## Runtime performance probes

All are fresh isolated offscreen app processes. No real preferences, pasteboards, input devices or the installed app were touched.

| Measurement | Baseline | Load context | Command / artifacts |
|---|---:|---|---|
| startup-ready, 3×10 cold isolated launches | run p50s **51.42 / 32.75 / 37.80 ms**; median of run p50s **37.80 ms**; all-sample median **40.595 ms** | start `11.77 14.33 11.62`; end `10.61 13.66 11.56` | `scripts/measure-startup-isolated.sh release 10` ×3; driver `/tmp/relay10-droppy-r0/startup-baseline.log`; JSONs `docs/measurements/startup-isolated-20261213-100052.json`, `...100110.json`, `...100130.json` |
| island open trigger→opened | median of run p50s **1.16 ms**; median of run p95s **62.63 ms** | start `9.99 13.42 11.50`; third run rose to `32.41 18.88 13.68` | `scripts/probe-open-latency-run.sh` ×3; driver `/tmp/relay10-droppy-r0/open-latency-baseline.log`; JSONs `open-latency-relay10-baseline-run{1,2,3}-*.json` |
| island open trigger→committed | median of run p50s **11.56 ms**; median of run p95s **61.51 ms** | same | same |
| page switch, 333 measured transitions/run | median of run p50s **18.08 ms**; median of run p95s **34.09 ms**; mismatched commits **0** | start `29.25 19.70 14.19`; end `13.28 16.89 13.81` | `scripts/probe-page-switch-run.sh` ×3; driver `/tmp/relay10-droppy-r0/page-switch-baseline.log`; JSONs `page-switch-relay10-baseline-run{1,2,3}-*.json` |
| 100 open/close + 100 page-switch + basket cycles | median open **41.75 ms**; close **336.99 ms** (the intentional animation boundary); page **10.669 ms**; total footprint delta median **+3.312 MiB** (deltas 3.312 / 3.453 / 2.484 MiB) | start `15.50 16.95 14.00`; end `45.06 36.86 23.72` | `python3 -I scripts/probe-runtime-cycles.py --config release --cycles 100 --repetitions 3`; driver `/tmp/relay10-droppy-r0/runtime-cycles-baseline.log`; `docs/measurements/runtime-cycles-relay10-baseline-20261213-100614.json` |
| collapsed idle, 3×30 s isolated release probes | external wakeups median **0.9944/s**; main-run-loop wakeups **0.6969/s**; CPU mean **0.00119%**; footprint mean **28.946 MiB**; registered timers **4** | start `283.21 280.60 187.94`; end `134.60 239.19 184.18` (extreme unrelated host load; counters are per-process) | `python3 -I scripts/probe-runtime-energy.py --config release --seconds 30 --repetitions 3 --states collapsed`; `docs/measurements/runtime-energy-collapsed-relay10-baseline-20261213-102643.json` |
| controlled 600 s collapsed idle | valid 120-sample run, 108 retained after warm-up: wakeups mean **1.1909/s** (max 4.3959/s), package idle **0.0019/s**, CPU mean **0.00206%** (95% interval 0.00119–0.00293), footprint drift **+0.359 MiB**, resident mean **59.367 MiB** | start `29.61 59.14 109.46`; end `12.06 41.75 79.88` | isolated release pid 44943 through `scripts/measure-idle-controlled.sh run before-11 --pid 44943`; `docs/measurements/idle-controlled-before-11.csv`, `docs/measurements/idle-controlled-before-11.json`, driver `/tmp/relay10-droppy-r0/idle-controlled-before11.log`. This is one complete controlled run; the 3-repetition idle median above comes from the 3×30 s isolated runtime-energy probe. |

## Scale probes

These use CPU-time guards, so the numbers are useful even under host contention.

| Measurement | Baseline | Load context | Command / evidence |
|---|---:|---|---|
| Clipboard 5,000 clips, 30 distinct full searches | **239.513 ms CPU total** (**7.984 ms/search**), 6,040 total matches | load about `97.80 224.02 180.02` | `swift test --filter ClipboardScaleBenchmarkTests.testSearchOverFiveThousandClipsAndRepeatedReadsStayInsideBudget`; `/tmp/relay10-droppy-r0/scale-focused-baseline.log` |
| Clipboard repeated unchanged reads | **7.900 ms CPU for 1,000 body-style reads** | same | same |
| Launcher 5,000-record keystrokes | median CPU: `s` **4.708 ms**, `se` **5.461**, `sea` **5.436**, `searc` **3.810**, `search` **3.939**, `zzzzzz` **2.783**; retained footprint delta **0.109 MiB** | same | `swift test --filter LauncherTests.testFiveThousandIndexKeystrokeMediansStayUnderOneFrame`; `/tmp/relay10-droppy-r0/scale-focused-baseline.log` |

## Strict concurrency and static inventory

| Measurement | Baseline | Command / evidence |
|---|---:|---|
| strict-concurrency diagnostics | **1,011 raw / 41 unique** file-line-message diagnostics | `swift build -Xswiftc -strict-concurrency=complete --scratch-path /tmp/relay10-droppy-strict`; completed green in 107.93 s at load end `50.25 165.16 162.66`; raw log `/tmp/relay10-droppy-r0/strict-build-baseline-second.log`; parsed `docs/relay10/strict-diagnostics-baseline.json` (raw log remains `/tmp/relay10-droppy-r0/strict-build-baseline-second.log`) |
| strict diagnostic categories | cross-executor capture **8**, global mutable state **10**, non-Sendable crossing **3**, nonisolated deinit **11**, other **9** | `scripts/strict-diagnostics.py` output `/tmp/relay10-droppy-r0/strict-baseline-summary.txt` |
| unstructured async / ownership counts | `Task.detached` **80**, `Task {` **177**, `DispatchQueue.main.asyncAfter` **26**, `NotificationCenter.default.addObserver` **22**, timer-type lexical hits **45**, dispatch-source lexical hits **9** | `python3 -I scripts/code-inventory.py --json /tmp/relay10-droppy-r0/code-inventory.json --csv /tmp/relay10-droppy-r0/code-inventory.csv`; committed copy `docs/relay10/code-inventory-baseline.json` |
| unchecked Sendable | **35** sites | same inventory |
| `try!` | **30** sites, all catalogued as static regex construction in the relay prompt and confirmed by the inventory scan | same inventory plus `/tmp/relay10-droppy-r0/try-count.txt` |
| oversized production files | **12 files ≥450 lines**; largest `DropRecipePreviewCard.swift` 600, `BasketWindow.swift` 574, `IslandCompactPill.swift` 547, `FloatingPlayerPanel.swift` 516, `ShelfPanel.swift` 515, `TransformSheet.swift` 514 | same inventory; full list in `docs/relay10/code-inventory-baseline.json` |
| 350–449 line production files | **43** files | same inventory |
| lexical assertion call sites | **8,298** across **212** Swift test files (487 production Swift files) | `python3 -I scripts/count-assertions.py Tests/DroppyAppTests`; `/tmp/relay10-droppy-r0/assert-count-current.txt` |
| a11y matrix inventory | declared/rendered shape is **7 variants × 119 scenes = 833 PNGs** | variant list and required-scene checks in `scripts/render-a11y-matrix.sh`; relay9 rendered 833/833 (`docs/handoff-relay9-swarm-dec12.md`). The two-pass determinism proof on this tree is R1 work, not claimed here. |

## Interpretation

1. The suite is broadly strong but not yet green: the only baseline failure is the load-sensitive 5,000-clip first-frame guard. Quiet relay9 evidence was 26.9–28.3 ms CPU, while the loaded relay10 gate measured 157.347 ms; this is both a flake-hunt item and a genuine R11 first-frame target (already above one frame even when quiet).
2. Startup and open/page probes are much worse than relay9's quiet reference numbers (18.96 ms startup, 16.2 ms open commit, 3.66 ms page switch), but the R0 measurements were taken under high shared-host load and are therefore a truthful loaded baseline, not proof of regression. R11 must re-measure at comparable/quiet load.
3. Collapsed idle remains at the expected roughly-one-wakeup-per-second shape even under extreme host load.
4. Strict concurrency is the largest confirmed static debt: 41 unique diagnostics. Oversized files and unstructured async counts match the prompt's premise.
