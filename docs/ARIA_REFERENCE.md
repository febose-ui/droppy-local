# Aria reference: what Droppy matches, and what's left

> **2026-11-11, later:** the owner found the Aria-style notch too much and asked
> for basic. The Ask and Laps pages, steering, replay, overlap/away cards and
> Stop everything were removed from the notch; Agents is a plain list with an
> Allow / Always / Deny card. This file is history, not a to-do list.

Reference: https://joinariapp.com, studied 2026-11-11 (the "Everything happens in
the notch" demo: Agents, Ask Aria, Laps chapters and the dusk "While you were
gone" section; plus the "66 things Aria does" list). Droppy copies the layout,
wording style, states and flow, with its own name, icons and code. No Aria logo,
artwork or brand marks are used; agent tiles are SF Symbols, not the makers' logos.

How the comparison was made: the site's demo panels were captured with headless
Chromium (Playwright's cached `chrome-headless-shell`, driven over CDP by a
scratch script) and set beside `DROPPY_SNAPSHOT_DIR` renders of the same Droppy
page. Comparison images live outside the repo.

## Aria's visual language (as measured)

- One black panel, ~16pt bottom corners, tight padding.
- Header: small glossy orb, plain title ("Agents", "Ask Aria", "Laps"), and an
  UPPERCASE monospace status tag on the right, coloured by meaning:
  `5 RUNNING` (green), `1 NEEDS YOU` (amber), `STEERING CODEX` / `REPLAY` /
  `MEASURED` / `PRIVATE` (blue), `DONE` (green), `LISTENING`, `CAPTURING`.
- Agent rows: app tile, title, monospace caps state line in the state colour
  (`RUNNING · EDITING CHECKOUT.TS`, `OBSERVING · PLANNING 4 STEPS`), monospace
  elapsed time right (`5m 16s`).
- Inner cards (`#0F1013`-ish, hairline border) for approval, replay and laps.
- Approval: `BASH · CODEX WANTS TO RUN`, `$ psql production -f migrate.sql`,
  buttons `Allow ↵` (white), `Always ⇧↵`, `Deny esc` (red text). Steering
  replaces the buttons with a box labelled `TELL IT WHAT TO DO INSTEAD`; the
  header tag reads `STEERING CODEX`; the asking agent's row is highlighted amber
  with a left bar.
- Replay: `REPLAY · MIGRATE BILLING API TO V2`, a scrubber with dots (amber for
  step-ins), then `1. → Read src/billing/v2.ts`, `2. → Asked to run psql
  production`, `3. → You: use the staging database`, `4. Ran migrate.sql on
  staging`, `5. Committed · 3 files`.
- Ask: quoted request, action cards (`READ A PUBLIC WEB PAGE`, `SAVE A NOTE`,
  `START A TIMER` with detail), `Approve all ↵` / `Deny esc`, then `RECEIPTS`
  with ✓ lines, an undone line struck through, `Timer running · 9:59`.
- Laps: `CAPTURING` sources (Claude Code, Codex, Cursor, Amp, git, Apps); lap
  card with title + `1h 12m`, one lane per agent with amber step-in ticks and a
  green "shipped" lane; big numbers `161 agent min`, `34 hands-on min`
  (`PRIVATE`), `3 step-ins`, `2 commits`; sharing `Stats only` / `+ Summary` /
  `+ Replay` with secrets, `user@host` and `/Users/name` paths highlighted for
  masking.
- Away: "The day ends. Your agents keep going." … "what ran, what shipped and
  what is waiting for you."

## Section status

| # | Section | Status |
| --- | --- | --- |
| 1 | Look: black panel, orb moods, pill, Agents first, one height, centred tabs | Done (see notes) |
| 2 | Agents list | Done |
| 3 | Approve from the notch | Done |
| 4 | Replay | Done |
| 5 | Laps | Done (see notes) |
| 6 | Ask with receipts | Done (see notes) |
| 7 | While you were gone | Done (see notes) |
| 8 | Safety: overlap from git, Stop everything, hidden folders, export/delete | Done (see notes) |
| 9 | Rest of the notch tidy | Done (see notes) |

