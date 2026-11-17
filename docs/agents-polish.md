# Agents area polish (2026-11-13)

Polish only: no new systems, settings or dependencies. Screenshots are the
app's own snapshot renders (`DROPPY_SNAPSHOT_DIR=<dir> swift run DroppyApp`)
from fixed fixtures, so no real sessions appear.

## Before and after

| | Before | After |
| --- | --- | --- |
| Agents list | ![](agents-polish/before/notch-agents.png) | ![](agents-polish/after/notch-agents.png) |
| Needs you (approvals) | ![](agents-polish/before/notch-agents-approval.png) | ![](agents-polish/after/notch-agents-approval.png) |
| Session sheet | ![](agents-polish/before/notch-agents-session.png) | ![](agents-polish/after/notch-agents-session.png) |
| New agent sheet | ![](agents-polish/before/notch-agents-new.png) | ![](agents-polish/after/notch-agents-new.png) |
| Hand to… sheet | ![](agents-polish/before/notch-agents-handoff.png) | ![](agents-polish/after/notch-agents-handoff.png) |
| Pill, approval | ![](agents-polish/before/notch-compact-approval.png) | ![](agents-polish/after/notch-compact-approval.png) |
| Pill, working | ![](agents-polish/before/notch-compact-agents.png) | ![](agents-polish/after/notch-compact-agents.png) |

New in this pass (no "before"):

| Empty state | Undo question in the sheet | Pill, agent done |
| --- | --- | --- |
| ![](agents-polish/after/notch-agents-empty.png) | ![](agents-polish/after/notch-agents-session-undo.png) | ![](agents-polish/after/notch-compact-done.png) |

Light mode (the Mac in Aqua; the island stays black and its controls draw for dark):

| Agents list | New agent sheet |
| --- | --- |
| ![](agents-polish/after/notch-agents-light.png) | ![](agents-polish/after/notch-agents-new-light.png) |

The before "Pill, approval" shot shows no approval: the Connect fixture
cleared the hub before that render. The renderer now re-seeds it.

## What changed

- **Rows** (`Views/IslandAgentsView.swift`): three fixed lines. The app icon
  (with T3 as a badge), the project and the time ("<1m", "4m", "1h 5m", "4m
  ago"). Then a status dot and a short status ("Thinking", "Editing 3 files",
  "Waiting for you", "Stuck · quiet for 12m", "Failed", "Done"). Then the last step the hook
  saw, faded and truncated, or the task when it isn't hooked. Hover no longer
  swaps the time for buttons, so rows don't shift.
- **Dot colours** (`AgentDisplayState.tint`, `OrbMood`): working is a soft
  sky that pulses, amber means it needs you, green means done, red means an
  error. Green used to mean working, which left nothing for done.
- **Needs you first**: a section of its own. Each waiting row is lit amber
  and holds the command plus **Deny / Approve**. Return approves and Esc
  denies once the row is clicked. Shift-Return, or the right-click menu,
  always allows. The separate approval card stays only for an approval whose
  agent has no row yet.
- **Motion**: headings and rows share one `ForEach`, so a row moving from
  Working to Earlier slides there. Rows spring in and fade out, and status
  text and dot colour cross-fade.
- **Empty state**: "No agents running" and one **Start an agent** button.
- **Session sheet** (`Views/AgentSessionSheet.swift`): opens on tap for every
  row, hooked or not. It has a header (icon, project, status, time) and the
  task. Then the six newest steps with an icon per kind, the checkpoints
  (the Undo question scrolls into view), hand-offs, and **Open terminal /
  Jump to / Stop**. Stop asks once ("Stop it?") and uses
  `AgentHub.stop(agent:pid:)`, which works like Stop everything for one
  agent: it denies the agent's approval, else tells a hooked agent to stop,
  else sends Ctrl-C (SIGINT) to a terminal agent. It never signals a host
  app's process (a T3 thread's) or Droppy itself.
- **Notch pill** (`Views/IslandCompactPill.swift`, `AgentMonitor.apply`): a
  new approval shows the icon, "Codex needs you" and the project for 3 s, then
  collapses to the icon and an amber dot until it's answered. A finish shows
  "Claude done" with the app icon for 3 s, and so does a T3 thread starting to
  wait ("Claude needs you").
- **Consistency**: `DroppyUI.Space` (4 / 6 / 10 / 14) is new. The Agents
  views, sheets and launch sheet use DroppyUI fonts, colours, `rTile`/`rSmall`
  radii and one shared sheet chrome (`agentSheetChrome()`). The page sets
  `colorScheme` to dark, because the island is black in either appearance.
- **Speed**: elapsed times come from the page's existing one-second
  `TimelineView`, the only timer. Rows show minutes, so the text changes at
  most once a minute. The pill's 3 s collapse is a `.task` sleep, not a timer.
  The scanner (`AgentActivityReader`) is an actor and stays off the main
  thread.

## Checks

- `swift build`; `swift test` and `swift test -c release`: 262 tests, 1
  skipped, 0 failures each (7 new in `AgentsPolishTests`).
- Release build installed with `scripts/install.sh release` and relaunched
  from `/Applications`.

## Not done

- The pill's collapse after 3 s isn't in a snapshot (renders capture the first
  moment). The code is a `.task(id:)` keyed on the approval.
- "Last thing it said" is the hook's last step ("Ran npm test"), not the
  model's reply text: Droppy doesn't read reply text today, and adding that
  would be a new reader.
- No live clicking: approvals, Stop and Jump to were checked by tests and
  renders, not by driving a real agent.
