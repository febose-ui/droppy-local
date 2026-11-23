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

## Loop progress — stage-3 cores ported (batch 1 + 2)

- `meetings.rs` — `MeetingLinks`: provider table, dot-boundary host suffix
  (`zoom.us.evil.example` misses), invite-text extraction with trailing
  punctuation trimmed. Detection-only; `join`/`open` stay UI-side.
- `lapboard.rs` — `Lap`/`LapCard`/`LapBoard`: join-gap grouping, trims,
  splits, hidden edits, `slice` with the pass-7 commit-hash attribution,
  drift/focus, `merge` hook-over-log precedence.
- `home_layout.rs` — `HomeWidgetLayout`: add/remove/move/favourite plus the
  pass-12 compaction (emptied pages drop, one empty page remains).
- `rules.rs` — `AlwaysAllowRule`: proposed/matches — no chains/pipes/quotes/
  env-heads ever offered; subcommand tools pin the second word.
- `overlap.rs` — `GitOverlapDetector.overlaps` + `gitDirty` (porcelain status,
  rename arrows, quoting) with injectable `dirty`/`resolve`, first-seen agent
  order preserved like NSOrderedSet.

Coverage: 30 tests green (`tests/engine.rs` 4, `tests/services.rs` 14,
`tests/tray.rs` 12), zero warnings (`cargo clippy --all-targets -D warnings`).

Batch 3 — `tray.rs` (`ShelfTrayStore`, 556-line Swift → pure core):
- `Item`/`Folder` with the old-tray decode defaults (missing `copyFailed`,
  `pinned`, `folderID` load as false/none — `old_items_decode_with_defaults`).
- Identity dedupe on `source ?? path` — a protected copy and its original
  stay one entry; failed-copy placeholders never dedupe a retry
  (`failed_placeholder_replaced_on_redrop`, `copies_keep_source_identity…`).
- Folder drops register a pinned `folder-<uuid>` group and list sorted
  settled files (hidden + `*.download`/`*.crdownload` excluded) — the same
  filter `TrackedFolders.isSettled` uses.
- Retention prune: missing files drop, pins and pinned-folder members
  survive; `Forever`/`1 hour`/`1 week`/`1 day` mapping kept verbatim.
- `massDragURLs` (distinct, on-disk, non-failed, store order),
  `deliveryClearsSlot` (copy|move only), `clearAfterDelivery` keeps private
  copies for the reader, `union`/`unionPaths`/`unionFolders` bounded at
  `syncLimit` (200) with pin merge, `gather`/`members`/`removeFolder`,
  `ownedCopyDirectory` (direct UUID child, no symlinks, must stat as dir).
- All FileManager/UserDefaults IO is injected via `TrayIo` — tests run
  entirely on an in-memory FS; the AppKit layer supplies the real seams.
- Deferred to the AppKit surface stage (documented, not hidden): async
  `copyFiles` off-main copying + `copyGeneration` cancellation, the
  startup orphan sweep task, `NSItemProvider`/`NSPasteboard` accept paths,
  `DroppyHaptics.drop()`, `ValidationRecorder`, `ObservableObject`
  publishing.

Batch 6 — the MCP transport + server layer (`mcp.rs` tail):
- `McpLoopbackListener` — real sockets: libc `socket`/`SO_REUSEADDR`/
  `bind`/`listen(16)`/`getsockname` on 127.0.0.1 ephemeral, blocking accept
  drained per connection, 8-client cap via CAS (over-cap = accepted then
  closed), one request per connection (read to newline/EOF/64KiB, EINTR
  retries), reply + '\n' via `write_all`. `stop()` pokes a throwaway
  connection so the blocking accept wakes; `start()` is idempotent.
- `McpStdioTransport` — newline framing over injected `Read`/`Write`
  (`start_fds` dups real fds so 0/1 are never closed), requests concurrent,
  all replies through one channel-fed writer = the `writeQueue` contract.
  The >64KiB mid-line reset keeps the Swift quirk: the tail still
  dispatches at the next newline (pinned by test).
- `McpApprovalGate` — `ask` denies the pending request before installing
  the new one; `finish` fires once. Panel stays an AppKit seam.
- `McpServer` — enabled seam, fresh 64-hex token + engine + bind per
  `run()`, status strings verbatim, `stdio_requested` /
  `should_stop_on_pane_appear` pure, stdio session bypasses the Settings
  switch like `run()` does (its own opt-in). `on_write_approval` moved to
  `Arc` so every rebuilt engine shares it.

