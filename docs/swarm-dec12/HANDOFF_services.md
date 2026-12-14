# Swarm handoff — services lane

- Lane: 01 services — concurrency and robustness
- Branch: `relay9/droppy-services-seq-dec12` (T3-created sequential worktree; requested lane branch family `relay9/droppy-services-dec12`)
- Base commit: `09326de07338d2c5c23a998abb1379a66c142b48` (`relay8d/droppy-dec12` tip)
- Start time: 2026-12-12 12:55 machine local
- Scope: `Sources/DroppyApp/Services/**` except `Services/Transform/**`, `Services/Launcher/**`, `Services/Droplets/**`; `Sources/DroppyApp/Models/**`; focused tests under `Tests/DroppyAppTests/`.
- Run mode: one sequential Droppy thread. No push, no PR, no install, no launch of the real app.
- Carry-over: `/Users/ops/.prompts/20261212/swarm/carry/droppy/` contained no patch or archive outside `applied/`; nothing to apply.
- Prior handoffs read: `docs/handoff-relay8d-dec12.md` (R8D-1 through R8D-24), `docs/handoff-relay8c-dec11.md` (R8C-1 through R8C-31), and `docs/handoff-relay8-dec11.md` item inventory (R8-1 through R8-39). Completed splits, cache work, parsing splits and performance fixes listed there are not being redone.

Items are numbered SW01-1, SW01-2, … with evidence.

## Items

- **SW01-8: lap recorder SQLite ownership no longer depends on nonisolated actor `deinit`.** The raw `OpaquePointer` is owned by a small `SQLiteHandle` box opened under SQLite `FULLMUTEX`; actor methods dereference it only on the actor, and the box closes it when ownership ends. This removes a strict-concurrency hard diagnostic without weakening the actor boundary. Evidence: normal build green (`/tmp/swarm-services-build-lap-handle.log`); `LapTests` filter matched `LapTests` plus `SessionLapTests`, **15 tests, 0 failures** (`/tmp/swarm-services-focused-lap-handle.log`).

- **SW01-7: `CalendarService.swift` split along demonstrated responsibility seams.** The service file now keeps state, refresh scheduling and publishing (**391 lines**, down from **548**). Pure entry classification/homework assessment moved to `CalendarService+EntryClassification.swift` (**140 lines**); synchronous EventKit traversal and colour conversion moved to `CalendarService+EventKit.swift` (**21 lines**). This is a behaviour-preserving move, not a redesign: request IDs, refresh throttling and `EventKitReader` isolation are unchanged. Focused suites **32 tests, 0 failures** (`/tmp/swarm-services-focused-calendar-split.log`); normal build green in `/tmp/swarm-services-build-calendar-split.log`.

- **SW01-5: clean strict-concurrency comparison after the first hardening batch.** A full scratch strict build (`swift build --scratch-path /tmp/swarm-services-scratch-strict -Xswiftc -strict-concurrency=complete`) is green with **0 errors**; lane diagnostics fell from **40 unique** at baseline to **13 unique** (raw lane 327; whole-package raw 900 because compilation units duplicate diagnostics). Host load at start/end: **12.02/16.51/15.54** and **13.02/16.22/15.53**; build time 62.31 s. Remaining lane diagnostics are deliberately not yet papered over: nonisolated deinit ownership in `NowPlayingService`/`LapRecorder`, main-actor completion values in ordered note/file loads, the main-actor AgentLauncher fallback, power-source teardown, ScreenCaptureKit buffer transfer, one responsiveness captured-self diagnostic, and `AppRuntime.defaults`; see `/tmp/swarm-services-sc-full-after-races.log`.

- **SW01-6: recursive share validation no longer measures files on the main thread.** `ShareLinks.zipAndCopy` validated synchronously on `@MainActor`; `ShareSize.fileSystemSize` recursively enumerates directories, so a large dropped folder could stall the island before the async archive even began. Validation now runs in a detached user-initiated task and test injection proves the filesystem probe never sees `Thread.isMainThread`. Evidence: `ShareLinksTests` **15 tests, 0 failures** (`/tmp/swarm-services-focused-share-main.log`), including `testZipValidationMeasuresTheFilesystemOffTheMainThread`.

- **SW01-4: corrupted plaintext clipboard history is quarantined, never silently overwritten.** Failure-injection audit found that invalid bytes in `droppy.clipboard.v1` decoded as an empty history and the next save could replace them, losing the owner's only copy. The store now copies invalid plaintext once to `droppy.clipboard.v1.corrupted`, removes it from the live key, exposes `historyUnavailable`, and permits new valid clips to be saved without touching the quarantined bytes. Regression first failed to compile because `corruptedStorageKey` did not exist; after the fix `ClipboardParityTests` **10 tests, 0 failures** (`/tmp/swarm-services-focused-clipboard-corrupt.log`). This covers failure lane entry “truncated/corrupted JSON × clipboard persistence”.

