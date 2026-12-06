# Pass 24 — Liquid Glass island, homework straight from Canvas, a livelier pill (2026-12-05)

Branch `pass22-23/on-latest` (worktree `.worktrees/pass22-23-latest`), on top of `7f465f5`. Owner brief: make the island liquid glass, almost transparent; make it better and more helpful day to day; fix bugs; homework "is not updating every time".

## Homework was days behind Canvas (root cause)

Droppy read homework only from StudyEnhanced's WebKit store (`cadence_curated_schedule_v11`). StudyEnhanced copies the Canvas feed into that store **only when its calendar page loads** (`fetch("http://127.0.0.1:8791/canvas.json")` on mount, then `[...nonCanvas, ...feed]`). The Canvas sync process (`~/studyenhanced-app/canvas-sync/canvas_sync.py`) meanwhile refetches every two hours and writes `~/.config/studyenhanced/canvas-cache.json` atomically.

On 2026-12-05 the store was last written 2026-12-03 11:44 (a manual timetable edit), while the cache had been fetched at 10:06 that morning with 11 assignments. The island showed "Home Learning T1W9" and 8 overdue; Canvas had T1W12/T1W13, "Homework - 5", a Topic 4 test, and had moved the Team Project draft from 7 to 9 December.

Fix: `Services/CanvasFeedCache.swift` reads that cache (read-only). `TimetableSource` merges it with StudyEnhanced's own rule: every `canvas:` entry in the store is replaced by the feed's. The cache's size and mtime join the store's change signature, so a new fetch shows within the 2 s changed-store gap. Demo feeds (`demo: true`) and malformed/missing caches are ignored and the store stands. Tests inject `storagePaths` and so never read the owner's real cache unless given a path. The assignment description (`notes`) now rides along on `CalendarEntry.notes`.

## Liquid Glass

- `IslandFinish.liquid` is the default. Everyone (including the 2026-11-11 forced move to Black) is moved to it once under `islandFinish.liquidDefault.v1`; a later choice in Settings sticks.
- `GlassBackdrop` is now AppKit's Liquid Glass (`NSGlassEffectView`, regular style, dark appearance) on macOS 26, falling back to the behind-window `NSVisualEffectView` on 14–15. The open panel and the page bar each sit on it. The page bar is its own floating glass capsule.
- The Liquid melt: solid black across the camera housing, then eased to a 0.2 black lip within 13 % of the panel height. The rest is glass dimmed just enough for white text on a white page. Dynamic Glass, Charcoal and Black are unchanged for anyone who wants more ink.
- A `GlassRim` gradient stroke replaces the flat hairline (light on the shoulders and lip). The Music page's volume ruler is a recessed glass pane (black 0.26) instead of an 85 %-opaque slab.
- `easedStops` is written from the lip up, so its last sample is exactly the lip (the old form could end a hair under it and upturn).

### Reviewing the glass without a screen recording

`DROPPY_SNAPSHOT_WALLPAPER=<image>` makes the snapshot renderer lay the top-centre slice of that wallpaper (at 1512 pt desktop scale) under every render. Every glass surface then draws the same slice, frosted in Core Image (`cacheDisplay` skips Core Animation filters, so a SwiftUI `.blur` never shows) and dimmed 0.28. This is an approximation of `NSGlassEffectView`, not a capture: the live refraction, edge lensing and adaptive tint can only be judged on the real display. Reviewed renders: `/tmp/p24-own3` (owner's dotted-map wallpaper), `/tmp/p24-silver3` (iMac Silver, the light worst case), `/tmp/p24-sonoma`.

## Livelier, more helpful

- **Closed pill:** the school wing reads the lesson you're in with minutes left and a ring that fills through the lesson (`LessonProgressDot`), or counts down to the next lesson within the hour ("Geography in 8m"), then falls back to its clock time. The countdown never truncates; the title gives way, and drops out beside the homework badge. Built on `PillSchedule` / `CalendarService.pillSchedule(now:)`.
- **Schedule on a free day:** instead of an icon and a "Next: Monday" button, a preview card of the next school day: up to five lessons with time, subject colour and room, "+N more", and the homework due that day. A tap goes there.
- **Homework rows:** click the title to open Canvas's brief for that assignment (what to do, which exercises) with **Open in Canvas**; also in the row's context menu. Due labels say "Yesterday", and put a date ("Tue, Dec 1") on anything outside this week, because overdue work stays listed for 30 days.

## Bugs fixed (from an independent read-only audit, each re-verified in code before fixing)

1. **Homework quick-add lost typed text:** the composer never set `island.isEditingText`, so the island could collapse mid-typing and unmount the draft. Now it does, like every other field.
2. **Agent controls on the pill opened the island:** the hover dead zone over the agent chevron was off whenever music played or charging showed, though the pill keeps agents on the left wing in both cases. The dead zone now follows the pill's own rule (no pending approval, no Live Activity).
3. **Pill showed Tutor Time and past start times:** fixed by the `PillSchedule` wing above.
4. **Tonight filter said "Everything is done — nice."** with work still due this week. It now says "Nothing left for tonight."
5. **Homework tab badge on clock-change days** used `startOfDay + 86 400`; now `HomeworkBoard.tonight` (calendar days).
6. **Ambiguous due weekdays:** see the date rule above.
7. **Quick-add ate "sun", "sat", "wed"** as days ("Read sun and planets sheet" became "Read and planets sheet", due Sunday). As in Notes, they now count only at the end, before #tags, or after "on".

Not fixed, recorded: with the timetable unavailable (Apple Calendar fallback only), recurring EventKit occurrences share an id and `nextSchoolDay` has no look-ahead. The owner uses the StudyEnhanced timetable, so this path is cold.

## Verification

- `swift test`: **948 tests, 1 skipped, 0 failures**, zero warnings (927 before; +9 `Pass24CanvasFeedTests`, +12 `Pass24IslandTests`).
- `swift test -c release`: **948 tests, 1 skipped, 0 failures**, zero warnings.
- `scripts/bundle.sh release` built; `codesign --verify --strict` valid.
- `scripts/review-isolated.sh release 10`: ready in 27 ms, empty `app.log`, idle CPU 0.002 %, 27 MiB footprint; the isolated preferences show the one-time move to `liquid`. The installed app (PID 30915) was not touched.
- 13 new catalog keys with pt-PT values (catalog round-trip is byte-identical apart from the additions).
- Snapshots reviewed on three wallpapers (above).

Not verified: the live `NSGlassEffectView` on the real display (this shell has no Screen Recording permission), the pill countdown during an actual lesson, and hover/typing behaviour by hand.
