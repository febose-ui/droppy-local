import XCTest
@testable import DroppyApp

/// Pass 24: Liquid Glass by default, a live school-day wing on the closed
/// pill, and the island bugs found in the same pass.
@MainActor
final class Pass24IslandTests: XCTestCase {
    private func entry(_ title: String, _ start: Date, minutes: Double = 60, category: String = "sch-maths") -> CalendarEntry {
        CalendarEntry(id: title, title: title, start: start, end: start.addingTimeInterval(minutes * 60),
                      isAllDay: false, calendarName: "School", colorHex: "#8B5CF6", location: nil, category: category)
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/\(path)"), encoding: .utf8)
    }

    // MARK: Finish

    func testLiquidGlassIsTheDefaultAndAnEarlierBlackIsMovedOnce() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        // The 2026-11-11 migration left this Mac on Black.
        defaults.set(true, forKey: "islandFinish.blackDefault.v1")
        defaults.set(IslandFinish.solid.rawValue, forKey: "islandFinish")
        let store = DroppyStore(defaults: defaults)
        XCTAssertEqual(store.finish, .liquid)
        // A choice made afterwards sticks across launches.
        store.finish = .solid
        XCTAssertEqual(DroppyStore(defaults: defaults).finish, .solid)
    }

    func testFreshInstallOpensOnLiquidGlass() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(DroppyStore(defaults: defaults).finish, .liquid)
    }

    func testLiquidMeltsWithinAShortStretchUnderTheNotch() {
        let stops = IslandFinish.liquid.blackStops(topInset: 32, height: 262)
        let notch = 32.0 / 262.0
        XCTAssertEqual(stops.last?.opacity, 0.2, "ends exactly on the lip, no upturn")
        // Fully melted a short way under the notch: the rest is glass.
        let melted = stops.first { $0.opacity <= 0.2001 }
        XCTAssertNotNil(melted)
        XCTAssertLessThanOrEqual(Double(melted!.location), notch + 0.14)
    }

    // MARK: Closed pill school wing

    func testPillShowsTheLessonYouAreInWithTimeLeft() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let maths = entry("Maths", now.addingTimeInterval(-45 * 60))
        let state = PillSchedule(current: maths, next: nil, now: now)
        guard case .inLesson(let lesson, let progress, let left) = state else { return XCTFail("\(state)") }
        XCTAssertEqual(lesson.title, "Maths")
        XCTAssertEqual(progress, 0.75, accuracy: 0.001)
        XCTAssertEqual(left, 15 * 60, accuracy: 0.5)
        XCTAssertEqual(state.shortText, "15m left")
        XCTAssertEqual(state.longText, "Maths \u{00B7} 15m", "not the start time that has already passed")
    }

    func testNextLessonCountsDownWithinTheHourThenShowsItsTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let soon = PillSchedule(current: nil, next: entry("Geography", now.addingTimeInterval(8 * 60)), now: now)
        XCTAssertEqual(soon.shortText, "in 8m")
        XCTAssertEqual(soon.longText, "Geography in 8m")
        let later = PillSchedule(current: nil, next: entry("Geography", now.addingTimeInterval(3 * 3600)), now: now)
        guard case .upcoming(_, let startsIn) = later else { return XCTFail() }
        XCTAssertNil(startsIn, "more than an hour away reads as a clock time")
        XCTAssertEqual(PillSchedule(current: nil, next: nil, now: now), .none)
    }

    func testPillWingSkipsTutorTimeAndTheLessonAlreadyUnderway() throws {
        let calendar = CalendarService()
        let start = Calendar.current.startOfDay(for: Date())
        let at = { (hour: Double) in start.addingTimeInterval(hour * 3600) }
        calendar.seedForPreview([
            entry("Tutor Time", at(8), minutes: 20, category: "sch-tutor-time"),
            entry("Maths", at(9.5)),
            entry("Geography", at(11)),
        ])
        // Before school: the first real lesson, not registration.
        XCTAssertEqual(calendar.pillSchedule(now: at(7.9)).entry?.title, "Maths")
        // 10:15 inside a 9:30 lesson: that lesson, as in progress.
        guard case .inLesson(let lesson, _, _) = calendar.pillSchedule(now: at(10.25)) else { return XCTFail() }
        XCTAssertEqual(lesson.title, "Maths")
    }

    // MARK: Homework

    func testDueLabelsDateAnythingOutsideThisWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 10))!
        let lastWeek = calendar.date(byAdding: .day, value: -8, to: now)!
        let nextWeek = calendar.date(byAdding: .day, value: 9, to: now)!
        let thisWeek = calendar.date(byAdding: .day, value: 3, to: now)!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        XCTAssertTrue(islandDueLabel(lastWeek, now: now, calendar: calendar).contains("27"), "a past Friday says which one")
        XCTAssertTrue(islandDueLabel(nextWeek, now: now, calendar: calendar).contains("14"))
        XCTAssertFalse(islandDueLabel(thisWeek, now: now, calendar: calendar).contains("8"), "this week keeps weekday and time")
        XCTAssertTrue(islandDueLabel(yesterday, now: now, calendar: calendar).hasPrefix("Yesterday"))
    }

    func testQuickAddKeepsOrdinaryWordsThatAreAlsoDayNames() {
        let now = Date()
        XCTAssertEqual(HomeworkBoard.parseQuickAdd("Read sun and planets sheet", now: now)?.title, "Read sun and planets sheet")
        XCTAssertEqual(HomeworkBoard.parseQuickAdd("Sat notes summary #Geography", now: now)?.title, "Sat notes summary")
        // Still a day at the end, before tags, or after "on".
        let calendar = Calendar.current
        for text in ["Essay plan sat", "Essay plan sat #Geography", "Essay on sat"] {
            let task = HomeworkBoard.parseQuickAdd(text, now: now)
            XCTAssertEqual(calendar.component(.weekday, from: task!.due), 7, text)
        }
    }

    func testNextDayPreviewLeavesOutBreaksAndRegistration() {
        let start = Date()
        let lessons = IslandDayList.previewLessons([
            entry("Tutor", start, category: "sch-tutor-time"), entry("CS", start, category: "sch-computer-science"),
            entry("Break", start, category: "sch-break"), entry("Lunch", start, category: "sch-lunch"),
            entry("Free", start, category: "sch-free"),
        ])
        XCTAssertEqual(lessons.map(\.title), ["CS", "Free"])
    }

    // MARK: Source guards for UI wiring that has no headless hook

    func testHomeworkComposerHoldsTheIslandOpenWhileTyping() throws {
        let view = try source("Views/IslandHomeworkView.swift")
        XCTAssertTrue(view.contains(".onChange(of: composing) { _, focused in island.isEditingText = focused }"))
        XCTAssertTrue(view.contains(".onDisappear { island.isEditingText = false }"))
    }

    func testAgentControlDeadZoneFollowsThePillNotTheMusic() throws {
        let pointer = try source("Windows/NotchPanel+Pointer.swift")
        let start = try XCTUnwrap(pointer.range(of: "Agent actions are an interactive control"))
        let block = String(pointer[start.lowerBound...].prefix(900))
        XCTAssertFalse(block.contains("isPlaying"), "music moves to the right wing while agents work")
        XCTAssertFalse(block.contains("isChargingHUDActive"))
        XCTAssertTrue(block.contains("AgentHub.shared.pending.isEmpty"), "an approval takes the wing instead")
    }

    func testHomeworkBadgeUsesCalendarDays() throws {
        let hud = try source("Views/NotchHUDView.swift")
        let shelf = try source("Views/Shelf/ShelfPanel.swift")
        XCTAssertFalse(hud.contains("addingTimeInterval(86_400)"))
        XCTAssertFalse(shelf.contains("addingTimeInterval(86_400)"))
        XCTAssertTrue(
            hud.contains("HomeworkBoard.tonight(pendingHomework")
                || shelf.contains("HomeworkBoard.hasTonight(pending")
        )
    }
}
