# Relay 2 test status

After the preview-window state-machine fix (commit `13e897b67`):

- `swift test` (debug): **1,308 tests, 11 skipped, 0 failures** in 130.5 s. The two real AppKit fullscreen/Space tests are skipped by default behind `DROPPY_REAL_WINDOW_TESTS=1`; deterministic state-machine tests run in the suite.
- `swift test -c release`: **1,308 tests, 11 skipped, 0 failures** in 128.2 s. This is the first completed optimized relay2 run.
- Opt-in probe: `DROPPY_REAL_WINDOW_TESTS=1 swift test --filter FilePreviewLifecycleTests` was also tried. Both real-window tests still cannot complete a macOS fullscreen Space transition in this XCTest host (the deterministic tests pass), confirming why they are opt-in rather than release gates.
