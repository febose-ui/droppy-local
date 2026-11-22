# Pass 13 — Devin recognition on the Agents page (2026-11-22)

Branch `pass13/plan-2026-11-22`, worktree `../droppy-pass13`, on top of pass 12
(`d8aab00`). The ask: keep hunting what is wrong in the Agents area, and let it
recognise Devin plus make room for other providers.

## What was wrong

The Agents page only knew Claude Code, Codex, T3, Grok, the process-scanned
CLIs (Gemini/Cursor/Copilot) and the two SQLite stores (OpenCode,
Antigravity). Devin runs on this Mac all day — including the session writing
these words — and never showed up.

## The fix (`489d5c3`)

`DevinAgentReader` reads `~/.local/share/devin/cli/` read-only:

- `sessions.db` → session rows: `id`, `title`, `working_directory`, `model`,
  epoch-second `created_at`/`last_activity_at`, `hidden` flag.
- `session_locks/<id>.lock` → the owning process's pid. A session counts only
  while that pid is alive — locks persist after exit, so the file's presence
  alone means nothing (verified live: `beaded-shop`'s lock outlives its dead
  pid; `first-aftermath`'s is alive).
- `live_row_times` → one row per in-flight tool call / reply / thought, with
  an ISO `started_at`. A live row on a pid-alive session means *working*; it
  also keeps a >15-minute command working past the `last_activity_at` horizon
  (the `OR EXISTS` clause), because a long `exec` writes no new timestamps.

A session shows while locked-alive, as *working* while a live row exists, and
as *done* for 15 minutes after going quiet. `hidden` rows and lock-file names
that could escape the locks directory (`../`, `/`) are excluded. Devin is
observe-only — there is no hook to approve or steer through.

### The "other providers" half

`storeSessions` was a hardcoded opencode/antigravity ternary. It is now a
`StoreProvider` table keyed by `AgentSession.Tool`: recognising another
SQLite-backed provider is one `Tool` case, one table entry, a visibility key,
an id prefix and an icon — the monitor's cache/stamp/poll logic needs nothing
new. `.devin` also maps in `t3Tool`, so a Devin run hosted by T3 names itself
"Devin in T3" via the existing `via` row; `uniqueSessions` dedupes it against
the T3 run whenever T3 records the codename as its native session id.

Everything downstream was already generic and picked `.devin` up unmodified:
the Settings provider toggles (`Tool.allCases`), the board's Observing state
(hook-membership derived), the menu-bar item, pill orbs (`AgentToolTile` → a
new `devin` prefix style: `memorychip` on ink `#8AB4FF`), `AgentNames.short`
("Devin" needs no suffix strip), and `AgentLauncher` (empty app list — row's
Terminal action resolves the terminal through `processID` → `activateOwner`).
Launchable targets stay `.claude/.codex/.opencode` — Devin is not handed work.

## Tests (+3 → 800)

`AgentStoreReaderTests` builds the real schema in a temp sqlite and lock
files in a temp home (the real `~/.local/share/devin` is never touched):

- `testDevinWorkingIdleAndStaleLocks` — working/idle mapping, `devin-` id
  prefix, project/task/pid/repoPath fields, `isObserveOnly`, `statusSince`
  from `live_since`; expired, lock-less and `hidden=1` sessions stay out.
- `testDevinLiveRowBeatsAnOldHorizonAndMissingTitles` — a live row keeps a
  stale-timestamp session working; a `NULL` title falls back to the project.
- `testDevinLockPidRejectsBadIdsAndWords` — pid parsing, path-escape
  rejection, `activity()` word mapping, `isoDate`, `t3Tool("devin")`,
  visibility key.

Also verified against the real store read-only: the reader's query returns
the live sessions (`first-aftermath` = this session, working, `tool:exec`),
dead sessions carry dead-pid locks, and stale `live_row_times` rows ride
along harmlessly because only pid-alive sessions are considered.

## Verification

- Debug: **800 tests, 1 skipped, 0 failures**, zero warnings.
- Release: **800 tests, 1 skipped, 0 failures**, zero warnings.
- Focused `AgentStoreReaderTests`: 7/7.
- Live read-only probe of the real `sessions.db` + `session_locks` (above).

## Still open / limits

- Devin is observe-only: no approve/steer/handoff. A `devin` CLI handoff
  protocol could come later — deliberately not guessed at.
- An interrupted in-flight row in a still-open session can leave a stale
  `live_row_times` entry showing "working" until the session writes again or
  exits; rare and self-healing. A pid-alive check cannot help there — the
  session *is* alive; only the row is stale. Accepted trade-off vs hiding a
  legitimately long command.
- Devin-inside-T3 may double-list (the T3 run and the Devin session) when T3
  does not record the Devin codename as its native session id — same
  best-effort dedupe rule as every provider.
- Sessions whose `devin` CLI is running with no open session row (e.g.
  `devin --help`) produce nothing — the store only knows named sessions.
- The format is Devin's private one; a CLI update can change the schema.
- `/Applications/Droppy Local.app` is still the pass-12 build.
- PRs #43–#59 untouched — owner merges/closes.
