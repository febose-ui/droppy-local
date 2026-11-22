# Pass 17 — 22 Nov 2026: Agents poll reads in parallel

Cut from `pass16/plan-2026-11-22` @ `ddd7fff` (haptic drop tick). One change, asked for as "optimise it".

## The cost

`AgentActivityReader.sessions` collected every SQLite-backed provider
serially:

```swift
Self.storeProviders.keys.filter(tools.contains).flatMap { storeSessions($0, now: now) }
// …then t3Sessions(now:) after that
```

Each store read is its own `sqlite3` subprocess. On this host the T3
projection db is 4.7 GB and its run query alone measures ~0.345 s
(pass 15); the poll also stacked Devin's `sessions.db`, OpenCode and
Antigravity behind it. Pass 14's smoke showed the agent-refresh thread
inside `readT3` for most of a 5 s sample window. A poll fires every 3 s
while the page is open, so the serial stack was real wall time.

## The change

- `storeTools` (enabled store providers) plus an optional T3 slot now run
  under one `DispatchQueue.concurrentPerform` — the subprocesses are the
  slow part and are independent, so the poll costs the slowest single
  read (~0.35 s here) instead of the sum.
- `storeSessions`/`t3Sessions` are `nonisolated`: they only touch
  `let` state plus the caches, which moved into `StoreCaches`, a small
  `@unchecked Sendable` box holding both dicts and one `NSLock`.
  Lock covers lookup and store only — the slow `sqlite3` call happens
  outside it so providers never serialise on the lock. (First cut kept
  them actor-isolated; release warned correctly, so the box.)
- Result order is unchanged — stores then T3, exactly as the old `+`
  expression, so `uniqueSessions` dedup picks the same winners.
- New test `testStoreAndT3ReadsMergeFromOneHome`: one fixture home with a
  live Devin session *and* a running T3 thread; both must appear — the
  parallel merge can't drop one side.

## Verified

- Debug: **805 tests, 1 skipped, 0 failures** (804 + 1 new)
- Release: **805/1/0, zero warnings**
- `git diff --check` clean

## Still open

- Live wall-time sampling on the real host db wasn't re-run (the scratch
  smoke rig is stopped); the per-read costs are measured, the overlap is
  structural.
- PRs #43–#64 queue for the owner; installed app still the pass-12 build.
