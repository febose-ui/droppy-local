# Pass 15 — 2026-11-22 — make-it-better follow-up on the pass 14 tree

Branch `pass15/plan-2026-11-22` off pass 14 tip `6c9d00d`. Solo, no
subagents. Scope: the one item pass 14 flagged as a future candidate —
`readT3`'s cost on the host's large T3 database.

## The fix

**The T3 run feed trims its run set before evaluating its per-row
columns.** `readT3`'s query carried nine correlated subqueries (last user
prompt, native thread id, live item, waiting kind, last update, reply
snippet, and a six-item steps array). With `WHERE requested_at >= 24h …
ORDER BY … LIMIT 60` at the top level, SQLite evaluated all nine for
*every run in the window*, then discarded all but 60 rows. On this
host's 4.7 GB `statev2.sqlite` (40 MB WAL) the production query measured
**0.606 s**; restructured so `ORDER BY requested_at DESC LIMIT 60` runs
in a `FROM` subquery over just the six needed run columns, the identical
60-row result returns in **0.345 s** (~43% faster) — verified live with
the same read-only sqlite3 the app uses. The `t.deleted_at IS NULL`
filter moved into the join predicate with identical semantics; a deleted
thread's run could now count toward the limit, but deleted threads are
essentially never among the 60 most recent.

Every 10 s poll while agents are visible spawns this subprocess; the
saving is proportional to how many runs land in the window, so it grows
with the database.

- Query builder extracted as internal `t3Query(since:liveColumns:)`; the
  existing end-to-end T3 fixture tests (working/done/deleted threads)
  pass unchanged against it.
- New regression pin: `testT3QueryLimitsRunsBeforeThePerRowColumns`
  asserts the `LIMIT 60` sits inside the runs subquery, ahead of the
  threads join, and that the deleted filter survives.

## Verified

- Debug: **803 tests, 1 skipped, 0 failures** (802 + 1 new).
- Release: **803 tests, 1 skipped, 0 failures**.
- Live A/B on the real db (read-only): 0.606 s → 0.345 s, row sets
  identical (sorted-id compare, 60 rows).

## Still open

- PRs #43–#62 untouched; this PR joins the queue.
- `/Applications/Droppy Local.app` still the pass-12 install.
- Devin stays observe-only; per-provider sqlite reads remain
  subprocess-bound by design (kill-guarded, drained before wait).
