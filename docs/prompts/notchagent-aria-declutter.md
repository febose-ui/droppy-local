# Task: Turn Droppy's notch into an Aria-style agent HUD ("NotchAgent") and declutter the island

You are working in the Droppy Local repo at `/Users/ops/droppy` (Swift package, native macOS notch app). Read `AGENTS.md` and `README.md` first and follow every rule in them (source of truth, build with `scripts/bundle.sh`, `swift test` and `swift test -c release` must pass, keep work inside `/Users/ops/droppy`, never edit `build/`). The working tree already has uncommitted changes (clipboard, ShelfTrayPage, `.agents/board.md`): do not discard them; commit your work in small, well-described commits on top.

This is a long, multi-pass job. Do not stop after one step. Work through the passes below in order, commit after each meaningful piece, rebuild and relaunch the app (`scripts/relaunch.sh`) and review snapshots (`DROPPY_SNAPSHOT_DIR`) after each pass. Every pass, re-open https://joinariapp.com and compare your UI with what Aria shows, then keep closing the gap until it reads as a one-to-one match of Aria's notch experience, built inside Droppy (our own code and art, Droppy's `DroppyUI` tokens; do not copy Aria's logo, name or assets).

## Reference: what Aria (joinariapp.com) does
- One small black panel in the notch; works without a notch (status item / drop-down fallback).
- Agents list: "Agents 5 running", rows like "Fix double checkout submission · Running · editing checkout.ts · 5m 16s", states Running / Observing / Waiting / Errored / Done, a breathing orb whose mood follows activity.
- Approval card: "Bash · Codex wants to run `$ psql production -f migrate.sql`" with Allow (Return), Always allow (Shift+Return), Deny (Esc) and a steer field; after steering shows "Instruction sent · Codex is running again".
- Replay: numbered steps per session (Read file → Asked to run X → You: instruction → Ran → Committed · 3 files).
- Laps: every session becomes a lap with agent minutes, hands-on minutes, step-ins, commits; one lane per agent with a mark each time you stepped in; secrets like `export STRIPE_KEY=…` masked; share as Stats only / Summary / Replay; all local.
- "While you were gone" away summary: what ran, what shipped, what is waiting for approval.
- Overlap warning when two agents touch the same file.
- Claude Code and Codex get approve + steer; Gemini CLI, Cursor, Copilot are observe-only.

## Pass 1 — Declutter the island (do this first)
In `Sources/DroppyApp/Views/NotchHUDView.swift` (`Tab`), the Shelf (`Views/Shelf/`) and Settings:
- Remove the **Focus** tab (Pomodoro/timer UI), the **Stats** tab, and the **Droplets** tab, plus their tool views, settings rows and Droplet Store entries that only exist for them. Delete dead code and tests that only covered them; keep the build and remaining tests green.
- Remove the Shelf's **Tray** page and **Widgets** page. Keep Now Playing (Home/Music). Make dragging a file onto the closed notch fall back sensibly (Clips), and update settings that referred to the tray.
- Keep: Home/Music, Schedule, Homework, Notes, Clips, Agents.
- **Every page must be the same height.** Pick one fixed content height and make all tabs use it (scroll inside if needed), so the panel never jumps between tabs. Respect the existing animation/height-report rules in AGENTS.md.
- Update AGENTS.md and README.md to match.

## Pass 2 — Make Agents the star
- Move **Agents** to the first tab and make it the default open page. The collapsed pill should show agent orbs (one per running session, coloured by state) and a count, plus a clear "needs approval" badge that wins over music/clock.
- Rebuild `IslandAgentsView` / `AgentMonitor` into Aria's Agents list, approval card, steer field and replay view described above.

## Pass 3 — Agent interceptor & IPC (inside Droppy, not a separate app)
- `AgentIPCServer.swift`: Unix domain socket at `/tmp/notchagent.sock` (owner-only permissions, 0600), newline-delimited JSON, Codable messages: `AgentRegistration`, `AgentTelemetry`, `ApprovalRequest`, `ApprovalDecision` (allow / alwaysAllow / deny), `SteerCommand`. Pure Apple frameworks only (Network / POSIX sockets), all callbacks reach the main actor through `onMain`.
- `bin/agent-hook` (POSIX sh or Python 3 stdlib only): a Claude Code `PreToolUse` hook and Codex approval shim. Sends `{agent_id, agent_type, state:"waiting_approval", command, repo_path}` and blocks until a decision; returns Claude Code's hook JSON (allow / deny with the steer text as the reason so the agent reads it). If Droppy isn't running, fail open to the agent's normal prompt, never silently allow.
- "Always allow" persists per repo + command pattern.
- Non-blocking observation: watch Claude Code and Codex session logs, repo git state and file touches (FSEvents / DispatchSource), child PIDs; detect overlap (two agents on one file).
- Write `docs/agent-hook.md` with exact install steps for Claude Code (`~/.claude/settings.json` hooks) and Codex.
- Keyboard: Return = Allow, Shift+Return = Always allow, Esc = Deny, while the approval card is focused, without stealing focus from the terminal otherwise (non-activating panel).

## Pass 4 — Laps
- `LapRecorder.swift` with SQLite3 (system library, no GRDB) at `~/.notchagent/data.db`: sessions, ordered steps (prompt → tool run → output → user steer), timestamps, exit codes, commit hashes, agent minutes, hands-on minutes, step-ins, files modified.
- Redact before persisting: env/vars matching `*_KEY`, `*_TOKEN`, `*_SECRET`, `*_PASSWORD`, plus `sk_live_…`, `sk-…`, `ghp_…`-style tokens.
- Lap card UI (lanes per agent, step-in marks, what shipped) and export as sanitized JSON or Markdown, with Stats only / Summary / Replay levels.
- "While you were gone" summary when you come back after being idle.

## Pass 5 — Make Schedule and Homework better
- Schedule: cleaner day view, clear "now / next" with time left, nicer spacing and typography on `DroppyUI` tokens.
- Homework: more useful — due-soon sorting, overdue highlight, subject colour bars, quick add, mark done from the row, and a "due this week" count in the pill.

## Then keep going
After Pass 5, loop: open joinariapp.com again, list every visible difference between Aria's notch and ours, fix the biggest ones, test, commit, repeat. Keep a running checklist in `.agents/board.md`. Never add remote telemetry; everything stays on the Mac.

At the end of every pass, write a short status line at the top of `.agents/board.md`: date/time, pass number, what's done, what's next.
