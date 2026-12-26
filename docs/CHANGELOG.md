- 2026-12-24 Drop Recipes: saved-draft and interrupted-part cards have a clearer layout and no longer call an unchecked draft ready, show progress while their files are checked, and the drop area grows to fit long recipe names. Pressing Return in a receipt no longer replaces the clipboard.

- 2026-12-09 relay 4 continued (third/fourth shift): NowPlayingService, the agents hub/page/sheet, the shortcuts pane, ClipAvailability, the transform cards/receipts, the basket view/delivery and the compact pill are all split by job; media parsing is fixture-tested against locale and malformed wires, queue artwork is hard-capped under 2 MiB, and all four oversized test files are split by behavior. The display-variant matrix renders every snapshot scene under reduce-transparency, increased-contrast, largest-type and no-notch overrides — exposing that island text never scales with dynamic type and that increased contrast is consumed nowhere yet.

- 2026-12-09 relay 4 accessibility/performance: every island page and Settings pane is audited for unlabeled controls through the real accessibility tree (homework, notes, clips and account text fields gained labels, and an intermittent hosted-layout crash from a depth-first nested gesture in Notes is gone), keyboard key-view loops and focus rings are proven on composer pages and heavy Settings panes, page-switch latency is measured per pair with an isolated probe (shelf transitions no longer re-enumerate Core Audio hardware), Clips/Notes/Homework empty states share the one EmptyState component enforced by test, hard-coded prose and unredacted error logging now fail the build, and the design token file is split by family. Follow-up in the same relay: every animation in the app now goes through Reduce-Motion-aware paths (15 ungated sites fixed, enforced by ReduceMotionEnforcementTests), and the misnamed IslandCalendarView.swift was split into CalendarService+Island.swift (queries) and IslandDayList.swift/​+Rows/​+Strips while IslandHomeworkView gained +Composer/​+Rows splits — verified byte-comparable in snapshot renders.

- 2026-12-09 relay 3 performance/maintainability: clipboard image previews are bounded and rows are not rebuilt for one insertion, clipboard search documents are cached by clip identity, recipe history/search and basket review probes are split by responsibility, usage reporting and session laps parse incrementally, Notch Panel interaction/geometry is split, design tokens hard-fail in Views, and basket chrome gained explicit VoiceOver state labels.

- 2026-11-29 smoothness/UI: Core Audio hardware reads and output switches no longer block the main thread, Home’s empty agenda fills its fixed-height area with an intentional quiet state, and note/homework/music controls have real hit targets while hidden hover menus no longer intercept clicks.

- 2026-11-29 smoothness: Command Center scrolling now works across the whole pinned glass canopy — including over its controls — with native momentum/rubber-banding while clicks remain blocked from invisible tiles, and the menu popup opens with a compositor-scale SwiftUI morph instead of resizing its window frame every animation frame.

- 2026-11-28 polish: Command Center tiles now dissolve to a faint ghost as they scroll under the pinned glass header — no legible text ever overlaps the controls — with the same deterministic treatment on the older-macOS material fallback and darker pager chip backing for legibility.

- 2026-11-28 performance: Command Center scrolling exact-fits its pinned glass canopy, avoids production scroll-anchor bookkeeping, narrows tile invalidation to the fields each card actually draws, and restores the Sound output tile’s full card geometry.

- 2026-11-28 performance: brightness updates are event-driven instead of 4 Hz main-thread polling, and the Command Center brightness tile renders from a cached value rather than making a synchronous CoreBrightness XPC while scrolling.

- 2026-11-28 sharing: Copy local link now places one richer pasteboard item on the clipboard: the zip as a real file URL for file-aware targets plus the honest local `file://` URL as text, still explicitly local-only with no hosted-link pretence.

- 2026-11-28 power: Stay Awake became Amphetamine-style with indefinite or timed 15-minute to 4-hour sessions, absolute-end persistence across relaunch, automatic expiry, a Settings → General → Power section, and English/pt-PT localization.

- 2026-11-27 packaging: regular Dock-visible app by default, full generated Droppy.icns with ignored personal official-artwork override and repo fallback, version 1.1.0 (2) (`docs/qol-08-real-app-packaging-2026-11-27.md`).

- 2026-11-27 small wins: post-update What’s New sheet, 20-second undo for clipboard/tray clears, and keyboard shortcuts for tray batch actions (`docs/qol-07-small-wins-2026-11-27.md`).

- 2026-11-27 lock-style Now Playing: full-screen media surface, synced lyric click-to-seek, and battery-limited lid-closed stay-awake with honest secure-lockscreen limitations (`docs/qol-05-lock-now-playing-2026-11-27.md`).

- 2026-11-27 sharing: added a clearly-labelled local-only file-link copy path for zipped shares, with the existing 20-item/2 GB limits and no fake expiry or hosted URL (`docs/qol-06-local-share-links-2026-11-27.md`).

- 2026-11-27 Live Activities: two simultaneous activities now split across the notch, one on each side, while the single-activity layout remains unchanged (`docs/qol-04-dual-live-activities-2026-11-27.md`).

- 2026-11-27 swipe navigation: Music → Files → Clipboard horizontal swipes, a today-only Files page, directional page slides, and sliding clipboard-category transitions (`docs/qol-03-swipe-navigation-2026-11-27.md`).

- 2026-11-27 floating tray: multi-select in the Basket, Zip/Unzip/Pack actions with copy-safe outputs, and a notch-unfold presentation (`docs/qol-02-floating-tray-2026-11-27.md`).

- 2026-11-27 motion polish: asymmetric notch open/close springs, weightless floating-player resize morphs, springy menu presentation, and explicit Reduce Motion fallbacks (`docs/qol-01-motion-2026-11-27.md`).

# Release notes

## 2026-12-06 — Antigravity tasks and native release sync

Open the Antigravity icon on the Agents page or select an Antigravity session to see a task list beside its progress. The panel combines local desktop, CLI and ACP history with live Antigravity sessions in T3 Code, respects hidden folders, and refreshes while open. Progress shows recent indexed updates where available. Usage shows local activity such as recorded steps and the latest update. Use the open button to continue a task in its host app.

This release brings the Command Center, homework and Music updates, AI Stats history, Clips file recovery, Basket relinking and Drop Recipes into the same native build.

## 2026-12-05 — pass 24: Liquid Glass island, homework straight from Canvas, a livelier pill

The island is Liquid Glass by default: black only across the camera housing, then real macOS 26 glass (`NSGlassEffectView`; a behind-window blur on older systems) with a light-catching rim, and the page bar floats as its own glass capsule. Homework no longer waits for StudyEnhanced's window to open: Droppy reads the Canvas sync's cache directly and merges it by StudyEnhanced's own rule, so new assignments, moved deadlines and dropped ones show within seconds of a fetch. The closed pill shows the lesson you're in with minutes left and a filling ring, or counts down to the next one. A free day on Schedule previews the next school day and what's due. Homework rows open Canvas's brief and link. Seven bugs fixed: quick-add text lost when the island collapsed, agent controls on the pill opening the island, Tutor Time and stale start times on the pill, a misleading Tonight empty state, the badge on clock-change days, ambiguous due weekdays, and quick-add reading "sun"/"sat"/"wed" as days.

