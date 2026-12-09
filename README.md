# Droppy Local 1.0.0

A personal Swift/SwiftUI macOS notch app with a simple agents list: see what
Claude Code, Codex and other agents are doing, and allow or deny their
commands from the notch, plus Now Playing,
timetable/homework, notes, clipboard (Clips) and the Basket.
Schedule shows what's on now and next with the time left; Homework sorts work
by due date with overdue flagged, subject colours, tick-off in the row and a
quick-add field ("Essay plan fri #Geography"); the pill counts what's due this week.
Its bundle ID is `local.febose.droppy`. Normal launch does not read or import the
official Droppy preference domain. It is independent of the official service.

Requires macOS 14+ and the Swift 6 / Xcode 26 toolchain used for this build.

Agents: connect Claude Code and Codex to the notch from Settings › Live
Activities › Agent hooks (backs up their config, one click to repair or
disconnect); start, resume, hand off and jump to agents from the Agents page,
optionally in their own git worktree, with a checkpoint before every approved
command and Undo to checkpoint.

## Build, install and test

```bash
scripts/bundle.sh                 # build/Droppy Local.app, release by default
scripts/install.sh                # build, install in /Applications, and launch
scripts/relaunch.sh               # rebuild and launch the development bundle
swift test
swift test -c release
```

Pass `debug` to a build/install/relaunch script for debug builds. The installer
checks both bundle identities before updating the local app. Tests use isolated
preference domains, temporary files and named pasteboards, and send no playback
commands. Run the bundle rather than the bare executable.

`scripts/review-tray-move.sh` checks File Tray move recovery in the real app
without touching yours: it runs a temporary copy of `build/Droppy Local.app`
under a review bundle identifier, in a disposable root, twice, and prints PASS
or the first failing check.

Default shortcuts: **⌃⌥⌘D** island, **⌃⌥⌘P** player, **⌃⌥⌘Space** clipboard.
Settings → Shortcuts can change them; existing saved bindings are preserved.
Login items use this app’s own `SMAppService.mainApp` identity.

## Agents

Claude Code, Codex, T3 Code and Grok Bot are read in the background. Select
sources in Settings → Live Activities → Agent monitor. Disabled sources are not
read; disabling all four stops the loop. A T3 run and its recorded provider
rollout count once. The pill shows count and current request. The menu bar uses
a compact count by default, with task text in the menu/tooltip; a toggle adds
task text to its title if there is enough space. macOS controls item placement.

Click the pill count or a session menu entry to activate its owning app. The
count’s disclosure also opens agent actions directly in the visible pill.
The normal Droppy status item hosts the session menu when its icon is enabled;
that menu retains Settings, Quit and Open Droppy menu. Claude
Code can activate its owning terminal through process ancestry. Installed T3,
Grok Bot Local and Codex apps are opened when available. A missing app falls
back to Agents. A standalone Codex CLI rollout has no owning PID in its log;
without a Codex app it uses that fallback. Thread deep links are not guessed.

Readers tolerate missing folders/apps and changed private formats. T3 uses
read-only SQLite with WAL visibility. Grok uses Homebrew `psql` and the OS user’s
existing local trust connection to `grokbot` on localhost:5432; no app token is
read or stored. Readers are bounded and back off when idle. These integrations
can need updates when the source applications change their private formats.

### Approve from the notch

Agents is the first page in the notch: one row per session with what it's
doing and for how long. With `bin/agent-hook` installed in Claude Code and
Codex (`docs/agent-hook.md`), their permission prompts appear as a card there
with Allow, Always allow and Deny. The hook talks to Droppy over an owner-only Unix socket at
`/tmp/notchagent.sock`. If Droppy isn't running the agent asks in the
terminal as usual; the hook never allows anything by itself.

## Local account

Settings → Local Account creates, renames and deletes a name/UUID stored on this
Mac. Deletion preserves notes, files, history and iCloud data. Clipboard sync
uses the Apple Account configured in macOS (text only); it is independent of the
local profile and off by default. (Local JSON droplets were removed with the
Droplets page.)

