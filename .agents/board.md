# Agent board

**Status 2026-11-11 19:43 — Install + hooks + Part B done (Claude, stopped):** /Applications/Droppy Local.app installed (Open at Login there), hooks at ~/.notchagent/bin/agent-hook for Claude Code and Codex (Codex trust recorded), Connect/Repair/Disconnect, New agent/Resume/Open terminal, Show the island on <display>, worktrees + checkpoints with Undo, Hand to…, Ask removed again at the owner's request (no hold-to-talk). PR #4 open, not merged. Next: owner clicks Allow once in the notch for the live approval proof; Codex approval proof after its usage limit resets.

## NotchAgent vs Aria checklist (spec: docs/prompts/notchagent-aria-declutter.md)

- [x] Agents list with live state (Waiting / Errored / Running / Done / Observing), breathing orb, mood orb
- [x] Approval card: Allow ↩ / Always allow ⇧↩ / Deny esc / steer / Terminal
- [x] Steer a running agent (queued → next PostToolUse or Stop); "Instruction sent" receipt
- [x] Replay: numbered steps per hooked session (live in memory; also stored with each lap)
- [x] Overlap warning (two hooked agents editing one file within 30 min)
- [x] Pill: approval badge wins; orbs + count; music on the right wing
- [x] `/tmp/notchagent.sock` 0600 + peer uid; `bin/agent-hook`; `docs/agent-hook.md`
- [x] Laps: SQLite at ~/.notchagent/data.db, lanes + step-in marks, export Stats/Summary/Replay (Markdown/JSON to clipboard)
- [x] "While you were gone" away summary (banner + Live Activity; hooked agents only)
- [x] Hook installed in ~/.claude/settings.json and ~/.codex/hooks.json (owner asked 2026-11-11; backups *.bak-notchagent-20261111-132215; Codex must trust the new entries)
- [x] Approve all (All N, ⌘↩), "Approved · X resumed" confirmation, overlap card with Hold, leverage, sentence away summary (Aria loop 1)
- [x] Approvals don't pop the island open by themselves; the pill badge is the signal (confirmed 2026-11-16: `AgentHub.receive` only appends to `pending`; there is no open callback, so no collapse hold is needed)
- [ ] Aria loop 2 candidates: laps trim/hide/split; Cursor/Amp journal laps; laps for unhooked sessions from Claude/Codex logs; export to a file; status-item fallback for Macs without a notch (check the current fallback)
- [x] Gemini CLI / Cursor Agent / Copilot CLI observed from processes (argv, cwd, CPU, child PIDs)
- [ ] FSEvents file-touch overlap for unhooked agents
- [x] Pass 1 declutter: Focus, Stats, Droplets, Tray, Widgets removed; one page height; drops → Clips
- [x] Pass 5 Schedule / Homework polish
- [x] Aria loop 2: Stuck state; overlap Message / Claim / Hold
- [ ] Aria loop 3 candidates: laps trim/hide/split, focus/drift/rework metrics (rework needs 7 days), Amp/Cursor journal laps

## Claims

| Agent | Claimed at | Files | Work |
| --- | --- | --- | --- |

## Handoff log

### 2026-11-17 07:24 — Claude (meeting links; explicit Join only)
- Owner: "continue" → picked the next unblocked GAP rank 16 (meeting URL join). Ranks 12/13/14 need owner physical validation, 15/17/18/19 need owner decisions, so 16 was the first implementable one.
- `Services/MeetingLinks.swift`: recognises Zoom / Google Meet / Teams (incl. teams.live.com) / Webex hosts with subdomain matching and http(s) only; finds a link in pasted invite text, trimming trailing punctuation. Detection is pure; `join(_:)` is the only place that calls `NSWorkspace.open`, and only from an explicit click. No auto-open or permission requested.
- Surfaces: Join pill on Schedule rows with a recognised `CalendarEntry.link` (that field existed but was unused in the UI); "Join <provider> meeting" in the Clips menu when the clip text contains a meeting link; note link chips labelled "Join <provider> meeting" instead of "Open <url>". `MeetingLinksTests` (3) covers providers, subdomains, lookalikes, non-web schemes and invite extraction. Snapshot fixture seeds a Teams link so `calendar-day.png` shows the Join pill.
- Verified: `swift build -c release`; `swift test` / `swift test -c release` 279 tests each (was 276), 1 skipped, 0 failures; snapshot `/tmp/droppy-meeting-snaps/calendar-day.png` reviewed — Join pill fits the row. GAP_ANALYSIS rank 16 marked implemented. Committed, pushed to PR #4, release installed. Actual meeting hand-off not exercised (owner-run).

