import Carbon.HIToolbox
import XCTest
@testable import DroppyApp

final class RegressionTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    @MainActor
    func testSoundPreferenceSurvivesRestart() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        XCTAssertTrue(store.soundEnabled)
        store.soundEnabled = false
        XCTAssertFalse(DroppyStore(defaults: defaults).soundEnabled)
        store.soundEnabled = true
        XCTAssertTrue(DroppyStore(defaults: defaults).soundEnabled)
    }

    @MainActor
    func testNoteActionsAndPinFallbackPersist() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        let first = IslandNote(text: "First", isImportant: true)
        let second = IslandNote(text: "Second", isImportant: true)
        store.notes = [first, second]
        XCTAssertEqual(store.pinnedNote?.id, first.id)
        store.pinnedNoteID = second.id
        XCTAssertEqual(store.pinnedNote?.id, second.id)
        store.notes[1].isCompleted = true
        XCTAssertEqual(store.pinnedNote?.id, first.id)
        store.notes[1].isCompleted = false
        store.notes[1].isImportant = false
        XCTAssertEqual(store.pinnedNote?.id, first.id)
        store.notes[0].text = "Edited"
        XCTAssertEqual(DroppyStore(defaults: defaults).notes[0].text, "Edited")
        store.notes.removeFirst()
        XCTAssertNil(store.pinnedNote)
        store.notes[0].isImportant = true
        store.showPinnedNote = false
        XCTAssertNil(DroppyStore(defaults: defaults).pinnedNote)
    }

    @MainActor
    func testAppearancePreferencesPersist() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        store.accentHex = "#FF0000"
        for finish in IslandFinish.allCases {
            store.finish = finish
            XCTAssertEqual(DroppyStore(defaults: defaults).finish, finish)
        }
        for icon in IslandMenuIcon.allCases {
            store.menuIcon = icon
            XCTAssertEqual(DroppyStore(defaults: defaults).menuIcon, icon)
        }
        XCTAssertEqual(DroppyStore(defaults: defaults).accentHex, "#FF0000")
    }

    func testMultidayAndMidnightCalendarBoundaries() {
        let cal = Calendar(identifier: .gregorian)
        let day = cal.startOfDay(for: Date())
        let next = cal.date(byAdding: .day, value: 1, to: day)!
        let event = CalendarEntry(id: "overnight", title: "Overnight", start: day.addingTimeInterval(-3600), end: day.addingTimeInterval(3600), isAllDay: false, calendarName: "Test", colorHex: nil, location: nil)
        XCTAssertTrue(event.occurs(on: day, calendar: cal))
        XCTAssertFalse(event.occurs(on: next, calendar: cal))
        let midnight = CalendarEntry(id: "midnight", title: "Ends at midnight", start: day, end: next, isAllDay: true, calendarName: "Test", colorHex: nil, location: nil)
        XCTAssertTrue(midnight.occurs(on: day, calendar: cal))
        XCTAssertFalse(midnight.occurs(on: next, calendar: cal))
        let point = CalendarEntry(id: "point", title: "Due", start: day, end: day, isAllDay: false, calendarName: "Test", colorHex: nil, location: nil)
        XCTAssertTrue(point.occurs(on: day, calendar: cal))
    }

    @MainActor
    func testCalendarPreviewIncludesOverlappingEventsAndNeverRequestsAccess() async {
        let service = CalendarService()
        let today = Calendar.current.startOfDay(for: Date())
        let event = CalendarEntry(id: "multi", title: "Trip", start: today.addingTimeInterval(-86400), end: today.addingTimeInterval(3600), isAllDay: true, calendarName: "Test", colorHex: nil, location: nil)
        service.seedForPreview([event])
        await service.refresh(weekContaining: Date())
        XCTAssertTrue(service.hasEvents(on: today))
        XCTAssertEqual(service.events(on: today).map(\.id), ["multi"])
        XCTAssertTrue(service.accessGranted)
        XCTAssertFalse(service.accessDenied)
    }

    @MainActor
    func testIslandCalendarHidesTutorTimeAndHomework() {
        let service = CalendarService()
        let today = Calendar.current.startOfDay(for: Date())
        func entry(_ id: String, _ category: String) -> CalendarEntry {
            CalendarEntry(id: id, title: id, start: today.addingTimeInterval(9 * 3600), end: today.addingTimeInterval(10 * 3600),
                          isAllDay: false, calendarName: "School", colorHex: nil, location: nil, category: category)
        }
        service.seedForPreview([entry("maths", "sch-maths"), entry("tutor", "sch-tutor-time"), entry("essay", "canvas-homework")])
        XCTAssertEqual(service.islandSchedule(on: today).map(\.id), ["maths"])
    }

    @MainActor
    func testMediaNumbersHandleLocaleAndInvalidValues() {
        XCTAssertEqual(NowPlayingService.seconds("123,5"), 123.5)
        XCTAssertEqual(NowPlayingService.seconds("123.5"), 123.5)
        for invalid in ["nan", "inf", "-1", "broken", ""] {
            XCTAssertEqual(NowPlayingService.seconds(invalid), 0)
        }
    }

    @MainActor
    func testStoppedPlaybackClearsTrackAndTimeline() {
        var output = "Song|||Artist|||playing|||45|||200000"
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Spotify" }, scriptExecutor: { script, done in
            done(script.contains("set t to current track") ? output : nil)
        })
        player.refresh()
        XCTAssertEqual(player.trackName, "Song")
        XCTAssertEqual(player.duration, 200)
        XCTAssertTrue(player.isPlaying)
        output = ""
        player.refresh()
        XCTAssertEqual(player.trackName, "Nothing playing")
        XCTAssertEqual(player.elapsed, 0)
        XCTAssertEqual(player.duration, 0)
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.artwork)
    }

    @MainActor
    func testMediaControlsRouteAndClampSeek() {
        var commands: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            commands.append(script)
            done(script.contains("set t to current track") ? "Song|||Artist|||paused|||45|||200" : nil)
        })
        player.refresh()
        player.playPause()
        player.next()
        player.previous()
        player.seek(toFraction: 2)
        player.seek(toFraction: -1)
        player.seek(toFraction: .nan)
        XCTAssertTrue(commands.contains { $0 == "tell application \"Music\" to playpause" })
        XCTAssertTrue(commands.contains { $0 == "tell application \"Music\" to next track" })
        XCTAssertTrue(commands.contains { $0 == "tell application \"Music\" to previous track" })
        XCTAssertTrue(commands.contains { $0.hasSuffix("set player position to 200.0") })
        XCTAssertTrue(commands.contains { $0.hasSuffix("set player position to 0.0") })
        XCTAssertFalse(commands.contains { $0.contains("nan") })
    }

    @MainActor
    func testUnchangedMediaPollDoesNotPublishAgain() {
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            done(script.contains("set t to current track") ? "Song|||Artist|||paused|||45|||200" : nil)
        })
        player.refresh()
        var changes = 0
        let observation = player.objectWillChange.sink { changes += 1 }
        player.refresh()
        XCTAssertEqual(changes, 0)
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testPlayerVolumeReadsClampsAndDebouncesChanges() async throws {
        var commands: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            commands.append(script)
            done(script.contains("set t to current track") ? "Song|||Artist|||paused|||45|||200|||80" : nil)
        })
        player.refresh()
        XCTAssertEqual(player.volume, 0.8)
        player.setVolume(0.1)
        player.setVolume(0.3)
        player.setVolume(2)
        XCTAssertEqual(player.volume, 1)
        try await Task.sleep(for: .milliseconds(250))
        let changes = commands.filter { $0.contains("set sound volume") }
        XCTAssertEqual(changes, ["tell application \"Music\" to set sound volume to 100"])
    }

    @MainActor
    func testVolumeDebounceDoesNotCommandAFormerSource() async throws {
        var playing = "Music"
        var commands: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { ["Spotify", "Music"] }, scriptExecutor: { script, done in
            commands.append(script)
            for app in ["Spotify", "Music"] where script.contains("tell application \"\(app)\"") && script.contains("current track") {
                done("\(app) Song|||Artist|||\(playing == app ? "playing" : "paused")|||10|||200|||80")
                return
            }
            done(nil)
        })
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        playing = "Spotify"
        player.setVolume(0.9)
        player.refresh()
        XCTAssertEqual(player.source, "Spotify")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(commands.contains { $0.contains("set sound volume") && $0.contains("\"Music\"") },
                       "a queued volume change must not land on the app that lost playback")
    }

    @MainActor
    func testPlayingAppWinsWhenBothPlayersRun() {
        var states = ["Spotify": "paused", "Music": "playing"]
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { ["Spotify", "Music"] }, scriptExecutor: { script, done in
            for (app, state) in states where script.contains("tell application \"\(app)\"") && script.contains("set t to current track") {
                done("\(app) song|||Artist|||\(state)|||10|||200")
                return
            }
            done(nil)
        })
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        XCTAssertTrue(player.isPlaying)

        // Once Music pauses too, stay on it rather than jumping back to Spotify.
        states["Music"] = "paused"
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        XCTAssertFalse(player.isPlaying)

        states["Spotify"] = "playing"
        player.refresh()
        XCTAssertEqual(player.source, "Spotify")
        XCTAssertEqual(player.trackName, "Spotify song")
    }

    @MainActor
    func testHotKeysRegisterWithoutAccessibilityPermission() {
        let center = HotKeyCenter()
        defer { center.unregisterAll() }
        // An unusual combo, so a running Droppy (⇧⌘D) can't collide with it.
        XCTAssertTrue(center.register(keyCode: kVK_F19, modifiers: cmdKey | optionKey | controlKey) {})
    }

    @MainActor
    func testHomeworkDonePersistsAndTestsAreRecognised() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date()
        func entry(_ id: String, _ title: String, category: String = "canvas-homework") -> CalendarEntry {
            CalendarEntry(id: id, title: title, start: now, end: now.addingTimeInterval(1800), isAllDay: false,
                          calendarName: "School", colorHex: nil, location: nil, category: category)
        }
        let test = entry("a", "Maths Cycle Test | Term 1 (11T/Maths-A/S) [Grade 11 A Level Mathematics (Year 1)]")
        let practice = entry("b", "Paper 1 Practice Papers for Small Assessment [Grade 11 A Level Global Perspectives]")
        let exam = entry("c", "0478 Computer Science: Paper 2 Exam", category: "exams")
        XCTAssertTrue(test.isAssessment)
        XCTAssertFalse(practice.isAssessment)
        XCTAssertTrue(exam.isAssessment)
        XCTAssertFalse(entry("d", "Contest entry form").isAssessment)

        let store = DroppyStore(defaults: defaults)
        store.toggleDone(practice)
        XCTAssertEqual(store.pendingHomework([test, practice]).map(\.id), ["a"])
        XCTAssertTrue(DroppyStore(defaults: defaults).isDone(practice))
        store.toggleDone(practice)
        XCTAssertFalse(DroppyStore(defaults: defaults).isDone(practice))
    }

    @MainActor
    func testNextSchoolDaySkipsEmptyDaysAndHomework() {
        let calendar = Calendar.current
        let friday = calendar.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 18))!
        let monday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 8))!
        let service = CalendarService()
        service.seedForPreview([
            CalendarEntry(id: "hw", title: "Essay", start: calendar.date(byAdding: .day, value: 1, to: friday)!,
                          end: calendar.date(byAdding: .day, value: 1, to: friday)!.addingTimeInterval(1800),
                          isAllDay: false, calendarName: "School", colorHex: nil, location: nil, category: "canvas-homework"),
            CalendarEntry(id: "tt", title: "Tutor Time", start: monday, end: monday.addingTimeInterval(1800),
                          isAllDay: false, calendarName: "School", colorHex: nil, location: "Z2.08", category: "sch-tutor-time"),
        ])
        let next = service.nextSchoolDay(after: friday)
        XCTAssertEqual(next.map { calendar.startOfDay(for: $0.day) }, calendar.startOfDay(for: monday))
        XCTAssertEqual(next?.entries.map(\.id), ["tt"])
    }

    @MainActor
    func testLateNoteCallbacksDoNotEditAnotherNote() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        let deleted = IslandNote(text: "Delete")
        let retained = IslandNote(text: "Retain")
        store.notes = [deleted, retained]
        store.deleteNote(id: deleted.id)
        store.updateNote(id: deleted.id) { $0.text = "Late edit" }
        store.deleteNote(id: deleted.id)
        XCTAssertEqual(store.notes.map(\.text), ["Retain"])
        store.updateNote(id: retained.id) { $0.isCompleted.toggle() }
        XCTAssertTrue(store.notes[0].isCompleted)
    }

    func testTimetableReadsUTF16ReadOnlyAndIncludesZeroDurationItems() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        let json = """
        [{"id":"deadline","date":"2026-10-29","startTime":"00:00","endTime":"00:00","category":"canvas-homework","title":"Assignment"},{"id":"lesson","date":"2026-10-29","startTime":"09:00","endTime":"10:00","category":"sch-maths","title":"Maths"},{"id":"hidden","date":"2026-10-29","startTime":"09:00","category":"excluded","title":"Hidden"}]
        """
        let hex = json.data(using: .utf16LittleEndian)!.map { String(format: "%02x", $0) }.joined()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, "CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let before = try Data(contentsOf: database)
        let source = TimetableSource(storagePaths: [database.path])
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let start = formatter.date(from: "2026-10-29")!
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let events = await source.events(from: start, to: end)
        XCTAssertEqual(events.map(\.id), ["deadline", "lesson"])
        let available = await source.available
        XCTAssertTrue(available)
        XCTAssertEqual(try Data(contentsOf: database), before)
    }

    @MainActor
    func testBrowsingAnotherWeekPreservesTodayAndPeriodicRefreshRange() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = Date()
        let future = Calendar.current.date(byAdding: .day, value: 14, to: today)!
        let items = [today, future].enumerated().map { index, date in
            ["id": "event-\(index)", "date": formatter.string(from: date), "startTime": "09:00", "endTime": "10:00", "category": "sch-maths", "title": "Maths"]
        }
        let data = try JSONSerialization.data(withJSONObject: items)
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, "CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');"]
        try process.run()
        process.waitUntilExit()
        let service = CalendarService(timetable: TimetableSource(storagePaths: [database.path]))
        await service.refresh(weekContaining: today)
        XCTAssertEqual(service.entries.map(\.id), ["event-0"])
        await service.refresh(weekContaining: future)
        XCTAssertEqual(service.monthEntries.map(\.id), ["event-1"])
        XCTAssertEqual(service.entries.map(\.id), ["event-0"])
        let range = service.loadedRange
        await service.refreshIfAuthorized()
        XCTAssertEqual(service.loadedRange, range)
        XCTAssertEqual(service.monthEntries.map(\.id), ["event-1"])
    }

    func testEmptySchoolTimetableRemainsAvailable() async throws {
        let database = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyTests-\(UUID()).sqlite3")
        defer { try? FileManager.default.removeItem(at: database) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, "CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'5b5d');"]
        try process.run()
        process.waitUntilExit()
        let source = TimetableSource(storagePaths: [database.path])
        await source.reloadIfNeeded()
        let available = await source.available
        XCTAssertTrue(available)
        let events = await source.events
        XCTAssertTrue(events.isEmpty)
    }

    func testMissingTimetableDoesNotCreateDatabase() async {
        let path = "/tmp/DroppyTests-missing-\(UUID()).sqlite3"
        let source = TimetableSource(storagePaths: [path])
        await source.reloadIfNeeded()
        let available = await source.available
        XCTAssertFalse(available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    /// A transient read failure (WebKit holding the database lock) must not
    /// wipe a good timetable for the whole 20s window, nor drop an unreadable
    /// store's emptiness into the cache: the next reload retries at once.
    func testTimetableSurvivesATransientReadFailureAndRetries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        func build(_ sql: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            process.arguments = [database.path, sql]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        let schedule = #"[{"date":"2026-11-18","startTime":"09:00","endTime":"10:00","category":"sch-maths","title":"Maths"}]"#
        let hex = schedule.data(using: .utf16LittleEndian)!.map { String(format: "%02x", $0) }.joined()
        try build("CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'\(hex)');")

        let source = TimetableSource(storagePaths: [database.path])
        await source.reloadIfNeeded(maxAge: 0)
        var available = await source.available
        XCTAssertTrue(available)
        var events = await source.events
        XCTAssertEqual(events.count, 1)

        // The store becomes unreadable; the last good timetable stays.
        try Data("not a sqlite file".utf8).write(to: database)
        await source.reloadIfNeeded(maxAge: 0)
        available = await source.available
        events = await source.events
        XCTAssertTrue(available, "a failed read must not fall back to EventKit over a locked file")
        XCTAssertEqual(events.count, 1, "the last good timetable survives a transient failure")

        // Repaired: the very next reload sees it, not a cached failure.
        try FileManager.default.removeItem(at: database)
        try build("CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_curated_schedule_v11', X'5b5d');")
        await source.reloadIfNeeded(maxAge: 0)
        available = await source.available
        events = await source.events
        XCTAssertTrue(available, "a repaired store must be picked up at once, not after 20 seconds")
        XCTAssertTrue(events.isEmpty, "the empty schedule is a real reading, not a failure")
    }

    // MARK: Revision

    private func makeStudyDatabase(_ rows: [(String, String)]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        let values = rows.map { key, value in
            let hex = value.data(using: .utf16LittleEndian)!.map { String(format: "%02x", $0) }.joined()
            return "INSERT INTO ItemTable VALUES ('\(key)', X'\(hex)');"
        }.joined(separator: " ")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, "CREATE TABLE ItemTable (key TEXT, value BLOB); \(values)"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return database
    }

    func testRevisionReadsDeckProgressReadOnly() async throws {
        let database = try makeStudyDatabase([
            ("se.notes.cardDone.A Level|9618|caie-9618-1-information-representation", #"{"0_0":true,"0_1":true,"0_2":false}"#),
            ("se.notes.cardDone.IGCSE|0478|01-data", #"{"1_0":true}"#),
            ("se.notes.deck.A Level|9618|caie-9618-1-information-representation", "3"),
            ("se.notes.card.A Level|9709|P1-01-quadratics", "0"),
            ("se.notes.last", "A Level|9618|caie-9618-1-information-representation"),
        ])
        defer { try? FileManager.default.removeItem(at: database.deletingLastPathComponent()) }

        let before = try Data(contentsOf: database)
        let source = RevisionSource(storagePaths: [database.path])
        let snapshot = await source.load(maxAge: 0)
        XCTAssertEqual(try Data(contentsOf: database), before)

        XCTAssertEqual(snapshot.topics.count, 3)
        XCTAssertEqual(snapshot.lastStudied, "A Level|9618|caie-9618-1-information-representation")
        let topic = try XCTUnwrap(snapshot.topics.first { $0.subjectCode == "9618" })
        XCTAssertEqual(topic.cardsDone, 2)
        XCTAssertEqual(topic.title, "Information representation")
        XCTAssertEqual(topic.stage, "A Level")
        // A deck opened without any card ticked still counts, at zero.
        let maths = try XCTUnwrap(snapshot.topics.first { $0.subjectCode == "9709" })
        XCTAssertEqual(maths.cardsDone, 0)
        XCTAssertEqual(maths.title, "Quadratics")
        // Deck positions are not topics.
        XCTAssertFalse(snapshot.topics.contains { $0.title == "3" })
    }

    /// A transient read failure (a locked or damaged database) must not cache
    /// an empty snapshot for the whole maxAge window: the next load retries,
    /// and a repaired store shows up at once. A successful read stays cached.
    func testRevisionRetriesAfterAFailedReadInsteadOfCachingEmptiness() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("localstorage.sqlite3")
        // Not a database: sqlite3 exits non-zero, so the read fails.
        try Data("this is not a sqlite file".utf8).write(to: database)

        let source = RevisionSource(storagePaths: [database.path])
        let failed = await source.load()
        XCTAssertTrue(failed.topics.isEmpty)

        // Repair the store; the very next load must see it, not cached emptiness.
        try FileManager.default.removeItem(at: database)
        func build(_ sql: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            process.arguments = [database.path, sql]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        let hex = #"{"0_0":true}"#.data(using: .utf16LittleEndian)!.map { String(format: "%02x", $0) }.joined()
        try build("CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('se.notes.cardDone.A Level|9618|01-information-representation', X'\(hex)');")

        let repaired = await source.load()
        XCTAssertEqual(repaired.topics.count, 1, "a failed read must not cache emptiness for 60 seconds")
        XCTAssertEqual(repaired.topics.first?.cardsDone, 1)

        // A good read is still cached for the window: a later change waits.
        let more = #"{"1_0":true}"#.data(using: .utf16LittleEndian)!.map { String(format: "%02x", $0) }.joined()
        try build("INSERT INTO ItemTable VALUES ('se.notes.cardDone.A Level|9709|01-quadratics', X'\(more)');")
        let cached = await source.load()
        XCTAssertEqual(cached.topics.count, 1, "a successful read stays cached for maxAge")
    }

    func testRevisionTopicTitlesDropSourceMarkersAndSectionNumbers() {
        XCTAssertEqual(RevisionSource.title(for: "01-information-representation", code: "9618"), "Information representation")
        XCTAssertEqual(RevisionSource.title(for: "P1-01-quadratics", code: "9709"), "Quadratics")
        XCTAssertEqual(RevisionSource.title(for: "gp-01-framework", code: "9239"), "Framework")
        XCTAssertEqual(RevisionSource.title(for: "caie-official-9709-p1-pure-1", code: "9709"), "Pure 1")
    }

    func testRevisionSubjectsMatchTimetableEntries() {
        XCTAssertEqual(RevisionSubject.matching("Grade 11 A Level Mathematics (Year 1)")?.code, "9709")
        XCTAssertEqual(RevisionSubject.matching("Grade 11 A Level Computer Science")?.code, "9618")
        XCTAssertEqual(RevisionSubject.matching("A Level Geography")?.code, "9696")
        XCTAssertEqual(RevisionSubject.matching("Global Perspectives")?.code, "9239")
        XCTAssertNil(RevisionSubject.matching("RISE"))
        XCTAssertNil(RevisionSubject.matching(""))

        // An explicit syllabus code beats the keyword: an IGCSE exam is not A Level.
        XCTAssertEqual(RevisionSubject.matching("0478 Computer Science: Paper 2 Exam")?.code, "0478")
        XCTAssertEqual(RevisionSubject.matching("0478 Computer Science: Paper 2 Exam")?.name, "Computer Science")
        XCTAssertEqual(RevisionSubject.code(namedIn: "Paper 1 Assessment - 13 November"), nil)
        XCTAssertNil(RevisionSubject.code(namedIn: "Results 2026"))

        XCTAssertEqual(RevisionSubject.stage(namedIn: "Grade 11 A Level Mathematics"), "A Level")
        XCTAssertEqual(RevisionSubject.stage(namedIn: "IGCSE Computer Science"), "IGCSE")
        XCTAssertNil(RevisionSubject.stage(namedIn: "RISE"))
    }

    @MainActor
    func testRevisionServiceFiltersToSubjectAndStage() {
        let service = RevisionService()
        service.seedForPreview([
            RevisionTopic(id: "IGCSE|0478|01-data", stage: "IGCSE", subjectCode: "0478", title: "Data", cardsDone: 4),
            RevisionTopic(id: "A Level|9618|01-info", stage: "A Level", subjectCode: "9618", title: "Info", cardsDone: 7),
            RevisionTopic(id: "A Level|9709|P1-01-quadratics", stage: "A Level", subjectCode: "9709", title: "Quadratics", cardsDone: 0),
        ])
        let computerScience = RevisionSubject.computerScience
        XCTAssertEqual(service.topics(for: computerScience).count, 1)
        XCTAssertEqual(service.cardsDone(for: computerScience), 7)
        // A stage with no decks falls back to the subject's, rather than hiding them.
        XCTAssertEqual(service.topics(for: computerScience, stage: "IGCSE").count, 1)
        XCTAssertEqual(service.cardsDone(for: .maths), 0)
    }

    // MARK: Features 1, 6, 7 (System Stats, Stay Awake, Launch at Login & Hover Peek)

    @MainActor
    func testSystemStatsServiceBatteryAndChargingHUD() async {
        var fakeBattery = BatterySnapshot(hasBattery: true, level: 78, isCharging: false, isPluggedIn: false, timeRemainingMinutes: 120)
        let stats = SystemStatsService(
            batteryReader: { fakeBattery },
            cpuReader: { 0.42 },
            memoryReader: { MemorySnapshot(usedBytes: 8 * 1024 * 1024 * 1024, totalBytes: 16 * 1024 * 1024 * 1024) }
        )

        XCTAssertEqual(stats.battery.level, 78)
        XCTAssertFalse(stats.battery.isCharging)
        XCTAssertFalse(stats.battery.isPluggedIn)
        XCTAssertEqual(stats.battery.statusDescription, "2h 0m remaining")
        XCTAssertEqual(stats.cpuUsageFraction, 0.42, accuracy: 0.001)
        XCTAssertEqual(stats.memory.formatted, "8.0 / 16 GB")
        XCTAssertFalse(stats.isChargingHUDActive)

        // Simulating plugging in AC power
        fakeBattery = BatterySnapshot(hasBattery: true, level: 78, isCharging: true, isPluggedIn: true, timeRemainingMinutes: 45)
        stats.refresh()
        XCTAssertTrue(stats.battery.isPluggedIn)
        XCTAssertTrue(stats.isChargingHUDActive)
        XCTAssertEqual(stats.battery.statusDescription, "Charging · 45m to full")

        // Trigger manual HUD and verify dismiss
        stats.triggerChargingHUD(duration: 0.05)
        XCTAssertTrue(stats.isChargingHUDActive)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(stats.isChargingHUDActive)
    }

    @MainActor
    func testAwakeServiceAndStorePersistence() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }

        let store = DroppyStore(defaults: defaults)
        XCTAssertTrue(store.hoverToExpand)
        XCTAssertFalse(store.stayAwakeEnabled)
        XCTAssertFalse(store.launchAtLogin)

        store.hoverToExpand = false
        store.toggleStayAwake()
        XCTAssertTrue(store.stayAwakeEnabled)
        XCTAssertTrue(AwakeService.shared.isActive)
        store.launchAtLogin = true

        // Verify across second store instance reading same defaults
        let secondStore = DroppyStore(defaults: defaults)
        XCTAssertFalse(secondStore.hoverToExpand)
        XCTAssertTrue(secondStore.stayAwakeEnabled)
        XCTAssertTrue(secondStore.launchAtLogin)

        store.toggleStayAwake()
        XCTAssertFalse(store.stayAwakeEnabled)
        XCTAssertFalse(AwakeService.shared.isActive)
    }

    @MainActor
    func testCompactExtraWidthWithChargingHUD() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }

        let store = DroppyStore(defaults: defaults)
        let stats = SystemStatsService.shared
        stats.triggerChargingHUD(duration: 2.0)
        defer { stats.triggerChargingHUD(duration: 0.001) }

        // Extra width must be at least 240 on physical notch Mac
        let extraWidthNotch = store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false)
        XCTAssertGreaterThanOrEqual(extraWidthNotch, 240)

        // Extra width must be at least 180 on external display / non-notch Mac
        let extraWidthStandard = store.compactExtraWidth(hasPhysicalNotch: false, isPlaying: false)
        XCTAssertGreaterThanOrEqual(extraWidthStandard, 180)
    }

    @MainActor
    func testClipboardClearKeepsPinnedAndNeverSeedsDemoClips() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }

        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertTrue(clipboard.items.isEmpty)

        clipboard.addItem(ClipboardItem(type: .all, text: "keep me", isPinned: true))
        for index in 0..<(ClipboardService.maximumItems + 5) {
            clipboard.addItem(ClipboardItem(type: .all, text: "clip \(index)"))
        }
        // The cap never drops a pinned clip.
        XCTAssertEqual(clipboard.items.count, ClipboardService.maximumItems)
        XCTAssertTrue(clipboard.items.contains { $0.text == "keep me" })

        clipboard.clearAll()
        XCTAssertEqual(clipboard.items.map(\.text), ["keep me"])
        XCTAssertEqual(ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard()).items.map(\.text), ["keep me"])
    }

    @MainActor
    func testCompactWidthFollowsPillPriority() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        store.notes = [IslandNote(text: "Revise", isImportant: true)]
        // Another test's charging badge may still be showing on the shared service.
        SystemStatsService.shared.isChargingHUDActive = false

        // The pill draws the player first, so the window must not reserve the
        // wide pinned-note or charging space while music plays.
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: true), 168)
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false), 320)
        store.showPinnedNote = false
        XCTAssertEqual(store.compactExtraWidth(hasPhysicalNotch: true, isPlaying: false), 168)
    }

    func testBatterySymbolTracksLevel() {
        XCTAssertEqual(BatterySnapshot(hasBattery: true, level: 23).symbolName, "battery.25")
        XCTAssertEqual(BatterySnapshot(hasBattery: true, level: 95).symbolName, "battery.100")
        XCTAssertEqual(BatterySnapshot(hasBattery: true, level: 50, isCharging: true).symbolName, "battery.100.bolt")
    }

    @MainActor
    func testClipsTakeDroppedFilesAndFlagMissingOnes() throws {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyClips.\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appendingPathComponent("notes.txt")
        let picture = folder.appendingPathComponent("shot.png")
        try Data("hello".utf8).write(to: text)
        try Data("not really a png".utf8).write(to: picture)

        let clipboard = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        clipboard.isPaused = true
        clipboard.addFiles([text, picture])
        // Files are kept while copy tracking is paused, in the order they were given.
        XCTAssertEqual(clipboard.items.map(\.text), [text.path, picture.path])
        XCTAssertEqual(clipboard.items.map(\.type), [.files, .images])

        // Adding a file again moves it to the top rather than duplicating it.
        clipboard.addFiles([picture])
        XCTAssertEqual(clipboard.items.map(\.text), [picture.path, text.path])

        XCTAssertFalse(clipboard.items.contains { clipboard.isMissing($0) })
        try FileManager.default.removeItem(at: text)
        XCTAssertEqual(clipboard.items.filter { clipboard.isMissing($0) }.map(\.text), [text.path])
        XCTAssertEqual(
            ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard()).items.map(\.text),
            [picture.path, text.path]
        )
    }

    @MainActor
    func testClearDoneRemovesOnlyFinishedNotes() {
        let (name, defaults) = TestDefaults.make()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = DroppyStore(defaults: defaults)
        store.notes = [
            IslandNote(text: "Keep", isImportant: true),
            IslandNote(text: "Finished", isCompleted: true),
            IslandNote(text: "Keep too")
        ]
        store.clearCompletedNotes()
        XCTAssertEqual(store.notes.map(\.text), ["Keep", "Keep too"])
        XCTAssertEqual(DroppyStore(defaults: defaults).notes.map(\.text), ["Keep", "Keep too"])
    }
}