Verification: **948 tests, 1 skipped, 0 failures** in debug and release, zero warnings; release bundle and strict signature clean; isolated smoke run clean. Live glass not yet seen on the real display. Full writeup in `docs/pass24-dec05.md`.

## 2026-12-04 — pass 23: Home is gone, Music is the one page

The pager's Home page (the player with a day strip, agenda and overview widgets) and the separate Music tab behind it are now one Music page: artwork, title and source, scrubber, queue / transport / output, the volume ruler and Playing Next or the current lyric. The greeting, day strip, agenda, overview grid and editable widget layout are removed. Older `tab=home` links and the Apple Music / Spotify integrations open Music. The page lights up in the artwork's colour, slides in each new track, settles its artwork when paused, and has a larger scrubber that follows the pointer while dragging.

Verification: **927 tests, 1 skipped, 0 failures** in debug and release on this branch, ported onto the newest local line `e054673` (803 for the same change over `main` `63f4af3`), zero warnings; release bundle and strict signature clean. Full writeup in `docs/pass23-dec04.md`.

## 2026-12-04 — pass 22: homework updates live, smoother lists, Schedule and Notes polish

Homework now follows StudyEnhanced within seconds: the timetable source watches the store's file stamps and rereads only when something was written, and the refresh throttles that used to hold new homework back for up to a minute (longer while the island was closed) now yield to a fresh read. Lists on Homework, Schedule and Notes animate rows in and out instead of popping, days slide in from the side you stepped toward, and Reduce Motion turns it all off. Schedule offers "Next: Tomorrow" on a free day, a "Done for today" strip after the last lesson, and opens a long day at the current lesson. Notes group To do by Overdue / Today / Upcoming / Anytime and fold a long Done list to the latest three. A crowded Homework header no longer wraps its chips.

Verification: **831 tests, 1 skipped, 0 failures** in debug and release on the working tree that also held the uncommitted pass 18–21 work, zero warnings; release bundle and strict signature clean. Full writeup in `docs/pass22-dec04.md`.

## 2026-11-25 — pass 21: metrics-shaped T3 lap reads

A cleanup pass on the uncommitted pass-18/19/20 tree: T3 hosted-lap reads no longer repeat run/thread/project metadata on every turn item. Run metadata is transferred once per run, item rows carry only item fields plus their run id, and metrics-only reads keep command text only when it looks like commit evidence. Ordinary command text now stays inside T3's database instead of crossing into Droppy merely to be discarded, while exact timing, commit, edited-file and step-in metrics are unchanged. The cache knows full rows can satisfy a metrics read but metrics rows can never satisfy a full replay read; deleted-thread items are filtered before extraction. On this machine's live seven-day store (6,201 item rows across 37 runs), the same-machine smoke measured **6.72 MB → 2.55 MB** for the AI Stats read (about **62%** less JSON) and **6.72 MB → 3.58 MB** even for a full replay read.

Verification: **820 tests, 1 skipped, 0 failures** in debug and release, zero warnings; release bundle and strict signature clean. Full writeup in `docs/pass21-nov25.md`.

## 2026-11-25 — pass 20: AI Stats counts T3-hosted agent work

T3 Code's local projection store is now a read-only historical lap source. Devin, Antigravity and OpenCode work hosted by T3 contributes agent time, step-ins, commits and edited files to AI Stats, the away summary and `--lap-report`; T3-hosted Claude/Codex rows carry their native transcript id, so they are dropped when the same session was already recovered from the hook database or the agent's own log. Queue waiting is excluded from agent minutes, delegated starts/idle compactions/usage-limit resumes no longer count as human step-ins, and a real steer of an automatically started agent does. Hosted reads keep hidden-folder privacy, redaction, metrics-only AI Stats behavior and fail-closed semantics for a missing database or workspace root. Rows already read are recut to later exact windows without rereading an unchanged database/WAL.

Verification: **817 tests, 1 skipped, 0 failures** in debug and release, zero warnings; release bundle and strict signature clean. Full writeup in `docs/pass20-nov25.md`.

## 2026-11-24 — pass 19: AI Stats reuses parsed logs incrementally

A follow-up performance pass on the uncommitted pass-18 tree: `SessionLapReader` now caches parser state instead of laps keyed to an exact seven-day start time. Unchanged Claude/Codex logs are recut to the requested window without reparsing; active append-only logs resume at the consumed byte offset; half-written trailing records wait for their newline instead of being lost; pending Claude commands complete without duplication. AI Stats also uses metrics-only laps because it never displays replay text, while full laps remain the default elsewhere. On this machine's real seven-day logs, one release-mode smoke measured **1.452 s cold** versus about **0.15 s warm** for 41 laps.

Verification: **811 tests, 1 skipped, 0 failures** in debug and release, zero warnings; release bundle and strict signature clean. Full writeup in `docs/pass19-nov24.md`.

## 2026-11-24 — pass 18: AI Stats counts unhooked sessions without a serial stall

A focused correctness pass on `main` `63f4af3`: the AI Stats droplet now uses the data sources it was documented to use. Hooked Claude/Codex laps are merged with sessions recovered from the agents' own Claude/Codex logs, so unhooked work — including sessions from before the hook was installed — contributes agent time, step-ins and commits. When both sources describe the same session, the hooked lap wins and the log copy is not counted twice, preserving the hook's measured hands-on approval time. The log read keeps the existing hidden-folder privacy filter. Enabling that source exposed a serial multi-second JSONL parse, so independent uncached Claude/Codex logs now parse concurrently and are reassembled in the original deterministic order; a real today's-logs smoke went from **3.98 s to 0.91 s** with the same output shape.

Verification: **807 tests, 1 skipped, 0 failures** in debug and release, zero warnings; release bundle and strict signature clean. Full writeup in `docs/pass18-nov24.md`.

## 2026-11-22 — pass 17: Agents poll reads in parallel

A focused optimisation on `pass16/plan-2026-11-22` (branch `pass17/plan-2026-11-22`): the Agents poll no longer stacks every provider's `sqlite3` subprocess one after another. Enabled store reads plus the T3 run feed now run under one `concurrentPerform` — the poll costs the slowest single read (~0.35 s on this host's 4.7 GB `statev2.sqlite`) instead of the sum. Shared caches moved behind one `NSLock`-guarded box; the slow subprocess stays outside the lock. Merge order and dedup unchanged; new fixture test proves a Devin session and a T3 run both survive the parallel merge.

