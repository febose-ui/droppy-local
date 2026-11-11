# NotchAgent hook: approve and steer Claude Code and Codex from the notch

`bin/agent-hook` connects Claude Code and Codex to Droppy. With it installed:

- an approval prompt shows up as a card in the notch: **Allow** (Return),
  **Always** (Shift+Return), **Deny** (Esc), **All N** (Command+Return) when
  several wait, or a typed instruction that
  denies the call and tells the agent what to do instead;
- the steer field on a running agent sends it an instruction, delivered after
  its next tool call (or when it is about to stop);
- every prompt, tool call, approval, instruction and commit lands in that
  session's numbered replay, and two agents editing one file raise an overlap
  warning, whose **Hold** asks the agent that edited last to leave the file alone.

Everything stays on this Mac. The hook talks to Droppy over a Unix socket at
`/tmp/notchagent.sock` that only your user can open (mode 0600, and Droppy
checks the peer's uid). Nothing is sent anywhere else.

## Install with one click (recommended)

Settings › Live Activities › Agent hooks shows Claude Code and Codex with
their status (installed, current, Droppy listening, and for Codex whether it
trusts the hook). **Connect** or **Repair**:

1. copies the hook that ships inside the app (`Contents/Resources/agent-hook`)
   to `~/.notchagent/bin/agent-hook`, so moving the repo never breaks it;
2. backs the agent's config up as `<file>.bak-droppy-<yyyyMMdd-HHmmss>`;
3. replaces Droppy's entries (old ones pointing into a repo folder included)
   and leaves every other hook exactly where it was;
4. for Codex, records trust for those entries through Codex's own app server
   (`codex app-server`: `hooks/list` for the current hashes, then
   `config/batchWrite` under `hooks.state`), which is what Codex's hooks
   screen does, so there's nothing to approve by hand.

**Disconnect** puts the backup from before the first Connect back when nothing
else in the file changed since, and otherwise removes only Droppy's entries.
The Agents page shows a one-line Connect / Repair prompt when an agent's CLI
is installed but its hook isn't. `DroppyApp --hook-status` prints the same
status read-only.

New sessions pick the hook up; sessions already running need a restart.

**T3 Code:** Claude Code sessions that T3 Code starts use their own config
folder (`CLAUDE_CONFIG_DIR=~/.claude-t3/<profile>`), so the hook in
`~/.claude/settings.json` doesn't apply to them; T3 has its own approvals.

The manual steps below do the same thing by hand.

## Requirements

- Droppy Local running (it opens the socket at launch).
- `/usr/bin/python3` (the hook uses only the standard library).

## If Droppy isn't running

The hook never allows anything by itself. If the socket isn't there, can't be
reached, or nobody answers within `NOTCHAGENT_TIMEOUT` seconds (default 300),
it prints nothing and exits 0, so the agent shows its normal permission prompt
in the terminal. The card also has **Terminal**, which hands the question back
to the terminal straight away.

## Claude Code

Add these to `~/.claude/settings.json` under `"hooks"`. **Merge them with any
hooks you already have.** Each event takes a list, so add an entry next to the
existing ones rather than replacing them. Use the absolute path to your
checkout:

```json
{
  "hooks": {
    "PermissionRequest": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent claude", "timeout": 600 }] }
    ],
    "PostToolUse": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent claude", "timeout": 5 }] }
    ],
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent claude", "timeout": 5 }] }
    ],
    "SessionStart": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent claude", "timeout": 5 }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent claude", "timeout": 5 }] }
    ],
    "SessionEnd": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent claude", "timeout": 5 }] }
    ]
  }
}
```

`PermissionRequest` fires only when Claude Code would ask you anyway, so
reads and already-allowed commands carry on untouched. The approval hook's
`timeout` (600) must stay above `NOTCHAGENT_TIMEOUT` (300), or Claude Code
stops the hook first and falls back to its prompt.

**Stricter: every shell command.** To have every Bash call wait on the notch,
including ones your Claude Code rules would allow, add a `PreToolUse` entry
with `"matcher": "Bash"` and the same command and `"timeout": 600`. The hook
only blocks `PreToolUse` for shell tools.

Restart open Claude Code sessions (or run `/hooks` to review) after editing.

## Codex

Codex reads the same hook schema from `~/.codex/hooks.json`. Add entries with
`--agent codex`, again next to any hooks already there:

```json
{
  "hooks": {
    "PermissionRequest": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent codex", "timeout": 600 }] }
    ],
    "PostToolUse": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent codex", "timeout": 5 }] }
    ],
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent codex", "timeout": 5 }] }
    ],
    "SessionStart": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent codex", "timeout": 5 }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/droppy/bin/agent-hook\" --agent codex", "timeout": 5 }] }
    ]
  }
}
```

Codex records which hooks it trusts in `~/.codex/config.toml` under
`[hooks.state]`. If it lists the new hook as untrusted, approve it there.
Codex sends shell commands as an argument list (`["bash", "-lc", "…"]`), and
the hook unwraps that into the command line you see on the card.

## Check it

```bash
# Droppy running: prints nothing until you answer the card in the notch.
echo '{"hook_event_name":"PermissionRequest","session_id":"demo","cwd":"'"$PWD"'","tool_name":"Bash","tool_input":{"command":"echo hello"}}' \
  | bin/agent-hook --agent claude
```

Allow prints `{"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": {"behavior": "allow"}}}`.
With Droppy quit, the same command prints nothing and exits 0.

## Always allow

**Always allow** saves a rule for that repository and command shape, kept in
Droppy's preferences under `agents.alwaysAllow.v1`:

- shell commands match by their leading words: `git status --short` saves
  `git status`; `psql production -f migrate.sql` saves `psql production`;
- a rule never matches a command that chains, pipes, redirects, substitutes or
  quotes (`;`, `&&`, `|`, `>`, `$(…)`, backticks, quotes), so `git status; rm -rf ~` still asks;
- commands that are too broad to approve wholesale (`rm`, `sudo`, `curl`,
  `sh`, `python`, `mv`, `ssh` and others in `AlwaysAllowRule.neverAlways`)
  are never offered it;
- for other tools (Edit, Write…) the rule covers that tool in that repository.

## Steering

Type in the steer field and press Return.

- If that agent has a card waiting, the call is denied and your text is the
  reason, so the agent reads it and changes course ("Instruction sent").
- Otherwise it is queued ("Queued") and goes out with the agent's next
  `PostToolUse` as added context, or with its `Stop` (the agent keeps going
  instead of stopping). An event that can't carry it, such as `SessionEnd` or a
  repeated `Stop`, leaves it queued.

Only Claude Code and Codex sessions that have spoken through the hook can be
steered. T3 Code, Grok Bot and other tools stay observe-only.

Gemini CLI, Cursor Agent (`cursor-agent`) and GitHub Copilot CLI need no
install: Droppy finds their processes (this user's only, through `sysctl` and
`libproc`), takes the project from the process's working folder, and shows them
as Running while they use CPU or run a child process (a shell, `git`, a test
runner), otherwise Observing. Nothing is read from their files and nothing is
sent to them. Each one can be hidden in Settings › Live Activities.

## Laps and "While you were gone"

Each hooked session is a lap, stored at `~/.notchagent/data.db` (SQLite, owner
only): agent minutes, hands-on minutes (time waiting on your approval),
step-ins, commits (the hook reads the hash from `git commit` output) and
files modified, with the numbered steps. Secrets are masked before anything is
written. Agents → Laps shows today's laps and copies them as Stats only,
Summary or Replay, in Markdown or JSON, with project names instead of paths.
Delete the file to start over.

After ten minutes without keyboard or mouse input, Droppy notes what the
hooked agents do; when you come back it shows what ran, what shipped and what
is waiting for you.

## Protocol

One JSON object per line, snake_case keys, one request and one reply per
connection (`Services/Agents/AgentProtocol.swift`):

| `type` | Direction | Fields |
| --- | --- | --- |
| `register` | hook → Droppy | `agent_id`, `agent_type`, `repo_path`, `pid`, `transcript_path` |
| `telemetry` | hook → Droppy | `agent_id`, `agent_type`, `repo_path`, `state`, `event`, `tool`, `command`, `prompt`, `files`, `exit_code`, `failed`, `commit_hash`, `accepts_steer` |
| `approval_request` | hook → Droppy | `request_id`, `agent_id`, `agent_type`, `repo_path`, `tool`, `command`, `state: "waiting_approval"` |
| `approval_decision` | Droppy → hook | `request_id`, `decision` (`allow`, `always_allow`, `deny`, `ask`), `message` |
| `ack` | Droppy → hook | `steer`: `{id, agent_id, text}` or absent |

`agent_type` is one of `claude`, `codex`, `gemini`, `cursor`, `copilot`, `other`.
Environment: `NOTCHAGENT_SOCKET` (socket path), `NOTCHAGENT_TIMEOUT` (seconds
to wait for a decision), `NOTCHAGENT_AGENT` (default for `--agent`).