- **SW01-2: strict-mode compile blocker fixed.** `AgentHub.shared` now uses an explicit main-actor factory rather than a static closure initializer whose nested actor hops strict concurrency rejected; actor calls pass all default arguments explicitly. Behaviour unchanged. Evidence: strict audit build progressed from emit-module failure to `Build complete! (14.54s)` in `/tmp/swarm-services-sc-after-hub3.log` (host load **11.27/10.74/13.36**); focused `AgentHubTests` **13 tests, 0 failures** (`/tmp/swarm-services-focused-agenthub.log`). Commit `70b85edb`.

- **SW01-3: concurrent service result/state writes serialized.** Real shared mutable-state hazards found in SW01-1 were fixed without changing behaviour: `DropLoads` no longer uses a bare `nonisolated(unsafe)` array, Note drop slots and parallel agent-store result slots are owned by `OSAllocatedUnfairLock`, agent store providers are immutable `Sendable` values, locale overrides and the screen-recording ownership bit are lock-protected, the localization catalog is immutable, localization revision publication is main-actor-bound, watchdog timestamps use stateless `Date.ISO8601Format()`, clipboard sync debounce is a cancellable task rather than a `DispatchWorkItem` touched by nonisolated `deinit`, media/share/IPC closure boundaries that genuinely cross executors are `@Sendable`, and MCP replies capture immutable values. New `ServicesConcurrencyTests` hammer these paths: **1,000 concurrent drop completions**, 100 interleaved note-provider loads, 1,000 concurrent localization reads/writes, and 1,000 formatter/ownership accesses. Evidence: new stress suite **4 tests, 0 failures** (`/tmp/swarm-services-focused-concurrency.log`); existing modified-seam suites **84 tests, 0 failures** (`/tmp/swarm-services-focused-races-batch.log`); normal `swift build` green with no new warnings in `/tmp/swarm-services-build-races3.log`. Commit `ede789ae`.

- **SW01-1: strict-concurrency audit baseline.** Ran `swift build -Xswiftc -strict-concurrency=complete` with output in `/tmp/swarm-services-sc.log` (12:57:53–13:00:04; host load **10.56/11.41/18.34 → 17.55/16.93/19.76**). The audit build does not yet compile because `AgentHub.swift`'s shared-instance construction triggers the strict-mode error “default argument cannot be both main actor-isolated and actor-isolated” at line 90; that is the first lane defect to fix. Swift batch compilation repeats diagnostics once per batch, so both raw and deduplicated `(file,line,column,message,kind)` counts are recorded. Lane scope below excludes `Services/Transform`, `Services/Launcher` and `Services/Droplets`.

  | Count | Raw diagnostics | Deduplicated diagnostics |
  |---|---:|---:|
  | Whole app target | 1,582 | 63 |
  | Services+Models lane | 1,009 | 40 |

  Deduplicated lane diagnostics by kind: `SendableClosureCaptures` 13; actor-isolation/uncategorized 10; `MutableGlobalVariable` 9; `SendingRisksDataRace` 8.

  Deduplicated lane diagnostics by file:

  | File | Count |
  |---|---:|
  | `Services/MediaScriptRunner.swift` | 5 |
  | `Services/Notes/NoteCapture.swift` | 5 |
  | `Services/NowPlayingService.swift` | 4 |
  | `Services/Agents/AgentIPCServer.swift` | 4 |
  | `Services/AgentActivityReader.swift` | 3 |
  | `Services/L10n.swift` | 3 |
  | `Services/Responsiveness.swift` | 2 |
  | `Services/Share/ShareModel.swift` | 2 |
  | `Services/ClipboardSync.swift` | 2 |
  | `Services/AgentLauncher.swift` | 2 |
  | `Services/FileActions.swift` | 2 |
  | `Services/AppRuntime.swift` | 1 |
  | `Services/Live/RecordingIndicator.swift` | 1 |
  | `Services/MainRunLoopMonitor.swift` | 1 |
  | `Services/Capture/ScreenRecorder.swift` | 1 |
  | `Services/SystemStatsService.swift` | 1 |
  | `Services/Integrations/MCPStdioTransport.swift` | 1 |

  Real race candidates identified from the audit before editing: unsynchronized mutable locale override (`L10n.overrideLocale`), mutable recording ownership, non-Sendable formatter sharing, parallel transcript-store result writes, item-provider result writes, callback/result closures crossing executors, and main-actor teardown occurring from nonisolated `deinit`. The lock-protected slots in `DropLoads` are correct in intent but use `nonisolated(unsafe)` without its invariant being proved at the declaration.
