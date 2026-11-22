# Rust port — staging plan and parity contract

Asked: "port it to rust… makes no mistakes in terms of the same kind of feel and ui."
Truth up front: SwiftUI has no Rust equivalent. The UI layer has to be rebuilt
on AppKit (via `objc2`) — that is reimplementation, not translation, and it's
where look-and-feel drift can happen. So the port is staged, lowest-risk first:
the engine underneath first (fully testable against the Swift original), then
the AppKit shell, then view-by-view with parity checks per surface.

## Stage 1 — DONE this pass: `rust/` workspace, agent engine ported

`crates/droppy-core` ports the Agents monitor (`AgentMonitor.swift`,
`AgentStoreReaders.swift`, `DevinAgentReader.swift`, `SecretRedactor.swift`,
`LapPrivacy`) — the piece passes 13–17 built and optimised:

- **The deeper optimisation the ask was really about:** `sqlite3` subprocesses
  are gone entirely. `SQLiteJSON` spawned a process + parsed JSON per provider
  per poll; the port opens each database in-process (`rusqlite`, `READ_ONLY`,
  1 s busy timeout, `immutable=1` fallback — same contract). Measured on this
  host's real databases: the whole 4-provider poll (T3 4.7 GB db with the
  pass-15 limit-first query + Devin + OpenCode + Antigravity + lock/pid checks)
  runs in **~0.070 s** — the T3 subprocess *alone* measured **0.345 s** in
  pass 15, and the app stacked the others behind it.
- Parallel shape from pass 17 kept (`std::thread::scope`), merge order kept
  (stores then T3), `unique_sessions` dedup, hidden-folder filter, working →
  statusSince → id sort, all verbatim.
- Verbatim ports: all four provider queries (incl. T3's `t3LiveColumns` and its
  NULL-columns fallback), Devin's lock-pid liveness + `proc_pidinfo`
  recycled-pid guard (pass 14), live-row activity strings, T3 step/replay/
  waiting/provider mappings, `cleanPrompt`/`cleanReply`, all 11
  `SecretRedactor` patterns (`fancy-regex` for the paired-tag backreference
  `regex` can't express), `command_words`/`tool_words`/`short_title`.
- `crates/droppy` bin: `droppy agents --json` — ran against the real home;
  it returned exactly the sessions the app shows (`t3-*` this thread working,
  `devin-accurate-sprite` working; `first-aftermath` correctly deduped into
  its T3 row).

### Parity evidence (stage 1)

- 4 fixture tests mirror `AgentStoreReaderTests` (temp-home sqlite, real
  schemas): store+T3 merge, recycled-pid guard, idle-without-live-rows,
  T3-wraps-native dedup. `cargo test`: 4/4, zero warnings.
- Live output verified above against real `~/.t3` + `~/.local/share/devin`.

### Stage-1 gaps (documented, not hidden)

- Process scanner, Claude/Codex file-tail readers, Grok psql reader — not yet
  ported (they're the next engine chunk; the merge pipeline already takes
  their session shape).
- `standardizingPath` covers `~` + trailing slash, not symlink resolution.
- `hiddenFolders` is read by the bin via `defaults` once per run; the monitor
  in-app would read the plist directly.

## Stage 2 — DONE this pass: AppKit shell (`crates/droppy-app`)

`objc2`/`objc2-app-kit` shell, zero warnings: `NSApplication` (accessory
policy), menu-bar status item, and a borderless non-activating `NSPanel`
parked at the closed pill's geometry — top-centre, flush with the screen's
top edge, status-window level, all-spaces + stationary — the window contract
`NotchPanel` uses. Smoke: launched and held 3 s (killed by timeout, no crash).
Nothing user-facing yet — it's the skeleton stage-3 surfaces hang off.

## Stage 3 — per-surface port, each with a parity check

| Surface | Swift source | Parity check |
| --- | --- | --- |
| Notch panel open/close, pill morph | `NotchPanel`, `NotchHUDView` | `DROPPY_ISLAND_REVIEW` frame log — same size trace |
| Agents page | `IslandAgentsView` | `agents --json` output is the data contract; render vs screenshot grid |
| Clips / basket / drops | `ClipboardService`, `ShelfTrayStore` | drop probe `droppy-local://add/tray` end-to-end |
| Settings window | `SettingsWindow` | per-pane screenshot compare + every `settings.*` key round-trip |
| Schedule/Homework/Notes | services + `IslandTodayView` | fixture parity (same sqlite fixtures both sides) |
| i18n | `Localizable.xcstrings` | catalog loads unchanged; pt-PT completeness test |

Feel parity lives or dies on details the tests must pin: `pointerHolds`
inclusive edges, collapse dwell timing, spring parameters, haptic gates,
orb breathing cadence — each ported constant gets a unit check.

## Not in the port

- The installed app stays Swift until a surface passes its parity check;
  `rust/` is additive — nothing in `Sources/` is replaced or removed.
