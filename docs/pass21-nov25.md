# Pass 21 — 2026-11-25: metrics-shaped T3 lap reads

Solo cleanup pass in the main checkout, directly on top of the uncommitted
pass-18/19/20 tree. No subagents. Scope: the open performance/data-minimisation
note left by pass 20 — T3's hosted-lap query still transferred far more text
than a metrics caller needed, and repeated the same run/thread metadata on
thousands of turn-item rows.

## The defects

1. One projection query returned every relevant turn item joined to its run,
   thread, project and provider-thread metadata. The workspace root, thread
   title, provider thread id, native transcript id, run state and timestamps
   were therefore repeated for every command/reasoning/item row. On this
   machine's seven-day window that meant about **6.7 MB** of JSON for about
   **6,200** item rows.
2. AI Stats correctly asked `LapBuilder` for metrics only, but the database
   query still extracted every ordinary command's input text. Metrics need a
   command event for timing and commit evidence for hashes; they do not need
   the text of `npm test`, build invocations, paths or command lines that may
   contain secrets. The unnecessary text crossed the SQLite process boundary
   and stayed in the row cache even though replay steps were then discarded.
3. The pass-20 cache had no concept of reader shape. Once metrics rows were
   made smaller, reusing them for a full replay read would have silently lost
   ordinary command text.

## The fix

- The read is now normalised into two small projections:
  - one row per relevant run for thread/project/provider/run metadata;
  - one row per relevant turn item, keyed only by `runID`.
  The item projection no longer repeats long provider-thread ids, workspace
  roots, thread titles, native ids, run timestamps or the unused requested and
  ordinal columns.
- Metrics-shaped item reads preserve commit-looking command input and its
  capped output because commit hashes are exact metrics. Ordinary command input
  is replaced in SQL by the one-byte placeholder `-`; it still forms a command
  event for timing, but its text never leaves T3's database. Full replay reads
  still carry the real command text.
- Deleted threads are filtered inside the item query too, so their prompts and
  commands are not extracted merely to be discarded during grouping.
- The row cache records whether it holds full or metrics rows. Full rows are a
  safe superset for a later metrics read; metrics rows are never reused when a
  caller asks for full replay steps.
- Tool title fallback remains exact after the projection cleanup: SQL coalesces
  `toolName` with the title, and parsing again uses the title's first word, so
  a title such as `Write file` still counts as an edit.
- Because item rows are now grouped by run rather than arriving in one
  thread-ordered stream, the title fallback prompt is chosen chronologically
  instead of depending on row order.

## Regression tests

Focused `T3LapReaderTests` now covers 9 cases with temporary SQLite fixtures;
the real home database is never read by tests:

- a provider lap carries steps, commit hash, edited/read files, stable native
  id, hidden-folder filtering and metrics-only behavior, including edit
  detection from a dynamic tool's title fallback;
- queued prompts exclude queue waiting from agent time while keeping the
  request timestamp as the lap start;
- hook/native-log/hosted copies of one session never double-count, and two
  hosted copies of one native transcript collapse;
- a missing database or missing workspace root produces no invented lap;
- an unchanged database is not reread for a later narrower window;
- delegated starts, idle compaction and usage-limit resumes are not human
  steps, while the first real steer counts as one;
- metrics SQL withholds ordinary command text but keeps commit input/output;
- metrics rows are not reused when full replay steps are needed;
- a deleted thread contributes no rows to the item query at all.

Adjacent suites remained green: `DropletFeatureTests` + `AgentsAuditTests`
(**8/8**) and `SessionLapTests` (**15/15**).

## Measurement

Same-machine smoke evidence, not a controlled benchmark. The seven-day live
store changed while measuring, and the original/final query windows were cut a
few minutes apart; both warm shapes nevertheless covered **6,201** relevant
item rows across **37** runs. The first sample was taken while the release
compile was running, so treat the times as load-dependent.

| query shape | JSON bytes | direct sqlite time samples |
| --- | ---: | --- |
| pass-20 single full join | **6,724,612** warm size | **0.646 s**, then **0.249/0.217 s** |
| pass-21 split full read | **3,582,296** | **0.131/0.141/0.140 s** |
| pass-21 split metrics read | **2,554,875** | **0.112/0.121/0.140 s** |

That is a **46.7%** byte reduction even for a full replay read and a **62.0%**
byte reduction for the AI Stats metrics read. The best warm direct-read time
fell from **0.217 s** to **0.112 s** (about **48%** lower), although time on
this shared host is much less stable than the byte counts. The byte reduction
also means less prompt/command material is ever materialised outside SQLite.

Final bundled `--lap-report` smokes in fresh processes exited 0 in **1.62 s**
and **0.37 s** real (OS/file-cache variance; the in-process cache does not cross
processes). The two outputs were identical: six cards, including the hosted
Devin/Antigravity lanes and merged Claude/Codex lanes without duplicate hosted
copies.

## Verification

- Focused: `swift test --filter T3LapReaderTests` — **9 tests, 0 failures**
- Focused: `swift test --filter 'DropletFeatureTests|AgentsAuditTests'` — **8 tests, 0 failures**
- Focused: `swift test --filter SessionLapTests` — **15 tests, 0 failures**
- Debug: `swift test` — **820 tests, 1 skipped, 0 failures**, zero warnings
- Release: `swift test -c release` — **820 tests, 1 skipped, 0 failures**, zero warnings
- `scripts/bundle.sh release` — clean, zero warnings
- `codesign --verify --deep --strict "build/Droppy Local.app"` — clean
- `git diff --check` — clean

## Still open

- Passes 18, 19, 20 and 21 remain uncommitted in the main checkout; the owner
  has not asked for a commit or PR in this session.
- `/Applications/Droppy Local.app` was not replaced.
- T3's projection database is a private format. A T3 update can change it; the
  reader fails closed to no hosted laps rather than inventing data.
- Run metadata and items are read by two SQLite invocations. A write committed
  exactly between them can make very new work wait for the next read because
  item rows without run metadata are dropped; it cannot duplicate or invent a
  lap, and the pre-read cache stamp invalidates after that write.
- Hosted laps still do not know how long the human spent reading an approval
  prompt, so `handsOnSeconds` is nil and leverage still comes only from hooked
  laps.
- Standalone OpenCode history is still not imported; OpenCode is covered when
  T3 hosts it.