### 2026-11-16 23:56 — Claude (remaining VoiceOver label gaps; no owner input needed)
- Owner: "continue working on this" → chose "Next open feature" from the offered options. The two board examples were no longer actionable: approvals already never auto-open the island (pill badge only), and FSEvents overlap wiring would regress the owner's "basic" Agents page (overlap UI deliberately removed). Picked the next non-decision-gated High/S item, GAP_ANALYSIS.md line 78 (remaining VoiceOver surfaces), directly continuing the 10:20 media-control task.
- Audited every island page with an explore subagent; fixed Tier 1 operability blockers and Tier 2 colour/icon-only states, skipped decorative-image noise. `Views/IslandAccessibility.swift` is a small pure helper for state→spoken-word mappings (done/star/pin/pause/pager/clip), covered by `IslandAccessibilityTests` (3 new tests).
- Labelled: closed pill expand action + approval/working/notes/battery wings; Clips header/pin/remove/menu buttons and both tap-to-copy gestures; Notes row tick/star/edit/menu, composer star/add, search clear, tag filter, clear-done, hand-off chooser; NoteEditorCard done/star/close/body/checklist/attachment; Homework row tick, Done expander and local-task delete; Schedule notes-due and deadline ticks plus category chips; Agents approval choices (keycaps hidden from VoiceOver, spoken "Approve"/"Always allow"/"Deny" + hints); pager badge ("needs attention"), Today homework pill and battery, shelf Home blocks, and agent session/launch sheet close and steer buttons.
- Verified: `swift build -c release`; `swift test` and `swift test -c release` 276 tests each (was 273), 1 skipped, 0 failures; snapshots in `/tmp/droppy-a11y-snaps` reviewed (no visual change — these are accessibility-only modifiers). Live VoiceOver speech not exercised (owner's no-pointer/keyboard rule); labels verified by code and pure-function tests. Committed and pushed to PR #4; installed release build.

### 2026-11-16 10:20 — Claude (VoiceOver gaps on media controls; no subagents)
- Owner: "continue then." Turned up a real accessibility defect: the volume ruler, both inline playback scrubbers, and the transport/output/queue buttons in the Home tab and shelf Home were drawn from shapes/SF Symbols with no VoiceOver label or adjustable action. GAP_ANALYSIS lists VoiceOver as High impact.
- `DroppyRulerSlider` now exposes one adjustable element ("Volume", spoken percent, increment/decrement by step). `IslandMusicPanel` and `ShelfHomePage` scrubbers expose "Playback position" with ±5% adjustable actions. Transport, queue, output and artwork buttons got explicit labels that follow state (Play/Pause, Show/Hide Playing Next, output device name).
- Verified: `swift test` and `swift test -c release` 273 tests each, 1 skipped, 0 failures; `scripts/install.sh release` installed and relaunched (PID 50903).

### 2026-11-16 10:00 — Claude (bug sweep: three concrete fixes, no subagents)
- Owner: "fix all bugs" (and ignore subagents). Scoped to defects found by auditing crash logs (`~/Library/Logs/DiagnosticReports` — only the already-fixed Nov 13 Open-terminal crash), the system log (no Droppy errors in the last 2h), the docs' known-issue lists, and every snapshot for layout clipping.
- Fixed: (1) `notch-shelf-queue` — the new second block row pushed Playing Next past the bottom; `HomeDayStrip(showsSecondRow:)` now hides row two while the queue is open, so all four tracks fit again. (2) `HomeClipsBlock` said "1 clips"; now singular. (3) Pre-existing: the expanded note editor's Add item / Saved row opened below the fold with no scroll cue; `NoteEditorCard` body maxHeight 92 → 64, spacing 8 → 6, and the notes list gained `.bottomScrollFade()`.
- Verified: snapshots `/tmp/droppy-bugfix` and `/tmp/droppy-bugfix2` (queue, expanded note, homework, handoffs, hooks) reviewed; `swift test` and `swift test -c release` 273 tests each, 1 skipped, 0 failures; `scripts/install.sh release` installed and relaunched (PID 95473).
- Not a claim that *every* bug is gone: the remaining board "Open" items are unbuilt features, unexercised live input, or owner-environment state (Codex hook trust), not reproducible defects I can fix here. Owner-specific bug reports welcome.

### 2026-11-16 09:36 — Claude (installed current build; the running app was stale)
- Owner: "home is still empty asf." Cause: the running `/Applications` copy was the **Nov 14 07:13** build — none of the Nov 16 visual/Home work was installed. `scripts/install.sh release` rebuilt, validated the bundle ID, replaced only this app and relaunched it (PID 57652). No code change; the shelf Home second row and all earlier polish are now live.
- Note: from now on, install after each pass when the owner is looking at the live app; offscreen snapshots alone don't update what's on screen.

### 2026-11-16 09:30 — Claude (shelf Home: second row of blocks)
- Owner: "do a bit more things with home, it's super empty as well." The notch Home tab already fills its fixed height (player + volume ruler + 6-tile overview), so the empty one was shelf Home.
- `HomeDayStrip` is now two rows: the existing Now / Homework / Agents row, plus Notes / Clips / Mac. Each is its own view so notes/clip/stats polls redraw one block, not the strip. `HomeBlock` grew an optional action so the informational Mac block isn't drawn as a dead button.
- Verified: `swift build -c release`; snapshot `/tmp/droppy-upgrade-s5/notch-shelf-home.png` reviewed; `swift test` and `swift test -c release` 273 tests each, 1 skipped, 0 failures; `scripts/bundle.sh` release bundle built and signed.

### 2026-11-16 09:15 — Claude (fill empty states, step timeline; glass check blocked)
- Owner: "do that then" (all three remaining recommendations).
- Empty Agents page: a short "HOW IT WORKS" guide card (start / approve / follow along) fills the former black void; empty-state frame 210 → 280. Shelf Home: `HomeAgenda` ("Later today", up to three entries) shows under the day strip when Playing Next is closed. Session sheet: `StepLine` now draws a connecting rail and opaque tinted nodes behind each step icon.
- Glass finishes: **not verified**. `DROPPY_SHELF_REVIEW=nowPlaying DROPPY_SHELF_FINISH=dynamicGlass DROPPY_SHELF_FRONT=1` opened the window (rect 505,33,460,489) but `screencapture -x -R` returned "could not create image from rect" (no Screen Recording permission). Review process stopped. Code review only: the new surfaces are translucent white/tint fills in the same family as the old `DroppyUI.card`, so the change is incremental. Owner needs to grant Screen Recording access for a real check.
- Verified: `swift build -c release`; snapshots in `/tmp/droppy-upgrade-s4` reviewed (empty Agents, shelf Home, session sheet); `swift test` and `swift test -c release` 273 tests each, 1 skipped, 0 failures; `scripts/bundle.sh` release bundle built and signed.

### 2026-11-16 09:05 — Claude (readability + accessibility follow-up; pushed to PR #4)
- Owner: "anything else you think I should add?" Chose the low-risk item from the recommendations.
- `DroppyUI.textTertiary` 0.34 → 0.42 for small caps/captions; pager buttons now have VoiceOver labels, hints and a selected trait; the pager slide and tab switch collapse to a near-instant animation under Reduce Motion (`ShelfPanel`, `NotchHUDView`).
- Verified: `swift build -c release`; snapshots in `/tmp/droppy-upgrade-s3` reviewed; `swift test` and `swift test -c release` 273 tests each, 1 skipped, 0 failures.
- Open (recommended, not done): fill the empty Agents / shelf-Home voids, a session-sheet step timeline, and check the new translucent surfaces on Dynamic/Liquid Glass (snapshots only cover solid black).

### 2026-11-16 08:40 — Claude (notch UI visual upgrade; not committed, not installed)
- Owner: "make the notch UI a lot better, don't break anything." Visual-only pass, no layout/height/logic changes.
- Shared: `NotchSurface` modifier in `Views/NotchKit.swift` (vertical wash, top highlight, faint tintable edge); card/stroke tokens lifted in `Design/DroppyDesign.swift`.
- Every templated page header (`IslandPageTemplate`): Inter Tight title, a colour-signature pip (or the existing mood orb), and a soft hairline under the header. Pager tabs carry a per-tab tint (`Tab.tint` → `IslandNavItem.tint`): active pill is a tinted gradient with a tinted icon; bar got a top highlight.
- Home: each tile has a tinted icon well and uses `notchSurface`. Agents: rows use `notchSurface` plus a state-coloured leading edge; approval cards got a warmer gradient. Notes rows: `notchSurface` with the selection/star emphasis kept. Homework rows: subtle subject/overdue-tinted cards and glowing colour bars. Closed pill: amber homework badge is now a capsule, slightly stronger top sheen.
- Verified: `swift build -c release`; snapshots before/after in `/tmp/droppy-upgrade-before` and `/tmp/droppy-upgrade-s2` (all pages, empty/approval/sheet, light, closed pill) reviewed; `swift test` and `swift test -c release` 273 tests each, 1 skipped, 0 failures; `scripts/bundle.sh` release bundle built and signed.
- Open: no live click-through (owner's no-pointer rule). The pre-existing uncommitted tree was left untouched beyond the files above; nothing committed, nothing pushed, nothing installed.

### 2026-11-14 07:13 — Claude (closed pill hugs the notch; Agents rows without "No project"; installed, not committed)
- Did: the closed pill sized its wings from fixed allowances (`compactExtraWidth`: 160pt a side whenever an agent ran). Now `IslandCompactPill` measures each wing's content through `HugWidth` (capped at `contentCap` 132pt), reports one wing width (`onWingWidth` → `IslandState.compactWing`), and `NotchPanel` sizes the window to notch + 2×wing; the old allowance only covers the first frame. Agents wing is icons + count (task in tooltip/menu); pinned note text ≤104pt, event title ≤72pt, the idle mint dot is gone. Snapshot renderer sets `island.compactSize` (`renderPill`) so `notch-compact*.png` show the real width. Agents: `AgentRowModel.headline`/`caption(now:)`: T3 scratch threads ("No project", `~/.t3/scratch`) lead with their title; "Observing in X"/"Working in X" placeholders become "Cursor Agent · open 2h 5m"; used by the row, session sheet header; Home tile drops "No project ·". Test `testScratchThreadsLeadWithTheirTitleAndPlaceholdersDontRepeatTheFolder`.
- Verified: `swift test` / `swift test -c release` 269 tests each, 1 skipped, 0 failures; `scripts/install.sh release` built, installed and relaunched. Snapshots: agents pill ~392pt (was ~499), approval ~356pt. Live notch not captured (screencapture has no Screen Recording permission).
- Open: `compactExtraWidth` is now only a first-frame fallback; could be trimmed. Previous turn's Schedule overdue change is in the same uncommitted tree.

### 2026-11-14 07:01 — Claude (Schedule: overdue isn't "due soon"; not committed, not installed)
- Did: Schedule's header said "1 due soon" for homework due 8:30 that morning while Homework/Home called it overdue. `HomeworkBoard.dueSoonCount` (now ..< end of tomorrow, overdue left out); the header pill shows "N overdue" in red when any, else "N due soon" (`Views/IslandTodayView.swift`); an unticked deadline row past due reads "Overdue · 8:30" in red (`Views/IslandCalendarView.swift`). Test `testDueSoonLeavesOverdueWorkOut`.
- Verified: `swift test` / `swift test -c release` 268 tests each, 1 skipped, 0 failures. Snapshot re-rendered, but live data had no overdue item by then (Saturday), so the red pill is covered by the test, not a render.

### 2026-11-13 15:45 — Claude (one Agents row per Grok bot; installed)
- Did: `GrokAgentReader.decode` groups runs by bot (`bot` id added to the query, name as fallback): row follows waiting > working > latest run, "N runs going", waiting_input/takeover set `waitingFor` (Waiting, not Done). `GrokAgentTests` rewritten for this.
- Verified: `swift test` / `swift test -c release` 267 tests each, 1 skipped, 0 failures; `--agent-report` on live data shows one Perf row; installed and running from /Applications.
- Note: the Perf runs come from the GrokBot thread profiling Grok Bot Local (`cpuprof.mjs`), not from Droppy.

### 2026-11-13 15:36 — Claude (agent pop-up spam; installed)
- Cause: Grok Bot runs (~20 tracked, new ones finishing in ~3s) each posted "Grok done" on the pill; nothing throttled it. `AgentAnnouncer` in `Services/AgentMonitor.swift`: done only for runs that worked >= 60s, at most one done per 60s ("Claude + 2 done"), needs-you once per agent per 5 min. Test `testAnnouncerKeepsShortRunsAndRepeatsOffThePill`.
- Verified: `swift test` / `swift test -c release` 265 tests each, 1 skipped, 0 failures; installed and running from /Applications.
- Open: Grok runs still show as rows on the Agents page (by design). Settings > Live Activities > Agents turns the pop-ups off entirely.

### 2026-11-13 15:28 — Claude (bug sweep + Home round 2; installed)
- Sweep: one crash report today (the 11:35 Open terminal crash, fixed earlier); no Droppy errors in the system log; idle CPU 0.1-0.3%, ~140 MB; NaN/overflow conversions checked (all clamped). Fixed: long pill titles ran under the notch, Stop missed approvals matched by native session id, Home/shelf Now-Next used the raw schedule, Home overdue count differed from the Homework page.
- Home: greeting title, "Later today" (`HomeAgenda`) replaces scrubber+volume when nothing is open, urgent tile details in red/amber, Mac tile shows memory used. Tests `HomeOverviewTests`.
- Verified: `swift test` / `swift test -c release` 264 tests each, 1 skipped, 0 failures; `notch-home.png` reviewed; installed and running from /Applications.
- Open: SF Symbols draw white with foregroundStyle inside the shelf for some glyphs (cause not found; Home tiles use a mask). Other pages may have the same issue unnoticed.

### 2026-11-13 15:17 — Claude (Home as an overview; installed, not committed)
- Did: Home tab (`Views/IslandMusicPanel.swift`) is titled Home with the date; player on top (lyric line replaces the source line, AirPlay button in the controls, the Audio output row is gone); lower half is `HomeOverviewGrid` (`Views/IslandHomeOverview.swift`, new): Schedule, Homework, Agents, Notes, Clips, Mac tiles, each page tile opens its page. Snapshots seed the Clips tile from fixtures (`HomeClipsSource`), never the live history.
- Found: inside the shelf, SF Symbols with `.foregroundStyle` came out pure white for checklist / sparkles / note.text / battery (isolated renders were fine; cause not found). Tile icons paint the tint through a symbol mask instead.
- Verified: `swift build`; `swift test` / `swift test -c release` 262 tests each, 1 skipped, 0 failures; `notch-home.png` reviewed, icon colours sampled; installed and running from /Applications.
- Open: not committed (owner to say). HomeDayStrip still used by the shelf's own Home page.

### 2026-11-13 12:55 — Claude (Agents area polish; installed)
- Did: rows (icon, project, status dot, short status, minutes, last step), Needs you first with Deny/Approve in the row, one-ForEach spring motion, empty state, session sheet for every row (header, six newest steps, checkpoints, hand-offs, Open terminal / Jump to / Stop), `AgentHub.stop(agent:pid:)`, pill "X needs you"/"X done" for 3s with the app icon, `DroppyUI.Space`, working = sky / done = green. Details and before/after: `docs/agents-polish.md`.
- Verified: `swift build`; `swift test` / `swift test -c release` 262 tests each, 1 skipped, 0 failures; snapshots in `docs/agents-polish/`; installed and running from /Applications. Commits 3199320, 7ff4fa4, 7e714db, dd196e3, plus the sheet and docs commits.
- Open: pill collapse after 3s and Stop/Approve not exercised live; "last thing it said" is the last hook step, not reply text.

### 2026-11-13 12:02 — Claude (polish round 2; installed)
- Did: Homework overdue rows show only the time ("Today 8:30"), not "Overdue · …", so titles fit (`Views/IslandHomeworkView.swift`). Now Playing (`Views/IslandMusicPanel.swift`): scrubber moved up under the track, and the page ends with `HomeDayStrip` (Now / Homework / Agents, taps switch tab); `IslandMusicPanel` takes optional `store` + `open`, passed from `NotchHUDView`. No Playing Next there: Spotify doesn't share its queue.
- Verified: `swift test` / `swift test -c release` 255 tests each, 1 skipped, 0 failures; snapshots `notch-home.png`, `notch-homework.png` reviewed; installed and running from /Applications.
- Open: nothing new. Nothing committed.

### 2026-11-13 11:55 — Claude (polish pass, part 2; installed)
- Did: menu subtitles shortened to fit (`Views/MenuBarPopupView.swift`); screenshot HUD buttons `.fixedSize()` ("Copy" wrapped); ruler hides the number under its pointer; `ArtworkTile` placeholder drop scales to the tile (was a blob in the pill); Schedule shows "No schedule for <day>" under Notes due on a lesson-free day (`noSchedule` in `Views/IslandCalendarView.swift`).
- Verified: `swift test` / `swift test -c release` 255 tests each, 1 skipped, 0 failures; every snapshot re-rendered and reviewed; installed with `scripts/install.sh release` (includes the Open terminal crash fix and part 1), running from /Applications.
- Open: Settings › Agent hooks shows Codex "Needs repair: Codex doesn't trust the hook yet" (owner's Repair click). Homework rows truncate long titles beside "Overdue · Today 8:30". Nothing committed.

### 2026-11-13 11:39 — Claude (crash fix + polish pass, part 1)
- Crash: /Applications build died at 11:35 on Open terminal (`DiagnosticReports/DroppyApp-2026-11-13-113546.ips`, EXC_BREAKPOINT in `AgentTerminalLauncher.ttyName`): `dev_t(info.e_tdev)` trapped on NODEV 0xFFFFFFFF (agent without a terminal). Fixed via `terminalDevice(_:)`; test `testAProcessWithoutATerminalHasNoTTYInsteadOfCrashing`. Relaunched the old installed copy; the fix is NOT installed yet.
- Polish (owner chose "polish what's there"): `ArtworkTile` sizes to its frame before filling (wide covers spilled left); `DroppyRulerSlider` drops clipped 0/100 end labels; shared `bottomScrollFade()` in `Views/IslandHelpers.swift` on Agents, Homework, and Schedule (only when rows overflow); Schedule Now card keeps "ends in 1h 26m" over the bar; Notes header "N done this week" (tests updated).
- Verified: `swift test` / `swift test -c release` 255 tests each, 1 skipped, 0 failures; snapshots re-rendered and reviewed.
- Open: menu popup subtitles truncate (`Views/MenuBarPopupView.swift:108-112`, shorten copy); install (`scripts/install.sh release`). Nothing committed.

### 2026-11-13 11:09 — Claude (Grok tile: slashed ring)
- Did: `Views/NotchKit.swift` new `GrokMark` (Canvas: white ring cut by a diagonal on #111113), used by `AgentToolTile` for grok tools. Owner disliked the bolt, then Grok Bot Local's orange character icon, and picked "slashed ring" from four drawn options; the `local.grokbot.owner` app-icon mapping from earlier today was removed.
- Verified: `swift test` / `swift test -c release` 254 tests each, 1 skipped, 0 failures; `scripts/bundle.sh` built build/Droppy Local.app; tile rendered standalone at 64/28/22/13pt. Not installed: /Applications copy still runs the old build.
- Open: install (`scripts/install.sh release`) to see it.

### 2026-11-11 18:12 — Claude (Notes pass, nine steps)
- Did: `Models/IslandNote.swift`, `Services/Notes/` (NotesDatabase, NoteDates, NoteReminders, NoteCapture, NoteHandoffs), `Views/IslandNotesView.swift`, `Views/NoteEditorCard.swift`, `Views/NotesKeyReview.swift`, Schedule's NOTES DUE strip, Clips' Save to Notes, `.newNote` shortcut; AGENTS.md "Notes pass" line has the detail. Commits d20bdeb, 11e5365, 427d289, 5cbf799, 9c95206, 3db0687, daea15a, 194cc1b, ec1804a, plus the docs commit.
- Verified: `swift test` / `swift test -c release` 231 tests each, 1 skipped, 0 failures; key harness 14/14 pass (release); owner's real store migrated read-only-checked (1 note in notes.db, backup beside it, v1 key kept, files 0600); snapshots rendered; bundle relaunched each step (not installed, not pushed).
- Open: real drag sessions (reorder, file drops), notification delivery and the Snooze actions, starting a real agent via Terminal, DND detection is best effort from Assertions.json.

### 2026-11-11 16:22 — Claude (accurate T3 rows)
- Did: `readT3` in `Services/AgentMonitor.swift` adds the live run's current turn item, an open runtime request (created since the run began) and its newest update (`t3LiveColumns`; falls back to the plain query if T3 lacks those tables, no retry after a timeout); `T3Step` in `Services/Agents/AgentStoreReaders.swift` turns items into words; `AgentSession.waitingFor`/`lastActivityAt`; `AgentBoard` maps them to Waiting and Stuck; `AgentListRow.doing` shows the waiting detail. Tests: `testT3StepsReadAsPlainWords`, `testT3WaitingAndQuietRunsShowWhatsReallyHappening`, `testT3LiveRunsSayWhatTheyAreDoingAndWhenTheyWaitOnYou`.
- Verified: `swift test` / `swift test -c release` 205 tests each, 1 skipped, 0 failures; live read-only probe showed "Running cat" (Claude) and "Running pnpm exec" (Codex) for the two live threads, probe deleted; snapshots rendered; bundle built and relaunched (not installed).
- Open: T3's status name for a still-open request wasn't observable (none open); any status outside resolved/cancelled/expired/rejected/completed counts as open.

### 2026-11-11 16:02 — Claude (T3 rows show the agent underneath)
- Did: `AgentSession.via` + `AgentActivityReader.t3Tool` (`Services/AgentMonitor.swift`), `AgentRowModel.viaName` (`Services/Agents/AgentBoard.swift`), badge in `Views/IslandAgentsView.swift`, pill in `Views/IslandCompactPill.swift`; fixture in `Design/SnapshotRenderer.swift`; test `testT3ThreadsCarryTheAgentBehindThem`.
- Verified: `swift test` / `swift test -c release` 202 tests each, 1 skipped, 0 failures; bundle built, signature OK, relaunched. T3's real providers checked read-only: claudeAgent*, codex*, opencode, antigravity, instance.

### 2026-11-11 15:52 — Claude (agent icons, OpenCode/Antigravity, Notes)
- Did: `Views/NotchKit.swift` `AgentAppIcons` + `AgentToolTile` real app icons; `Views/IslandCompactPill.swift` `WorkingAgentIcons`; new `Services/Agents/AgentStoreReaders.swift` (OpenCode, Antigravity, `SQLiteJSON`); `Services/AgentMonitor.swift` tools + `storeSessions`; `AgentVisibility`, `AgentLauncher`; `Views/IslandNotesView.swift` restyle (`NoteRow`); fixtures in `Design/SnapshotRenderer.swift`; `Tests/DroppyAppTests/AgentStoreReaderTests.swift`.
- Verified: `swift test` / `swift test -c release` 201 tests each, 1 skipped, 0 failures; both queries also ran read-only against the real stores (OpenCode 0 rows in 7 days, Antigravity 20 rows all throwaway temp runs, so 0 shown); bundle built, signature OK, relaunched from build/.
- Open: Antigravity's running status names are inferred (anything not *IDLE/DONE/ERROR counts as working) since every stored row was idle; check against a live run.

### 2026-11-11 15:39 — Claude (agents page, nicer)
- Owner: "make it a bit nicer". `Views/IslandAgentsView.swift`: rows grouped Working / Earlier as soft cards, state as a coloured dot plus plain words (no caps line), approval card with tile, inset command and equal-width Deny / Always / Allow, friendlier empty state, bottom fade.
- Verified: `swift test` and `swift test -c release` 198 tests each, 1 skipped, 0 failures; bundle built, signature OK, relaunched from build/. Snapshots `notch-agents.png`, `notch-agents-approval.png` reviewed.

### 2026-11-11 15:23 — Claude (basic agents page)
- Owner: "i just wanna see some basic stuff", chose "simple agents list". Removed: `Views/IslandAskView.swift`, `Services/Ask/*`, `Views/LapsView.swift`, `Views/IslandLapsPage.swift`, `Tests/DroppyAppTests/AskTests.swift`. Rewrote `Views/IslandAgentsView.swift` (1023 → 307 lines: list + Allow/Always/Deny). `NotchHUDView` Tab drops ask/laps; pill drops Ask timers; Settings drops Ask and lap export; `AppDelegate` stops LapRecorder and the overlap watch.
- Verified: `swift test` and `swift test -c release` 198 tests each, 1 skipped, 0 failures; bundle built, signature OK, relaunched from build/. Snapshots reviewed (`notch-agents.png`, `notch-agents-approval.png`).
- Open: unwired lap/overlap/steer code is still in the tree (listed in AGENTS.md); `~/.notchagent/data.db` from earlier runs is left on disk, deletable from Settings.

### 2026-11-11 15:16 — Claude (Aria comparison loop 1)
- Did: `Design/SnapshotRenderer.swift` seeds agent/lap fixtures before every render (Agents, Laps and the pill had shown live sessions); `Views/IslandAgentsView.swift` puts the away recap first and fades the scroll edge; `Views/LapsView.swift` adds the share step with a masked preview (`ShareMask.segments`/`previewLines` in `Services/Agents/LapExport.swift`); new snapshots `notch-agents-steering.png`, `notch-laps-share.png`.
- Verified: `swift test` and `swift test -c release` 205 tests each, 1 skipped, 0 failures; `scripts/bundle.sh` built `build/Droppy Local.app`, signature verified, relaunched from build/ (not installed to /Applications). Live clicks not driven.
- Open: docs/ARIA_REFERENCE.md "Comparison loop 1 · Still different".

### 2026-10-29 21:52 — Codex
- Added `Views/IslandNotesView.swift` and persisted `IslandNote` state in `Models/DroppyStore.swift`: add/edit, star important, complete, delete; important pending notes sort first. `Windows/NotchPanel.swift` keeps the panel open during focused typing.
- `Views/NotchHUDView.swift` adds Notes tab, removes compact mascot and replaces HW fallback with clock; `Design/DroppyDesign.swift` and `AppDelegate.swift` use a minimal stacked-square symbol. Updated AGENTS.md and isolated snapshot preview defaults.
- Verified: Swift build and app bundle successful; 6/6 note persistence checks passed; 12 snapshots rendered, Notes and compact reviewed at `/tmp/droppy-notes-review`; npm build passed (3 modules, existing mirrored-asset warnings). Relaunched `build/Droppy.app`, process confirmed. No commits; no remaining implementation work. Live mouse/keyboard interaction was not automated.

### 2026-10-29 22:07 — Codex
- Added persistent appearance settings in `Views/MenuBarPopupView.swift`, backed by `Models/DroppyStore.swift` and `Models/DroppyTheme.swift`: 12 accents, three finishes, three menu symbols and pinned-note visibility. `AppDelegate.swift` observes icon changes and sizes the popup to its content.
- `Views/NotchHUDView.swift` shows an unfinished starred note in the compact left wing (click opens Notes); `Views/IslandNotesView.swift` lets users select among important notes with the pin button. Completing/un-starring/deleting/blanking a note falls back to the next eligible note. `Windows/NotchPanel.swift` updates compact width when pin state changes; player keeps priority. Updated `Design/SnapshotRenderer.swift` and AGENTS.md.
- Verified: 12/12 isolated persistence/pin/fallback/sizing checks (`/tmp/droppy-appearance-check.swift`); Swift build and bundle succeeded, npm build passed (3 modules, existing mirror warnings). Rendered 12 snapshots; inspected menu, compact and Notes (`/tmp/droppy-appearance-review`). Relaunched bundle and confirmed running process. No commits. Live mouse/keyboard interaction not automated.

### 2026-10-29 22:21 — Codex
- Refined `Views/MenuBarPopupView.swift` into a 360pt preference surface with live island preview, surface thumbnails, clearer hierarchy and larger swatches. Updated popup geometry in `AppDelegate.swift`; removed redundant music controls from settings (music remains in island/player).
- `Views/IslandNotesView.swift`: stronger heading, composer focus border, Add button, pinned-row treatment, larger controls, empty state and overflow deletion. `Views/NotchHUDView.swift`: labelled 40pt tab targets and improved spacing. `Models/DroppyTheme.swift`: restrained blur, artwork and accent overlays for readable glass. Updated AGENTS.md and `Design/SnapshotRenderer.swift` to render at actual 460pt preferred width plus empty Notes.
- Verified: successful native build/bundle (final build 0.49s) and npm build (3 modules, existing mirror asset warnings); rendered 13 snapshots to `/tmp/droppy-ui-review` and inspected menu, populated/empty Notes, Focus and Calendar. Relaunched app, process confirmed. Initial build overlapped a snapshot-file edit and failed; subsequent builds passed. No new logic tests for this visual change; live mouse/keyboard interaction not automated. No commits.

### 2026-10-30 11:04 — Claude
- New landing tab `Views/IslandTodayView.swift` (greeting, day-progress ring, now/next class with time-left bar, homework/notes/focus tiles, pinned note with mark-done, Start focus / New note / Music actions). `Views/NotchHUDView.swift`: Today tab added as default, Focus redesigned with a ring + phase chips + "ends at"/next class/pinned note, Homework summary counts, Music larger artwork + source line + volume slider. AGENTS.md updated.
- Verified: `swift test` 17/17 passed; release bundle built and relaunched (process confirmed); npm build passed (3 modules); 14 snapshots reviewed at `/tmp/droppy-after`. Live clicking not automated.
- Open: Codex claim on services/Notes/Calendar left untouched; menu popup unchanged this round.

### 2026-10-30 11:16 — Claude (time corrected from clock)
- Perf: `Views/NotchHUDView.swift` split so the top-level island no longer observes the player or focus timer (new private views `IslandCompactPill`, `IslandPanelChrome`, `IslandMusicPanel`, `IslandFocusPanel`); `Views/IslandTodayView.swift` evaluates its day data once per 30s tick and isolates `TodayFocusTile`/`TodayQuickActions`. Shadows moved onto a plain shape. Calendar refresh (sqlite3 spawn) throttled to 5 min while collapsed, immediate on open; compact next-event label self-updates each minute.
- Measured headlessly with temporary render counters (removed), focus timer running for 5s: whole-island rebuilds 5 → 0, Today body 5 → 0; only the focus panel/tile redraw (5).
- UI: sliding accent tab highlight with tinted icon; redesigned Today tiles (label row, large tinted value, progress bar while focus runs). Verified: `swift test` 17/17 debug and release; release bundle built (not relaunched — user asked for headless); npm build OK; 14 snapshots at `/tmp/droppy-after2`.

### 2026-10-30 11:17 — Claude
- Colour pass: `IslandPanelChrome` (NotchHUDView.swift) only takes album-art tint/artwork on the Music tab; other tabs use neutral glass + accent. Today tiles and quick actions use the accent only (one filled primary "Start focus", others neutral glass); amber kept as the warning colour (homework due, due today). Volume slider white; compact focus pause button accent.
- Verified: `swift test` 17/17; release bundle built (not relaunched); snapshots at `/tmp/droppy-colour`. Backups of pre-colour files at /tmp/{hud,today}.colour.bak.

### 2026-10-30 11:28 — Claude
- Owner picked green from six rendered accent options (with faint glow). `Models/DroppyTheme.swift`: default accent #32D74B, new `DroppyPalette.onAccent` (dark text on bright accents). `Design/DroppyDesign.swift`: `DroppyUI.rest` teal for focus rest. Focus Start and Today "Start focus" use it. No stored `accentHex` existed, so the new default applies on next launch.
- Verified: `swift test` 17/17; release bundle built (not relaunched); snapshots at `/tmp/droppy-green`. Temporary variant renderer removed from SnapshotRenderer.swift.

### 2026-10-30 11:32 — Claude
- Shade pass after owner disliked the green wash: `Models/DroppyTheme.swift` `IslandBackground` now has a neutral graphite base (#050506→#0E0F12) and, without album art, only a hint of accent (radial 0.22→0.07, overlay 0.07→0.015). Default accent neon #32D74B → emerald #34D399 (also replaces it in presets). AGENTS.md updated.
- Verified: `swift test` 17/17; release bundle built (not relaunched); 14 snapshots at `/tmp/droppy-final`; shade comparison at `/tmp/droppy-shade`. Backup of previous theme at /tmp/DroppyTheme.shade.bak.

### 2026-10-30 12:23 — Claude (bug sweep; took over the stale Codex-performance claim)
- Fixed: (1) ⇧⌘D/⇧⌘P now Carbon hot keys via new `Services/HotKeyCenter.swift`; the NSEvent global monitor needed Accessibility, never requested and reset by each ad-hoc re-sign. (2) `AppDelegate.swift`: islands rebuilt only when display IDs/frames change (`DisplayLayout`), not on every screen-parameter notification (it closed an open island). (3) Intro auto-collapse skips if pointer is on the island or notes are being edited. (4) `NowPlayingService.swift`: with Spotify + Music both running it showed Spotify even when Music was playing; now polls current source first and switches to the playing one. Artwork fetch failures no longer set `errorMessage`; error only republished when it changes. (5) `FloatingPlayerPanel.swift`: hardcoded "MacBook Pro Speakers" label replaced with "Playing/Paused in <app>" / "Open Music or Spotify"; clipped SwiftUI shadow replaced by the system window shadow.
- Tests: added `testPlayingAppWinsWhenBothPlayersRun`, `testHotKeysRegisterWithoutAccessibilityPermission`. `swift test` 19/19 in debug and in release (`-c release`); release bundle built (not relaunched); npm build OK; snapshots `/tmp/droppy-bugs`.
- Not verified live: pressing ⇧⌘D in the running app, real two-player switching, the window shadow on screen.

### 2026-10-30 12:46 — Claude
- Focus add-time: `Services/PomodoroTimer.swift` gains `addTime(_:)` (running or paused, moves deadline, min 1m left, cap 3h), `total` (session length incl. added time; drives `progress`), and persisted `focusMinutes`/`restMinutes` via `setMinutes(_:for:)` (applies at once only to an untouched idle session). `Views/NotchHUDView.swift` Focus panel: phase chips are length menus (focus 15–90, rest 5–30); "Add time +1m/+5m/+10m" row.
- Verified: new `testFocusAddTimeAndLengthsPersist`; `swift test` 20/20 debug and release; release bundle built (not relaunched); snapshot `/tmp/droppy-time/notch-focus.png`. Menus not clicked live.

### 2026-10-30 13:03 — Claude
- "Blend" pass (owner: "you choose"): `Models/DroppyTheme.swift` IslandBackground — Charcoal (dynamic, default) flat #0B0B0D with 1px top highlight; Black (solid) pure black; Liquid Glass keeps the old material blend. Names updated in `Views/MenuBarPopupView.swift` (also dropped its accent gradient wash). Removed gradient fills and coloured glows in `Views/NotchHUDView.swift` (tab highlight, compact pill art glow, ring, Start, progress, volume, homework stats, panel colour shadow), `Views/IslandTodayView.swift` (now card, tiles, primary button, day ring) and `Views/IslandCalendarView.swift` (next card now neutral).
- Verified: `swift test` 20/20 debug and release; release bundle built (not relaunched); snapshots `/tmp/droppy-flat`. Options shown to owner at `/tmp/droppy-bg-*`; no stored islandFinish, so Charcoal applies on next launch.

### 2026-10-30 13:14 — Claude
- School features: homework tick-off (`Models/DroppyStore.swift` completedHomework, persisted `homeworkDone.v1`), tests (`CalendarEntry.isAssessment`, `CalendarService.upcomingTests`, new `DroppyUI.test` red), next school day (`CalendarService.school(on:)`, `nextSchoolDay(after:)`). `Views/NotchHUDView.swift` Homework: tick circles, Done group, "done" stat, next-test banner, TEST badges; counts/tab dot exclude done. `Views/IslandTodayView.swift`: school row (ends at / free periods left, or next day start + room + subjects to pack + due) and test-aware homework tile. `Design/SnapshotRenderer.swift`: two new school snapshots.
- Verified: new tests `testHomeworkDonePersistsAndTestsAreRecognised`, `testNextSchoolDaySkipsEmptyDaysAndHomework`; `swift test` 22/22 debug and release; release bundle built (not relaunched); snapshots `/tmp/droppy-school`. Checked real timetable read-only: 17:00 end is Geography A Level 16:15–17:00; no upcoming `exams` entries, sports/tutor entries all past.
- Open: no per-subject kit list (e.g. "calculator for Maths"); ticking homework isn't synced anywhere.

### 2026-10-30 19:47 — Codex
- `Services/PomodoroTimer.swift`: persists running/paused focus and rest sessions (`focusSession.v1`), added time and revision subject; restores the original deadline. Expired sessions advance once to the next idle phase without an old alarm; malformed data falls back to configured defaults. Timer invalidates on deallocation; saves happen on user actions, not every tick.
- `Tests/DroppyAppTests/RegressionTests.swift`: four recovery tests and isolated preferences for existing timer tests. Verified `swift test`: 31/31; `swift test -c release`: 31/31; release `scripts/bundle.sh` succeeded; `npm run build` succeeded (3 modules, existing mirrored-asset warnings). Existing unused snapshot fixture variable warning remains.
- Bundle regenerated at `build/Droppy.app`, not relaunched. Real app quit/reopen not exercised; restart behavior verified with fresh timer instances. No commits. Typography files and existing claim left alone.

### 2026-10-30 20:13 — Codex
- `Views/IslandTodayView.swift`: larger greeting with date eyebrow and separate day-progress caption; roomier now/next card and calmer end-of-day treatment; simpler tiles with tabular figures and clear labels; school details can wrap; larger quick actions. Preserves charcoal finish and existing Inter typography tokens.
- Pinned note open/done are sibling buttons, with animated completion and larger hit area; paused focus shows Resume/Paused. Focus progress overlays the value without changing tile height.
- Verified `swift test -c release`: 31/31; `npm run build`: 3 modules, passed with existing mirror warnings; release `scripts/bundle.sh` passed. Rendered 18 snapshots to `/tmp/droppy-nicer-final`; reviewed Today and after-school layouts at actual 460pt width. Existing unused snapshot fixture variable warning remains. Bundle rebuilt, not relaunched; live clicks not automated. No commits; typography claim left in place.

### 2026-10-30 20:17 — Codex
- Owner asked for a less vibecoded appearance. `Views/IslandTodayView.swift`: replaced greeting/date eyebrow/progress ring with a simple Today/date header; empty timetable is a plain status row. Homework, Notes and Focus share one unboxed summary strip with dividers and neutral figures. Upcoming tests have a full-width readable row.
- Removed school/note card chrome and decorative badges; school summary uses day/time/room with subjects beneath. Neutral compact Focus button and secondary text actions replace the full-width green CTA row. Current/next class card and all interactions remain; isolated timer/player observation preserved. Removed unused greeting/progress helpers and obsolete component parameters.
- Verified `swift test -c release`: 31/31, 0 failures; `npm run build`: passed (3 modules, existing mirror warnings); `scripts/bundle.sh`: release bundle succeeded, not relaunched. Rendered 18 snapshots at `/tmp/droppy-restrained-final`, reviewed Today. Existing unused snapshot fixture variable warning remains; live clicking not automated. No commits; shared typography files/claim untouched.

### 2026-11-01 21:20 — Claude (bug sweep after the IslandPageTemplate redesign; took over stale 2026-10-30 Claude-type claim)
- Fixed: page content (406pt) overflowed the 375pt frame and ran under the tab bar (`IslandPageMetrics.totalHeight`); compact pill reserved 320pt for the pinned note but drew battery (left-wing priority now player → charging badge → pinned note → battery, matching `compactExtraWidth`); Launch at login never called `LaunchAtLoginService`; Focus speaker toggle ignored by the alarm; fake weekly focus stats → real per-day log (`focusLog.v1`), today highlight, streak; ruler edits current phase; fake network/disk/Wi-Fi name/history in `SystemStatsService` → getifaddrs, volume capacity, chip name; CPU tick `-` overflow trap → `&-`; charging shows time-to-full; hardcoded "MacBook Built-in Speakers · Lossless" → `Services/AudioOutput.swift`.
- Clipboard: no demo seeding (old demo clips filtered on load), Clear kept unpinned / deleted pinned (inverted), cap keeps pinned, concealed/transient (password manager) copies skipped, copies made while paused no longer recorded on resume, file copies captured. Screenshot HUD: was drawn into the notch-sized window (clipped, never dismissed) → panel sizes to it, auto-dismiss 8s unless hovered, no hover-expand under it, dedupe per file, honours custom screenshot folder, fake seed removed, dead "Shelf" button removed. Calendar week strip skipped today on Sundays in Sunday-first locales. Homework: done items listed (tick undoable), due labels include day. Today "due by tomorrow" = end of tomorrow. TimerService: finished countdown restarts, mode switch pauses the right clock, 10 min default.
- Verified: `swift test` 39/39 debug and `-c release` 39/39 (5 new tests); release bundle built and relaunched (process confirmed); snapshots `/tmp/droppy-after` vs `/tmp/droppy-before`. Not done: live click-through; npm build not run (website untouched).
- Open: `IslandAgentsView` (mock data) and `IslandTimerView` are unreachable from the UI; the b2f539c redesign dropped AGENTS.md features (revision card, after-school row, notes edit/pin chooser, focus phase-chip menus). Owner decision needed. SnapshotRenderer reads the live `ClipboardService.shared` history, not isolated defaults.

### 2026-11-02 09:05 — Claude
- Calendar tab (`Views/IslandCalendarView.swift`): the hero is now a Mon–Sun week grid with one column per day and its subjects; a column with more than six entries shows five and "+N more". Tapping a column selects that day. The secondary card lists every entry for the selected day with the scroll indicator visible. Today's in-progress entry reads "Now", the next one "Next", finished entries dim, and past days dim in the grid. Chevrons step a week back or forward; the Today pill is unchanged. Re-renders each minute via `TimelineView`. The 11-01 `monday(of:)` fix is still uncommitted in the same file.
- `Design/SnapshotRenderer.swift`: the calendar snapshot seeds a full week and renders at the template's real height (`IslandPageMetrics.totalHeight + 28`; it was 300pt and clipped the list). `AGENTS.md`: calendar tab description updated.
- Verified: `swift build` clean; `swift test` 39/39 debug and `swift test -c release` 39/39; snapshots at `/tmp/droppy-week-review` (`calendar-day.png` seeded week, `notch-calendar.png` with the live timetable). `scripts/relaunch.sh` rebuilt the release bundle and relaunched it (process confirmed). Live clicking and week stepping not automated; no unit test added, since the logic is inline in the view.
- Open: long subject names truncate in grid columns (e.g. "Compu…"); the full name is in the day list. The calendar tab refreshes when it appears, not in the 30s background refresh (unchanged). Nothing committed.

### 2026-11-02 09:13 — Claude
- Removed the Calendar tab (`Views/NotchHUDView.swift`: enum case, labels, the separate `monthCalendar` instance and its access hook). The calendar now sits on Today: `Views/IslandTodayView.swift` hero = `IslandWeekGrid`, secondary = `IslandDayList` (both in `Views/IslandCalendarView.swift`). Header: "N due soon" pill (opens Tasks), Today pill and week chevrons when browsing, battery; title reads "Schedule" for another day. `IslandTodayView` gained an `initialDay` parameter for snapshots.
- Removed from Today to make room: the Now/Next hero card, the Homework/Notes/Focus metrics row, the UPCOMING chips and the quick-action pills. Now/Next lives on the day list; the homework count is in the header; the tab strip still reaches the other tabs. Pre-change file: `/tmp/droppy-calendar-to-today/IslandTodayView.swift.bak` (its uncommitted work isn't in git).
- `Design/SnapshotRenderer.swift`: the calendar snapshot now renders Today; new `schedule-day.png`. `AGENTS.md`: tab list, Today description and removed references updated.
- Verified: `swift build` clean; `swift test` 39/39 debug and `swift test -c release` 39/39; snapshots at `/tmp/droppy-today-review` (`notch-today.png` shows seven tabs, `calendar-day.png` seeded week, `schedule-day.png` another day). `scripts/relaunch.sh` rebuilt and relaunched the release app (process 85997).
- Open: live clicking not automated. Calendar access is now requested when Today first appears (it used to be requested when the Calendar tab opened), unless the timetable is present. `today-after-school.png` no longer shows an after-school row, only the grid. Nothing committed.

### 2026-11-02 09:19 — Claude
- Today redesigned again after feedback ("change it up"): hero is now the selected day's full list (`IslandDayList`, Now/Next markers, finished entries dim); secondary is the week as one row per day (`IslandWeekAgenda`, four aligned subject slots, "+N" in the last slot when a day has more, tap a row to select that day). The week grid is gone. Files: `Views/IslandTodayView.swift`, `Views/IslandCalendarView.swift`, `AGENTS.md`.
- Previous version saved at `/tmp/droppy-today-v1/` (IslandTodayView.swift, IslandCalendarView.swift, SnapshotRenderer.swift, AGENTS.md as they stood before this change).
- Verified: `swift build` clean; `swift test` 39/39 debug and `swift test -c release` 39/39; snapshots at `/tmp/droppy-today-v2` (`notch-today.png` on live data, `calendar-day.png` seeded week, `schedule-day.png` with Wednesday selected). `scripts/relaunch.sh` rebuilt and relaunched the release app (process 87753).
- Open: no live clicking. The user has not said what they disliked, so the choice of layout is a guess; the Now card and quick actions stay removed. Nothing committed.

### 2026-11-02 09:22 — Claude
- The calendar hides Tutor Time (`sch-tutor-time`) and homework deadlines: `islandSchedule(on:)` in `Views/IslandCalendarView.swift`, used by the day list and the week rows. Nothing else reads `CalendarService.entries`, so the compact pill is unchanged.
- Tab strip reordered by moving the `Tab` enum's declaration order in `Views/NotchHUDView.swift`: Today, Homework (Tasks), Focus, Notes, Home (Music), Clipboard (Clips), Stats. AGENTS.md tab list updated.
- New `testIslandCalendarHidesTutorTimeAndHomework` in `Tests/DroppyAppTests/RegressionTests.swift`.
- Verified: `swift test` 40/40 debug and `swift test -c release` 40/40; snapshot `/tmp/droppy-tabs-v3/notch-today.png` on live data shows no Tutor Time and the new tab order. `scripts/relaunch.sh` rebuilt and relaunched the release app (process 89517).
- Open: the separate timetable category `tutor` (purple, `TimetableSource`) is still shown. If that was the "calendar tutor" meant, say so. Nothing committed.

### 2026-11-02 09:27 — Claude
- Removed the week block from Today. The day timetable (`IslandDayList`) now fills the page as one card, through a new single-card init on `IslandPageTemplate` (`Views/IslandPageTemplate.swift`: `showsSecondary` flag and `singleCardHeight`; the page keeps its 406pt height and the other tabs are unchanged). The header chevrons step one day; the Today and due-soon pills are unchanged. `IslandWeekAgenda` and `IslandWeekGrid` are gone; `CalendarService.islandWeekStart(containing:)` now drives the week refresh.
- Previous version (week rows below the day list) saved at `/tmp/droppy-today-v2-week-rows/`.
- Verified: `swift build` clean; `swift test` 40/40 debug and `swift test -c release` 40/40; snapshots at `/tmp/droppy-day-v4` (`notch-today.png` on live data, `schedule-day.png`). `scripts/relaunch.sh` rebuilt and relaunched the release app (process 92723).
- Open: no live clicking. The Now card, metrics and quick actions stay removed. Nothing committed.

### 2026-11-02 09:29 — Claude
- The Today day list fills the whole card. `Views/IslandCalendarView.swift`: `IslandDayList` measures the card with a `GeometryReader`; its rows share the height, and past a 34pt minimum row the list scrolls. Each row's background stretches with it. `AGENTS.md` Today description updated to match.
- Previous version saved at `/tmp/droppy-day-v4-backup/` (IslandCalendarView.swift, AGENTS.md).
- Verified: `swift build` clean; `swift test` 40/40 debug and `swift test -c release` 40/40; snapshot `/tmp/droppy-day-v5/notch-today.png` on live data shows seven rows filling the card. `scripts/relaunch.sh` rebuilt and relaunched the release app (process 93653).
- Open: the scroll path (more than nine entries) is covered by reasoning only, not a snapshot. No live clicking. Nothing committed.

### 2026-11-02 11:34 — Claude (Clips files and Notes card)
- Clips (`Views/IslandClipboardView.swift`, `Services/ClipboardService.swift`): one card (search, type filters, every clip, no 10-row cap). Tap a row to copy, with a "Copied" flash; per-row pin and remove; file rows drag out. Files come in by dropping them on the page, by + (NSOpenPanel lifted above the island) or "Choose files…" when empty. `addFiles(_:)` keeps them by path; `isMissing(_:)` flags moved files. `Views/NotchHUDView.swift` passes `clipboard: .shared, island: island`.
- Notes (`Views/IslandNotesView.swift`, `Models/DroppyStore.swift`): one card with the composer on top; tap text to edit (Return, focus loss or Escape); ellipsis menu for edit, "Show in island" and delete; the highlighted row is the one the island shows; `clearCompletedNotes()` backs "Clear done". `IslandState.isEditingNotes` renamed `isEditingText` (`Windows/NotchPanel.swift`, `AppDelegate.swift`), so the Clips search keeps the island open while typing.
- Verified: `swift test` 42/42 debug and `swift test -c release` 42/42 (new: `testClipsTakeDroppedFilesAndFlagMissingOnes`, `testClearDoneRemovesOnlyFinishedNotes`); no warnings in edited files; snapshots at `/tmp/droppy-clips-notes` (`clips-page.png`, `clips-empty.png`, `notch-notes.png`, `notch-notes-empty.png`). Clips is out of the per-tab snapshot loop, so live copies never reach a PNG. `scripts/relaunch.sh` relaunched the release app (PID 17619). AGENTS.md updated (Notes, Clips, snapshot lines).
- Open: drag-and-drop, the picker's window level and row clicks were not exercised live. Multi-file drops may land in any order. Nothing committed.

### 2026-11-02 21:30 — Claude (Clips/Notes visual polish; released claim after stopping)
- `Views/IslandClipboardView.swift`: search field gets an accent focus border and background lift, corner radius 6→8 to match Notes; pinned clips use the highlighted row base (0.07) like the pinned note in Notes.
- `Views/IslandNotesView.swift`: composer gets the same accent focus border and background lift while the field is focused.
- Verified: `swift test` 42/42 debug and `swift test -c release` 42/42; `swift build` no errors in edited files; snapshots at `/tmp/droppy-polish` (`clips-page.png`, `notch-notes.png`). `scripts/relaunch.sh` relaunched the release app. Focus rings not visible in static snapshots, so not checked live. No commits; AGENTS.md unchanged (no behaviour change).

### 2026-11-09 02:46 — Claude
- New Settings window from the owner's screen recording: `Windows/SettingsWindow.swift`, `Views/Settings/` (11 sidebar panes plus Appearance and Permissions). Hooks in `AppDelegate.swift`, `NotchPanel.swift`, `MenuBarPopupView.swift`, `ClipboardService.swift`; AGENTS.md lists which controls are connected. New `Tests/DroppyAppTests/SettingsTests.swift`.
- Verified: `swift test` 51/51 debug and 51/51 release; release bundle built and relaunched, window and island confirmed on screen, idle CPU under 8%. Panes compared by capture against the recording. Live clicks not automated (right-click, Settings… and ⌘, untested by hand).
- Open: notch shelf from the recording (Tray, widget grid, floating page control) not built, needs owner's call on replacing the tab strip; Converter contents never recorded; most Live Activities/Lock screen/Basket controls only save their value. No commits.

### 2026-11-09 03:07 — Claude
- Notch shelf from the owner's recording: `Views/Shelf/ShelfPanel.swift` (Now Playing, Tray, widget grid, floating page control), last tab in the island strip; cumulus `CloudArt`; more Settings controls connected (list in AGENTS.md). `Windows/NotchPanel.swift` retargets the open animation so a height report during it isn't overwritten (shelf window was stuck at 460×482, now 460×215). `Services/ScreenshotMonitorService.swift` opens the screenshot folder off the main thread: `open()` on `~/Desktop` waited on macOS's access prompt and held the island back.
- Verified: `swift test` 57/57 debug and 57/57 release; release bundle built and relaunched, island window on screen within 2s of the first launch after a rebuild; shelf window measured live; review captures compared with the recording. Not clicked by hand: live tab switch into and out of the shelf, right-click, ⌘,.
- Open: macOS Desktop-access prompt is the owner's to answer (needed only for the screenshot HUD; a rebuild can re-ask). Gestures, Hold to reveal, drag onto the closed notch and Converter contents not built; most Live Activities, Lock screen and Basket controls only save values; store installs nothing. Nothing committed.

### 2026-11-09 03:18 — Claude
- Compared Settings with the recording as the active window for the first time (new `DROPPY_SETTINGS_ACTIVE=1` review flag): sidebar, blue selection, toggles match. Connected: drag onto the closed notch (`Views/NotchHUDView.swift`), Hold to reveal and Hide in apps (`Windows/NotchPanel.swift`), Auto-remove and Protect originals (`ShelfTrayStore`, `TrayDragSource` in `Views/Shelf/ShelfPanel.swift`), Excluded apps (`Services/ClipboardService.swift`), Battery status (`Services/SystemStatsService.swift`); `SAppList` in `Views/Settings/SettingsComponents.swift`.
- Verified: `swift test` 63/63 debug and 63/63 release; release bundle relaunched, island on screen; filled app list captured. Not exercised by hand (needs real input): dragging onto the notch, dragging out of the tray, Hold to reveal, Hide in apps switching.
- Open: Basket window, Quick Action tiles, gestures, Clipboard Show row and shortcuts, Converter contents not built; store installs nothing. Nothing committed.

### 2026-11-09 03:26 — Claude
- The notch now opens on the shelf (`Windows/NotchPanel.swift` `initialTab`, `Views/NotchHUDView.swift` `returnToShelfAfterClosing`); school tabs through its back button; Shelf toggle off restores Today. New Basket: `Views/Basket/BasketWindow.swift`, wired in `AppDelegate.swift`; `ShelfTrayStore` takes a key and copies-folder name; all Basket settings connected except its shortcuts.
- Verified: `swift test` 70/70 debug and 70/70 release; relaunched from a release bundle, live open reached the shelf with no forced tab (window 460×215), idle CPU 1.1%; Basket empty/files/tucked states captured. Not exercised by hand (needs real input): shaking a drag, dropping into the Basket, tuck on idle, moving it.
- Open: Basket's look is our own (recording shows only its settings); real Droppy in /Applications also answers a shake if both run. Quick Action tiles, gestures, Clipboard Show row and shortcuts, Converter contents not built; store installs nothing. Nothing committed.

### 2026-11-09 09:26 — Claude
- Notch window no longer animates its own size; SwiftUI morphs inside it (`isPanelMounted`, `unmountPanel`). Fixed: keyboard/menu opens closing after 0.3s, App Nap delaying hover, Large shelf clipped, invisible 482pt hold area, dead Sync with basket. Added `ShortcutCenter`, `FileActions` (Quick Actions, Converter, OCR), `QuickActionsBar`, `LiveActivityCenter`, `TrackedFolders`, gestures, Clipboard cards/options, copied-image capture.
- Verified: `swift test` 81/81 debug and release; 29 offscreen snapshots written. Real input earlier this session (before the owner asked to stop): hover opens in about 0.3s, brush-past stays closed, ⇧⌘D holds open, dropping on the notch and on a shaken Basket stored the file. A test dropped on the AirDrop tile and opened a sheet (no recipient chosen); tiles have since moved off the drop areas.
- Open: owner wants headless only, no synthetic pointer or keyboard. `build/Droppy.app` is built but not relaunched; the running process is the previous traced build. Not re-checked with a real pointer after the last fix: hold-area change, shortcut recorder, swipes. Not built: Lock screen, Audio Control sliders, Hyper key, keyboard backlight, brightness HUD, Multi Live Activities layout, Hide physical notch, clipboard Sync and Import, Custom Shelf rearranging, store installs. No commits.

### 2026-11-09 09:34 — Claude
- One shell: `ShelfPanel` now draws every open page and the only pager; `IslandPageTemplate` flattened; second tab bar, back button and `IslandPanelChrome` removed; homework hero duplicate gone, class codes stripped; `CalendarEntry.homeworkDisplayTitle`.
- Verified headless only: `swift test` and `swift test -c release` (counts in the final report), offscreen snapshots of shelf, homework, today, focus, notes, stats, music. Not relaunched and no synthetic input, per the owner. Page-to-page spring and close animation not seen live.

- 2026-11-09 09:48 Claude: Home (`ShelfHomePage`) now carries now playing plus current lesson, homework and focus; Widgets lists the school pages as icons; both 432×226 and open through `onOpenTab`. Verified: `swift test` and `swift test -c release` 82/82, offscreen renders notch-shelf-home/widgets, relaunched build/Droppy.app (no synthetic input). Open: page-to-page animation and tapping the new Home blocks not tried with a real pointer; nothing committed.
- 2026-11-09 10:11 Claude: Today now sorts the day into Tests, Homework, Lessons, Breaks, Events (`ScheduleCategory`, `CalendarService.scheduleGroups`) with chips to narrow it; homework due that day can be ticked there; `TimetableSource.isSupportSession` is no longer private. Verified: `swift test` and `swift test -c release` 83/83, offscreen renders today-categories and notch-today, relaunched build/Droppy.app (no synthetic input). Open: chips and ticking not tried with a real pointer; nothing committed.
- 2026-11-09 10:21 Claude: `.today` tab renamed Schedule with a calendar icon (pager, header, Widgets); pager now captions every page under its icon (`pagerHeight` 40, kept actual size at Large/Compact shelf). Verified: `swift test` and `swift test -c release` 83/83, offscreen renders, relaunched build/Droppy.app (no synthetic input). Open: not clicked with a real pointer; nothing committed.
- 2026-11-10 09:27 Claude: closer to Droppy's look, judged against the site's images and videos. Home (`Views/Shelf/ShelfPanel.swift`) now has Droppy's Now Playing layout with Playing Next (`Services/NowPlayingService.swift`) and an output picker (`Services/AudioOutput.swift`); Stats is CPU/RAM rings (`Views/IslandSystemStatsView.swift`); Clips cards have the kind/age chip, footer fact, links and colours (`Views/IslandClipboardView.swift`). Fixtures in `Design/SnapshotRenderer.swift`, six tests in `Tests/DroppyAppTests/SettingsTests.swift`, AGENTS.md updated. Took over and released the stale 11-09 10:31 Agents claim. Verified: `swift test` and `swift test -c release` 92/92; 33 offscreen renders (new `notch-shelf-queue.png`); relaunched build/Droppy.app, process up at 2.5% CPU (no synthetic input). Open: nothing clicked with a real pointer, so the queue against a real Music playlist, switching output, and the card ellipsis menu are untested live; Playing Next cannot follow shuffle or Spotify; lyrics, weather, lock screen, month calendar, Dynamic Glass finish, side Live Activities not built. Nothing committed.
- 2026-11-10 09:50 Claude: Dynamic Glass finish (`Models/DroppyTheme.swift`: `IslandFinish.dynamicGlass`, `blackStops`, `GlassBackdrop`; `Views/Shelf/ShelfPanel.swift` takes `finish` instead of `usesGlassFinish`; `Views/NotchHUDView.swift`, `Views/MenuBarPopupView.swift`). Liquid Glass now clears under the notch so the two differ. New `DROPPY_SHELF_FINISH` / `DROPPY_SHELF_FRONT` review flags; one test added; AGENTS.md updated. Verified: `swift test` and `swift test -c release` 93/93; 33 offscreen renders; glass seen over the real desktop by showing the review window for about 2s three times and capturing its rectangle (no pointer or keyboard); relaunched build/Droppy.app. Open: the saved surface is still Charcoal, the owner picks Dynamic in the menu popup or Settings; not seen in the real island at the notch; Settings' own surface thumbnails, if any, not checked. Nothing committed.
- 2026-11-10 09:59 Claude: smoother Dynamic Glass. `IslandFinish.blackStops` now builds every finish from `easedStops` (smootherstep, 24 samples) in `Models/DroppyTheme.swift`; Dynamic Glass melts from just under the notch to the lip; the lip sheen in `Views/Shelf/ShelfPanel.swift` eases too; test updated in `Tests/DroppyAppTests/SettingsTests.swift`; AGENTS.md updated. Set the owner's saved surface to Dynamic Glass (`islandFinish` in `app.getdroppy.desktop`) because they said yes to it; `defaults write app.getdroppy.desktop islandFinish dynamic` puts Charcoal back. Verified: `swift test` and `swift test -c release` 93/93; one on-screen review capture (window shown about 2s, no input); relaunched build/Droppy.app. Open: "smoother" was read as the melt, not the open/close animation; not seen in the real island at the notch. Nothing committed.
- 2026-11-10 11:12 Claude: nine-phase pass finished (took over the 10:10 claim of the same pass; released now). Commits on main, pushed to the private repo febose-ui/droppy-local: Phase 1 identity and Phase 3 agents (earlier session), Phase 4 main-thread work (`Services/Responsiveness.swift`: BackgroundTicker, NapGate, MainThreadWatchdog, onMain), Phase 5 Settings (store availability, clipboard import and iCloud sync, `Windows/NotchCover.swift`, `Services/LyricsService.swift`), Phase 6 test hygiene (`Tests/DroppyAppTests/TestDefaults.swift`), Phase 7 file splits, Phase 8 onMain hops, Phase 9 removed `src/` and `untitled folder`, untracked `public/`, added README.md. Phase 2 needed no change (repo and .gitignore were already right). Verified: `swift test` and `swift test -c release` 112/112; `scripts/bundle.sh` release; `npm run build` passes; DROPPY_ISLAND_REVIEW open/close/reopen sizes as scripted; Settings panes captured offscreen; 0 test plists left in ~/Library/Preferences. Open: Lock screen, per-app audio, Hyper key, Custom Shelf rearranging, keyboard backlight not built (reasons in AGENTS.md); Grok Bot Local not readable without its token; hover, lyrics, clipboard sync and Hide physical notch not tried with real input or a second Mac.

### 2026-11-10 — Codex improvement-list audit
- Preserved clean starting tree with checkpoint 4de317f and full folder copy at `/Users/ops/droppy-backup-20261110-154128`; verified existing phase commits and PRIVATE `febose-ui/droppy-local` repository, pushed checkpoint. No app source changed in this audit.
- Verified `swift test`: 118/118; `swift test -c release`: 118/118; `npm run build`: passed. No matching Droppy test plists in ~/Library/Preferences. Release bundle verification recorded below.
- README.md now explicitly records unfinished Grok Bot integration, absent account/Delete services and unsupported droplet installations. Existing iCloud sync and Lyrics do not complete those services. Bulk is untracked, not deleted from disk/history. No live pointer/keyboard driven.
- Release `scripts/bundle.sh`: succeeded; generated `build/Droppy Local.app`. Released audit claim; app source unchanged.

### 2026-11-10 — Codex remaining integrations
- Added `Services/GrokAgentReader.swift`: bounded, read-only PostgreSQL query through local OS-user trust; no application tokens. Integrated background polling, pill/menu summary and empty-state wording. Waiting-input/takeover runs are idle.
- Debug/release suites: 120/120 each, 0 failures. Live read-only query succeeds (0 active/recent runs); temporary-home reader fixtures do not touch live PostgreSQL. Bundle result follows.
- Account/delete-account services and third-party plugin installation have no backend, package format, runtime or service contract in this clone. They remain unsupported; no placeholder account or download success was added.
- Store follow-up: built-ins now say Open, Lyrics says Install/Remove and immediately cancels fetching/clears cached lines on removal, and unimplemented per-app Audio Control is no longer labelled installed. Debug/release tests both 120/120 with 0 failures.
- Release bundles succeeded after both changes (`scripts/bundle.sh`); no live keyboard/pointer automation. Grok integration committed as fcfd091; store action follow-up committed separately. Released claim after stopping.

### 2026-11-10 — Codex local account and droplet infrastructure
- Added local account create/rename/delete (`Services/LocalAccount.swift`, `SettingsLocalAccountPane.swift`) and wired sidebar/header. Scoped deletion removes only local name/UUID; iCloud clipboard sync retains its separate Mac identity and setting. This is not official Droppy authentication.
- Added validated version-1 JSON droplet import/preview/install/update/remove and an island renderer (`LocalDroplets.swift`, `LocalDropletsViews.swift`, `Tab.droplets`). Private copied packages, off-main serialized IO, bounded text/HTTPS links only. `examples/study-links.droplet.json` and README document the format; official plugin code/live data remain unsupported. Pager scrolls within the island width; footer scrolling no longer switches shelf pages.
- Final checks: `swift test` 124/124 and `swift test -c release` 124/124, 0 failures; `scripts/bundle.sh` release succeeded. 36 offscreen PNGs in `/tmp/droppy-local-features-snapshots-final`, account and droplet page visually inspected. No pointer/keyboard automation or app relaunch; no matching test-preference leftovers. An intermediate bundle was invalidated by a source edit; all final checks reran after edits stopped.
- No account server, cross-device profile sync, script/native plugin execution, automatic plugin updates or official marketplace compatibility was added. The implemented local account and declarative runtime are independent features. Claims released after editing stopped.

### 2026-11-10 — Codex v1.0.0 release pass
- Item commits: b342630 installation/isolation, 78fb1e9 idle cost, 34645ed 100ms tracing/folder IO, f3cbb5a disk trim, 1a92167 agent controls/navigation; final release commit includes version, installer, compact menu-title option and docs. Installed `/Applications/Droppy Local.app`; official preference fingerprint unchanged.
- Final checks: debug/release 131/131 each, 0 failures; release bundle and install succeeded; signature verifies. Idle 180s before→final: CPU 0.04579→0.01397%, interrupt wakeups 14.28995→4.40290/s, footprint 33.82556→38.38308 MiB. No >100ms log entries during the final idle window. CSVs and limits: `docs/release-validation.md`.
- Moved website/dependencies intact to `~/droppy-website`; generated outputs to `~/Library/Caches/DroppyLocal` with ignored symlinks. Checkout about 140 MiB including retained history, Sources 1.6 MiB. No history rewrite.
- Still open: official app absent, so true coexistence not exercised; live simultaneous activity for all four providers not created; physical drag/Caps Lock and clipboard GUI work limited by UI runtime/focus/Finder failures. Energy Impact unavailable without root/stable Activity Monitor. Cold/first-use turns of 100–1108ms remain (sample traced Writing Tools load); final idle had none. Agent menu item has correct data but is under the island at x789..836; user Command-drag placement is needed because available UI APIs cannot do modifier-drag.
- No app source remains in mirrors or build output. No pointer/keyboard work touched official Droppy. Claims released after editing stopped; v1.0.0 tag pushed with the release commit.

### 2026-11-10 — Codex post-v1.0.0 follow-up
- `eb17da7`: agent sessions share the primary status item, with a visible pill disclosure and native menu-tracking guard. Live 300ms clicks exposed T3/Claude session actions and Open Agents navigated to working/idle rows. Native item still lies under the island; no private positioning settings were used.
- `d213d2e`: ClipboardCaptureReader moves pasteboard reads/bitmap conversion/hash/cache IO off-main; stale-data/clear/removal guards and timestamp sorting preserve history semantics. Exact-parent deletion prevents sibling-path removal. New named-pasteboard/cache regressions; current total 138/138 debug and release, no warnings reported in final checks.
- Final panel timing fix: explicit App Nap hold + active pointer cadence on programmatic opens, pointer recheck on unmount. Real-panel review prints open/reopen nap-held=true. Fixed review fixture's saved-size writes by using volatile overrides and a temporary preference domain; saved size unchanged. Bundle installed at /Applications/Droppy Local.app, signature valid and official preference fingerprint unchanged.
- Remaining: OS cold-start/first-use delays, native menu placement, physical drag/Caps/global hotkey coverage, absent official app and unavailable Energy Impact are not claimed resolved. Caps_Lock requests accepted but no HUD observed. No new idle numbers or release tag; v1.0.0 unchanged. Claims released after editing stopped.


### 2026-11-10 — Codex startup/delivery follow-up
- Menu initialization precedes panel creation; public AppKit probe ruled out an Edit-menu rename/removal workaround. Opt-in ValidationRecorder logs actual shortcut dispatch, Caps changes and drop providers off-main, with no contents; ordering/permissions regression added. README, AGENTS and release-validation document usage and limits.
- Debug/release 139/139 each, 0 failures; release bundle/install succeeded, signature valid; official preference fingerprint unchanged. Installed warm startup menu 20ms, ready 283ms. Normal local app relaunched without diagnostic logging after checks.
- Global key/Caps requests produced no callback events; Finder drag failed in runtime, no accepted drop. No new crash report; >100ms busy turns persist. Physical-input verification, native status placement, absent official-app coexistence and Energy Impact remain open. No new idle benchmark or retagging. Claims released after all edits stopped.


### 2026-11-10 19:07 — Codex media lifecycle and measurements
- NowPlayingService stops its timer without a player, watches launch/quit, permits timer coalescing and cleans up observers. MediaLifecycleTests simulates launch/quit/restart and quit during a pending read without playback commands. README/AGENTS and release-validation updated.
- Debug/release 141/141 each, 0 failures; release bundle/install succeeded, signature valid, official preference hash unchanged. Installed app left running; no pointer/keyboard synthesis. No >100ms turn in any new sampling window; startup 310ms remains.
- Preserved three 180s CSVs plus weighted JSON: before/after/warm CPU 0.02516/0.02234/0.03072%, interrupt wakes 7.71/10.57/13.56 per second, physical footprint 30.591/34.659/33.452 MiB. No overall idle win established; Spotify remained open and host input was not suppressed. No-player path tested but not benchmarked; other recorded UI/official-app/Energy Impact limits remain. No retagging. Claims released after all edits stopped.

### 2026-11-11 10:43 — Codex gap-analysis batch
- Reviewed/preserved in-flight sync/stats/timer/lyrics fixes; pushed b677c41/d9aa8d5/e86fb5d with regression coverage, named-board isolation 93bd1b3 and docs 8398cc7. Gap audit 4e74f17 compares six products and ranks 20 gaps. First seven focused improvements: 12c0e69 tray/import safety and duplicate drops, 6d0eda8 accurate About, 47970f4 shared media accessibility/motion, b4adf0c isolated benchmark; docs/CHANGELOG.md added.
- Final swift build passed; debug and release 156 tests each, 1 optional benchmark skipped, 0 failures. Benchmark exercised separately twice (1/1 each). scripts/bundle.sh and strict signature verification passed; release at /Users/ops/droppy/build/Droppy Local.app, not installed/launched. Local generated directories replace external cache symlinks without deleting their targets. No real clipboard/iCloud/personal-file fixtures or synthetic input.
- Service-only before/after CPU 0.00388/0.00365%, footprint 6.442/6.451 MiB; raw CSV/JSON in docs/measurements. Whole-app idle/startup/energy/FPS, physical integration and complete line-by-line source review remain open. Next ranked work starts at full-app isolated fixture, Quick Look, denied-media recovery and grouped clipboard. Owner decisions: distribution/update credentials, data migrations/deletion semantics, large UI changes and new permissions/private APIs. See docs/GAP_ANALYSIS.md. Released claim after editing stopped.

### 2026-11-11 12:59 — Claude (NotchAgent Pass 2)
- Committed Codex's stopped clipboard file-group work (`687e3f2`) after debug/release 168/168 (1 skipped). Then: `5d47659` Agents first tab + default page (`NotchHUDView.openingTab`, `ShelfPanel.leadingNavItems`); `690513f` `Services/Agents/` socket server, hub, always-allow rules, redactor + `bin/agent-hook` + `docs/agent-hook.md`; `3c29d99` Aria-style Agents page (`IslandAgentsView`, `AgentBoard`), approval card, steer, replay, pill orbs/approval badge.
- Verified: `swift test` 181 tests, 0 failures, 1 skipped, debug and release (the `5d47659` release run printed no counts; the later release runs cover it). `AgentHubTests` runs the real hook against a temporary socket (allow, deny+steer, hand back, queued steer via PostToolUse/Stop, no server → no output). Snapshots reviewed: notch-agents-approval, notch-agents-replay, notch-compact-approval, notch-compact-agents. `scripts/relaunch.sh` replaced the running /Applications copy with build/; live socket is 0600 and rejected a bad line. No approval was sent to the live notch.
- Open: laps + away summary next; hook not installed in the real Claude/Codex configs; no live keyboard check of ↩/⇧↩/esc (owner asked agents not to drive input). `scripts/relaunch.sh`'s pkill pattern also matches /Applications/Droppy Local.app, despite its comment.

### 2026-11-11 13:12 — Claude (NotchAgent laps + away)
- `9f82e80`: `Services/Agents/LapRecorder.swift` (SQLite3, `~/.notchagent/data.db`, 0700/0600), `LapExport.swift` (Stats only / Summary / Replay, Markdown/JSON, project names only, redacted again), hub agent/hands-on minutes, commit hashes from the hook, Laps view + Agents|Laps switch, away banner + `AppDelegate.startAwayWatch`.
- Verified: `swift test` 186 tests, 0 failures, 1 skipped, debug and release; `LapTests` covers db round trip, permissions, redaction, export levels, away summary. Snapshots reviewed: notch-agents-laps, notch-agents-away (fixed a squeezed command box). Relaunched build/; socket 0600. `~/.notchagent/` is created on the first hooked session, so it doesn't exist yet.
- Open: Laps covers hooked sessions only (unhooked Claude/Codex aren't recorded); export copies to the clipboard (no file save); away watch ignores unhooked agents.

### 2026-11-11 13:20 — Claude (Aria loop 1; stopping, claim released)
- `f86f3d7`: compared with joinariapp.com and added All N approvals (`AgentHub.approveAll`), `HubConfirmation` lines, overlap card with Hold (`AgentHub.hold` steers the agent that edited last), leverage in Laps/exports, `AwaySummary.sentences`. Left out on purpose: team, rooms, community, hand-offs, Ask Aria and "Stop everything" (single-user, local, doesn't start agents).
- Verified: `swift test` 187 tests, 0 failures, 1 skipped, debug and release; snapshots notch-agents-away / notch-agents-laps reviewed after fixing truncated buttons and a clipped banner; relaunched build/ (pid running, socket 0600).
- Next agent: start from the checklist above. The spec is `docs/prompts/notchagent-aria-declutter.md` (untracked; written by the owner). Pass 1 removes Tray/Widgets; `TrayDragSource` is now shared with Clips file groups, so keep it.

### 2026-11-11 13:38 — Claude (hook install + Pass 1; stopping, claim released)
- Installed `bin/agent-hook` at the owner's request: ~/.claude/settings.json (PermissionRequest 600s, PostToolUse, PostToolUseFailure, UserPromptSubmit, SessionStart, Stop, SessionEnd) and ~/.codex/hooks.json (PermissionRequest, PostToolUse, UserPromptSubmit, SessionStart, Stop), appended next to the Orca hooks. Diff against the `.bak-notchagent-20261111-132215` backups: 0 lines removed. Codex trust hashes in config.toml were not written; Codex will ask. My check accidentally also ran Orca's hook commands once with a dummy Notification event (no ORCA env, so they only printed {}). No hooked event yet, so ~/.notchagent/ doesn't exist.
- `41abc70` removed Focus/Pomodoro, Stats page, local droplets; `b0a319b` removed Tray and Widgets, drops → Clips (`ClipboardService.acceptDrop`), quick tile Add to Clips (raw value `tray` kept), one page height (`ShelfMetrics.pageHeight`), Home shows Playing Next under the day. AGENTS.md has a "Pass 1 declutter" bullet that supersedes older Tray/Focus/Stats/Droplets lines; README updated.
- Verified: `swift test` 171 tests, 0 failures, 1 skipped, debug and release (16 tests removed with their features, 2 rewritten). Snapshots: notch-shelf-home, notch-shelf-queue, notch-today share one shape height. Relaunched build/; socket 0600.
- Open: Home has empty space below the day strip when the queue is closed; old `settings.shortcut.shelfTray` / `shelfWidgets` / `settings.shelf.*` values stay in preferences unused; the DropletArtwork pomodoro/system-stats PNGs were left in place.

### 2026-11-11 13:59 — Claude (Pass 5, observe-only CLIs, Aria loop 2; stopping, claim released)
- `6bb06c8` Pass 5: `Views/IslandHomeworkView.swift` + `Models/HomeworkBoard.swift` (buckets Overdue/Today/Tomorrow/This week/Later, subject bars, row tick-off, Done fold, TEST tag, quick add "Essay plan fri #Geography" → `DroppyStore.localTasks`, key `localTasks.v1`); Schedule Now/Next strip (`CalendarService.nowAndNext`, `islandTimeLeft`); pill amber due-this-week badge. `3ce3a3c` `ProcessAgentScanner` adds `.gemini/.cursor/.copilot` tools. `4016639` `.stuck` state + overlap Message/Claim/Hold.
- Verified: `swift test` 183 tests, 0 failures, 1 skipped, debug and release. Snapshots reviewed (homework, today, compact, agents-approval). Live scan found a node stand-in at a `@google/gemini-cli/` path as Gemini CLI in its folder. Relaunched build/.
- Open: Canvas titles like "Paper 1 Assessment" aren't tagged TEST (by design: "assessment" means practice); FSEvents overlap for unhooked agents; laps editing.

### 2026-11-11 14:04 — Claude (Agents page polish; stopped, no claim held)
- Owner screenshot showed two rows titled "continue" and an empty page. Now: T3 thread titles / Claude's last real request as titles, "via Claude", "stopped", "9m ago", clearer subtitle, and a Today panel (laps totals or how laps start, Approve & steer vs Watch). Files: Services/AgentMonitor.swift, Services/Agents/AgentBoard.swift, Views/IslandAgentsView.swift, tests in AgentBoardTests/SettingsTests.
- Verified: 184 tests, 0 failures, 1 skipped, debug and release; notch-agents.png reviewed with live T3 data.

### 2026-11-11 19:43 — Claude (install, hooks, Part B; stopping, claim released)
- PR https://github.com/febose-ui/droppy-local/pull/4 (main ← codex/clipboard-file-groups), not merged. docs/prompts committed (it's the NotchAgent spec AGENTS.md cites).
- Installed /Applications/Droppy Local.app (release, ad-hoc signed, valid); Open at Login → /Applications (sfltool). notes.db (1), data.db, homework ticks, finish survived.
- Hooks: ~/.claude/settings.json and ~/.codex/hooks.json now point at ~/.notchagent/bin/agent-hook (backups *.bak-droppy-20261111-183850); Codex trust recorded via its app server (all 5 entries trusted). Proof: interactive Claude Code session in a scratch repo → hook blocked on Droppy, lap recorded with "Asked to run touch claude-approved.txt"; no click (owner's choice). Codex: prompt recorded through the trusted hook, approval step blocked by Codex's usage limit. Scratch folder and its trust entries (config.toml, ~/.claude.json, backed up) removed.
- Part B commits: 930436d connect/repair, a6d6c9e launch/resume/open terminal, e7ab0f1 display choice, ceca565 worktrees+checkpoints, fd11190 hand-off, 3d3e22d Ask + hold-to-talk (plus a409f61 lap recording on, 150d9c7 login item flag).
- Open: live click on Allow, Codex approval after its limit, non-notch pill not seen live (single display), T3-started Claude sessions don't use ~/.claude hooks.

### 2026-11-11 19:51 — Claude (remove Ask; stopped, claim released)
- Owner: "get rid of ask". Removed the Ask tab, Services/Ask, IslandAskView, Ask settings, the Hold to talk shortcut and AskTests; HotKeyCenter/ShortcutCenter are identical to before hold-to-talk. Pager: Agents | Home | Schedule, Homework, Notes, Clips.
- Left on the Mac: any Anthropic key saved earlier stays in the login Keychain (service local.febose.droppy.anthropic) and the ask.* preferences stay unused.