Verification: **805 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass17-nov22.md`.

## 2026-11-22 — pass 16: a tick when a file lands

A feel pass on `pass15/plan-2026-11-22` (branch `pass16/plan-2026-11-22`): every drop surface now answers the catch with a light `.alignment` trackpad tap — files landing on Clips, the open island, the closed notch, or a basket (folders included). The tick fires when files actually land, gated by the existing **Haptic feedback** setting; the island-open pop moved onto the same shared `DroppyHaptics` helper.

Verification: **804 tests, 1 skipped, 0 failures** in debug and release. Full writeup in `docs/pass16-nov22.md`.

## 2026-11-22 — pass 15: T3 feed trims before it enriches

A focused follow-up on `pass14/plan-2026-11-22` (branch `pass15/plan-2026-11-22`): the Agents page's T3 reader no longer runs its nine per-row subqueries for every run in the 24-hour window. The `LIMIT 60` now sits inside the `FROM` subquery, so only the rows actually shown pay for prompt/reply/steps lookups — **0.606 s → 0.345 s** per poll on a 4.7 GB `statev2.sqlite`, identical result set (verified live, read-only). The saving grows with the database and repeats every 10 s while agents are visible. New test pins the limit-first shape.

Verification: **803 tests, 1 skipped, 0 failures** in debug and release. Full writeup in `docs/pass15-nov22.md`.

## 2026-11-22 — pass 14: daily-use hardening on the pass 13 tree

A regression marathon on `pass13/plan-2026-11-22` (branch `pass14/plan-2026-11-22`): nine phases, three confirmed fixes, each pinned by a fixture test.

- **A recycled pid is no longer a live Devin session**: lock files persist after a CLI exits and pid numbers get recycled, so a dead session could resurrect as "working" forever on the Agents page (81 stale locks on this machine). `DevinAgentReader` now compares the owning process's start time (`proc_pidinfo`) with the lock file's mtime and rejects a process that began more than 60 s after the lock was written; `StoreProvider.sessions` gained a `procStarted` parameter so future pid-keyed providers share the check.
- **A missed Canvas deadline no longer vanishes overnight**: `TimetableSource.upcomingHomework` filtered `start >= today`, so homework due yesterday disappeared next morning even though the board's overdue counters and Tonight bucket are built to surface it. The feed now looks back 30 days (support lessons still excluded).
- **A stuck `sqlite3` can never hang a study refresh**: `StudyEnhancedStorage.query` and `TimetableSource.query` gained the four-second terminate guard every other subprocess reader already had — `.timeout` covered busy locks; the guard covers everything else.

Swept clean with WORKS evidence: the whole Agents surface beyond Devin (Grok reader, stats rollups, visibility persistence, launch/handoff failure paths, T3 dedupe), the Schedule/Study/Timetable/Revision/meeting-links stack, the system/background services (IOPMAssertion balance, CoreAudio, SMAppService, stats sampler, live-activity watchers, lyrics/market fetchers, file actions), island chrome and secondary windows, i18n (12/12, pt-PT complete), and out-of-scope surfaces confirmed inert.

Verification: **802 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Scratch-bundle smoke (`local.febose.droppy.p14smoke`): island-open p95 **0.31 ms opened / 3.85 ms committed** (target < 100 ms), thread count stable, `droppy-local://add/tray` end-to-end delivery verified into the scratch basket. Full writeup in `docs/pass14-nov22.md`.

## 2026-11-22 — pass 13: Agents page recognises Devin (+ provider room)

A feature pass on `pass12/plan-2026-11-22` (branch `pass13/plan-2026-11-22`): the Agents page now recognises Devin sessions, and the SQLite-reader seam generalises so further providers are a table entry away.

- **Devin shows on the Agents page**: `DevinAgentReader` reads `~/.local/share/devin/cli/` read-only — `sessions.db` for the session rows, `session_locks/<id>.lock` pids for liveness (locks persist after exit, so only a live pid counts), and `live_row_times` for in-flight work. A session shows while its CLI is alive, as working while a live row exists — including a command running longer than the activity horizon — and as done for 15 minutes after. Hidden sessions, dead pids and path-escaping lock ids are excluded. Devin is observe-only: no hook exists to approve or steer through. Devin runs hosted by T3 name themselves via the existing `via` mapping.
- **Recognising another SQLite-backed provider** is now one `Tool` case, one `StoreProvider` table entry, a visibility key, an id prefix and an icon — the monitor's cache/poll logic is provider-agnostic (previously a hardcoded two-way ternary). Settings toggles, Observing rows, menu-bar item, pill orbs and `AgentToolTile` styling picked `.devin` up through the existing generic paths (`memorychip` mark, `#8AB4FF` ink).

Verification: **800 tests, 1 skipped, 0 failures** in debug and release (797 + 3 new fixture tests against a temp sqlite + temp lock home; the real CLI data root is never read in tests), zero warnings. Live read-only probe of the real store confirms liveness and working detection. Full writeup in `docs/pass13-nov22.md`.

## 2026-11-22 — pass 12: daily-use regression on the pass 11 tree

A solo regression pass on `pass11/plan-2026-11-22` (branch `pass12/plan-2026-11-22`): baseline re-verified, one Home-grid defect fixed with regression tests, and the last large unread daily-use surfaces swept clean.

- **Home kept dead blank pages**: removing (or dragging off) the last tile on a page left the emptied page in the layout — it stayed valid, persisted, and rendered as a real page with its own dot, so Home could show a permanent blank page. `removing`/`moving` now return `.compacted` (empty pages dropped, at least one kept), and `HomeLayoutStore.load` compacts saved blobs before validating so pre-fix layouts self-heal instead of losing the owner's tiles to the default. Five new tests pin the page drops, the single-empty-page end state, stale-blob repair and the still-corrupt page-less case.

Areas swept clean: `IslandHomeOverview` (page clamp, live drop reordering, per-tile polls), `HomeWidgetLayout`, `IslandCalendarView` (week start, now/next, notes-due strip, fitted rows), `LauncherRanking` + `LauncherFileSearch` (observer tokens, generation token, canonical-path dedup, bounded walk), `CommandCenterModel` (validated load, capped repair, save-on-mutation).