### 1–4 notes
- `Views/NotchKit.swift`: `CapsText`, `MoodOrb` (idle slow breathe, working
  steady pulse, waiting amber pulse, error red, done green flash),
  `AgentToolTile`, `notchCard`, `KeycapButton`. `IslandPageTemplate` gained
  `.orb(_:)` and `.tag(_:tint:)`; every page title is now plain 15pt with any
  subtitle in monospace caps.
- Panel finish: Black is the default, and existing installs are moved to Black
  once (`islandFinish.blackDefault.v1`); another finish chosen later sticks.
- Pill: approval → amber orb + "Codex wants to run" with `$ command` on the right;
  working → mood orb + "N running" + task.
- Pager: Agents, Laps lead; buttons share the bar's width.
- Agents rows: click opens the agent's terminal/app (`AgentLauncher.open`), the
  chevron opens Replay. Tool names: "Claude Code", "Codex", "Gemini CLI",
  "Cursor Agent", "Copilot CLI", "T3 Code", "Grok Bot".
- Replay commit steps read "Committed · N files" (files edited since the last commit).

### 5 notes
- Automatic capture: `Services/Agents/SessionLapReader.swift` reads Claude Code
  transcripts (`~/.claude/projects` and T3's `~/.claude-t3/<profile>/projects`)
  and Codex rollouts (`~/.codex/sessions/YYYY/MM/DD`, `item_completed` events)
  read-only, cached by file modification time. Prompts after the first are
  step-ins; `git commit` runs with exit 0 are commits (hash from `[branch hash]`);
  edits count files. Hook laps from `~/.notchagent/data.db` win over the same
  session's log (they measured approval waits).
- Cards (`LapBoard.cards`): sessions in one repo that overlap or sit within 15
  minutes are one lap with a lane per agent (blue working, green where it
  committed, amber step-in ticks).
- Honest numbers: hands-on minutes exist only where the hook measured approval
  waits, otherwise "—" (and leverage "—"). Focus = 1 − drift ÷ span; drift =
  gaps of 5+ minutes with nothing happening. Rework = share of a lap's committed
  files that other commits changed within 7 days, from `git show`/`git log`,
  "after 7 days" until then.
- Trim (drag the ends), split (click a lane), hide/unhide, undo; stored in
  `laps.edits.v1`. A cut lap drops hands-on time rather than guess it.
- Share: Stats only / + Summary / + Replay to the clipboard, always masked by
  `ShareMask` (secrets, `/Users/<name>` → `~`, `user@host`, `*.local` hosts, IPs).
- `DroppyApp --lap-report` prints today's cards from real logs (read-only).
- Differences left: Aria lists Cursor, Amp and "Apps" as capture sources and
  has history import; Droppy reads Claude Code, Codex, the hook and git only.

### 6 notes
- Ask tab (`Views/IslandAskView.swift`, `Services/Ask/`): type or tap the mic
  (`SFSpeechRecognizer` with `requiresOnDeviceRecognition`; audio stays on the
  Mac). States LISTENING → THINKING → NEEDS YOU → RUNNING → DONE in the header tag.
- NEEDS YOU lists the exact actions as cards ("READ A PUBLIC WEB PAGE ·
  acme.dev/notes/standup", "SAVE A NOTE · …", "START A TIMER · 10 minutes ·
  Review the PR"); `Approve all ↵` / `Deny esc`. Nothing runs before approval.
  Then RECEIPTS with ✓ lines, Undo for notes, clipboard, Trash moves and
  timers (an undone line is struck through), and "Timer running · 9:59" live.
- Actions: open a link, read a public page, read the front browser tab
  (Safari, Chrome, Arc, Brave via Apple Events), find files (Spotlight, home
  folder), show in Finder, move to Trash, save a note, copy, start a timer,
  open an app, run an approved Shortcut, run an approved script. Web links only
  (http/https). Shortcuts and scripts must be listed in Settings › Live
  Activities › Ask; the tool schema only offers those names.
- AI: with the user's own Anthropic key (Keychain, Settings › Ask) requests go
  to the Messages API (`claude-opus-5-5`, effort low, strict tools,
  `tool_choice: auto`, server-side fallbacks). Claude only proposes; read
  results go back as `tool_result`, and anything proposed from them is shown
  again before it runs (at most 4 rounds). Without a key the AI part is hidden:
  Ask takes direct commands ("timer 10m review", "note …", "open github.com").
- Timers show on the closed pill's right wing and end with a sound and a Live Activity.
- Differences left: Aria also has Routines, Lens (image text), keys
  (keystrokes) and managed AI; not built.

### 7 notes
- After 10 idle minutes, coming back shows a "WHILE YOU WERE GONE · 42M" card
  in sentences ("Codex shipped 1 commit in shop: Fix the billing bug. Claude
  Code needs your approval.") with RAN / SHIPPED / WAITING counts, plus a Live
  Activity on the pill. Hooked sessions come first; sessions read from logs are
  added a moment later (`AgentHub.awayLogReader`, `AwaySummary.lines(fromLaps:)`).

### 8 notes
- Overlap from git: every minute while two or more agents are about,
  `GitOverlapDetector` reads the last 30 minutes of session logs; a file edited
  by two sessions in one repo that `git status` still shows changed raises
  "OVERLAP · SRC/CHECKOUT.TS · Two agents on the same file · review before
  continuing" with Message / Claim / Hold (Hold and Claim only reach hooked
  Claude Code and Codex). Dismissed files stay quiet.
- Stop everything: a quiet "■ STOP EVERYTHING" under the list while anything
  runs or waits; it asks first ("Stop 3 agents? 1 can't be reached"), then
  denies waiting approvals, tells hooked agents to stop, and sends SIGINT (like
  Ctrl-C) to running agents with a known process. Never Droppy itself; idle
  agents are left alone.
- Hidden folders (Settings › Live Activities › Agent privacy): no rows, laps,
  overlaps or replay; their approvals are handed back to the agent's own
  prompt, never allowed. Export all lap data (30 days, full replay, masked
  JSON) and Delete all lap data (database and edits; agents' own logs stay).
- Every page's content scrolls inside the one fixed height; the approval card
  comes first.

### 9 notes
- Every page uses the same header (plain title, caps subtitle or status tag)
  and the same fixed height; Home's blocks use caps labels. Volume and
  battery/charging HUDs already existed; a brightness HUD was added
  (`BrightnessReader`). Ask timers show on the pill.
- Differences left: no keyboard-brightness HUD; Aria's window tools and
  Developer/Founder/Study/Markets packs aren't built; "works without a notch"
  uses Droppy's existing pill on Macs without one.

## Comparison loop 1 (2026-11-11)

Each Droppy snapshot was set beside the matching Aria capture (agents list,
approval, steering, replay, Ask needs-you and receipts, laps, laps share, away).
Fixed in this loop:
- Agents, Laps and the closed pill snapshots were reading real sessions and
  lap titles; they now render fixtures only.
- The away recap was rendered below the fold; it now leads the page.
- Steering had no snapshot; `notch-agents-steering.png` shows the labelled
  box and the STEERING CODEX tag, as Aria does.
- Laps share was a menu that copied blind; it is now Aria's share step, with
  the lines sharing would change shown masked and marked, beside Stats only /
  + Summary / + Replay.
- A card cut by the scroll edge now fades instead of ending mid-button.

Still different (biggest first):
1. Width: Aria's panel is wider, so its titles rarely truncate; Droppy's 432pt
   page truncates long titles and shows the project under the time.
2. Steer field: Aria shows it only once you start steering; Droppy shows it
   under every command so it can be reached without a mouse gesture.
3. Laps header: Aria switches the tag to PRIVATE / LAP READY while sharing or
   finishing; Droppy keeps MEASURED. Its share buttons are equal-width
   monospace; Droppy's are capsule keycaps of varying width.
4. Replay: Aria has a scrubber with a playhead; Droppy has the dot timeline
   without a draggable playhead, plus timestamps Aria doesn't show.
5. Away: Aria shows it as a full-screen dusk scene on its site; in the app it
   is a card, which is what Droppy draws.
6. Tiles: Aria uses the makers' logos; Droppy uses SF Symbols on purpose.

## Later (not built on purpose)

Team, rooms and community features: presence and follow mode, live tiles,
shared approvals, stuck beacon, guest links, hosted rooms, shared thread,
conductor, recaps read aloud, profiles, follow/feed/kudos, clubs, streaks and
challenges, goals and badges, segments, team budget guard, dashboard and audit
log, hand-offs with context, agents that ask the team, managed Aria AI, masked
publishing. Also: parallel worktrees, review/merge/checkpoints, agent races,
voice control of agents, routines, Lens, Developer/Founder/Study/Markets packs,
window tools.
