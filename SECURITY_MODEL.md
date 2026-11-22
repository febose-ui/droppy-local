# Security model — droppy-local

This is the threat model the security scans use to prioritize findings. Edit it when the product or your assumptions change.

## Overview
Native macOS notch app (Swift/SwiftUI) that monitors coding agents and approves their commands.

## Components
- **DL-AgentIPC:** Unix socket `/tmp/notchagent.sock`, protocol and hub — `Services/Agents/AgentIPCServer.swift`, `AgentProtocol.swift`, `AgentHub.swift`.
- **DL-Hook:** `bin/agent-hook` (Python) and its installer `Services/Agents/AgentHookInstaller.swift`.
- **DL-Approvals:** always-allow rules and approval UI — `Services/Agents/AlwaysAllowRules.swift`, `Views/IslandAgentsView.swift`.
- **DL-AgentData:** readers of agent session files, replay/lap storage, export and redaction — `AgentMonitor.swift`, `AgentStoreReaders.swift`, `GrokAgentReader.swift`, `LapRecorder.swift`, `LapExport.swift`, `SecretRedactor.swift`, `AgentGit.swift`, `AgentTerminalLauncher.swift`.
- **DL-App:** the rest of the app — clipboard (incl. iCloud sync), file actions, lyrics/market/network fetches, settings — `Sources/DroppyApp/` outside `Services/Agents`.

## Trust boundaries and entry points
- Coding agent (Claude Code / Codex) → hook → socket → Droppy. Tool names, commands, prompts and file paths come from the agent and may be steered by a prompt-injected repository.
- Socket is mode 0600 under umask 0177 with a peer-uid check (`getpeereid`); the hook never allows a command on its own (`docs/agent-hook.md`).
- Droppy reads agents' private files (`~/.claude/sessions`, `~/.codex/sessions`, T3 sqlite, local Postgres).
- Network: lrclib.net lyrics, market data, iCloud Drive clipboard sync.

## Assets
- **User decision on agent commands** (an auto-approval is code execution as the user).
- Secrets in prompts, commands and transcripts; replay database `~/.notchagent/data.db`; exports.
- Clipboard history.

## Attackers
- **In scope (user):** prompt-injected agents and malicious repositories trying to get commands auto-approved (e.g. matching an always-allow rule with a chained or disguised command, spoofing the approval card) or to leak secrets (redaction gaps, exports, logs).
- **In scope (user):** other processes under the same user account (e.g. a process connecting to the socket or reading `~/.notchagent`).

## Existing controls
- Always-allow is per repo + leading words, never for chained/quoted commands or `neverAlways` commands.
- `SecretRedactor` on every stored/exported string; exports use project names, not paths.
- Data folder 0700, DB 0600.