Verification: **797 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass12-nov22.md`.

## 2026-11-22 — pass 11: daily-use regression on the pass 10 tree

A solo regression pass on `pass10/plan-2026-11-22` (branch `pass11/plan-2026-11-22`): baseline re-verified, one pointer-edge defect fixed with a regression test, and the largest not-yet-read daily-use surfaces swept clean.

- **File-tile clicks died on the right and top edges**: the Clips/Basket drag surface (`TrayDragSource.SourceView`) checked a release with `bounds.contains`, which excludes a rect's max-X/max-Y edges — a `mouseUp` on the tile's rightmost column or top pixel row silently did nothing. The click check now shares the inclusive `pointerHolds`, exposed as a pure `isClick` pinned by a new test that also proves which edges `CGRect.contains` actually misses (verified empirically — it differs from `NSMouseInRect`). This was the last `.contains` pointer test in the tree.

Areas swept clean: ClipboardService end-to-end, ScreenshotMonitorService, the Clips/Homework/Notes/Today/Agents/Music island pages, HomeworkBoard, NotesDatabase, DroppyStore, ShelfPanel/HomePage/TrayStore, BasketWindow, FloatingPlayerPanel, NotchCover, LazyContentPanel, the droplet stack (calculator/breather/weather/emoji/text-capture/hot-key center/surface wiring), and the Pulse launcher panel + view.

Verification: **792 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass11-nov22.md`.

## 2026-11-22 — pass 10: extended daily-use hardening on the pass 9 tree

A solo marathon pass on `pass9/plan-2026-11-22` (branch `pass10/plan-2026-11-22`): baseline re-verified, one pointer-edge defect class finished off with a regression test, a live scratch-bundle smoke, and the remaining daily-use surfaces swept clean.

- **Pointer at the exact edge could stall the island or miss a capture pick**: the near-tick check used `.contains` on the hot zone, which excludes top/right edges — a pointer parked at the screen's top edge counted as *far* and could wait out the 30 s idle tick before hover-open fired. The same predicate in the capture overlay's panel pick and `WindowPickerFilter.topmost` dropped clicks on a surface's right/bottom edge through to whatever was behind. All four sites now use the inclusive `pointerHolds`; a regression test pins right/bottom-edge window picks.
- **Scratch-bundle smoke (release, distinct id):** island open p95 1.32 ms trigger→opened / 10.81 ms trigger→committed (target < 100 ms); idle ~0.02 % CPU, ~1.4 pkg wakeups/s; `droppy-local://add/tray` delivered a file into basket slot 0 end-to-end.

Areas swept clean: capture/clipboard/notes/homework services, URL router + MCP gate + basket delivery + tracked folders, launcher center/evaluator, timer droplet, settings transfer + folded search (pt-PT catalog 1526 keys, 0 missing), and a pass-6/pass-8-class lifetime audit (observers, timers, sources, sqlite handles, IOKit assertions) — nothing reproducible left.

Verification: **791 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass10-nov22.md`.

## 2026-11-22 — pass 9: daily-use regression on the pass 8 tree

A solo regression pass on `pass8/plan-2026-11-22` (branch `pass9/plan-2026-11-22`). Baseline re-verified, one real defect fixed with a regression test, and the remaining daily-use surfaces swept clean.

- **Screen picks missed a display's bottom and right edges**: every "which display is the pointer on" pick used `NSMouseInRect`, which excludes a rect's max-X and min-Y edges — a pointer parked on a second display's bottom row or rightmost column matched no screen, so the island hotkey, Pulse launcher, floating player, "Under pointer" live activities and the action ring could all open on the main display instead. The picks now go through the inclusive `pointerHolds` pass 5 gave the basket, shared as `NotchDetector.frameIndex`.

Areas swept clean: the always-visible compact pill (wing priority, measured layout, approval announcement), SystemStatsService, the Notes view (expand/collapse tidy, undo bar, keyboard navigation, drops), L10n, HotKeyCenter, StudyEnhancedStorage and NotchDetector.

Verification: **790 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass9-nov22.md`.

## 2026-11-22 — pass 8: daily-use regression on the pass 7 tree

A solo regression pass on `pass7/plan-2026-11-22` (branch `pass8/plan-2026-11-22`). Baseline re-verified, the one real leftover fixed with regression tests, and the remaining daily-use services swept clean.

- **CoreAudio listeners piled up per device switch**: `outputChanged`/`inputChanged` added a property listener on each new default output/input device and never removed the old one — functionally harmless (stale listeners were ignored by the current-device guard) but an unbounded registration leak in the audio server. The new `AudioDeviceWatch` removes the previous registration before watching a new device, and two tests pin the swap and the failed-add path with injected HAL calls.

Areas swept clean: the hook transport (IPC server, always-allow rules, redactor), agent readers (monitor, T3/Codex/Claude readers, process scanner, overlap, checkpoints), ShakeDetector, ShortcutCenter, file/quick actions, AudioOutput, LyricsService, launch-at-login, meeting links, revision source, and the full DroppyStore.

Verification: **789 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass8-nov22.md`.

## 2026-11-22 — pass 7: daily-use regression on the pass 6 tree

A solo regression pass on `pass6/plan-2026-11-22` (branch `pass7/plan-2026-11-22`). Baseline re-verified, one real defect fixed with a regression test, and the board's leftover rough edges resolved.

- **Wrong commits on a trimmed or split lap**: `LapBoard.slice` counted the `.committed` steps inside the kept window but took `lap.commits.prefix(N)` — always the earliest hashes — so a leading trim or the later half of a split claimed commits it never contained and lost the ones it did. The hash window is now offset by the commits the cut removed. Pinned by a test that failed on the old code with a two-commit lap.
- **Leftovers resolved**: the AgentHub steer-id case was a non-issue (ids are hook-issued UUIDs; `stop` falls back to SIGINT), queued steers surviving a stale-session drop is intended delivery semantics (documented), and TimetableSource's failed-read cache was already hardened. `LiveActivityCenter.watchAudio` accumulates one CoreAudio listener per device change — noted as open, needs hardware to verify a fix.

Areas swept clean: Schedule (CalendarService, TimetableSource, calendar/today/day-list views), Homework board and view, live activities (center, queue, kinds/actions), Agents (hub, board, export, recorder, session reader), reminders, screenshot monitor, Basket/tracked folders, ClipboardSync, AwakeService, MainRunLoopMonitor, island helpers.

Verification: **787 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass7-nov22.md`.

## 2026-11-22 — pass 6: daily-use regression on the pass 5 tree

A solo regression + polish pass on `pass5/integration-2026-11-22` (branch `pass6/plan-2026-11-22`). Baseline re-verified, the island committed-p95 bump disproved, and two real defects fixed, each with a regression test.

- **Notes crash on release**: `NotesDatabase.deinit` synced on its own serial queue, but a queued save block retains the database — so dropping the last external reference mid-write ran deinit *on* that queue and libdispatch killed the process on the self-sync. The sync was dead code; the handle now closes directly. Pinned by a test that crashed the suite (SIGTRAP) on the old code.
- **RAR extraction produced nothing**: `unrar x archive dest` was invoked without a trailing path separator, so unrar read `dest` as an in-archive file mask and extracted an empty folder. The destination now goes through a named argument builder ending in `/`, pinned by a test.
- **Committed p95 re-check**: probing the pass-2 baseline and this tree back-to-back on one host gave identical distributions (p50 6.36 vs 6.47 ms), both far above their quiet-machine readings — the 3.04 → 3.29 ms bump was host noise. Committed p95 stays ~10× under the 100 ms target.

