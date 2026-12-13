# R4 Swift 6 forecast

Measurement only; no production file in the real worktree was changed for this
phase.

- Commit measured: `ca258eed2` (archived read-only to `/tmp/relay10-droppy-swift6copy`)
- Toolchain: `Apple Swift version 6.3.3 (swiftlang-6.3.3.1.3 clang-2100.1.1.101)`, target `arm64-apple-macosx26.0`
- Command: `swift build -Xswiftc -swift-version -Xswiftc 6 --scratch-path /tmp/relay10-droppy-swift6scratch`
- Raw log: `/tmp/relay10-swift6-build.log`
- Reduced rows: `/tmp/relay10-swift6-summary.json` and `/tmp/relay10-swift6-rows.md`
- Result: build failed; 148 raw compiler diagnostic rows, but only 6 unique
  file/line/message rows after batch-compilation deduplication.

## Errors per module

| Module | Result | Unique errors | Unique warnings | Notes |
|---|---|---:|---:|---|
| `DroppyApp` (executable) | failed | 2 | 4 | The two errors stop the module before code generation. |
| `DroppyAppTests` | not reached | unknown | unknown | SwiftPM cannot compile the test module until the executable target compiles; rerun this probe after the two production actor-crossing errors are migrated. |

## Unique diagnostic table

| File | Line | Kind | Category | Message |
|---|---:|---|---|---|
| `Sources/DroppyApp/Services/AgentMenuBarItem.swift` | 145 | error | non-Sendable crossing | converting non-Sendable function value to `@MainActor @Sendable () -> Void` may introduce data races |
| `Sources/DroppyApp/Views/IslandCompactPill.swift` | 151 | error | non-Sendable crossing | converting non-Sendable function value to `@MainActor @Sendable () -> Void` may introduce data races |
| `Sources/DroppyApp/Services/FileIdentity.swift` | 84 | warning | deprecated API | `init(cString:)` is deprecated; use `String(decoding:as:)` after truncating null termination |
| `Sources/DroppyApp/Services/SystemStatsService+Network.swift` | 106 | warning | deprecated API | same deprecated `init(cString:)` pattern |
| `Sources/DroppyApp/Views/Shelf/ShelfTrayStore+Identity.swift` | 74 | warning | deprecated API | same deprecated `init(cString:)` pattern |
| `Sources/DroppyApp/Services/Droplets/WindowSnapDroplet.swift` | 172 | warning | unsafe cast cleanup | `unsafeBitCast` from `AnyObject` to `AXUIElement` can be replaced with `unsafeDowncast` |

## Top categories

1. **Main-actor Sendable callback conversion — 2 errors.** Both are the
   `AgentLauncher.open(session:fallback:)` path. The stored `onOpenAgents`
   properties are plain non-Sendable closures while the launcher fallback is
   main-actor isolated (and therefore Sendable in Swift 6's function-type
   rules). This is now the first migration bottleneck.
2. **Deprecated C-string bridging — 3 warnings.** Three copies of the same
   fixed-buffer `String(cString:)` pattern.
3. **AX cast cleanup — 1 warning.** One `unsafeBitCast` that should become
   `unsafeDowncast` after verifying the CF/NS object contract.

## Recommended migration order

1. Make the agent-open callback chain explicitly Sendable end to end
   (`AgentMenuBarItem`, `IslandCompactPill`, their owners and
   `AgentLauncher`), with focused tests proving the fallback still opens the
   Agents page after a failed app launch. This unblocks the executable target.
2. Re-run this exact probe and only then trust the test-module forecast; the
   first run cannot see test-only Swift 6 diagnostics.
3. Replace the three fixed-buffer C-string initialisers with one audited
   helper that truncates at the first NUL and decodes as UTF-8.
4. Replace the WindowSnap `unsafeBitCast` with the narrowest valid cast and
   keep the existing AX behaviour tests green.
5. Only after the executable and test modules both compile, address remaining
   Swift 6 warnings in small ratcheted batches; do not flip `Package.swift` to
   Swift 6 until a clean full gate exists in that mode.
