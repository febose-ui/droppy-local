# Pass 20 — 2026-11-25: AI Stats counts T3-hosted agent work

Solo pass in the main checkout, directly on top of the uncommitted pass-18/19
tree. No subagents. Scope: the largest documented data gap left by pass 19 —
historical laps for agents hosted by T3 Code. Devin, Antigravity and OpenCode
work inside T3 had no representation in AI Stats, the away summary or
`--lap-report`; Claude/Codex work inside T3 needed to merge without duplicating
the same session's native transcript.

## The defects

1. AI Stats combined the hook database with native Claude/Codex logs, but a
   large share of this machine's agent work is hosted by T3. Devin and
   Antigravity sessions had no local native lap file at all, so their time,
   step-ins, commits and edited files were invisible rather than merely
   approximate.
2. T3-hosted Claude/Codex sessions do have native transcripts. Importing T3
   rows without an identity rule would count the same work once from T3 and
   once from `~/.claude` or `~/.codex`.
3. A queued T3 prompt records when it was typed as well as when its run actually
   started. Treating queue time as agent work inflates minutes; treating every
   automatic delegated or resume input as a human prompt inflates step-ins.

## The fix

- New `T3LapReader`: a read-only SQLite reader for T3's
  `~/.t3/userdata/statev2.sqlite`. It follows the existing store-reader rules:
  `sqlite3 -readonly` with a kill guard, small projected columns, no database
  writes, hidden-folder filtering, no lap when T3 supplies no workspace root,
  and no invented data when the database or a field is missing.
- T3 runs and turn items become the existing `LogEvent`/`LapBuilder` model.
  User prompts, commands, file changes, reads/edits, commits and generic agent
  activity keep the same redaction and metric rules as native logs. Command
  output leaves the database only for commands that look like commits because
  the hash is needed; prompts and commands are capped in SQL.
- Queue waits are not work: a queued prompt remains the lap's honest start, but
  the agent-time boundary is the run's payload `startedAt`. Active unfinished
  runs extend only to `now`; missing/cancelled-before-start runs produce no lap.
- `Lap.nativeSessionID` records the provider transcript id known to T3. It is
  used only for identity, never displayed. `LapBoard.merge(hook:log:hosted:)`
  keeps the existing hook-over-log rule, drops hosted copies when either source
  has the same native session, and dedupes hosted laps against one another.
  Hosted Devin/Antigravity laps have no competing native file on this machine,
  so they survive as the only record.
- T3's automation is not hands-on input. Delegated child-thread prompts,
  provider-created inputs, idle `/compact` inserts and usage-limit resumes are
  excluded from prompts. A real `steer` is now a distinct log event, so the
  first human steer of an automatically started agent still counts as a
  step-in.
- `AgentKind` now names OpenCode, Antigravity and Devin, using the underlying
  provider rather than pretending T3 itself authored the work.
- AI Stats reads hook laps, native logs and hosted T3 laps concurrently for the
  same exact seven-day window. The away summary and `--lap-report` use the same
  merge rule.
- The reader caches the small rows it already read while the database/WAL
  modification stamp is unchanged. A later, narrower exact window is recut from
  those rows instead of spawning SQLite again; a changed database invalidates
  the cache. Empty reads are not cached, so a transient failed/empty read cannot
  pin an empty result.

## Regression tests

Focused `T3LapReaderTests` covers 6 cases with temporary SQLite fixtures; the
real home database is never read by tests:

- a provider lap carries steps, commit hash, edited/read files, stable native
  id, hidden-folder filtering and metrics-only behavior;
- queued prompts exclude queue waiting from agent time while keeping the
  request timestamp as the lap start;
- hook/native-log/hosted copies of one session never double-count, and two
  hosted copies of one native transcript collapse;
- a missing database or missing workspace root produces no invented lap;
- an unchanged database is not reread for a later narrower window (the fixture
  database is made unreadable after the first read);
- delegated starts, idle compaction and usage-limit resumes are not human
  steps, while the first real steer counts as one.

Existing focused coverage was also extended: `DropletFeatureTests` pins the
AI Stats hook/log merge, `SessionLapTests` remains green against the shared
builder change, and `AgentsAuditTests` pins the new provider-kind mappings.

## Measurement

Same-machine smoke evidence, not a controlled benchmark. The host was heavily
loaded by unrelated agent/browser work (load average roughly 30–45) during
these measurements:

- Real seven-day T3 window at measurement time: about **4,989 relevant turn
  items** and **5.4 MB** of JSON projected by the read-only query.
- Repeated direct `sqlite3` query smokes varied widely under the load, roughly
  **0.44–1.61 s**; the first full JSON extraction measured **1.08 s**. This is
  why unchanged rows are cached in-process, while a changing database still
  pays for fresh truth.
- Debug `--lap-report` smoke: exit 0 in **4.09 s real** under the same load.
  It printed five cards, including hosted Devin lanes for `notion reverse` and
  `droppy`, hosted Antigravity lanes for `vitals-local` and `GrokBot`, and the
  merged Claude/Codex lanes in `GrokBot` without duplicate hosted copies.

Release `--lap-report` smokes after the final bundle build: **1.19 s** and
**0.31 s** real in fresh processes (OS/file-cache variance; the in-process row
cache is not shared across processes). Both printed the same five cards.

## Verification

- Focused: `swift test --filter T3LapReaderTests` — **6 tests, 0 failures**
- Focused: `swift test --filter DropletFeatureTests --filter AgentsAuditTests` — **8 tests, 0 failures**
- Focused: `swift test --filter SessionLapTests` — **15 tests, 0 failures**
- Debug: `swift test` — **817 tests, 1 skipped, 0 failures**, zero warnings
- Release: `swift test -c release` — **817 tests, 1 skipped, 0 failures**, zero warnings
- `scripts/bundle.sh release` — clean, zero warnings
- `codesign --verify --deep --strict "build/Droppy Local.app"` — clean
- `git diff --check` — clean

## Still open

- Passes 18, 19 and 20 remain uncommitted in the main checkout; the owner has
  not asked for a commit or PR in this session.
- `/Applications/Droppy Local.app` was not replaced.
- T3's projection database is a private format. A T3 update can change it; the
  reader fails closed to no hosted laps rather than inventing data.
- Hosted laps do not know how long the human spent reading an approval prompt,
  so `handsOnSeconds` is nil and leverage still comes only from hooked laps.
- Standalone OpenCode history is still not imported; OpenCode is covered here
  when T3 hosts it. The cold T3 query still runs whenever the database changes;
  further trimming would need careful proof that timing fidelity is preserved.
