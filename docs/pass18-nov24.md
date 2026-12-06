# Pass 18 — 2026-11-24: AI Stats counts unhooked sessions without a serial stall

Solo pass in the main checkout, starting at `main` `63f4af3` (pass 17 merged).
No subagents. Scope: one documented data-source mismatch in the AI Stats
droplet, plus the log-reader stall exposed when that source was finally used.

## The defects

1. The parity handoff describes AI Stats as reading local `LapRecorder` **and**
   `SessionLapReader` data, and `AgentStatsSummary`'s own comment says the
   same. The sheet only read `AgentHub.shared.lapRecorder` — the hook database —
   so a Claude Code or Codex session that was not connected through the hook
   (including work from before the hook was installed) counted as zero agent
   time, step-ins and commits.
2. Enabling that documented source exposed why it had not been enabled:
   `SessionLapReader` parsed every multi-megabyte JSONL file one file at a
   time. A real-data smoke of just today's logs took about **3.98 s real**.
   The AI Stats sheet uses a seven-day window, so the serial reader would have
   left a multi-second spinner.

## The fixes

- `AgentStatsSummary.from(hook:log:)` is the pure merge point: it uses
  `LapBoard.merge`, then aggregates the surviving laps. A hooked lap wins over
  the same session's log copy because only the hook measured hands-on approval
  time.
- The AI Stats sheet now reads the hook database and the Claude/Codex logs
  concurrently for the same seven-day window, with the existing hidden-folder
  privacy filter applied by `SessionLapReader`.
- `SessionLapReader` still discovers files and resolves its cache in the same
  order, but independent uncached files now parse in a task group. Results are
  reassembled by their original file index, preserving the deterministic
  Claude-then-Codex order and all existing parser behaviour: the 2 MB line
  guard, redaction, lowercased stable ids, hidden-folder filtering, cut windows,
  step ordering and hook/log dedupe are unchanged.
- A repeated same-second read can still hit the existing file/mtime cache;
  cached entries remain keyed by file, window start and modification date, and
  only uncached files pay parsing work.

## Regression tests

- `testAIStatsMergesLoggedSessionsWithHookedLapsWithoutDoubleCounting`: a
  hooked Claude lap plus its log duplicate plus one unhooked Codex lap must
  aggregate as two sessions, not three, while preserving the hook's hands-on
  minutes. Before the implementation it failed to compile because the merge
  entry point did not exist; after the implementation the focused droplet suite
  passed 6/6.
- `testReaderMergesClaudeAndCodexLogsFromOneHomeInOrder`: fixture Claude and
  Codex logs under one temporary home must produce both stable ids in their
  original deterministic order through the concurrent reader. The focused
  session-lap suite passed 11/11.

## Measurement

Real logs on this machine, reading today's Claude/T3-Claude/Codex JSONL files
through `--lap-report` in a fresh process:

- before concurrent parsing: **3.98 s real**, 8 output lines
- after concurrent parsing: **0.91 s real**, 8 output lines

This is a same-machine before/after smoke, not a statistically controlled
benchmark; the point is that the previously serial wall-clock cost no longer
waits for every large log in turn.

## Verification

- Focused: `swift test --filter DropletFeatureTests` — **6 tests, 0 failures**
- Focused: `swift test --filter SessionLapTests` — **11 tests, 0 failures**
- Debug: `swift test` — **807 tests, 1 skipped, 0 failures**, zero warnings
- Release: `swift test -c release` — **807 tests, 1 skipped, 0 failures**, zero warnings
- `scripts/bundle.sh release` — clean
- `codesign --verify --deep --strict "build/Droppy Local.app"` — clean
- `git diff --check` — clean

## Still open

- The change is uncommitted in the main checkout; the owner has not asked for a
  commit or PR in this session.
- `/Applications/Droppy Local.app` was not replaced.
- AI Stats still covers Claude/Codex hook laps plus Claude/Codex logs. Devin,
  T3, OpenCode and other providers have live-session readers but no compatible
  historical lap format, so they are not invented into the totals.
- A later performance pass could cache parsed sessions independently of the
  exact `since` timestamp. The existing cache only helps repeated reads of the
  same window and file modification state; the concurrency fix intentionally
  avoided changing those semantics.