Batch 7 — stall detection + file actions (`runloop.rs`, `fileactions.rs`):
- `RunLoopStallMeter` — `observed(_:)`: afterWaiting opens, beforeWaiting
  closes and reports only over-threshold turns.
- `WatchdogProbe` — `MainThreadWatchdog`'s 1 s ping state machine: one
  "still blocked" report per stall, full stall length on the pong.
- `HangStackRecorder` — deduped capped capture, one formatted entry per
  stall, cleared between stalls ("<no frames sampled>" pinned).
- `HangProbe` — `HangInstrumentation`'s tick decision (capture vs ping,
  finish vs reset); `walk_frame_chain` — PC + fp-chain with the 1 MiB
  hop limit and 24-cap via injected `read_word`/`symbolize`;
  `format_symbol`/`symbolize_address` — real `dladdr` with the
  `"image sym + off"` / `"image + off"` / `"0x…"` shapes.
- `fileactions` — `QuickAction` table (10 tiles, `tray` legacy raw,
  dedupe parse), `FileConverter` settings contract (PNG/0.85 defaults,
  smart-export folder gated on its switch), `unique_destination` never-
  overwrite numbering, movie→mp4/audio→m4a preset pins, the
  convert/OCR announcement tables, `DropLoadSlots` start-order collect.

Batch 8 — sync + small services (`clipsync.rs`, `mediascript.rs`,
`windowlist.rs`, `launch_at_login.rs`, `capture.rs` additions):
- `clipsync` — all four prefs keys verbatim (the deliberately-new
  `icloudSync` enabled key; the stale `settings.clipboard.sync` key
  never enables), `machineID` mint/validate (`uuid_parse`'s 32-hex
  unhyphenated form too), `shareable` all|code/text caps at 200,
  `identity` in unix-ms so `seen`/`merged` stay compatible with values
  a Swift build already wrote, `readOthers` seen-shrink semantics,
  `finishMerge` write-only-on-change, apply/write/merge gates, the
  iCloud-write failure string, wire keeps ref-date seconds like
  `JSONEncoder`.
- `mediascript` — `wrapped` envelope + `decode` (−1743/−1744 →
  denied, malformed envelope falls through to success), real
  `osascript` run with the 8 s kill.
- `windowlist` — layer-0 + named-window filter; `MenuTracker` set.
- `launch_at_login` — support gate + register/unregister transition.
- `capture.rs` — `ScreenshotMonitor` state machine: triggerHUD's
  generation bump, the hover/extract dismiss reschedule (didSet has no
  edge — every set-to-false reschedules), pasteboard/pin content pick,
  annotation notice + card fields, extraction generation guards,
  check-generation + last-shown dedupe, `screenshotFolder` pref chain,
  ImageDownsampler pixel budget.