## Performance and review

See [release validation](docs/release-validation.md) and the raw CSVs in
`docs/measurements/` for measured CPU, wakeups and footprint, methodology,
per-item test results, unresolved first-use stalls and automation limits.
Energy Impact was unavailable without root/stable Activity Monitor access;
no estimated score is substituted.

Relay 3 split the clipboard, recipe-history, usage-reporting, session-lap and notch-panel implementations by responsibility. Clipboard search reuses folded documents keyed by clip identity and editable tag; image previews are bounded thumbnails, and a single insertion no longer rebuilds every row.

Media polling stops entirely when neither Music nor Spotify is running.
Workspace launch/quit notifications resume polling or clear the old track;
active media timers allow coalescing. A stopped or paused running player keeps
its recovery poll.

Clipboard capture reads promised data, converts images and writes its cache on
a serialized worker. Pending captures respect clear/removal and retain capture
time when ordering history. Cache deletion is confined to its exact directory.

Opt-in interaction tracing is available by quitting this local app, then launching:

```bash
open --env DROPPY_VALIDATION_LOG=/tmp/droppy-validation.json "/Applications/Droppy Local.app"
```

The base file records bundle identity and hotkey registration; `.agents.json`
records the status item; `.events.jsonl` records startup timings, delivered
shortcut callbacks, Caps Lock transitions and accepted/loaded drop providers.
Events are serialized off-main into a new mode-0600 file. They omit clipboard
contents, file names and agent prompts. Normal launches perform no event-log IO.
Registration success alone does not prove delivery of a physical keypress.

Main-run-loop turns over 100 ms emit signposts and append to
`~/Library/Logs/DroppyLocal/hangs.log`. This observer adds no timer. For an
unrecovered hang, `DROPPY_WATCHDOG_PINGS=1` enables the optional 1 Hz watchdog.

For opt-in delivery diagnostics, launch the installed app with
`open --env DROPPY_VALIDATION_LOG=/tmp/droppy-validation.json "/Applications/Droppy Local.app"`
after quitting the local instance. The base JSON records identity and hotkey
registration; `.agents.json` records status-item layout; `.events.jsonl` records
startup timing, delivered shortcut actions, Caps Lock changes and accepted shelf
drop providers. Events contain no clipboard text, file names or agent prompts.
They are written on a utility queue; ordinary launches do no event-log file IO.
Registration success alone does not verify physical key delivery.


```bash
DROPPY_SNAPSHOT_DIR=/tmp/droppy-snapshots swift run DroppyApp
DROPPY_SETTINGS_REVIEW=account .build/release/DroppyApp
DROPPY_ISLAND_REVIEW=1 .build/release/DroppyApp
.build/release/DroppyApp --agent-report   # read-only live session report
clang -O2 scripts/idle-sample.c -o /tmp/droppy-idle-sample
/tmp/droppy-idle-sample PID 180           # per-process CSV, no root
```

Recent correctness fixes and their regression coverage are documented in
[bug-fix review](docs/bugfix-review.md): sync cancellation/write ordering,
serialized background stats, monotonic network rates and malformed lyric
timestamps (the timer fixes went with the Focus page in NotchAgent Pass 1).

## Folder layout

- `Sources/DroppyApp/`, `Tests/`, `Package.swift`, `scripts/` — native app
- `bin/agent-hook`, `docs/` — the Claude Code / Codex hook, and validation evidence
- `~/droppy-website/` — website, reference capture and Node dependencies, moved intact outside this repo
- `.build/`, `build/` — ignored generated directories inside this checkout

Excluding generated build directories, the checkout is mostly retained Git history;
native Sources/ is about 1.6 MiB. History was not rewritten. Fresh clones use ordinary generated
build directories unless moved to an external cache. `AGENTS.md` is the detailed
working guide.

User-facing changes: [release notes](docs/CHANGELOG.md). Feature status and next steps: [gap analysis](docs/GAP_ANALYSIS.md).
