# Pass 23 — Home removed, Music is the one page (2026-12-04)

Owner brief: "remove home page and just keep music on one page". Worked in the main checkout on `main` `63f4af3`, on top of the uncommitted pass 22 tree; the pass 18–21 AI Stats work was left untouched.

## What was there

Two music-ish pages existed. The pager's **Home** (`ShelfPage.nowPlaying`, `ShelfHomePage`) was the player with a day strip (lesson, homework, agents, notes, clips, Mac) and a "Later today" agenda under it. A second **Music** tab (`Tab.home`, `IslandMusicPanel`) was reached only through Home's artwork and held the volume ruler, the output picker and a greeting with an overview grid of widgets (editable through `HomeWidgetLayout`).

## What it is now

One page, Music (`ShelfMusicPage`, the shelf's only page, pager item "Music" with a music-note icon, first after Agents):

- artwork (64 pt), title, artist and where it's playing ("Playing in Spotify", "Paused · Music"), the waveform;
- scrubber (drag, VoiceOver and ←/→ as before);
- queue button, transport, output menu. The menu lists the output devices and "Choose audio output", which opens the in-island picker (`OutputPickerSheet`) that only the old Music tab could reach;
- the volume ruler (moved here from the old Music tab);
- under it, Playing Next while the queue is open, otherwise the lyric being sung (with the "not synced" note) and the browser/queue caveat lines; the permission recovery row appears when media access is denied.

Removed: `Tab.home`, `IslandMusicPanel` (greeting, overview), `HomeDayStrip` and its blocks, `HomeAgenda`, `HomeOverviewGrid`, `HomeClipsSource`, `HomeWidgetLayout`, `HomeLayoutStore` and their tests (`HomeLayoutTests`, `HomeOverviewTests`: 18 tests). `IslandVolumeSlider` and `MediaRecoveryRow` live on in `Views/MusicControls.swift`. `ShelfMetrics.homeTop` is now `musicTop`. The saved widget layout keys (`settings.home.widgetLayout.v1`) are simply no longer read.

Links: the store pane's Apple Music / Spotify integrations open the Music page, and `droppy-local://open/page?tab=home` or `tab=music` open it too (`DroppyURLRouter.tabAliases`), so older links keep working.

## Polish (same day, "improve it")

- Balanced layout: the gaps share the spare height, so a closed queue is no longer top-heavy; the artwork is 100 pt and steps down to 64 pt (with the title) while Playing Next is open so the queue gets the room (three rows fit).
- The artwork's colour lights the top of the page (`RadialGradient`, fades between tracks, dimmer when paused). A new track slides its title in; paused artwork settles back (scale/opacity). All of it off under Reduce Motion.
- Scrubber: an 18 pt hit target (the bar was 5 pt), the bar grows under the pointer, dragging moves the bar and both times live and the seek happens on release, and between polls the bar glides instead of stepping each second. `MusicScrub.fraction` keeps a drag that leaves the bar on 0...1.
- A second pass anchored the controls to the foot when the queue is closed (see Decisions); `SettingsTests` now also checks the closed layout fits without a notch.
- A first render had the waveform's `maxHeight: .infinity` stretching the whole player row and pushing the artwork down the page; caught in the snapshot and fixed.

## Porting onto the newest line

`main` (`63f4af3`) is far behind the real line of development: the stacked PRs #69–#88 and the local `dot/*` branches (newest `e054673`, Dec 1) were never merged into it. This work was committed over `main` (803 tests, clean) and then ported onto `e054673` (927 tests, debug and release, 0 failures). Conflicts and how they went:

- The newer line added a **Files** page (`Tab.files`); it is kept, only `home` goes.
- Its swipe journey Music → Files → Clips used `Tab.home` as Music. Music is now the shelf's page, so `IslandSwipeOrder.tabs` is `[.shelf, .files, .clipboard]`, `ShelfPanel` treats the Music page (no pager id) as the `shelf` tab for swiping, and `onOpenTab` is restored on `ShelfPanel`/`NotchHUDView`.
- Its source-reading guards on the old Music panel (28 pt hit targets, Core Audio reads off the main actor) now point at `ShelfMusicPage`: 38×32 / 34×32 controls, an 18 pt scrubber, and `AudioOutput.snapshotOffMain()`.
- Its small edits to the deleted Home files (output name off-main, bigger tap target, Home-grid tweaks and tests) are dropped with them.

## Decisions worth knowing

- With the **Shelf** setting off there is no Music page. Before, the second Music tab still appeared then. Home and the shelf were the same switch, and Music is now the shelf's page; say if Music should stay available with the shelf off.
- With the queue closed, the scrubber, controls and volume sit at the foot of the page, the artwork leads (134 pt, 64 pt when Playing Next opens) and the room between is the lyric's; with no lyric it is a ~100 pt gap, not a void at the bottom. The controls keep one place in the stack, so they glide up when the queue opens. A queue preview was considered and rejected: it exists for Apple Music only and costs an AppleScript run plus artwork temp files per track.

## Verification

- `swift test` and `swift test -c release`: **803 tests, 1 skipped, 0 failures**, zero warnings, on a clean checkout of this branch off `main` `63f4af3` (818 on the working tree that also held the uncommitted pass 18–21 work, where 831 before: −18 deleted Home tests, +5 in `Pass23MusicPageTests`).
- `scripts/bundle.sh` (release) built `build/Droppy Local.app`; `codesign --verify --strict` passes. Not installed and not relaunched.
- Snapshots reviewed in `/tmp/droppy-pass23b`: `notch-shelf-music.png` and `notch-shelf-queue.png` (renamed from `notch-shelf-home.png`).
- `scripts/review-isolated.sh release 10` (isolated, offscreen shell with fake homes; the installed copy was not touched): ready in 347 ms, empty `app.log`, idle CPU 0.002 %, 23.5 MiB footprint, 3.2 wakeups/s. This runs the pass 22 and 23 code (5 s timetable poll, Music page) without errors; it does not show the pages on screen.
- Measured on this Mac: StudyEnhanced's WebKit folder has 16 entries, so the per-poll `databasePaths()` walk added in pass 22 costs nothing worth caching.
- Not exercised: the live player (play/pause, seeking, the output menu and picker) against a real Music or Spotify session.