Areas swept clean: Pulse launcher, Clips, Notes, Homework, Capture/Transform routing, media controls and browser fallback, settings transfer, island idle/pointer/NapGate, Schedule, Basket, tracked folders, live-activity ordering.

Verification: **786 tests, 1 skipped, 0 failures** in debug and release, zero warnings. Full writeup in `docs/pass6-nov22.md`.

## 2026-11-22 — pass 5: integrated pass 3 + pass 4 (one reviewable PR)

Passes 3 and 4 merged onto pass-2 `main` (`656ecc2`) as `pass5/integration-2026-11-22`: all of pass 3's 16 fixes + browser playback and all of pass 4's Basket delivery, MCP serial writes, inclusive pointer tests, CSV parser and Settings work, in one tree — plus two new integration-hunt fixes.

- **Integration conflicts resolved**: Settings export keeps the `Data`-wrapper fix AND immediate language re-apply; Settings search matches raw English and localized titles/keywords, case- and diacritic-folded; catalog auto-merge validated — 1526 keys, complete pt-PT.
- **Dead "Sync floating tray" removed**: the toggle shuffled data between `shelf.tray.v1` and `shelf.floatingTray.v1`, both invisible since the Tray page's removal — every real delivery goes to `BasketDelivery`. Row, sync machinery, keys and strings removed; legacy copy folders stay cleanable.
- **Basket screen pick fixed**: `NSMouseInRect` excluded a display's min-Y edge, so a pointer at a screen's bottom edge opened the basket on the main display. Display picking now uses the inclusive `pointerHolds` like every other pointer test.

Verification: **784 tests, 1 skipped, 0 failures** in debug and release, zero warnings; island-open p95 0.58/3.29 ms; isolated idle 0.0026 % / ~3.1 wk·s⁻¹ / 23.7 MiB; URL delivery, MCP transport/auth and CSV import smoke-verified from a scratch bundle (installed app untouched). Supersedes PRs #43–#51.

## 2026-11-22 — pass 3: regression hunt + browser playback (PRs #43–#49)

A fresh-eyes re-review of the pass-2 merge (five lanes, one per area) found and fixed 16 real defects, each with a regression test. One "Coming later" item turned out buildable and shipped; the rest were re-proven blocked with fresh evidence.

- **Clips data loss**: a file drop could delete a just-imported or just-synced batch (trim evicted by array position, not age); a file clip could swallow a text clip whose text was its path; and a relaunch could delete genuine imports/syncs of old demo texts.
- **Settings export** failed on any configured install — `Data` preferences (widget layout, snippets, security bookmarks) made JSON serialisation throw. They now round-trip as validated base64 wrappers.
- **Integrations**: opening Settings › Integrations killed an active `--mcp-stdio` session. The pane no longer stops a session it didn't start.
- **Shortcuts**: the hotkey-conflict advisories pass 2 built were never rendered — recording ⌥Space warned nowhere. A "Shortcut conflict" row now shows them proactively.
- **Launcher**: file results could appear twice as `/var` vs `/private/var` spellings; dedup now canonicalises with `realpath`.
- **Capture**: Retina screenshots were annotated at half scale in the markup editor.
- **i18n**: system language is reachable (pt Macs render pt-PT), Settings sidebar titles and search follow the chosen language, the store filter survives leaving the pane, pill Live-Activity actions and tray-tile help translate, and a new test fails on any `L10n` literal missing from the catalog (1512 keys, complete pt-PT).
- **Island**: the Command Center "Timers" tile that claimed no timer service now shows the real countdown with a working start/pause.
- **Browser playback** (new, opt-in): reads the frontmost Safari/Chromium tab's title for a small YouTube/YouTube Music allowlist via AppleScript — off by default, per-browser Automation consent shown honestly, "best guess" labels, no playback controls.
- **Keyboard-brightness HUD**: re-proven impossible with public APIs on this Mac (read-only IOHID/IOKit probes, transcripts in `docs/quality/pass3/`) — the honest stub stays.
- **Still "Coming later" with reasons**: Spotify true queue, hosted links, lock-screen widgets, PROLED, signing/notarization, paid droplets, translation on macOS 14.

Verification: **767 tests, 1 skipped, 0 failures** in debug and release on the merged integration branch. Open findings (none blocking) are in `docs/quality/PASS3_REGRESSION_2026-11-22.md`. All seven PRs are open; the owner merges. Not installed — `/Applications/Droppy Local.app` is still the pass-2 build.

## 2026-11-22 — pass 4: pass-3 OPEN items closed + residual polish

Pass 3's eight PRs (#43–#50) are still open; pass 4 sits on pass-2 `main` (656ecc2) and closes the five items its report left OPEN, plus four residual fixes in the same areas.

- **Outside-app file delivery**: URL `/add/tray`, the Finder service, tracked-folder parking and MCP `tray.add` all wrote `shelf.tray.v1`, a store with no visible surface since the Tray page was removed — accepted files vanished. A new `BasketDelivery` parks them in a visible Basket slot instead, deduped across all four slots. All user-facing "tray" copy now says Basket (service menu, Info.plist, MCP approvals/descriptions, settings help, file tile).
- **MCP stdio**: replies run through a serial write queue with a full-fd write, so concurrent large responses can no longer interleave or silently truncate on a short write.
- **Island pointer**: the vacated-area test and the closed-pill hot zone used `NSRect.contains`/`NSMouseInRect`, which each exclude an edge — a pointer resting exactly on the screen top read as vacated and flickered the island closed. Everything now uses the inclusive `pointerHolds` (0-margin for hot zones), including the Basket's parked-panel check.
- **CSV clips import**: a quoted multi-line field no longer splits into two clips — records split only on unquoted newlines, escaped quotes work, CRLF normalises, and a leading BOM no longer hides the header.
- **Settings**: sidebar search keywords are catalog-translated (16 per-route keyword blobs), so pt-PT finds "háptico"; importing settings re-applies `settings.language` immediately; the hard-reset sheet now says exactly which preferences survive.
- **Droplet Store**: Install/Remove labels observe `UserDefaults` changes and stay in sync after out-of-band Settings › Droplets edits.
- **Residual**: Cleaner covers `BasketCopies0–3` (it only knew the dead `TrayCopies` folder), MCP write failures surface their errno, and the Live Activities keyword blob dropped the removed "file tray" term.

Verification: **747 tests, 1 skipped, 0 failures** in both debug and release (729 on main + 18 new), zero warnings. Catalog at 1508 keys with full pt-PT.

## 2026-11-22 — parity pass 2: every re-audit gap wired, full pt-PT (PR #42)

