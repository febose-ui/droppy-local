# Pass 19 — 2026-11-24: AI Stats reuses parsed session logs incrementally

Solo pass in the main checkout, directly on top of the uncommitted pass-18
tree. No subagents. Scope: the recorded pass-18 follow-up — reopening AI Stats
should not reparse every Claude/Codex JSONL log merely because the seven-day
window's exact start time has moved.

## The defect

Pass 18 made log parsing concurrent, but its cache key still included the exact
`since` timestamp. AI Stats asks for "seven days ago" at the current second, so
two openings almost never share a key. Every open reparsed the same large logs.
A first attempt to cache only finished laps exposed a second problem: active
JSONL files change often, so their modification dates invalidated the cache and
the largest files were reparsed anyway.

## The fix

- `SessionLapReader` now caches **parser state** per file rather than a lap for
  one exact window. The state contains the session's parsed events, metadata and
  pending Claude Bash calls; each request cuts those events to its exact
  `since` window, so window semantics are not rounded or approximated.
- Logs are treated as append-only while refreshing. If a cached file grows, the
  reader seeks to the byte offset it had already consumed and parses only the
  appended bytes. If it shrinks or the cached parser kind does not match, it
  safely falls back to a full parse.
- Trailing partial JSON records are not consumed. Their bytes remain the next
  read's starting point, so a line observed half-written is completed instead
  of being lost. The one-shot parser used by existing tests still accepts a
  final unterminated record for compatibility.
- Pending commands stay as parser state. When a later tool result arrives, the
  completed command replaces the pending one rather than duplicating it; a
  still-running command continues to count once.
- Parser state is mutated in its concrete Claude/Codex form while consuming
  lines, avoiding a copy-on-write copy of the event array for every line.
- AI Stats now asks for metrics-only laps. It still receives exact agent time,
  step-in counts and commit counts needed for the sheet and hook/log dedupe,
  but does not pay to rebuild replay strings, redaction and overlap bookkeeping
  that the sheet never displays. Full laps remain the default for the other
  lap readers.
- Cache hits are reassembled by original file index, preserving the pass-18
  deterministic Claude-then-Codex order. Hidden-folder filtering, stable
  lowercased ids, the 2 MB line guard and redaction behavior for full laps are
  unchanged.

## Regression tests

Focused `SessionLapTests` now covers 15 cases. New pass-19 coverage includes:

- a cached parsed log is recut for a narrower window without reparsing;
- an appended Claude tool result completes a pending command exactly once;
- a half-written JSONL record is ignored until its newline arrives, then parsed;
- metrics-only laps keep session/time/step-in/commit/file counts while leaving
  replay steps and overlap paths empty;
- the pass-18 mixed Claude/Codex ordering fixture remains green.

## Measurement

Release-mode measurement on this machine's real seven-day Claude/T3-Claude/
Codex logs, one in-process reader, 41 resulting laps:

- first cold read: **1.452 s**
- repeat reads with the window advanced by one second: **0.161 s, 0.149 s,
  0.148 s**

This is a same-machine smoke measurement, not a controlled benchmark. The key
comparison is cold versus warm in the same build; before this pass, the exact
`since` cache key meant ordinary AI Stats reopenings behaved like cold reads.
A stable 13.3 MB fixture also measured roughly **2.36 s cold** versus **0.04 s
warm** in the debug test runner, confirming that unchanged files are reused
rather than reparsed.

## Verification

- Focused: `swift test --filter DropletFeatureTests` — **6 tests, 0 failures**
- Focused: `swift test --filter SessionLapTests` — **15 tests, 0 failures**
- Debug: `swift test` — **811 tests, 1 skipped, 0 failures**, zero warnings
- Release: `swift test -c release` — **811 tests, 1 skipped, 0 failures**, zero warnings
- `scripts/bundle.sh release` — clean, zero warnings
- `codesign --verify --deep --strict "build/Droppy Local.app"` — clean
- `git diff --check` — clean

## Still open

- Passes 18 and 19 remain uncommitted in the main checkout; the owner has not
  asked for a commit or PR in this session.
- `/Applications/Droppy Local.app` was not replaced.
- The cache is in-memory and per app launch. A cold launch still pays the first
  parse; this pass removes repeated and append-only reparsing, not the initial
  scan.
- Historical laps for Devin/T3/OpenCode remain absent because those tools have
  no compatible historical lap format; they must not be invented.