Batch 9 — media + live + stats (`nowplaying.rs`, `liveact.rs`,
`stats.rs`, `notch.rs` additions):
- `nowplaying` — `NowPlayingCore` state machine verbatim: the 30/15/
  1.5/8 s poll ladder plus the no-source 5 s browser tick, `seconds`
  comma-decimal parse, `reportsPlaying`, `apply` (5/6-part rows,
  Spotify ms durations, volume kept out while a debounce is live),
  `clear_track` (source change cancels volume; failure kept while a
  source stays), `apply_browser`, `set_queue` with
  `unchanged_positions` artwork survival, `refresh_queue_decision`/
  `queue_reply_decision` (Music script, shuffle/empty notes,
  Spotify's Web-API detail), `set_volume`/`seek`/`command`/
  `play_track` gates + script text, `ordered_running` +
  `poll_pick` (first playing wins, first non-empty paused is
  fallback, all-empty applies the last app's clear).
- `BrowserMetadataParser` — the 5-host YouTube allowlist, `·`/`•`
  high-confidence split vs ` - `/`–`/`—` medium, browser-suffix and
  annotation-bracket stripping (`feat.` kept), the 120-char/generic
  `valid` gate, `parse_tab_output`, both AppleScript texts,
  `detail` copy, `BrowserRegistry` (5 targets, no Firefox),
  `BrowserAutomation` status codes + consent copy,
  `MediaSourceSupport` verbatim strings.
- `liveact` — `Activity`/`ActivityKind`/`ActivityAction`, the
  rank-2 priority + stable `queue_inserting` (cap 4, id dedupe),
  `LiveRail` (last-shown is `current`, pending-expiry dedupe,
  eject/stop-recording matching), `LiveActivityKeys` +
  `settings_enabled` (four new readers default-off), `is_shown`/
  `hidden_by_fullscreen`/`post_allowed`, `network_changed`
  (online > vpn > wifi), caps/drive/bluetooth/recording/wifi/
  brightness/volume/mic/output watcher decisions with verbatim
  symbols+tints+titles+durations, the wifi 10-minute denied
  throttle, `AudioDeviceWatch` remove-then-add (failed add leaves
  empty), `DownloadFilter`/`DownloadSizeFormatter`,
  `ScreenRecordingDetector` + `canStop`/`detail`,
  `BluetoothBatteryParser`, `WifiNameCopy`, `location_authorized`.
- `stats` — `BatterySnapshot` (Swift init defaults, status text,
  glyph ladder), `MemorySnapshot`, `format_rate`, real readers via
  libc (`getifaddrs` en* UP+RUNNING → Wi-Fi/Ethernet/Offline,
  `host_statistics` CPU with wrapping tick deltas,
  `host_statistics64` memory active+wired+compressed,
  `hw.memsize`, `machdep.cpu.brand_string` chip name,
  `CLOCK_MONOTONIC_RAW` for suspend-aware `ContinuousClock`),
  `DiskSampler` 30 s cache, `StatsCore.apply` (sequence guard,
  counter-reset-as-zero rates, 30-sample histories, disk/network
  name), `apply_battery` plugged-edge, `island_open_changed`
  cadence + refresh, charging-HUD pref gate. Battery read stays an
  IOKit seam.
- `notch.rs` — `cover_strip_frame` (max of safeTop / menu-bar gap /
  statusBar) + `cover_frames` (notched screens only, off ⇒ empty).

Batch 10 — lyrics + share + transform (`lyrics.rs`, `share.rs`,
`transform.rs`):
- `lyrics` — `LyricsService`/`LyricsCacheStore` pure halves: the
  `settings.droplet.lyrics` opt-in + `settings.media.lyrics.cache`
  default-on keys, `track_key` (artist\u{1F}track), `wants_lyrics`
  gate, `line_at` (last started, empty text ⇒ nil), `build_lines`
  (synced first, valid-LRC check, plain fallback flagged
  approximate), `parse_plain` (trim + drop blanks),
  `distribute` (even spread, positive-duration guard), `parse_lrc`
  (multi-tag lines, `[mm:ss.xx]`, malformed/negative/seconds≥60
  skipped, sorted), `fetch_url` (lrclib `/api/get`, duration only
  when positive, rounded), `decode_fetch` (either field non-empty
  keeps it). Cache: FNV-1a 64 → `%016llx` filenames (no song text
  on disk), `LyricsCacheEntry` camelCase serde, `evictable`
  oldest-first to limit 50, `cache_save` (0700 dir, atomic write,
  0600 file) + `cache_load` (malformed ⇒ nil).
- `share` — `ShareModel`/`LocalZipArchiver`/`OutputDeviceSupport`:
  `settings.share.outputFolder` non-empty read, limits 20 items /
  2 GB, `unique_destination` (base → " 2"…, blank ⇒ "Droppy
  Share"), `total_bytes` (nil/negative ⇒ 0 + `size_is_unknown`),
  `share_size_formatted` ("+" suffix, formatter seam), all six
  `ShareRejection` descriptions verbatim, `validate`
  (remote→missing→unreadable per item, then both aggregate
  limits), hosted-share honest strings (no placeholder URL),
  `local_zip_args` (`-q -y -r` — different flag order from
  ArchiveService, kept verbatim), `filtered_devices` (blank/dup
  out, current leads) + `device_display_name`.
- `transform` — `TransformKind` (16 kinds, raw values, title/
  symbol/section/detail keys, only `extract7zRAR` dimmable),
  `TransformProgress` (nil = indeterminate, `.of` clamps),
  `FileCategory` + `file_category` (ext wins for archives, UTType
  conformance seam), `is_applicable` matrix, `Options` defaults,
  `ArchiveService` (standard+PATH dir order, dir-outer executable
  scan, `sources_by_parent` "./"-guarded grouping + shared-ancestor
  fallback for duplicate basenames, all arg builders,
  `extract_destination`/`unique_directory`/`unique_file`),
  `VideoTransform` 0.2 s minimum + `clampedRange`,
  `GifMaker` 50 frames / 480 px / centisecond delay clamp [2,65535],
  `BackgroundRemover` macOS-14 label, `ImageTransform` resize modes
  + `normalizedDegrees`/`fit`/`fill`/`exact`/`rotatedSize`,
  `MediaCompress` tenths quality steps + `best_quality`/
  `targetBitrate` (100 k…20 M) / preset bands + labels,
  `MetadataStripper` `{Exif}`-style key tables + `removed_fields`
  stable order, `PdfTransform::parse_page_ranges` (1-based in,
  sorted-unique 0-based out, clamped first, open-ended `-`),
  `ExportProgress` fraction clamp + finished-on-completed.
Coverage: 335 tests green (+53), fmt + clippy -D warnings clean.

Batch 11 — meetings + tracked folders (`calls.rs`, `tracked.rs`,
`share.rs` additions):
- `calls` — the Meetings trio: `CallProvider` (4-name init, display
  names, generic symbols), `CallControl` labels/symbols, `Keystroke`,
  `CallCapabilitySet` (missing ⇒ provider-named unavailable,
  `is_entirely_unavailable`), `classify_window` (native Zoom/Teams,
  browser Meet/Teams title matches, `generic_title` app-name guard,
  `display_title` browser-suffix drop), `detect_call` (native beats
  browser, `control_target` prefers the running process name),
  `call_capabilities` default keystroke maps (Zoom/Teams/Meet; Webex
  and Unknown fully unavailable), `NOT_CONTROLLABLE`,
  `applescript_quote`/`modifiers`/`keystroke_script` text verbatim,
  `settings.meetings.controls` default-off, `CallPermission` URL
  strings + labels, `script_result` (-1743/-25211 → denied),
  `perform_plan` gate order (session → capability → enabled →
  accessibility → script) + `script_outcome`.
- `tracked` — `TrackedFolders`: `settings.general.trackedFoldersToTray`
  key, `is_settled` (`~` locks, `.crdownload`/`.download`/`.part`),
  dot-file listing filter, `apply_settings` diff, generation-guarded
  `begin_watch`/`begin`/`cancel_failed_open`/`finish`, refresh
  coalescing (`folder_changed` Started/Coalesced, dirty re-trigger),
  sorted fresh paths + tray gate. `LocalAccount`: `localAccount.v1`
  key, trim/1–80-char validation, verbatim error string.
- `share` additions — `ShareProgress`/`ShareResult`, `zip_folder`
  (settings → first item's folder → temp), `zip_base_name` (stem or
  "Droppy Share"), the "Couldn't make the zip: …" wrap,
  `nearby_share_available` (empty ⇒ no service).
Coverage: 353 tests green (+18), fmt + clippy -D warnings clean.

Batch 12 — agent wire + handoffs + git (`agentwire.rs`, `agentgit.rs`,
`handoffs.rs`, `agents.rs`/`board.rs`/`model.rs` additions):
- `agentwire` — the `/tmp/notchagent.sock` line codec: all six
  `AgentMessage` payloads with snake_case wire keys, 256 KiB cap,
  `{type}` envelope dispatch, encode injecting `type` with sorted
  keys + trailing newline, `repo_path`/`type_name`. `AgentKind`/
  `AgentWireState` gained serde with wire spellings +
  `AgentKind::session_tool` (raw-value mapping, not display names).
- `agentgit` — `AgentGit`/`AgentWorktrees`/`AgentCheckpoints` pure
  halves: `slug` (5 words/40 chars), base-36 worktree stamp, root +
  add args + subfolder preservation, `REF_PREFIX`, all checkpoint
  command arg builders (write-tree/commit-tree with the Droppy
  identity, update-ref delete, read-tree/checkout-index, NUL
  ls-tree), ms-uuid checkpoint id, porcelain/`ls-tree` output
  parsers, `changed_files` (edited relativised to top, porcelain
  fallback, no-repo sorted).
- `handoffs` — `agents.handoffs.v1` key + 200-record cap, `AgentLaunch`
  serde (ref-date `launched_at`), `key_for_row` (native id else hook
  id, lowercased), `first_line`, `session_for_launch` (Claude by id,
  others by folder + 60 s window, earliest wins, `Tool::from_raw`
  display-name values), `links` (.to/.from with row resolution),
  `handoff_task` verbatim structure (allowed/checkpoint steps out,
  last 8, 20-file cap + "and N more", redact seam).
- `agents` additions — `AgentTerminalLauncher`: the 3-tool table,
  `cli_binary`/`cli_folders` (8 home dirs + 2 brew), start/resume
  argument builders (Claude --session-id/--resume, Codex resume,
  OpenCode --prompt/--session), `shell_quote`, the self-deleting zsh
  launch script text, `handoff_dir`, `can_resume` (not-working +
  resumable + CLI), `terminal_device` NODEV/0 guard, Terminal/iTerm2
  tty scripts.
Coverage: 368 tests green (+15), fmt + clippy -D warnings clean.

Batch 13 — lap building + export + privacy (`laps.rs`):
- `LapBuilder` — `build_lap` (sorted events, 300 s working-gap cap,
  prompts→step-ins, commit detection with `is_commit`/`commit_hash`,
  since-commit file counts, `edited_paths` map, MAX_STEPS tail),
  `first_line` (160+…), `user_text` injected-instruction filter,
  `lap_title` (# / Task: strip, 90 cap), `codex_command`/`codex_repo`
  picks, `window_has_real_event`, 2 MB line cap.
- `LapPrivacy` — `privacy.hiddenFolders.v1` key, `is_hidden` with
  standardized base + subpath match, `normalized_hidden` write shape.
- `AwaySummary` — 10 min threshold, `headline`/`sentences` verbatim
  ("N more ran.", deduped sorted waiting names, approval phrasing),
  `lines_from_laps` (prompt/steered excluded), `away_make`/`away_merged`
  sorted by (commits, steps, project), nil-only-when-truly-empty.
- `ShareMask` — the 5 rules verbatim, `mask`, `mask_segments` (E000/
  E001 sentinels, bullet-segment semantics), `preview_lines` (dedupe
  + limit 3).
- `LapExport` — `ExportTotals` (leverage nil when hands-on missing,
  "—" texts, 10× rounding), `export_markdown` (Stats/Summary/Replay
  levels, "Shipped:" line), `export_json` (commit_hashes/shipped/
  steps gated by level, leverage rounded to 1 dp).
Coverage: 385 tests green (+17), fmt + clippy -D warnings clean.

Batch 14 — SecretRedactor + AlwaysAllowRules (`secrets.rs`):
- `redact` — all 11 patterns verbatim and in order; pattern 0 keeps
  `$1$2` + mask so the key name survives, the rest replace wholesale.
  (Same edge as Swift: a bare `PASSWORD=` doesn't match — the name
  must END in one of the suffixes.)
- `AlwaysAllowRule` — `shellTools`/`neverAlways`/`subcommandTools`
  sets verbatim, `words` (whitespace-safe, rejects the 17 unsafe
  chars + both quote kinds), `proposed` (non-shell tools get an empty
  prefix; subcommand tools take 2 words, others 1; no `/`, `=` or
  neverAlways first words), `matches`, `id`/`label`, serde-compatible
  record, `agents.alwaysAllow.v1` key.
Coverage: 391 tests green (+6), fmt + clippy -D warnings clean.

Batch 15 — markets + review runtime + capture picks (`markets.rs`,
`appruntime.rs`, `capture.rs` additions):
- `markets` — the fixed symbol sets, stock/crypto URL builders,
  `parse_stock`/`parse_crypto` (finite non-bool numbers only, missing
  means absent, never guessed), alphabetical publish order, the
  `settings.droplet.markets` key and 60 s cache.
- `appruntime` — `IsolatedReview::validate` (DroppyReview-<uuid> name
  incl. the unhyphenated form, real folder not a symlink, direct child
  of tmp, seed-file allowlist), preference domain + pasteboard names,
  `review_defaults` verbatim.
- `capture` additions — `text_clip_type` (func/import/class ⇒ code),
  `COPIED_IMAGE_DETAIL`, `copied_file_detail` (group/single), and
  `group_paths` delegating to `ClipboardItem::group_paths`.
Coverage: 398 tests green (+7), fmt + clippy -D warnings clean.

Still queued in the loop: Settings window shells,
then the Phase-7/8 AppKit surfaces per the table below.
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

Batch 4 — `basket.rs` + `url_router.rs` (Phase 1 remainder):
- `BasketSlots`: `maximum` 4, `basket.slotN.v1`/`BasketCopiesN` keys,
  `choose` — first visible empty, then smallest hidden-parked, then free,
  then last visible; multi off → slot 0.
- `BasketDelivery` pure core: `deliver` (shake-slot pick + `source ?? path`
  cross-slot dedupe, failed placeholders never block), `delivery_slot`
  (joins smallest parked), `all_items` re-sorted by `added` desc,
  `parkedPaths` on identity.
- `TrackedFolders` pure core: `is_settled` (`~` prefix + `.crdownload`/
  `.download`/`.part`, case-insensitive), `listing` (hidden names out),
  `fresh_files` sorted diff. The DispatchSource watch loop, generation
  guards and dirty re-check are AppKit-side async — deferred like the
  tray's copy task.
- `DroppyURLRouter`: strict parse with the full error enum. Hand-rolled
  query parser preserves `URLComponents` semantics — `?k` (nil value) vs
  `?k=` (empty) route differently, `+` stays literal, dup keys keep order.
  8192-char URL cap, 4000-char text cap, 16-file tray cap, userinfo/port/
  fragment rejected, scheme/host/unknown-path split verbatim.
- `BasketModel` is a 12-line ObservableObject shell — nothing to port until
  the panel stage.
Coverage: 41 tests green (+11), `cargo fmt` + `clippy -D warnings` clean.

Batch 5 — `agents.rs` + `tails.rs` (Phase 2):
- `AgentVisibility` keys + enabled-set (unset = on), `AgentNames.short`,
  `AgentStatsSummary` (leverage never invented), `GrokAgentReader.decode`
  (one row per bot, waiting > working > latest), `AgentLauncher`
  candidate paths + the 16-hop ppid walk.
- `tails.rs` — the last unread engine pieces: `read_claude_tail` and
  `read_codex_tail` verbatim (newest-first walk, 6-step cap, nudge
  fallback, `mcp__x__y` → "Used y"), `tail_lines` 2 MB + partial-first-
  line drop, `project_name`/`claude_folder_name`/`codex_native_id`/
  `codex_header`, `codex_arguments` dict-or-JSON-string, and
  `ProcessScanner` — tool match (comm/package path, no language servers),
  relaunched-self-child dedupe, child-activity strings, 4% CPU-share
  busy edge with a kept status_since.
- Fixed a real latent bug: the shared `iso_date` format never parsed
  (`parse_borrowed` failed), so every ISO timestamp read returned None —
  caught by the codex fixture. Now RFC 3339, which is exactly the
  ISO8601DateFormatter internet-date-time shape.
Coverage: 58 tests green (+17), fmt + clippy -D warnings clean.
Wiring note: readers plug into `sessions()` when the filesystem layer
lands — the pure decode/digest/scanner halves are what this batch ports.

Batch 6 — `clips.rs` (`ClipboardService` pure core, 787-line Swift):
- `ClipboardItem` + `groupPaths` (nil unless 2+ unique), `hasSameContent`
  (type+text+filePaths), `preview_text`, `type_label`.
- `ordered` rank (pin+star 0, pin/star swap on pinnedOrder), retention map
  ("1 day"/"1 week"/"1 month"), `newestIDs` (all sharing max date).
- `trim` evicts by date not position — imports at tail survive
  (`trim_protects_the_import_batch_at_tail`); `enforce_size_cap` (own-image
  footprint, protected newcomer survives oversized);
  `prune_expired`/`prune_expired_for_display` (60 s gate).
- `add_item` dedupe keeps pin/star/tag; `record_capture` reject-duplicates
  vs touch + copyFavorite star; `add_files` unique + image-by-extension;
  `filtered_items` (type filter + text/paths/detail/tag search);
  `import_clips` type+text identity; `parse_import` (strings / objects /
  wrapper / blank-line text); `strip_demo_clips` exact pairs; `import_type`.
- Deferred: pasteboard reads (`ClipboardCaptureReader`), `checkPasteboard`
  task chain, encryption enable/disable writes (Keychain), image sweep.
Coverage: 72 tests green (+14), fmt + clippy -D warnings clean.

Batch 7 — clipboard/capture helpers (Phase 3 close):
- `importers.rs` (`ClipImporters`): `parse_maccy`, `parse_raycast_export`
  (JSON then CSV), `parse_raycast_rows`, `sqlite_arguments` (`-readonly`,
  `.timeout 2000`, `-json`), `raycast_database_texts` (4 tables, newest-first,
  first non-empty unique list, injectable runner), `items_from` (trim/dedupe/
  code-guess), RFC-4180 CSV with BOM + quoted newlines + "" escape.
- `encryption.rs` (`ClipboardEncryption`): real AES-256-GCM, CryptoKit
  combined layout nonce(12)‖ct‖tag(16); `generate`, 32-byte key validation;
  tamper and wrong-key both fail closed. Keychain stays app-side.
- `richtext.rs` (`RichTextClipboard` portable half): `sanitize_html` (the
  two verbatim strips: script blocks, remote `<img src=http>`), `is_remote_image`
  / `is_unsafe_link` (javascript:, remote-image ext), the byte/char caps and
  the `bounded_rtf` halving loop. NSAttributedString stays AppKit-side.
- `capture.rs`: `pointer_holds` (inclusive every edge — the pass-10 pin),
  `pickable`/`topmost_at`/`next_window` (WindowPickerFilter), `unique_destination`
  ("Capture 2…" never-overwrite), `clamped_range`/`clock` (CaptureTime),
  `is_screenshot_name`/`newest`/`applied_text` (ScreenshotMonitorService).
Coverage: 89 tests green (+17), fmt + clippy -D warnings clean.

Batch 8 — `notedates.rs` (Phase 4a, notes date core):
- `NoteDateParser.parse` verbatim: "in 2h/30m/3 days/a week", today/tonight/
  tomorrow/next week, (next) weekday with "the"-guard and short-form
  rest-check, "20 nov"/"nov 20"/"20th of november" (passed month → next
  year), 12h + 24h times, "at N" afternoon hint, noon/midnight; last-day +
  last-time win, overlap longest; "tonight" evening-hint for bare hours,
  rolls-weekly for today's weekday; `tidy` strips dangling connectors.
  Calendar seam: naive-UTC Gregorian (suite's Europe/London fixtures are
  GMT-winter-exact); DST stays app-side.
- `NoteDue`: isOverdue (timed vs day-only), urgency, label ("Today 17:00",
  "Tomorrow", "Fri 09:30", "30 Nov"), sortDate 23:59 day-only, `ordered`,
  reorderGroup, doneThisWeek (locale first-weekday), headerTag, ago.
- `NoteSnooze` (15m/1h/tomorrow-9:00), `reminder_plan`, `reminders_due`
  (pulse ≤10 min), `reminder_identifier`, `is_focus_active`.
- `Note` model + `reminder_time` (snooze else due/9:00), `NoteText`
  tags/displayTitle/matches (case+diacritic fold), `IslandDayList.notes_due`.
Coverage: 98 tests green (+9), fmt + clippy -D warnings clean.

Batch 9 — Phase 4b: `homework.rs`, `notesdb.rs`, `notecapture.rs`:
- `HomeworkBoard`: overdue/today/tomorrow/this-week/later buckets, sorted +
  groups, dueThisWeek/overdue/dueSoon counts, `tonight` (start-of-tomorrow
  bound — midnight out, 23:59 in), `visible_pending`, `is_due_soon` (≤24h,
  overdue excluded), `parseQuickAdd` (day words anywhere, #Subject with
  underscores, first day word wins, 17:00-or-23:59 fallback), subject
  colors, local-task `CalendarEntry` shape.
- `NotesDatabase` in-process rusqlite: WAL + 2s busy + 0700/0600 modes,
  notes+meta tables, `load_all` skip-bad-rows, write-diff (changed/removed
  upserts in BEGIN IMMEDIATE tx, unencodable → last-good bytes), meta
  round-trip, `decode_legacy` (per-entry rescue, duplicate-id → fresh,
  sortIndex offsets, createdAt fallback), `importLegacy` (marker in same
  tx, backup file).
- `NoteCapture`: draft(text/links/files/drop) with 80-char word-cut title,
  webURL lone-link check, merge order files→links→texts.
- `NoteText.extractChecklist`/`checklistItem`, `tidied_on_close` (title
  promotion, checklist move, empty filter), `keeps_island_open`.
Coverage: 120 tests green (+22), fmt + clippy -D warnings clean.

Batch 10 — Phase 4c: `school.rs` (school-data readers, in-process):
- `StudyEnhancedStorage`: read-only `rusqlite` (no `sqlite3` subprocess),
  1s busy timeout, `SELECT hex(key)||':'||hex(value) FROM ItemTable WHERE
  key LIKE ?1` + single-key `read_key`; UTF-16LE detection (NUL in first
  bytes) with UTF-8 fallback; strict hex decode (even length, hex only).
- `TimetableSource`: key `cadence_curated_schedule_v11`, strict
  `yyyy-MM-dd HH:mm` slot parse, included-category filter, zero-duration
  deadlines kept, explicit id wins (id-less slots derive
  `date|start|end|category|title` + unique `#N` suffix on duplicates),
  category palette with `#0A84FF` default, `location`/`link` fields,
  `CalendarEntry.link` added on the core model. `events_in` overlap filter
  + `upcoming_homework` (daysBack, support-lesson/session titles out,
  overdue kept, start-sorted).
- `RevisionSource`: `se.notes.%` key scan, `cardDone.*` true-count,
  `deck.*`/`card.*` topic registration, `last` key. Explicit syllabus code
  wins (years 1900–2100 not codes), keyword fallback; A Level/IGCSE stage
  detection; title cleanup strips stage/code/section-number prefixes.
- Live readers: `Timetable.reload_if_needed` + `RevisionReader.load`
  keep-last-good (transient read failure → stale cache, next call retries;
  successful read starts the cache clock, strict `< maxAge`), missing file
  never creates a database.
Coverage: 130 tests green (+10), fmt + clippy -D warnings clean.

Batch 11 — Phase 5a: `launcher.rs`, `droplets.rs`, `emoji_data.rs`:
- `LauncherRanking`: `normalize` (fold+whitespace collapse, shared
  `text::fold`), NormalizedQuery, exact tier ladder (130 exact /
  110−len prefix / 92 title-word / 74 subtitle-word / 60 substring /
  44 kw-word / 34 kw / 24 sub-substring / 12+6·matched multi-word /
  16 initials / 8 subsequence), `ranked` (score→sortKey→id, pool cap 72).
- `LauncherSources`: app/settings/file candidate shapes, `grouped`
  (display order, per-group 5, total 12, fair-slice), file search pure
  halves — `canonical_path` (realpath→standardised), `merged_hits`
  (priority order, canonical dedup, cap-after-dedup), `scan_hits`
  (depth≤4, 2000-visit cap, hidden skipped, folded match, read_dir seam).
- `LauncherEvaluator`: full unit table (length/mass/time/data/temperature
  with offsets), 20-currency set, scanner+recursive-descent parser
  (implicit `(`-multiply, `%` fmod), `looksEvaluable`,
  `parseConversion` (last separator wins), `evaluate` with injected FX
  rate (offline = honest message, no invented number), `format_number`
  (small-magnitude digit preservation).
- `CalculatorDroplet`: `calc_result` tokenizer/parser — right-assoc `^`,
  postfix `%` per-occurrence, ×/÷ aliases, exact error kinds; `calc_display`.
- `TimerDroplet`: clamp (NaN→0, ∞→24h), ceil `h:mm:ss`/`mm:ss`,
  `next_phase` (long every N focus blocks), `TimerDroplet` state machine
  with injected `now` — drift-free endDate, pause/resume/reset/
  select_phase/advance/tick, `on_phase_complete` fires finished phase.
- `BreatherDroplet`: interval clamp 1–240, Focus pauses, status text.
- `EmojiPickerDroplet`: 56-entry generated catalog + 9 toned glyphs,
  Fitzpatrick modifiers, multi-word AND folded search.
- `text::fold` hoisted shared (notes + launcher both use it).
Coverage: 149 tests green (+19), fmt + clippy -D warnings clean.

Batch 12 — Phase 5b: `command_center.rs`, `textcapture.rs`:
- `CommandCenterConfiguration`: placement-array JSON with Swift Codable
  field names (`pageOrder`, `stayAwake`, ...), `is_valid` (dup/empty/
  over-long order, dup tiles, orphan pages out), `capped` (unique order
  ≤3, orphans rehomed to page 0), `validated` (never re-adds removed
  tiles), `moving`/`adding`/`removing`/`moving_page` (hidden-page and
  out-of-range no-ops), `load` = decode+validate→default, `save` bytes.
  Layout columns, default pages, honest capability table (live/partial/
  readOnly → isInteractive).
- `TextCaptureGrouping`: confidence+blank filter, y-tolerance line
  grouping (rolling anchor, top→bottom then left→right), space collapse,
  `cleaned_text` drops consecutive duplicate lines.
Coverage: 161 tests green (+12), fmt + clippy -D warnings clean.

Batch 13 — Phase 6a: `l10n.rs`, `mcp.rs`:
- `L10n`: `Catalog::from_xcstrings` (`strings.*.localizations.*.stringUnit
  .value`), `s` (locale → pt-prefix compat → en → key, never blank),
  `normalize` (pt*→pt-PT), `resolve_locale` (override→stored→preferred
  →en), picker locales. Live test reads the shipped catalog: ≥1,526 keys,
  zero missing pt-PT.
- `MCPProtocol`: 64KiB cap, strict top-level keys (sorted-first extra),
  jsonrpc "2.0", integer id (integral floats count), method set,
  non-empty token, object params; `parse_tool_call`; sorted-key encode
  with `id: null` on decode errors; `constant_time_equal`.
- `MCPArguments`: string/optional_string length caps, absolute-paths-only
  `paths`, numeric `seconds` 1…86400.
- `MCPToolRegistry`: all 8 descriptors verbatim; writes are exactly
  tray.add/clipboard.copy/timer.start/timer.stop; `list_payload`.
- `MCPEngine.handle`: decode→constant-time token → initialize/tools/
  call dispatch, unknown-tool failure result, write gate (no approval
  callback ⇒ refused), provider seam, -32001/-32600/-32601 codes.
- `IntegrationTimerStore`: injected clock, prune-on-read, soonest-first,
  blank label → "Timer", stop-idempotence; `IntegrationSettings` off by
  default; `IntegrationServiceConfiguration` constants.
Coverage: 211 tests green (+16), fmt + clippy -D warnings clean.