The 11-21 re-audit (PR #41) unticked every claim that lacked real output or a call site. Pass 2 fixed all of them and the release is installed.

- **Capture**: interactive marquee + window picker reach `captureArea`/`captureWindow` (Retina-correct); recording Start orders permission→resolve→begin; text capture uses the same marquee for region OCR.
- **Transform**: every operation runs on real files and is asserted on output — archives, compression, resize/rotate, video trim, GIF, PDF merge/split/compress, metadata strip, background removal — with a determinate progress bar and byte-identical originals. Fixed a stride bug that made the 0.1 quality floor unreachable and a PDF compress bug that doubled page sizes.
- **Pulse**: default hotkey ⇧⌥Space (old ⌥Space migrates; it blocked NBSP input), real Carbon registration status + proactive conflict advisories, live sources, honest e2e p95 110.7 ms incl. the 80 ms dwell.
- **Droplets**: timer countdown on the pill, Window Snap/Voice Transcribe/Action Ring hotkey triggers, Translation gated on macOS 15 via real `TranslationSession`, camera mirror, breather Live Activity, Cleaner Trash, missing store rows + per-droplet toggles.
- **Wiring**: tray folders + floating-tray sync, meetings controls toggle, MCP `--mcp-stdio` opt-in, Share with Droppy entry points, all-shortcuts filter.
- **Localization**: `L10n` resolver replaces the previously inert catalog — **1492 keys, complete pt-PT**, scanner-enforced.
- Still "Coming later" with reasons: keyboard-brightness HUD, browser playback/Spotify queue, hosted links, lock-screen widgets, PROLED, signing/notarization, paid droplets, macOS 14 translation.

Verification: 729 tests / 0 failures in debug and release; island-open p95 0.46/3.04 ms; idle 0.021 % / 6 wk·s⁻¹ / 29 MiB (at or below baseline). Installed at `/Applications/Droppy Local.app`; backup `backups/Droppy Local.backup-20261122-0130.app`.

## 2026-11-21 — full commercial-parity pass (areas 1–14)

Fourteen areas shipped on their own PRs (#23–#40) and the release is installed. Highlights, by area:

- **Home** is an editable widget board (add/remove/reorder, favourites, migration).
- **Pulse** (⇧⌥Space, configurable) is a Spotlight-style launcher for apps, files, Settings, Clips, snippets and windows, with a calculator and labelled conversions.
- **Transform** adds archives, image/video compression, resize/rotate, trim, GIF, PDF tools, metadata stripping and Vision background removal.
- **Tray** gains pinning, folders, retention, optional sync and tracked-folder feed. **Live activities** gain downloads, device battery, recording and Wi-Fi with a primary-plus-side rail.
- **Command Center** is a paged tile board; **Capture Studio** adds markup, blur/pixelate and MP4 recording; **Meetings** detects calls and drives the controls that can be driven.
- **Media** adds an output picker, offline lyrics and an unsynced fallback; **Droplets** adds fifteen local features in a new Settings pane; **Integrations** adds a Finder service, URL scheme and an opt-in local MCP server; **Clipboard** adds rich text, real importers and optional encryption.
- **Localization** ships a String Catalog with English and Portuguese core strings; **Share links** ships the local zip-and-copy half.

Honest limits: browser playback and Spotify's real queue, keyboard-backlight brightness, on-device translation on macOS 14, full string extraction, lock-screen widgets, PROLED camera, signed updates/notarization, paid droplets, hosted share links, and iPhone/Sync/Beam/notifications are marked "Coming later" with their reasons. GitHub Actions is blocked by billing; every PR was merged on lead-run local checks.

Final verification: debug and release **634 tests, 1 skipped, 0 failures** twice; island-open p95 2.8/5.58 ms; footprint 28 MB. Installed build backed up to `backups/2026-11-21-final/`.

## 2026-11-21 — commercial parity program

### Program complete

- All fourteen parity areas shipped, one PR each (#23–#40), and the release is installed. What to try: **⌃⌥⌘D** opens the island and its editable Home (Edit); **⇧⌥Space** opens the Pulse launcher once enabled in Settings › Shortcuts; the menu-bar popup is now the Command Center tile board; Settings › Droplets lists fifteen local features; Settings › Integrations holds the opt-in local MCP server.
- Final verification twice: **634 tests, 1 skipped, 0 failures** in debug and release, zero warnings; bundle + strict signature + `git diff --check`. Installed hash `d52a14fd751e`; the prior build is backed up in `backups/2026-11-21-final/`.
- Island-open p95 2.61 ms opened / 5.48 ms committed (11-20: 11.66 / 25.68 ms), 28 MB idle footprint, 50 clean snapshots.
- Things that stay "Coming later" are labelled in the UI with their reason: keyboard-backlight brightness (no public API), browser YouTube Music metadata (no public API), Spotify's true queue (needs an account), macOS 14 translation (needs macOS 15), hosted share links (no server/account), lock-screen widgets (private SkyLight), signed updates (needs a Developer ID), and full locale coverage beyond the shipped core strings.

### Area 10 — Droplets

- Fifteen real local droplets arrive in a new **Settings › Droplets** pane, where each can be switched on, explored and opened. They include a phase timer, Open-Meteo weather, calculator, window snap, on-device transcription, an action ring, emoji picker, camera mirror, breather, battery list, teleprompter, text capture, an Obsidian vault append and a cache cleaner.
- Permissions are explained and asked only when you turn that droplet on. Obsidian reads and writes only inside the folder you pick; Cleaner never touches system files and asks before deleting. On macOS 14 the translation droplet says "Coming later — on-device Translation needs macOS 15" instead of pretending.

### Area 9 — Media

- The player's AirPlay button now opens a real output-device picker; the old route to Sound settings is still there. Lyrics are cached on disk with private permissions and read before the network, and plain lyrics show as timed "Unsynced" lines rather than nothing.
- YouTube Music in a browser and Spotify's true queue are marked "Coming later" with the reason — there is no public way to read another app's playback metadata here, and a real Spotify queue needs an account.

### Areas 7–8 — Capture studio and Meetings

- Screenshots now have an **Annotate** action with arrow, box, text, highlight, blur and pixelate, and copy/save/pin always writes to a fresh name. Capture Studio adds area/window capture and MP4 recording with a trim; Screen Recording is asked for only when you press Start, and straight-cut trimming is stated plainly. It is reachable from the Command Center screenshot tile.
- Meetings detects an active Zoom, Teams or browser Meet call from public window titles and shows the controls that can genuinely be driven; Webex and anything else say why they cannot be controlled. Call controls are opt-in and every action is an explicit click. The card opens from Command Center's connectivity tile.

### Area 6 — Command Center

- The menu-bar popup is now a tile board with three layouts and three pages. Tiles control playback and Stay Awake, show the real sound output and screenshot state, read display brightness, and open Pulse. Bluetooth status, adjusting brightness and timers say plainly why they cannot do more in this build rather than showing switches that do nothing.
- The Pulse tile opens the launcher when it is on, and otherwise points to Settings › Shortcuts.

### Area 5 — Live activities

- The closed notch can now show a landed download (file, size, destination), paired-device battery levels from public IOKit, a screen-recording indicator, and the Wi-Fi network name — each an opt-in switch in Settings › Live Activities. Wi-Fi asks for Location only when you turn it on, and says "Location access needed" if access is denied. Recording detection uses public signals and never offers to stop another app's capture.
- Keyboard-backlight brightness is marked "Coming later" because macOS does not expose it through a public API — there is no dead switch.
- Several activities now share the notch: one primary card plus up to three compact side pills.

### Area 4 — Tray upgrades

- Tray items can be pinned so retention never clears them (their protected copies stay too), and folders can be created, gathered into and pinned. Dropping a folder registers it as pinned and adds only its settled files.
- Shelf settings gains a File retention menu (1 day / 1 week / Forever), an optional island⇄floating-tray sync (off by default, paths and pins only — not a live drag bridge), and an optional "tracked files go to tray" switch. In-progress downloads are still ignored.

### Area 3 — File Transform

- A new **Transform** Quick Action opens a sheet of real file operations: zip/unzip and tar, compress an image or video towards a target size, resize and rotate, trim video, make an animated GIF, combine/split/compress PDFs, strip metadata (with a report of what was removed) and cut a subject out with Vision's foreground mask on macOS 14+.
- 7z and RAR are labelled "Coming later — install a 7z/RAR tool" when no extractor is present. Outputs always get fresh names and extractions go into new folders, so originals are never overwritten. Progress is shown throughout.

### Area 2 — Pulse launcher

- Pulse is a new opt-in, Spotlight-style panel. **⇧⌥Space** (configurable in Settings › Shortcuts) opens it; type to find apps, files, Settings panes, Clips, snippets and open windows, use ↑↓ then Return, and Escape to close. Nothing is registered until you switch Pulse on — no Accessibility permission is needed, and a hotkey conflict is explained in Settings rather than stolen.
- The search box also works as a calculator ("2(3+4)") and converts units ("10 km to mi"). Currency conversion uses a live keyless rate only when online, is labelled as such, and says so plainly when offline instead of inventing a number.
- Fixture benchmark: 400 candidates, 60 queries, 7.2 ms CPU p95 against a 50 ms budget.

### Area 1 — editable widget Home

- Home is now an editable board instead of a fixed six-tile grid. Each page holds up to four widgets; you can add, remove and reorder them (buttons or drag) and star any of them into a favourites bar. A page control appears when you have more than one page. Changes save as you make them.
- Existing installs migrate once to the same six tiles in the same order, so nothing you rely on moves on upgrade. A damaged saved layout falls back to that default.
- **Try it:** open the island (⌃⌥⌘D) → Home → **Edit**, then use the ✕ / ★ / arrows on a tile, or drag a tile onto another slot; the unplaced tiles appear along the bottom. **Done** exits.

## 2026-11-20

### Fixes

- Importing clips (or receiving a clip from another Mac) while Clips is at its entry limit no longer throws the new clips away and keeps the old ones; a sync-imported clip is no longer marked "seen" before it is lost.
- Opening Clips no longer deletes a just-copied clip that is larger than the size cap, together with its cached image.
- The closed notch responds to hover across its whole width again, including the clock, homework and running-agent wings.
- "Open island" from the menu, the Dock, a notification or the intro now reveals a notch you hid with a right-click; a notch hidden for a frontmost app stays hidden.
- An imported or old out-of-range "Shake sensitivity" value no longer traps when Settings › Basket opens.
- Exporting settings from a fresh install (or after Hard reset) now produces a file Import accepts.
- Text recognised from a screenshot no longer appears on — or is copied from — a newer screenshot's card if you take another while recognition is running.
- A long approval no longer counts twice: the wait is hands-on time only, a freshly approved agent is not mislabelled "Stuck", and a timed-out hook no longer drops the wait entirely.
- Browsing the Schedule to another week no longer blanks Home's "Now / Next" and "Later today".
- One malformed saved local homework task no longer erases all of them on relaunch.
- Repeated values in a saved Quick Action list no longer give the tile editor duplicate rows.

See `docs/bug-hunt-2026-11-20.md` for repro steps, PR links and measurements.

## 2026-11-18

### New

- The Basket can hand all of its files over at once: a "Drag all" chip on the header starts one drag carrying every file in the slot, and an optional per-slot "clear after drop" empties it when another app actually takes the files. A cancelled drag keeps everything.
- Clips keeps its storage bounded: a new Clipboard "Size cap" setting (50 MB by default, 0 = off) evicts the oldest unpinned clips once saved text and copied images pass it. Pinned clips stay, and a clip never evicts itself on arrival.
- Homework gets a "Tonight" filter — one tap narrows the list to what's due before midnight plus everything overdue — and rows due within a day show their time in amber so "due soon" is visible on the row itself.

### Fixes

- A note with one damaged saved field (an old value stored the wrong way) no longer disappears or loses its star, body and due date; the rest of the note survives.
- A value that cannot be saved no longer deletes a good note from disk.
- With Protect originals on, a file whose private copy failed (it was moved, unreadable, or the disk was full) now shows an amber-badged tile saying so, instead of silently vanishing from the Basket. Dropping it again retries the copy.
- A long-running command (a full test suite, for example) is no longer labelled "Stuck · quiet for Nm" while it runs: a running command emits no hook events, and both stuck clocks now know that.
- Hook status says "Needs repair" when an approval entry's timeout or matcher has been changed, instead of "Connected" for a card that would time out before you could answer.
- Disconnecting the hooks on a config that was installed by hand now succeeds instead of reporting failure after doing the work.
- Clips now prunes entries that aged out while the app was idle, instead of showing expired clips until the next copy.
- Image clips decode at the size the card shows, off the main thread; a full-resolution screenshot no longer stalls the page for every card that renders it, and the card's size pill still reports the original's true pixels.

### Diagnostics

- The clipboard and drop probe scripts now read their documented count/bytes arguments when pointed at an isolated review app, and the drop probe looks up the board under the key the review app actually writes.

### Follow-up pass (evening)

- When two agents ask for your approval at the same moment, both now get their own announcement on the closed notch (the second a few seconds later), instead of only the first. An approval that keeps waiting can remind you again after five minutes; launch stays quiet.
- Hand to… no longer offers to hand a Cursor or Copilot agent's work back to the same tool; the current agent is correctly left out of the list.
- A momentary failure reading StudyEnhanced's data (its database is busy) no longer blanks the revision card for a minute or drops your timetable for 20 seconds: the last good reading stays, and the next refresh retries at once instead of showing nothing or falling back to the calendar.
- Clipboard sync: if writing your clips to iCloud Drive fails (iCloud Drive off, disk full), Settings › Clipboard now shows a "Sync couldn't save" notice with what to check, instead of failing silently. It clears itself once a write succeeds.
- Hardening: a note with a damaged sort order can no longer pass that damage on to new notes.
- Build hygiene: the release build is warning-free again (a concurrency annotation on the size-cap settings key the last feature pass left).

## 2026-11-17

### Fixes

- Dropping several files on Clips or the Basket now keeps the order you dropped them in, and repeated files no longer shift position.
- Dropping several pieces of text into a note now keeps all of them in one note instead of losing some when items load out of order.
- Importing an old notes export where two notes share the same ID no longer makes one overwrite the other.
- A note typed with an invalid time such as "5:99pm" is rejected instead of being silently changed to a different time.
- A note like "film tonight 8:30" now reads the bare number as 20:30; an explicit "8pm" still means 8pm.
- If a launch folder's name contains shell characters such as `$()` or backticks, the diagnostic quotes it as text instead of trying to run it.
- A checkpoint whose first file name starts with a space keeps that exact name.
- A malformed saved shortcut (negative, oversized or broken parts) can no longer crash the app when it registers.
- Turning Stocks & Crypto off while a quote request is still running clears the loading state at once and ignores the late reply.
- If stock quotes load but crypto fails, or a quote comes back empty, the quotes you do have stay visible with a note that something is missing instead of a made-up price.
- A quote field that is a boolean or an out-of-range number is rejected instead of being shown as a price.
- Clearing the Basket while a protected copy is queued or in progress no longer lets that copy reappear; duplicate and failed copies are cleaned up.
- A clip from a synced Mac whose timestamp is older than expected (for example after a clock change) is imported once instead of being hidden forever or re-offered on every sync.
- If Spotify or Music takes over playback within the short volume-debounce window, the queued volume change is dropped instead of going to the app that lost playback.
- An instruction queued for an agent that then asks for approval is recorded once instead of twice.
- Clicking a button inside an open note no longer closes the island by making it lose focus.

### Improvements

- Agents rows now have a "Needs a look" section for stuck or failed agents, and a brief burst of work at the end of a long-idle agent no longer gets announced as "done".
- Approval keys stay inert while a detail sheet (session, launch or hand-off) is open, so closing the sheet cannot accidentally deny a request.
- Only the copy of the app that owns your history writes it at quit, so a second launch can no longer clear the running copy's data.
- Downloads still in progress are ignored by tracked folders, so a file is reported once, under its final name.
- A hidden island (hidden in an app or on an external display) no longer intercepts clicks.
- Playing Next keeps the right artwork when the playlist or the track at a position changes.

### Diagnostics

- A debug-only, opt-in trigger can time island opens along the same path the ⌃⌥⌘D shortcut uses. In a scripted 50-open run the median open was 0.22 ms and the 95th percentile 0.41 ms (first open 97.6 ms); this measures main-thread response, not a visible frame.
- The opt-in stall sampler caught one startup stall (~0.96 s, one-off dyld/SwiftUI warm-up) and one compositing stall (~0.24 s); a short scripted probe window added no new stalls (647 main-loop turns before and after).

### Known limits

- Physical drag between apps, real global hotkey presses, VoiceOver speech, Screen Recording and permission prompts, and signing/notarization are owner-checked only and were not exercised here. These are ad-hoc-signed local builds; Developer ID signing, notarization and automatic updates are not configured.

### Evening

- Opening the Audio Control and DockDoor details in Settings no longer reads Core Audio or the window list on the main thread, and the island's Home page no longer re-reads the sound output every time it redraws.
- The Lock screen switch in the Settings toolbar is now greyed out and marked Coming later, because nothing uses it yet. Audio output switching works; per-app volume and Wi-Fi network names stay Coming later.
- A homework item you ticked off stays ticked when the school timetable reloads, even if the timetable entry has no ID of its own.
- Going back to the week already on screen while a different week is still loading no longer swaps in the wrong week's events.
- A stuck agent row now says how long the agent has actually been quiet.
- Re-measured island opens on the installed build: 100 scripted opens, 95th percentile 1.7 ms to open and 9 ms until the first frame is committed; the very first (cold) open took 143 ms / 209 ms.

## Unreleased — after 1.0.0

- Turning off clipboard sync cancels queued work and ignores old downloads. A file write already in progress can still finish.
- System statistics refresh in the background and ignore late results. Network rates stay sensible when the system clock changes.
- Countdown timers accept safe durations up to 24 hours, show the remaining second correctly, and use fewer timer wakeups. Invalid lyric timestamps are ignored.
- Tray cleanup only removes private copy directories inside its own storage folder. Repeated files in one drop appear once.
- Invalid settings imports are rejected before any settings change.
- About now explains manual updates, optional iCloud sync and optional lyrics lookup. Inactive update and install-counter switches have been removed.
- Shared media controls have spoken labels and an adjustable playback position. Decorative waveforms and shared press effects respect Reduce Motion.
- Copying several files in Finder makes one clip. Copying it again or dragging it out brings back every file. Repeated files in one copy appear once.
- A clip with a missing file will not copy a partial set of files to the clipboard; it shows a notice that a file is missing.
- Dropping a file that is already in Clips keeps its pin, favorite and label.
- Clips and the notch have spoken labels on their buttons and cards, and the notch has clearer text contrast, fuller Home and empty pages, and a step timeline.
- Meeting links copied to Clips have an explicit Join action in their menu.
- Settings now says "Coming later" for the lock-screen player, per-app volume sliders and Wi-Fi network names instead of showing switches that do nothing.
- Scrutinising a screenshot no longer stalls the notch: folder scanning and image decoding happen away from the main thread.
- Optional diagnostics can capture what the main thread was doing during a stall (off by default; see docs/hang-analysis.md).
- Six Droplet Store entries now have detail sheets. AI Stats shows local agent time, step-ins and commits; Stocks & Crypto shows NVDA, GOOGL, BTC and ETH from public endpoints, off until you switch it on; Audio Control lets you switch the system output device; Thaw hides Droppy's own menu bar icons; DockDoor lists open windows; LocalSend opens Clips where "Nearby share" uses AirDrop. Per-app volume sliders, hiding other apps' menu bar icons, Dock-hover previews and the LocalSend peer protocol need private APIs or a whole new protocol, so those sheets say "not in this build" instead of pretending.

This is a local development build with an ad-hoc signature. Developer ID signing, notarization and automatic app updates are not configured. Existing installations are updated manually; this work does not replace the installed app. See GAP_ANALYSIS.md for remaining features and validation limits.

Pending PRs: isolated offscreen app-shell review; native Quick Look and sharing for tray/file clips, with Space-to-preview on focused tray drag surfaces.
