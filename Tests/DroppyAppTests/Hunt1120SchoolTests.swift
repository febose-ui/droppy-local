import Foundation
import XCTest
@testable import DroppyApp

/// 2026-11-20 school-area bug hunt. Each test pins a real user-visible defect
/// and fails on the code before this branch's fixes. Preferences are isolated
/// through `TestDefaults`; timetable fixtures are throwaway local databases.
@MainActor
final class Hunt1120SchoolTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() async throws {
        TestDefaults.removeAll()
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories.removeAll()
        try await super.tearDown()
    }

    // MARK: - H-SCHOOL-1: week browsing must not blank Home's "today"

    private func timetableDatabase(_ items: [[String: Any]]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Hunt1120School-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        directories.append(folder)
        let database = folder.appendingPathComponent("localstorage.sqlite3")

        let json = try JSONSerialization.data(withJSONObject: items)
        let text = try XCTUnwrap(String(data: json, encoding: .utf8))
        let hex = text.data(using: .utf16LittleEndian)!.map { String(format: "%02x", $0) }.joined()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [
            database.path,
            "CREATE TABLE ItemTable (key TEXT, value BLOB); "
                + "INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');",
        ]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return database
    }

    /// Browsing the Schedule to a later week replaces `monthEntries`. Home still
    /// asks for *today* through `events(on:)`, so today's lessons must survive
    /// the browse instead of making "Now/Next" and "Later today" read empty.
    func testBrowsingAnotherWeekKeepsTodaysEventsForHome() async throws {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let later = cal.date(byAdding: .weekOfYear, value: 1, to: today)!
        let formatter = DateFormatter()
        formatter.calendar = cal
        formatter.timeZone = cal.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        let database = try timetableDatabase([
            ["id": "today-1", "date": formatter.string(from: today), "startTime": "12:00", "endTime": "13:00",
             "category": "sch-maths", "title": "Today Maths"],
            ["id": "later-1", "date": formatter.string(from: later), "startTime": "12:00", "endTime": "13:00",
             "category": "sch-geography", "title": "Later Geography"],
        ])

        let service = CalendarService(timetable: TimetableSource(storagePaths: [database.path]))
        await service.refresh(weekContaining: today)
        XCTAssertEqual(service.events(on: Date()).map(\.title), ["Today Maths"])

        await service.refresh(weekContaining: later)
        XCTAssertEqual(service.events(on: Date()).map(\.title), ["Today Maths"],
                       "Home must still see today after the Schedule browses away")
        XCTAssertEqual(service.events(on: later.addingTimeInterval(12 * 3600)).map(\.title), ["Later Geography"],
                       "the browsed week itself must still render")
    }

    // MARK: - H-SCHOOL-2: one damaged local task must not erase the list

    /// `localTasks.v1` used to decode as a single array, so one malformed entry
    /// (a string where `due` should be, or a legacy shape) dropped every task.
    func testOneMalformedLocalTaskDoesNotEraseTheSavedList() throws {
        let defaults = TestDefaults.make().defaults
        let id = UUID()
        let due = Date(timeIntervalSince1970: 1_700_000_000)
        let raw = """
        [{"id":"\(id.uuidString)","title":"Keep me","subject":"Maths","due":\(due.timeIntervalSinceReferenceDate)},
         {"id":"\(UUID().uuidString)","title":"Broken","subject":null,"due":"not-a-date"}]
        """
        defaults.set(Data(raw.utf8), forKey: "localTasks.v1")

        let store = DroppyStore(defaults: defaults)
        XCTAssertEqual(store.localTasks.map(\.title), ["Keep me"])
        XCTAssertEqual(store.localTasks.first?.due, due)
        XCTAssertEqual(store.localTasks.first?.subject, "Maths")
    }
}
