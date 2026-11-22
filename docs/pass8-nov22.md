# Pass 8 — 2026-11-22

## Base and inputs

- **Starting SHA:** `a9dbb64` (tip of `pass7/plan-2026-11-22`, PR #54 — left open and untouched).
- **Branch/worktree:** `pass8/plan-2026-11-22` at `/Users/ops/droppy-pass8`, solo pass, no subagents.
- **Scope:** re-verify the pass-7 baseline, fix the `watchAudio` CoreAudio listener accumulation pass 7 flagged, then hunt leftover daily-use bugs. "Coming later" and out-of-scope items stayed skipped.

## Baseline re-verified

- **Debug:** 787 tests, 1 skipped, 0 failures, zero warnings — matches pass 7.
- **Release:** 787 tests, 1 skipped, 0 failures, zero warnings — matches pass 7.

## Regression hunt — finding (with regression tests)

1. **Every audio device switch added a permanent CoreAudio listener** (`8901e6b`).
   `outputChanged`/`inputChanged` registered a fresh `AudioObjectAddPropertyListenerBlock` on each new default output/input device and never removed the old one. The stale listeners were functionally harmless — `volumeChanged`/`micChanged` guard on the current device — but every AirPods connect/disconnect or device hop left another dead registration in the audio server for the life of the process. Fix: `AudioDeviceWatch` keeps the (device, property, listener-block) triple and removes the previous registration before watching a new device; a failed add leaves nothing to remove later. Two tests pin the contract with injected HAL calls: `testSwitchingTheWatchedAudioDeviceRemovesTheOldListener` (three switches → exactly three adds, two removes) and `testAFailedAudioWatchAddLeavesNothingToRemove`. The type is new, so the tests pin the swap contract rather than execute the old add-only path — same approach as pass 6's unrar pin; no hardware needed.

## Areas inspected with no defect found

- **Agents transport:** `AgentIPCServer` (0600 socket, `getpeereid` uid check, one request per connection, safe stale-socket handling), `AlwaysAllowRule`/`words` (unsafe-character and `neverAlways` coverage), `SecretRedactor` patterns.
- **Agents reading:** `AgentMonitor` poll/backoff loop, Claude/Codex/T3 readers with mtime+WAL caching and T3 read timeouts, `AgentAnnouncer` (per-agent waiting clock, done gap), `ProcessAgentScanner` (sysctl scan, CPU-share working detection), `GitOverlapDetector`, `AgentGit`/`AgentWorktrees`/`AgentCheckpoints` (throwaway index, never touches the real one).
- **Daily input:** `ShakeDetector` reversal logic and sensitivity clamping, `ShortcutCenter` (conflict clearing, "none" persistence, suspend/resume during recording, advisories), `IslandMenuTracking`.
- **Files/actions:** `FileActions` quick tiles, `FileConverter` unique destinations, `DropLoads` ordered multi-load, `MediaScriptRunner` timeout/error envelope.
- **Music/media:** `AudioOutput` device listing/switching, `LyricsService` (disk-before-network cache, honest "Unsynced" flag, LRC parsing).
- **Other services:** `LaunchAtLoginService` (system truth wins), `MeetingLinks` (click-only join, pure detection), `ValidationRecorder` (opt-in only), `WindowList`, `RevisionSource`/`RevisionService` (cache on success only, stage-aware topics).
- **Store:** `DroppyStore` full read — notes reorder/undo/lenient decode, homework tick-offs, compact-width priority.

## Tests

- **Debug:** 789 tests, 1 skipped, 0 failures, zero warnings (787 + 2 new).
- **Release:** 789 tests, 1 skipped, 0 failures, zero warnings.

## Still left

- PRs #43–#54 remain open for the owner; nothing merged or closed.
- `/Applications/Droppy Local.app` is still the pass-2 build — this pass ran tests only, no app probes were needed.
- The `watchAudio` swap is contract-pinned by tests; live verification needs audio devices to appear/disappear.
- "Coming later" list unchanged.
