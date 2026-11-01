# Agent board

## Claims

| Agent | Claimed at | Files | Work |
| --- | --- | --- | --- |
| Claude-type | 2026-10-30 13:19 | Sources/DroppyApp/** (views, design), Package.swift, Resources/Fonts, AGENTS.md | Typography: Inter/Inter Tight + type scale |

## Handoff log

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
