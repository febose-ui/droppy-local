# Pass 22 — homework updates live, smoother lists, Schedule and Notes polish (2026-12-04)

Owner brief: make sure the homework updates with Droppy, make the app smoother with better animations, and make the Notes and Schedule areas a bit better. Worked in the main checkout on `main` `63f4af3`; the uncommitted pass 18–21 AI Stats work was left untouched.

## 1. Homework follows StudyEnhanced within seconds

Before: the open island polled the timetable every 30 s, but two throttles stacked on top of that (`TimetableSource.reloadIfNeeded` kept a 20 s cache and `CalendarService.load` skipped a same-range reload for 20 s), and the closed island checked only every 5 minutes. New homework could take ~50 s to show while open and minutes while closed.

Now the source is change-driven (`Services/TimetableSource.swift`):

- `storageSignature()` stats each StudyEnhanced `localstorage.sqlite3` and its `-wal` (WebKit writes the WAL first). A stat is microseconds; the `sqlite3` read it can skip is not.
- Unchanged store: trusted for at least 120 s (`unchangedRecheck`, a safety net). Changed store: reread after a 2 s gap (`changedReloadGap`) however large `maxAge` is, so a burst of WebKit writes is one read.
- A failed read (locked or damaged file) still retries immediately and never records a signature.
- `generation` counts successful reads; `readCount` counts `sqlite3` runs (for tests). `init(storagePaths:changedReloadGap:)` makes the gap injectable.
- `CalendarService.load` asks the source to look first, then lifts its own 20 s skip whenever `generation` differs from the one it last published (`publishedGeneration`). A first design compared "has the store changed?" inside `load`, but `refreshIfAuthorized` had already reloaded the source by then and the answer was always no; the throttle test caught that, and fails if the generation check is removed.
- `NotchHUDView`: poll every 5 s while open (`calendarPollSeconds`), every 60 s while closed (`closedCalendarPollSeconds`), and refresh on landing on Schedule or Homework. Polls are file stats unless something was written.

Homework is still read-only from StudyEnhanced; ticks stay local (`homeworkDone.v1`).

## 2. Smoother, with one set of motion

`Design/ListMotion.swift` (new): `ListMotion.spring` / `.quick`, a `row` transition (fade + 5 pt slide in, fade + shrink out), `fade`, `slide(forward:)` and `.listMotion(value:)`, which animates a list keyed on its row ids and drops to nothing under Reduce Motion. Background refreshes aren't inside `withAnimation`, so without this homework appeared and vanished with a pop.

- Homework: rows and headers transition; the list animates on its id set; counts use `numericText`; hover eases.
- Schedule: days slide in from the side they lie on (the direction is set one turn before the move, because a leaving view keeps the transition it was last drawn with); rows ease in and out as a refresh or a chip changes them; the Now progress bar glides; next/over highlights fade.
- Notes: rows and sections transition; `mutate` uses the shared spring and respects Reduce Motion; section counts use `numericText`.
- Header: `TagPill` is one line (`lineLimit(1)` + `fixedSize`) and `IslandPageTemplate` gives the trailing chips layout priority, so a crowded Homework header truncates its subtitle instead of wrapping "9 overdue" onto two lines.

## 3. Schedule

- A day with nothing timetabled offers "Next: Tomorrow · from 8:30" (or the weekday), one tap away. Tutor Time doesn't count as the start.
- After the last lesson of a school day, a "Done for today" strip names tomorrow's (or Monday's) first lesson and jumps to it.
- `CalendarService.lookahead` holds the week after today whatever range is browsed (timetable only; EventKit isn't queried a second time), so both of the above work on a Friday evening or a weekend. `nextSchoolDay(after:)` uses the browsed range and the lookahead (it previously had no callers).
- A long day opens scrolled to the lesson you're in or about to be in.
- The category chip is held by `IslandTodayView`, so it survives stepping to another day now that the day list is replaced per day.

## 4. Notes

- To do groups by when it's due, Overdue / Today / Upcoming / Anytime (`NoteDue.group` / `NoteDue.groups`, pure and order-preserving), only when more than one group has notes; a short undated list keeps its plain "To do". Drag-to-reorder is unchanged (it only ever applied within undated notes).
- Done shows the latest 3 with "Show N more" / "Show less" (`NoteDue.doneShownByDefault`); searching or filtering shows all, and arrow-key navigation skips hidden notes.

## Also

- Homework section headers (Overdue, This week, Later…) were never localised; they now go through `L10n`. Nine catalog keys added with pt-PT (`Overdue`, `This week`, `Later`, `Upcoming`, `Anytime`, `Show %lld more`, `Show less`, `Next: %@ · from %@`, `Go to %@`).
- `SnapshotRenderer` gets a `today-done-for-today.png` fixture.

## Verification

- `swift test` (debug) and `swift test -c release`: **831 tests, 1 skipped, 0 failures** (on the working tree that also held the uncommitted pass 18–21 work), zero warnings (baseline was 820; 11 new in `Tests/DroppyAppTests/Pass22HomeworkFreshnessTests.swift`).
- The release run caught the new snapshot fixture tripping `testNoHardCodedUserFacingLiterals`; fixed by building it from a tuple array like the other fixtures.
- `scripts/bundle.sh` (release) built `build/Droppy Local.app`; `codesign --verify --strict` passes. Not installed to `/Applications` and not relaunched.
- Offscreen snapshots reviewed in `/tmp/droppy-pass22`: `notch-notes`, `notch-homework`, `notch-agents` (header change), `today-after-school` (empty-day button), `today-categories`, `today-done-for-today`.
- Not exercised: the animations themselves (slide direction, row transitions) in the live app, and a real StudyEnhanced write end to end. Both need a human running the installed copy.

## Open

- Not installed: run `scripts/install.sh release` to try it in the real island.
- `NoteDue.label` still returns English strings ("Overdue", "Today 17:00"); unchanged here.
- With the closed pill polling every 60 s instead of 300 s, EventKit-only users (no StudyEnhanced) pay one EventKit query a minute while closed; timetable users pay file stats only.
