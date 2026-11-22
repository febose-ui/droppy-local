# Pass 10 — 2026-11-22 (extended marathon)

## Base and inputs

- **Starting SHA:** `a6ccdb7` (tip of `pass9/plan-2026-11-22`, PR #56 — left open and untouched).
- **Branch/worktree:** `pass10/plan-2026-11-22` at `/Users/ops/droppy-pass10`, solo pass, no subagents.
- **Scope:** a phased daily-use hardening marathon — baseline re-verify, optional live checks, island/idle, capture/clips/notes, basket/delivery, launcher/media, settings/i18n, lifetime/leak hunt, scratch-bundle smoke. "Coming later" and out-of-scope items stayed skipped.

## Phase 1 — baseline re-verified

- **Debug:** 790 tests, 1 skipped, 0 failures, zero warnings — matches pass 9.
- **Release:** 790 tests, 1 skipped, 0 failures, zero warnings — matches pass 9.
- **Catalog:** 1526 keys, 0 missing pt-PT (also pinned by `LocalizationTests` inside the suite).

## Phase 2 — live checks: not possible on this host

- `system_profiler` reports **one display** — no second screen, so the pass-9 edge pick stays fixture-pinned (bottom-row/rightmost-column opens on a real second display unverified live).
- Only **built-in audio** (MacBook Air Mic + Speakers) — no pluggable device to hop, so the pass-8 `AudioDeviceWatch` swap stays contract-pinned.
- Not blocking; both live checks remain listed under "Still left".

## Phase 3 — island / pill / idle / hangs

- **Fixed (`71eb173`): parked top-edge pointer delayed the island open up to 30 s.**
  `pointerMoved`'s `isNear` used `.contains` on the hot zone — `CGRect.contains` excludes the top/right edges, so a pointer resting at the exact top of the screen (where hover-to-open lives) counted as *far*, kept the 30 s idle tick and completed its dwell only when that fired. Mouse-move events masked it while moving; only a stationary pointer hit the delay.
- **Same commit, same class in capture:** the overlay's key-panel pick and `WindowPickerFilter.topmost` used `frame.contains` — a click on a panel's or window's right/bottom edge hit the surface behind. All four sites now use the inclusive `pointerHolds`; the picker edge is pinned by `testPickerTopmostIncludesTheRightAndBottomEdges`.
- **Swept clean:** `NotchPanel` (monitors removed on close/deinit, NapGate released, vacated-area grace, hold-to-reveal, hide-for-app, external-display hiding), `NotchPanel+Pointer` rest, `Responsiveness` (`BackgroundTicker` cancels, `NapGate` balanced, `MainThreadWatchdog`), the timer inventory — 5 s display sync, 60 s away watch (15 s tolerance), 0.25 s brightness sampler (documented, gated), per-droplet tickers — all deliberate with no idle-cadence defects.

## Phase 4 — capture / clipboard / notes / homework

- The capture pick fixes from phase 3 live here too (`CaptureOverlayController` key-panel + confirm picks, `WindowPickerFilter.topmost`).
- **Swept clean:** `ClipboardCaptureReader` (change-count re-verified after every read, rich-text path), `RichTextClipboard` (script/img stripping, `javascript:` and remote-image link removal, byte/char/RTF caps), `ClipboardEncryption` (AES-256-GCM, Keychain `ThisDeviceOnly`, duplicate-add race), `ClipImporters` (BOM, quoted-multiline CSV, read-only sqlite + timeout), `NoteCapture`/`NoteDates`/`NoteReminders`/`NoteDue` (roll-week, evening hint, overlapping spans, snooze math, focus check, debounced replan), `ScreenRecorder` (permission → resolve → launch order, writer/session lifecycle, trim clamp), `CaptureCoordinator` (cancel vs failed kept honest).

## Phase 5 — basket / files / delivery

- **Swept clean:** `DroppyURLRouter` (strict parse — scheme/user/port/fragment guards, allowed tab list, file/text caps, `add/tray` file-only check) + `DroppyURLActionHandler` (tray goes to Basket since Pass 1), `BasketDelivery` (dedupe on `source ?? path`, failed-copy placeholders don't block retry, persisted-slot fallback without the controller), `MCPApprovalController` (a replaced pending request is *denied*, never left hanging), `MCPLoopbackListener` (127.0.0.1-only bind, ephemeral port, per-launch token inside `MCPEngine`, 8-client cap, request byte cap, drain-before-wait), `TrackedFolders` (generation-guarded sources, settled-name filter, dirty re-check).
- Live delivery smoke is deferred to phase 9's scratch bundle.

## Phase 6 — launcher / shortcuts / droplets / media

- **Swept clean:** `LauncherCenter` (generation-guarded search merges local + file hits without stealing selection, NBSP-default hotkey migration, recorder suspend/resume, honest `.alreadyTaken` refusal note), `LauncherEvaluator` arithmetic/conversion tokenizer (checked in pass 2's e2e), `TimerDropletService` (endDate countdown can't drift, clamps, pure phase logic), `HotKeyCenter`/`HotKeyAdvisor` (pass 9), `MediaScriptRunner` (pass 8), NowPlaying poll (pass 6). Spotify "true queue" stays a Coming-later skip.

## Phase 7 — settings / transfer / i18n

- `SettingsModel.matches` folds case + diacritics on raw and localized titles/keywords (pass 5 hardening); `SettingsTransfer` decodes and plist-validates the whole import before touching one preference, then re-applies the language immediately.
- **pt-PT catalog:** 1526 keys, 0 missing (phase 1).

## Phase 8 — lifetime / leak / crash hunt

- Same-class greps as passes 6 + 8: every `addObserver` either stores its token (removed in deinit/`stop`) or uses the selector form that `removeObserver(self)` covers; `Timer`s invalidate; `DispatchSource`s cancel; both SQLite handles close in `deinit` (`NotesDatabase` keeps the pass-6 no-self-sync fix; `LapRecorder` is an actor so its `deinit` has no queue hazard); `IOPMAssertionRelease` paired; CoreAudio listeners swapped not stacked (pass 8). Nothing reproducible left.

## Phase 9 — release scratch-bundle smoke

- `scripts/bundle.sh release`: zero warnings. Scratch copy at `/tmp/droppy-pass10-smoke/Droppy P10.app`, bundle id `local.febose.droppy.p10smoke`, launched via `open --env` (a shell-owned launch dies with the exec session) with `DROPPY_OPEN_PROBE=1 DROPPY_VALIDATION_LOG=…`.
- **Island open** (100 Darwin posts → the real `performShortcut(.toggleIsland)` path, 51 opens):
  - trigger → `island-opened`: p50 **0.53 ms**, p95 **1.32 ms**
  - trigger → `island-open-committed`: p50 **7.55 ms**, p95 **10.81 ms** (max 90.14 ms was the cold first open) — target p95 < 100 ms: **PASS**, comfortably inside pass 2's committed ~3 ms territory once warm.
- **Idle** (`idle-sample`, 60 s, island closed): ~**0.02 % CPU**, ~6.2 interrupt wakeups/s, ~1.4 pkg idle wakeups/s, footprint 34.5 MiB.
- **URL delivery:** `droppy-local://add/tray?url=file:///tmp/droppy-pass10-smoke/probe-file.txt` via `open location` to the scratch bundle id parked the file in `basket.slot0.v1` of the `local.febose.droppy.p10smoke` domain — end-to-end router → handler → `BasketDelivery` → `ShelfTrayStore` verified live. (Installed app's domain untouched.)

## Final verification

- **Debug:** 791 tests, 1 skipped, 0 failures, zero warnings (790 + the picker-edge test).
- **Release:** 791 tests, 1 skipped, 0 failures, zero warnings.
- Pulse e2e p95 incl. dwell: 132.47 ms debug / 142.56 ms release; dwell bypassed 9.35 ms wall / 8.27 ms; query p95 2.667 ms / 1.489 ms — in line with pass 9 (134/124 ms, 10.21/5.92, 2.606/1.528).

## Commits

- `71eb173` — `Pass 10: count pointer edges in the near-tick and capture picks too` (`NotchPanel+Pointer` isNear, `CaptureOverlayController` panel + confirm picks, `WindowPickerFilter.topmost`, picker edge test).

## Still open

- PRs #43–#56 + this pass's PR remain for the owner; nothing merged.
- `/Applications/Droppy Local.app` is still the pass-2 build; this pass's checks ran on a scratch bundle.
- Pass 9's display-edge pick and Pass 8's listener swap stay fixture-pinned — no second display, no swappable audio device on this host.
- "Coming later" list unchanged.
