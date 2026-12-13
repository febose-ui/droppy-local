# Swarm handoff — tests-tooling lane

- Lane: 05 tests-tooling — test suite speed, flake-proof performance guards, coverage, deterministic matrix and one gate command
- Branch: `relay9/droppy-tests-tooling-seq-dec12` (T3-created sequential worktree; requested lane branch family `relay9/droppy-tests-tooling-dec12`)
- Base commit: `a88c04de29ea2e961a729f1306e7bea4383315fc` (`cross-lane: index launcher ranking heap`)
- Start time: 2026-12-13 05:11 machine local
- Host load at start: `6.34 3.81 2.98`
- Scope: `Tests/DroppyAppTests/**` shared helpers, fixtures and infrastructure; `scripts/**`; test settings in `Package.swift`; `Sources/DroppyApp/Design/SnapshotRenderer*.swift` and `Sources/DroppyApp/Design/SnapshotA11yOverrides.swift`.
- Run mode: one sequential Droppy thread. No push, no PR, no install, no launch of the real app.
- Carry-over: none pending — `/Users/ops/.prompts/20261212/swarm/carry/droppy/` contained no patch or archive outside `applied/` at 2026-12-13 05:10.
- Prior handoffs read before starting: `docs/handoff-relay9-swarm-dec12.md`, `docs/swarm-dec12/HANDOFF_services.md`, `docs/swarm-dec12/HANDOFF_perf-energy.md`, `docs/swarm-dec12/HANDOFF_transform-launcher.md`, `docs/swarm-dec12/HANDOFF_island-pages.md`, and the relay8/relay8d verification history named by the prompt. Completed performance, accessibility, AX-lock, Launcher, startup and matrix work listed there is not being redone.

Items are numbered SW05-1, SW05-2, … with evidence.

## Items

- **SW05-1: baseline measurement tooling and assertion-count baseline committed.** `scripts/test-timings.py` parses XCTest console logs into per-test and per-suite CSVs; its embedded fixture self-test passes (`test-timings self-test: PASS`). `scripts/count-assertions.py` lexically blanks comments/strings before counting `XCTAssert*`/`XCTFail`/bare `expect` call sites; its embedded fixture self-test passes (`count-assertions self-test: PASS`). The pre-speed-pass assertion baseline is `docs/swarm-dec12/assert-count-before.txt`: **8,250 assertion call sites across 205 Swift test files**. This count is a stability oracle, not a claim that lexical sites are runtime assertions.


## Notes for the integrator

- Lane in progress.

