import XCTest
@testable import DroppyApp

/// Homework lagged Canvas by days: StudyEnhanced copies the Canvas feed into
/// its store only while its window is open, and Droppy read only that store.
/// The sync process's own cache is now read too, merged by StudyEnhanced's rule.
final class Pass24CanvasFeedTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories = []
        super.tearDown()
    }

    // MARK: Helpers

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyPass24-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directories.append(url)
        return url
    }

    private func store(_ items: [[String: Any]]) throws -> URL {
        let hex = try JSONSerialization.data(withJSONObject: items).map { String(format: "%02x", $0) }.joined()
        let database = try directory().appendingPathComponent("localstorage.sqlite3")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, "CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return database
    }

    @discardableResult
    private func cache(_ items: [[String: Any]], demo: Bool = false, at existing: URL? = nil) throws -> URL {
        let url = try existing ?? directory().appendingPathComponent("canvas-cache.json")
        let root: [String: Any] = ["events": items, "fetched": "2026-12-05T10:06:16+00:00", "demo": demo, "stale": false]
        try JSONSerialization.data(withJSONObject: root).write(to: url, options: .atomic)
        return url
    }

    private func day(_ offset: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date()))!)
    }

    private func assignment(_ id: String, _ offset: Int, notes: String? = nil) -> [String: Any] {
        var item: [String: Any] = ["id": "canvas:event-assignment-\(id)", "date": day(offset), "startTime": "17:00",
                                   "endTime": "17:30", "category": "canvas-homework", "title": "Task \(id) [Grade 11 Geography]"]
        if let notes { item["notes"] = notes }
        return item
    }

    private func lesson(_ id: String, _ offset: Int) -> [String: Any] {
        ["id": id, "date": day(offset), "startTime": "08:40", "endTime": "09:30", "category": "sch-maths", "title": "Maths"]
    }

    // MARK: Merge

    func testFeedReplacesCanvasEntriesAndKeepsLessons() async throws {
        let database = try store([lesson("m1", 1), assignment("old", -20), assignment("kept", 2)])
        let feed = try cache([assignment("kept", 2), assignment("new", 3)])
        let source = TimetableSource(storagePaths: [database.path], canvasCachePath: feed.path, changedReloadGap: 0)
        await source.reloadIfNeeded()
        let ids = await source.events.map(\.id)
        XCTAssertTrue(ids.contains("m1"), "lessons come from the store")
        XCTAssertTrue(ids.contains("canvas:event-assignment-new"), "a new Canvas assignment shows before StudyEnhanced is opened")
        XCTAssertFalse(ids.contains("canvas:event-assignment-old"), "an assignment Canvas no longer lists leaves, as in StudyEnhanced")
        XCTAssertEqual(ids.filter { $0 == "canvas:event-assignment-kept" }.count, 1, "no duplicate for an assignment in both")
    }

    func testMovedDeadlineFollowsTheFeed() async throws {
        let database = try store([assignment("draft", 2)])
        let feed = try cache([assignment("draft", 4)])
        let source = TimetableSource(storagePaths: [database.path], canvasCachePath: feed.path, changedReloadGap: 0)
        let homework = await source.upcomingHomework()
        XCTAssertEqual(homework.count, 1)
        XCTAssertEqual(Calendar.current.startOfDay(for: homework[0].start),
                       Calendar.current.date(byAdding: .day, value: 4, to: Calendar.current.startOfDay(for: Date())))
    }

    func testDemoFeedIsIgnored() async throws {
        let database = try store([assignment("real", 2)])
        let feed = try cache([assignment("sample", 1)], demo: true)
        let source = TimetableSource(storagePaths: [database.path], canvasCachePath: feed.path, changedReloadGap: 0)
        let ids = await source.upcomingHomework().map(\.id)
        XCTAssertEqual(ids, ["canvas:event-assignment-real"], "sample assignments are never shown as real homework")
    }

    func testMalformedOrMissingFeedKeepsTheStore() async throws {
        let database = try store([assignment("real", 2)])
        let broken = try directory().appendingPathComponent("canvas-cache.json")
        try Data("{not json".utf8).write(to: broken)
        let missing = broken.deletingLastPathComponent().appendingPathComponent("absent.json")
        for path in [broken.path, missing.path] {
            let source = TimetableSource(storagePaths: [database.path], canvasCachePath: path, changedReloadGap: 0)
            let ids = await source.upcomingHomework().map(\.id)
            XCTAssertEqual(ids, ["canvas:event-assignment-real"])
        }
    }

    func testFeedAloneIsEnoughWithoutAStore() async throws {
        let feed = try cache([assignment("only", 1)])
        let missingStore = try directory().appendingPathComponent("localstorage.sqlite3")
        let source = TimetableSource(storagePaths: [missingStore.path], canvasCachePath: feed.path, changedReloadGap: 0)
        let ids = await source.upcomingHomework().map(\.id)
        let available = await source.available
        XCTAssertEqual(ids, ["canvas:event-assignment-only"])
        XCTAssertTrue(available)
    }

    func testRewrittenFeedIsPickedUpWithinTheChangedGap() async throws {
        let database = try store([lesson("m1", 1)])
        let feed = try cache([assignment("a", 1)])
        let source = TimetableSource(storagePaths: [database.path], canvasCachePath: feed.path, changedReloadGap: 0)
        await source.reloadIfNeeded()
        let firstGeneration = await source.generation
        // A different size guarantees a new stamp even on a coarse clock.
        try cache([assignment("a", 1), assignment("bb", 2)], at: feed)
        await source.reloadIfNeeded()
        let ids = await source.events.map(\.id)
        let generation = await source.generation
        XCTAssertTrue(ids.contains("canvas:event-assignment-bb"), "the sync's new fetch shows without waiting out the 2-minute recheck")
        XCTAssertGreaterThan(generation, firstGeneration, "the calendar service's throttle sees a fresh read")
    }

    func testInjectedStoreReadsNoRealFeed() async throws {
        // The default cache path is the owner's real file; a test that only
        // injects a store must never pick it up.
        let database = try store([assignment("stored", 2)])
        let source = TimetableSource(storagePaths: [database.path], changedReloadGap: 0)
        let ids = await source.upcomingHomework().map(\.id)
        XCTAssertEqual(ids, ["canvas:event-assignment-stored"])
    }

    func testAssignmentBriefIsCarriedAndTidied() async throws {
        let feed = try cache([assignment("brief", 1, notes: "Complete:\n\n* Exercise 3E: q2 and q4\n\n  \n* Exercise 4A: q5\n")])
        let missingStore = try directory().appendingPathComponent("localstorage.sqlite3")
        let source = TimetableSource(storagePaths: [missingStore.path], canvasCachePath: feed.path, changedReloadGap: 0)
        let notes = await source.upcomingHomework().first?.notes
        XCTAssertEqual(notes, "Complete:\n* Exercise 3E: q2 and q4\n* Exercise 4A: q5")
    }

    func testFeedNormalisationMatchesStudyEnhanced() {
        let data = Data("""
        {"events":[{"id":"canvas:1","date":"2026-12-09","title":"A","category":"other"},
                   {"id":"","date":"2026-12-09","title":"no id"},
                   {"id":"canvas:3","date":"9 Dec","title":"bad date"}],"demo":false}
        """.utf8)
        let events = CanvasFeedCache.events(from: data)
        XCTAssertEqual(events?.count, 1)
        XCTAssertEqual(events?.first?["category"] as? String, "canvas-homework")
        XCTAssertEqual(events?.first?["startTime"] as? String, "09:00")
    }

    func testFeedCacheRejectsSymlinksAndNonASCIIOrMalformedDates() throws {
        let realFeed = try cache([assignment("sym", 1)])
        let link = try directory().appendingPathComponent("canvas-link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realFeed)
        XCTAssertNil(CanvasFeedCache.events(atPath: link.path),
                     "symlinked canvas cache must be rejected")

        let badDates = Data("""
        {"events":[
            {"id":"canvas:a","date":"2026-12-09","title":"OK"},
            {"id":"canvas:b","date":"2026/12/09","title":"Slashes"},
            {"id":"canvas:c","date":"2026-12-0a","title":"Alpha"},
            {"id":"canvas:d","date":"2026-12-090","title":"Too long"}
        ],"demo":false}
        """.utf8)
        XCTAssertEqual(CanvasFeedCache.events(from: badDates)?.compactMap { $0["id"] as? String }, ["canvas:a"])
    }
}
