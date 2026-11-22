import Foundation
import XCTest
@testable import DroppyApp

/// Round 4 narrow bug hunt: confirmed defects in calendar refresh ordering,
/// timetable identity and the agents board. All fixtures are temporary; no
/// preference domain outside TestDefaults and no real agent data is touched.
@MainActor
final class BugHuntRound4Tests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() async throws {
        TestDefaults.removeAll()
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories.removeAll()
        try await super.tearDown()
    }

    // MARK: Fixtures

    private func makeTimetable(_ items: [[String: Any]]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyBugHunt4-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        let data = try JSONSerialization.data(withJSONObject: items)
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [
            database.path,
            "CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');",
        ]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return database
    }

    private func item(id: String? = nil, date: String, start: String, end: String, category: String, title: String) -> [String: Any] {
        var value: [String: Any] = [
            "date": date, "startTime": start, "endTime": end,
            "category": category, "title": title,
        ]
        if let id { value["id"] = id }
        return value
    }

    // MARK: Timetable identity

    func testTimetableEntryWithoutStoreIDKeepsIdentityAcrossReads() async throws {
        // A StudyEnhanced item with no "id" used to get a fresh UUID on every
        // read, and the source reloads every 20 seconds. completedHomework is
        // keyed by that id, so a tick-off silently vanished at the next reload.
        let entry = item(date: "2026-11-17", start: "09:00", end: "09:30",
                         category: "canvas-homework", title: "Essay plan")
        let database = try makeTimetable([entry])

        let firstSource = TimetableSource(storagePaths: [database.path])
        let first = await firstSource.events(from: .distantPast, to: .distantFuture)
        XCTAssertEqual(first.count, 1)

        let (_, defaults) = TestDefaults.make()
        DroppyStore(defaults: defaults).toggleHomeworkDone(first[0])

        // A second read of the very same file is the next reload/relaunch.
        let secondSource = TimetableSource(storagePaths: [database.path])
        let second = await secondSource.events(from: .distantPast, to: .distantFuture)
        XCTAssertEqual(second.first?.id, first.first?.id, "the derived id must not be a new UUID each read")
        XCTAssertTrue(DroppyStore(defaults: defaults).isDone(second[0]), "the stored tick-off must survive a re-import")
    }

    /// Two identical id-less slots must not share a derived id (a list keyed by
    /// id would drop one), and each keeps its own id on the next read.
    func testIdenticalIDLessSlotsGetDistinctStableIDs() async throws {
        let entry = item(date: "2026-11-17", start: "09:00", end: "09:30",
                         category: "canvas-homework", title: "Essay plan")
        let database = try makeTimetable([entry, entry])
        let first = await TimetableSource(storagePaths: [database.path]).events(from: .distantPast, to: .distantFuture)
        let second = await TimetableSource(storagePaths: [database.path]).events(from: .distantPast, to: .distantFuture)
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(Set(first.map(\.id)).count, 2, "derived ids must be unique")
        XCTAssertEqual(first.map(\.id), second.map(\.id), "and stable across reads")
    }

    func testTimetableStoreIDStillWinsWhenPresent() async throws {
        let entry = item(id: "canvas-42", date: "2026-11-17", start: "09:00", end: "09:30",
                         category: "canvas-homework", title: "Essay plan")
        let database = try makeTimetable([entry])
        let source = TimetableSource(storagePaths: [database.path])
        let events = await source.events(from: .distantPast, to: .distantFuture)
        XCTAssertEqual(events.first?.id, "canvas-42", "existing installs keep the id StudyEnhanced supplied")
    }

    // MARK: Calendar lifecycle

    func testReturningToLoadedRangeCancelsStaleInFlightRefresh() async throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let today = Calendar.current.startOfDay(for: Date())
        let future = Calendar.current.date(byAdding: .day, value: 14, to: today)!
        let database = try makeTimetable([
            item(id: "today", date: formatter.string(from: today), start: "09:00", end: "10:00",
                 category: "sch-maths", title: "Maths today"),
            item(id: "future", date: formatter.string(from: future), start: "09:00", end: "10:00",
                 category: "sch-maths", title: "Maths future"),
        ])
        let service = CalendarService(timetable: TimetableSource(storagePaths: [database.path]))

        await service.refresh(weekContaining: today)
        XCTAssertEqual(service.monthEntries.map(\.id), ["today"])

        let gate = RefreshGate()
        service.beforePublish = { await gate.wait() }
        let stale = Task { @MainActor in await service.refresh(weekContaining: future) }
        await gate.awaitEntry()

        // The user steps back to the week already on screen while the other
        // week's read is still in flight. The no-op refresh must still bump the
        // request ticket; before the fix it returned early, leaving the older
        // request alive to publish "future" over the current week.
        await service.refresh(weekContaining: today)
        gate.release()
        await stale.value
        XCTAssertEqual(service.monthEntries.map(\.id), ["today"])
        var weekCalendar = Calendar.current
        weekCalendar.firstWeekday = 2
        let onScreen = weekCalendar.dateInterval(of: .weekOfYear, for: today)
        XCTAssertEqual(service.loadedRange?.start, onScreen?.start, "the loaded range is still the one on screen")
    }

    // MARK: Overdue homework

    /// `upcomingHomework` used to drop anything whose start was before today,
    /// so a Canvas deadline missed on Monday was gone from the feed by
    /// Tuesday — and `overdueCount`/`tonight`, which exist to surface overdue
    /// work, could never see it. A look-back keeps the miss visible.
    func testOverdueCanvasHomeworkStaysInTheFeed() async throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let today = Calendar.current.startOfDay(for: Date())
        let day = { (offset: Int) in formatter.string(from: Calendar.current.date(byAdding: .day, value: offset, to: today)!) }
        let database = try makeTimetable([
            item(id: "missed", date: day(-1), start: "23:59", end: "23:59", category: "canvas-homework", title: "Missed essay"),
            item(id: "old", date: day(-45), start: "09:00", end: "09:00", category: "canvas-homework", title: "Term-old task"),
            item(id: "soon", date: day(2), start: "09:00", end: "09:00", category: "canvas-homework", title: "Due soon"),
            item(id: "support", date: day(-1), start: "15:00", end: "16:00", category: "canvas-homework", title: "Mathematics support lesson"),
        ])
        let source = TimetableSource(storagePaths: [database.path])
        let upcoming = await source.upcomingHomework()
        XCTAssertEqual(upcoming.map(\.id), ["missed", "soon"],
                       "overdue stays until done (or a month old), support lessons stay lessons, ancient history drops")
    }

    // MARK: Agents board

    func testStuckDetailQuotesTheHeartbeatThatMadeItStuck() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        var session = AgentSession(
            id: "t3", tool: .t3, project: "shop", task: "Ship it", activity: "Thinking",
            isWorking: true, startedAt: now.addingTimeInterval(-3600),
            statusSince: now.addingTimeInterval(-1800), nativeSessionID: "h"
        )
        // The T3 run has been quiet for 12 minutes, so it is Stuck. Its hook
        // still pinged a minute ago; the old detail read "Stuck · quiet for 1m".
        session.lastActivityAt = now.addingTimeInterval(-12 * 60)
        let hooked: [String: HookSession] = [
            "h": HookSession(id: "h", kind: .claude, repoPath: "/r/shop", state: .running,
                             startedAt: now.addingTimeInterval(-3600),
                             lastEventAt: now.addingTimeInterval(-60)),
        ]
        let row = AgentBoard.rows(sessions: [session], hook: hooked, pending: [], now: now).first
        XCTAssertEqual(row?.state, .stuck)
        XCTAssertEqual(row?.detail, "quiet for 12m")
    }

    /// No defect found here: word splitting already keeps "contest" and
    /// "latest" out. Pinned so a future substring match can't creep back in.
    func testAssessmentWordMatchingDoesNotTreatContestOrLatestAsTests() {
        func entry(_ title: String) -> CalendarEntry {
            CalendarEntry(id: UUID().uuidString, title: title, start: Date(), end: Date(),
                          isAllDay: false, calendarName: "School", colorHex: nil,
                          location: nil, category: "canvas-homework")
        }
        XCTAssertFalse(entry("Science Contest [Science]").isAssessment)
        XCTAssertFalse(entry("My latest homework [Maths]").isAssessment)
        XCTAssertTrue(entry("Maths Cycle Test [Maths]").isAssessment)
        XCTAssertTrue(entry("Science Mock [Science]").isAssessment)
    }
}

/// A deterministic gate for the in-flight refresh test: the first `wait()`
/// blocks until `release()`, and later calls pass straight through.
private final class RefreshGate: @unchecked Sendable {
    private let lock = NSLock()
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var blocked: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if released || blocked != nil {
                lock.unlock()
                continuation.resume()
                return
            }
            blocked = continuation
            entered = true
            let waiters = entryWaiters
            entryWaiters = []
            lock.unlock()
            waiters.forEach { $0.resume() }
        }
    }

    func awaitEntry() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if entered {
                lock.unlock()
                continuation.resume()
                return
            }
            entryWaiters.append(continuation)
            lock.unlock()
        }
    }

    func release() {
        lock.lock()
        released = true
        let continuation = blocked
        blocked = nil
        lock.unlock()
        continuation?.resume()
    }
}
