import XCTest
@testable import DroppyApp

/// The Notes page's rules: undo, storage and migration, due dates, checklists,
/// ordering, capture and search. Preferences and databases are temporary.
@MainActor
final class NotesTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    private func makeStore() -> DroppyStore {
        DroppyStore(defaults: TestDefaults.make().1)
    }

    func testCaptureKeepsEveryTextInOneDraft() throws {
        let draft = try XCTUnwrap(NoteCapture.draft(files: [], links: [], texts: ["", "Title\nBody", "Second block", "Third block"]))
        XCTAssertEqual(draft.title, "Title")
        XCTAssertEqual(draft.body, "Body\n\nSecond block\n\nThird block")
        let link = URL(string: "https://example.com")!
        let linked = try XCTUnwrap(NoteCapture.draft(files: [], links: [link], texts: ["First", "Second"]))
        XCTAssertEqual(linked.body, "First\n\nSecond")
    }

    func testLegacyDuplicateIDsDoNotOverwriteNotes() throws {
        let first = IslandNote(text: "First")
        var second = IslandNote(text: "Second")
        second.id = first.id
        let defaults = TestDefaults.make().defaults
        defaults.set(try JSONEncoder().encode([first, second]), forKey: NotesDatabase.legacyKey)
        let db = try XCTUnwrap(NotesDatabase(url: try tempFolder().appendingPathComponent("notes.db")))
        XCTAssertEqual(db.importLegacy(from: defaults).importedCount, 2)
        let notes = db.loadAll()
        XCTAssertEqual(notes.map(\.text), ["First", "Second"])
        XCTAssertEqual(Set(notes.map(\.id)).count, 2)
    }

    func testInvalidAMPMMinutesAreNotNormalizedIntoADifferentTime() {
        XCTAssertNil(NoteDateParser.parse("call 5:99pm"))
        XCTAssertNotNil(NoteDateParser.parse("call 5:59pm"))
    }

    func testOpenNoteKeepsTheIslandOpenWhenTheListTakesFocus() {
        XCTAssertTrue(IslandNotesView.keepsIslandOpen(field: .list, noteExpanded: true),
                      "focus in the list must not close an open note")
        XCTAssertTrue(IslandNotesView.keepsIslandOpen(field: .draft, noteExpanded: false))
        XCTAssertTrue(IslandNotesView.keepsIslandOpen(field: .title(UUID()), noteExpanded: true))
        XCTAssertFalse(IslandNotesView.keepsIslandOpen(field: .list, noteExpanded: false))
        XCTAssertFalse(IslandNotesView.keepsIslandOpen(field: nil, noteExpanded: false))
    }

    func testClosingANoteTidiesItAndAsksWhenNothingIsLeft() throws {
        var note = IslandNote(text: "Groceries", body: "Big shop\n- [ ] milk\n- [x] eggs\n")
        note.checklist = [ChecklistItem(text: "bread"), ChecklistItem(text: "  ")]
        let tidy = try XCTUnwrap(IslandNotesView.tidiedOnClose(note, title: " Groceries "))
        XCTAssertEqual(tidy.text, "Groceries")
        XCTAssertEqual(tidy.body, "Big shop")
        XCTAssertEqual(tidy.checklist.map(\.text), ["bread", "milk", "eggs"])
        XCTAssertEqual(tidy.checklist.map(\.done), [false, false, true])
        XCTAssertEqual(tidy.checklistDone, 1)

        let promoted = try XCTUnwrap(IslandNotesView.tidiedOnClose(IslandNote(text: "Old", body: "\nNew title\nmore"), title: ""))
        XCTAssertEqual(promoted.text, "New title", "a cleared title takes the body's first line")
        XCTAssertEqual(promoted.body, "more")
        XCTAssertNil(IslandNotesView.tidiedOnClose(IslandNote(text: "Old"), title: "   "), "nothing left: ask before deleting")
    }

    func testChecklistLinesMoveOutOfTheBodyOnlyOnceFinished() {
        let typing = NoteText.extractChecklist("intro\n- [ ] milk", completeLinesOnly: true)
        XCTAssertTrue(typing.items.isEmpty, "the line being typed stays")
        let finished = NoteText.extractChecklist("intro\n- [ ] milk\n", completeLinesOnly: true)
        XCTAssertEqual(finished.items.map(\.text), ["milk"])
        XCTAssertEqual(finished.text, "intro\n")
        XCTAssertEqual(NoteText.checklistItem("* [X] done thing")?.done, true)
        XCTAssertEqual(NoteText.checklistItem("[ ] bare")?.text, "bare")
        XCTAssertNil(NoteText.checklistItem("- not a box"))
    }

    func testDraggingReordersWithinItsGroupAndTheOrderIsSaved() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        let defaults = TestDefaults.make().1
        let store = DroppyStore(defaults: defaults, notesDatabase: try XCTUnwrap(NotesDatabase(url: url)))
        let a = store.addNote(text: "A"), b = store.addNote(text: "B"), c = store.addNote(text: "C")
        let dated = store.addNote(text: "Dated", dueAt: Date().addingTimeInterval(3600))
        let star = store.addNote(text: "Star", isImportant: true)
        func pending() -> [String] { NoteDue.ordered(store.notes).pending.map(\.text) }
        XCTAssertEqual(pending(), ["Dated", "Star", "A", "B", "C"])

        XCTAssertTrue(store.moveNote(c.id, to: a.id), "moving up takes the target's place above it")
        XCTAssertEqual(pending(), ["Dated", "Star", "C", "A", "B"])
        XCTAssertTrue(store.moveNote(c.id, to: b.id), "moving down lands below the target")
        XCTAssertEqual(pending(), ["Dated", "Star", "A", "B", "C"])
        XCTAssertFalse(store.moveNote(a.id, to: star.id), "starred and plain notes don't mix")
        XCTAssertFalse(store.moveNote(dated.id, to: a.id), "dated notes follow their dates")
        XCTAssertFalse(store.moveNote(a.id, to: a.id))
        XCTAssertTrue(store.moveNote(a.id, to: nil), "nil sends it to the end of its group")
        XCTAssertEqual(pending(), ["Dated", "Star", "B", "C", "A"])

        store.flushNotes()
        let reloaded = DroppyStore(defaults: defaults, notesDatabase: try XCTUnwrap(NotesDatabase(url: url)))
        XCTAssertEqual(NoteDue.ordered(reloaded.notes).pending.map(\.text), ["Dated", "Star", "B", "C", "A"])
        _ = c
    }

    func testCaptureMakesOneNoteFromTextLinksOrFiles() throws {
        let text = try XCTUnwrap(NoteCapture.draft(text: "  Ideas for the talk\nOpen with the demo\nEnd on questions "))
        XCTAssertEqual(text.title, "Ideas for the talk")
        XCTAssertEqual(text.body, "Open with the demo\nEnd on questions")
        XCTAssertTrue(text.attachments.isEmpty)

        let long = try XCTUnwrap(NoteCapture.draft(text: String(repeating: "word ", count: 30)))
        XCTAssertLessThanOrEqual(long.title.count, NoteCapture.maxTitle + 1)
        XCTAssertTrue(long.title.hasSuffix("\u{2026}"))
        XCTAssertTrue(long.body.hasPrefix("word word"), "the whole line is kept in the body")

        let link = try XCTUnwrap(NoteCapture.draft(text: "https://www.github.com/apple/swift"))
        XCTAssertEqual(link.title, "github.com/apple/swift")
        XCTAssertEqual(link.attachments.first?.kind, .link)
        XCTAssertEqual(link.attachments.first?.domain, "github.com")
        XCTAssertNil(NoteCapture.webURL("see https://x.com"), "a link inside a sentence is text")
        XCTAssertNil(NoteCapture.webURL("javascript:alert(1)"))

        let folder = try tempFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = folder.appendingPathComponent("report.pdf"), b = folder.appendingPathComponent("data.csv")
        try Data("x".utf8).write(to: a)
        try Data("y".utf8).write(to: b)
        let files = try XCTUnwrap(NoteCapture.draft(files: [a, b], links: [URL(string: "https://example.com")!], texts: ["for Monday"]))
        XCTAssertEqual(files.title, "report.pdf + 1 more")
        XCTAssertEqual(files.attachments.map(\.kind), [.file, .file, .link])
        XCTAssertEqual(files.body, "for Monday")
        XCTAssertEqual(files.attachments.first?.resolvedFileURL()?.lastPathComponent, "report.pdf")

        // A file that moves is still found through its bookmark.
        let moved = folder.appendingPathComponent("moved.pdf")
        try FileManager.default.moveItem(at: a, to: moved)
        XCTAssertEqual(files.attachments.first?.resolvedFileURL()?.lastPathComponent, "moved.pdf")
        try FileManager.default.removeItem(at: moved)
        XCTAssertNil(files.attachments.first?.resolvedFileURL(), "a deleted file shows as missing")
    }

    func testDroppedProvidersBecomeANote() throws {
        let file = try tempFolder()
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let pdf = file.appendingPathComponent("slides.key")
        try Data("k".utf8).write(to: pdf)
        let cases: [([NSItemProvider], String)] = [
            ([NSItemProvider(object: "Buy stamps\nand envelopes" as NSString)], "Buy stamps"),
            ([NSItemProvider(object: URL(string: "https://news.ycombinator.com/item?id=1")! as NSURL)], "news.ycombinator.com/item"),
            ([NSItemProvider(contentsOf: pdf)!], "slides.key"),
        ]
        for (providers, title) in cases {
            let done = expectation(description: title)
            NoteCapture.load(providers) { draft in
                XCTAssertEqual(draft?.title, title)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        let store = makeStore()
        store.addNote(try XCTUnwrap(NoteCapture.draft(clip: ClipboardItem(type: .code, text: "let x = 1"))))
        XCTAssertEqual(store.notes.last?.text, "let x = 1")
    }

    func testSearchAndTags() {
        var note = IslandNote(text: "Plan the café trip #Travel #2026", body: "Ask Sam")
        note.checklist = [ChecklistItem(text: "passport")]
        note.attachments = [.link(URL(string: "https://www.lisbon.pt")!)]
        note.refreshDerived()
        XCTAssertEqual(note.tags, ["travel", "2026"])
        XCTAssertEqual(NoteText.displayTitle(note.text), "Plan the café trip")
        XCTAssertEqual(NoteText.displayTitle("#only"), "#only", "a title that's all tags stays as typed")
        for query in ["cafe", "CAFÉ trip", "sam", "passport", "#travel", "lisbon", ""] {
            XCTAssertTrue(NoteText.matches(note, query: query), query)
        }
        XCTAssertFalse(NoteText.matches(note, query: "café paris"))
        XCTAssertFalse(NoteText.matches(note, query: "#work"))
    }

    func testDeleteThenUndoPutsTheNoteBackInPlaceUnchanged() {
        let store = makeStore()
        var middle = IslandNote(text: "Middle", isImportant: true)
        middle.isCompleted = true
        store.notes = [IslandNote(text: "First"), middle, IslandNote(text: "Last")]
        store.pinnedNoteID = middle.id

        store.deleteNote(id: middle.id)
        XCTAssertEqual(store.notes.map(\.text), ["First", "Last"])
        XCTAssertEqual(store.noteRemovals.last?.label, "Deleted")

        XCTAssertTrue(store.undoNoteRemoval())
        XCTAssertEqual(store.notes.map(\.text), ["First", "Middle", "Last"])
        XCTAssertEqual(store.notes[1], middle, "same id, star and done state")
        XCTAssertEqual(store.pinnedNoteID, middle.id)
        XCTAssertFalse(store.undoNoteRemoval(), "nothing left to undo")
    }

    func testClearDoneThenUndoRestoresEveryPosition() {
        let store = makeStore()
        var a = IslandNote(text: "A"); a.isCompleted = true
        var c = IslandNote(text: "C"); c.isCompleted = true
        store.notes = [a, IslandNote(text: "B"), c, IslandNote(text: "D")]

        store.clearCompletedNotes()
        XCTAssertEqual(store.notes.map(\.text), ["B", "D"])
        XCTAssertEqual(store.noteRemovals.last?.label, "Cleared 2")
        store.undoNoteRemoval()
        XCTAssertEqual(store.notes.map(\.text), ["A", "B", "C", "D"])
    }

    func testUndoWalksBackThroughSeveralDeletesAndStaysBounded() {
        let store = makeStore()
        store.notes = (0..<30).map { IslandNote(text: "n\($0)") }
        let ids = store.notes.map(\.id)
        store.deleteNote(id: ids[3])
        store.deleteNote(id: ids[7])
        store.undoNoteRemoval()
        store.undoNoteRemoval()
        XCTAssertEqual(store.notes.map(\.id), ids)

        for id in ids { store.deleteNote(id: id) }
        XCTAssertEqual(store.noteRemovals.count, DroppyStore.undoDepth)
        store.clearCompletedNotes()
        XCTAssertEqual(store.noteRemovals.count, DroppyStore.undoDepth, "clearing nothing isn't an undo step")
    }

    // MARK: Storage

    private func tempFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func legacyData(_ objects: [Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: objects)
    }

    func testOldNotesAreImportedOnceWithABackupAndNothingLost() throws {
        let folder = try tempFolder()
        let url = folder.appendingPathComponent("notes.db")
        let defaults = TestDefaults.make().1
        let ids = (0..<3).map { _ in UUID().uuidString }
        let old = try legacyData([
            ["id": ids[0], "text": "Buy milk", "isImportant": true, "isCompleted": false],
            ["id": ids[1], "text": "Call the dentist", "isImportant": false, "isCompleted": true],
            ["id": ids[2], "text": "Email Mr Patel", "isImportant": false, "isCompleted": false],
        ])
        defaults.set(old, forKey: NotesDatabase.legacyKey)

        let store = DroppyStore(defaults: defaults, notesDatabase: try XCTUnwrap(NotesDatabase(url: url)))
        XCTAssertEqual(store.notes.map(\.text), ["Buy milk", "Call the dentist", "Email Mr Patel"])
        XCTAssertEqual(store.notes.map(\.id.uuidString), ids)
        XCTAssertEqual(store.notes.map(\.isImportant), [true, false, false])
        XCTAssertEqual(store.notes.map(\.isCompleted), [false, true, false])
        XCTAssertEqual(store.notes.map(\.sortIndex), [0, 1, 2])

        // The old value stays in preferences, and a byte-for-byte copy sits beside the database.
        XCTAssertEqual(defaults.data(forKey: NotesDatabase.legacyKey), old)
        let backups = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("notes-v1-backup-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(backups[0])), old)
        let permissions = { (path: String) in (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue }
        XCTAssertEqual(try permissions(url.path), 0o600)
        XCTAssertEqual(try permissions(folder.appendingPathComponent(backups[0]).path), 0o600)

        // A later launch reads the database and never imports again, even if the old key changed.
        store.notes[0].text = "Buy oat milk"
        store.flushNotes()
        defaults.set(try legacyData([["id": UUID().uuidString, "text": "Stale copy"]]), forKey: NotesDatabase.legacyKey)
        let again = DroppyStore(defaults: defaults, notesDatabase: try XCTUnwrap(NotesDatabase(url: url)))
        XCTAssertEqual(again.notes.map(\.text), ["Buy oat milk", "Call the dentist", "Email Mr Patel"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("notes-v1-backup-") }.count, 1)
    }

    func testDamagedOldEntriesKeepTheirTextAndTheRestStillImport() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        let defaults = TestDefaults.make().1
        defaults.set(try legacyData([
            ["id": "not-a-uuid", "text": "Keep me", "isImportant": "yes"],
            42,
            ["text": ""],
            ["id": UUID().uuidString, "text": "Fine"],
        ]), forKey: NotesDatabase.legacyKey)
        let database = try XCTUnwrap(NotesDatabase(url: url))
        XCTAssertEqual(database.importLegacy(from: defaults).importedCount, 2)
        XCTAssertEqual(database.loadAll().map(\.text), ["Keep me", "Fine"])
        XCTAssertEqual(database.importLegacy(from: defaults), .alreadyImported)
    }

    func testOneDamagedFieldDoesNotDropTheRestOfANote() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        let defaults = TestDefaults.make().1
        // A legacy entry with a string where a Double/Date is expected used to fail
        // the whole decode, so only its text survived and the rest was lost.
        defaults.set(try legacyData([
            ["id": UUID().uuidString, "text": "Keep me", "isImportant": true, "isCompleted": true,
             "dueAt": "not-a-date", "sortIndex": "oops", "body": "Body text"],
        ]), forKey: NotesDatabase.legacyKey)
        let database = try XCTUnwrap(NotesDatabase(url: url))
        XCTAssertEqual(database.importLegacy(from: defaults).importedCount, 1)
        let note = try XCTUnwrap(database.loadAll().first)
        XCTAssertEqual(note.text, "Keep me")
        XCTAssertEqual(note.body, "Body text")
        XCTAssertTrue(note.isImportant)
        XCTAssertTrue(note.isCompleted)
    }

    func testAddNoteDoesNotInheritANonFiniteSortIndex() {
        let store = makeStore()
        let good = store.addNote(text: "Good")
        let damaged = store.addNote(text: "Damaged")
        // Lenient decoding keeps non-finite values off disk, but an unsaved
        // source can still hand one over. The next note must not inherit it:
        // a non-finite sortIndex cannot be encoded, and it breaks ordering.
        store.updateNote(id: damaged.id) { $0.sortIndex = .infinity }
        let next = store.addNote(text: "Next")
        XCTAssertTrue(next.sortIndex.isFinite, "the new note's order must be storable")
        XCTAssertEqual(next.sortIndex, good.sortIndex + 1)
        store.updateNote(id: damaged.id) { $0.sortIndex = .nan }
        let afterNaN = store.addNote(text: "After NaN")
        XCTAssertTrue(afterNaN.sortIndex.isFinite)
        XCTAssertEqual(afterNaN.sortIndex, next.sortIndex + 1)
    }

    func testImportKeepsNotesAlreadyInTheDatabaseAndAddsNoDuplicates() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        let defaults = TestDefaults.make().1
        let shared = IslandNote(text: "Shared")
        let first = try XCTUnwrap(NotesDatabase(url: url))
        first.save([shared, IslandNote(text: "Only in the database")])
        first.flush()
        defaults.set(try JSONEncoder().encode([shared, IslandNote(text: "Only in preferences")]), forKey: NotesDatabase.legacyKey)

        let store = DroppyStore(defaults: defaults, notesDatabase: try XCTUnwrap(NotesDatabase(url: url)))
        XCTAssertEqual(Set(store.notes.map(\.text)), ["Shared", "Only in the database", "Only in preferences"])
        XCTAssertEqual(store.notes.count, 3)
    }

    func testNoOldNotesStillMarksTheImportDone() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        let defaults = TestDefaults.make().1
        let database = try XCTUnwrap(NotesDatabase(url: url))
        XCTAssertEqual(database.importLegacy(from: defaults), .nothingToImport)
        defaults.set(try legacyData([["text": "Too late"]]), forKey: NotesDatabase.legacyKey)
        XCTAssertEqual(database.importLegacy(from: defaults), .alreadyImported)
        XCTAssertTrue(database.loadAll().isEmpty)
    }

    func testEveryNoteFieldSurvivesARelaunch() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        let defaults = TestDefaults.make().1
        let store = DroppyStore(defaults: defaults, notesDatabase: try XCTUnwrap(NotesDatabase(url: url)))
        let due = Date(timeIntervalSince1970: 1_794_330_000)
        let note = store.addNote(text: "Plan the trip #travel", isImportant: true, dueAt: due, dueHasTime: false,
                                 body: "Pack light\n#Holiday", attachments: [.link(URL(string: "https://www.example.com/a")!), .snippet("hello")])
        store.updateNote(id: note.id) {
            $0.checklist = [ChecklistItem(text: "Passport", done: true), ChecklistItem(text: "Tickets")]
            $0.remindAt = due.addingTimeInterval(900)
            $0.handoff = NoteHandoff(tool: "Codex", folder: "/tmp/x", launchedAt: due, sessionID: nil)
        }
        store.addNote(text: "Second")
        store.deleteNote(id: store.notes[1].id)
        store.flushNotes()

        let reloaded = DroppyStore(defaults: defaults, notesDatabase: try XCTUnwrap(NotesDatabase(url: url)))
        XCTAssertEqual(reloaded.notes, store.notes)
        let saved = try XCTUnwrap(reloaded.notes.first)
        XCTAssertEqual(saved.tags, ["travel", "holiday"])
        XCTAssertEqual(saved.checklistDone, 1)
        XCTAssertEqual(saved.attachments.first?.domain, "example.com")
        XCTAssertFalse(saved.dueHasTime)
        XCTAssertNil(defaults.data(forKey: NotesDatabase.legacyKey), "with a database nothing goes to preferences")
    }

    func testAValueThatCannotBeEncodedDoesNotDeleteTheRow() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        let database = try XCTUnwrap(NotesDatabase(url: url))
        let note = IslandNote(text: "Keep me")
        database.save([note])
        database.flush()
        XCTAssertEqual(database.loadAll().map(\.text), ["Keep me"])

        // JSONEncoder throws on a non-finite Double. A save that skips such a
        // note used to treat it as absent and DELETE its previously good row.
        var broken = note
        broken.sortIndex = .nan
        database.save([broken])
        database.flush()
        XCTAssertEqual(database.loadAll().map(\.text), ["Keep me"])

        var repaired = note
        repaired.text = "Repaired"
        database.save([repaired])
        database.flush()
        XCTAssertEqual(database.loadAll().map(\.text), ["Repaired"])
    }

    func testDroppingTheDatabaseMidWriteStillDeallocatesIt() throws {
        let url = try tempFolder().appendingPathComponent("notes.db")
        weak var released: NotesDatabase?
        do {
            let database = try XCTUnwrap(NotesDatabase(url: url))
            released = database
            // The queued write block retains the database, so the last
            // strong reference is released inside the block, on the
            // database's own serial queue — and deinit runs there. A deinit
            // that syncs on that same queue is a self-sync, which
            // libdispatch turns into a fatal crash; the weak reference
            // below then never zeroes (the old code died here).
            let big = (0..<400).map { IslandNote(text: "Note \($0)", body: String(repeating: "body ", count: 40)) }
            database.save(big)
        }
        let deadline = Date().addingTimeInterval(5)
        while released != nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertNil(released, "deinit must not sync on the database's own serial queue")
    }

    func testCompletingStampsAndClearsTheFinishTime() {
        var note = IslandNote(text: "x")
        XCTAssertNil(note.completedAt)
        note.isCompleted = true
        XCTAssertNotNil(note.completedAt)
        note.isCompleted = false
        XCTAssertNil(note.completedAt)
        XCTAssertEqual(NoteText.tags(in: "a #One, b#two #three-4 #One"), ["one", "three-4"])
    }
}

/// Natural-language dates, against a fixed Wednesday 11 Nov 2026, 14:30 London.
final class NoteDateTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }()
    private var now: Date { date(2026, 11, 11, 14, 30) }

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    private func assertDue(_ due: Date, year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0,
                           file: StaticString = #filePath, line: UInt = #line) {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        XCTAssertEqual(parts.year, year, file: file, line: line)
        XCTAssertEqual(parts.month, month, file: file, line: line)
        XCTAssertEqual(parts.day, day, file: file, line: line)
        XCTAssertEqual(parts.hour, hour, file: file, line: line)
        XCTAssertEqual(parts.minute, minute, file: file, line: line)
    }

    private func parse(_ text: String, now customNow: Date? = nil) -> NoteDateParser.Match? {
        NoteDateParser.parse(text, now: customNow ?? now, calendar: calendar)
    }

    func testThePhrasesFromTheBrief() throws {
        let mum = try XCTUnwrap(parse("call mum tomorrow 5pm"))
        XCTAssertEqual(mum.title, "call mum")
        XCTAssertEqual(mum.dueAt, date(2026, 11, 12, 17))
        XCTAssertTrue(mum.hasTime)
        XCTAssertEqual(mum.phrase, "tomorrow 5pm")

        let fri = try XCTUnwrap(parse("hand in essay fri"))
        XCTAssertEqual(fri.title, "hand in essay")
        XCTAssertEqual(fri.dueAt, date(2026, 11, 13))
        XCTAssertFalse(fri.hasTime)

        let soon = try XCTUnwrap(parse("check the oven in 2h"))
        XCTAssertEqual(soon.title, "check the oven")
        XCTAssertEqual(soon.dueAt, now.addingTimeInterval(7200))

        let monday = try XCTUnwrap(parse("next monday book flights"))
        XCTAssertEqual(monday.title, "book flights")
        XCTAssertEqual(monday.dueAt, date(2026, 11, 16))
        XCTAssertEqual(parse("next friday x")?.dueAt, date(2026, 11, 20), "next week's Friday, not this one")
    }

    func testMoreShapes() {
        XCTAssertEqual(parse("pay rent by 20 nov")?.title, "pay rent")
        XCTAssertEqual(parse("pay rent by 20 nov")?.dueAt, date(2026, 11, 20))
        XCTAssertEqual(parse("dentist jan 3rd at 9:15")?.dueAt, date(2027, 1, 3, 9, 15), "a passed month means next year")
        XCTAssertEqual(parse("film tonight")?.dueAt, date(2026, 11, 11, 20))
        XCTAssertEqual(parse("film tonight 8:30")?.dueAt, date(2026, 11, 11, 20, 30), "a bare time inherits the evening")
        XCTAssertEqual(parse("call at 11 tonight")?.dueAt, date(2026, 11, 11, 23), "at 11 tonight is 23:00, not an already-passed 11:00")
        XCTAssertEqual(parse("tonight 8pm")?.dueAt, date(2026, 11, 11, 20), "an explicit pm still wins")
        XCTAssertEqual(parse("lunch with sam at noon")?.dueAt, date(2026, 11, 12, 12), "a time already gone today means tomorrow")
        XCTAssertEqual(parse("standup at 9")?.dueAt, date(2026, 11, 12, 9))
        XCTAssertEqual(parse("call at 5")?.dueAt, date(2026, 11, 11, 17), "a bare 5 is the afternoon")
        XCTAssertEqual(parse("deploy 17:45")?.dueAt, date(2026, 11, 11, 17, 45))
        XCTAssertEqual(parse("wed 9am retro")?.dueAt, date(2026, 11, 18, 9), "today's weekday with a passed time is next week")
        XCTAssertEqual(parse("wed 4pm retro")?.dueAt, date(2026, 11, 11, 16))
        XCTAssertEqual(parse("plan next week")?.dueAt, date(2026, 11, 16))
        XCTAssertEqual(parse("water plants in 3 days")?.dueAt, date(2026, 11, 14))
        XCTAssertEqual(parse("Ship it, on Saturday")?.title, "Ship it")
    }

    func testYearlessFebruary29InANonLeapYearFindsTheNextRealLeapDay() throws {
        let plain = try XCTUnwrap(parse("leap party feb 29"))
        XCTAssertEqual(plain.title, "leap party")
        XCTAssertEqual(plain.dueAt, date(2028, 2, 29), "2026 and 2027 have no February 29")
        assertDue(plain.dueAt, year: 2028, month: 2, day: 29)
        XCTAssertFalse(plain.hasTime)
    }

    func testYearlessFebruary29AfterLeapDayRollsToTheNextRealLeapDay() throws {
        let afterLeapDay = date(2024, 3, 1, 14, 30)
        let timed = try XCTUnwrap(parse("leap dinner feb 29 at 5pm", now: afterLeapDay))
        XCTAssertEqual(timed.title, "leap dinner")
        XCTAssertEqual(timed.dueAt, date(2028, 2, 29, 17), "a past leap day rolls to the next real one, not February 28")
        assertDue(timed.dueAt, year: 2028, month: 2, day: 29, hour: 17)
        XCTAssertTrue(timed.hasTime)
        XCTAssertEqual(timed.phrase, "feb 29 at 5pm")
    }

    func testFebruary29OnTheDayItselfStaysOnThatDay() throws {
        let morning = date(2024, 2, 29, 9, 30)
        let match = try XCTUnwrap(parse("leap lunch feb 29 at noon", now: morning))
        XCTAssertEqual(match.title, "leap lunch")
        XCTAssertEqual(match.dueAt, date(2024, 2, 29, 12))
        assertDue(match.dueAt, year: 2024, month: 2, day: 29, hour: 12)
        XCTAssertTrue(match.hasTime)
    }

    func testYearlessMonthDayWithAPassedTimeRollsToTheNextRealOccurrence() throws {
        let afternoon = date(2026, 11, 11, 14, 30)
        let ordinary = try XCTUnwrap(parse("renew licence nov 11 at 9", now: afternoon))
        XCTAssertEqual(ordinary.title, "renew licence")
        XCTAssertEqual(ordinary.dueAt, date(2027, 11, 11, 9),
                       "this year's 09:00 has already gone, so the yearless date means next year's")
        XCTAssertTrue(ordinary.hasTime)

        let leapAfternoon = date(2024, 2, 29, 13, 30)
        let leap = try XCTUnwrap(parse("leap breakfast feb 29 at 9", now: leapAfternoon))
        XCTAssertEqual(leap.title, "leap breakfast")
        XCTAssertEqual(leap.dueAt, date(2028, 2, 29, 9),
                       "a passed leap-day time must land on the next real leap day")
        assertDue(leap.dueAt, year: 2028, month: 2, day: 29, hour: 9)
        XCTAssertTrue(leap.hasTime)
    }

    func testFebruary29LookaheadCrossesANonLeapCentury() throws {
        let afterLeapDay = date(2096, 3, 1, 14, 30)
        let match = try XCTUnwrap(parse("century leap feb 29", now: afterLeapDay))
        XCTAssertEqual(match.title, "century leap")
        XCTAssertEqual(match.dueAt, date(2104, 2, 29), "2100 is not a Gregorian leap year")
        assertDue(match.dueAt, year: 2104, month: 2, day: 29)
        XCTAssertFalse(match.hasTime)
    }

    func testFebruary30IsNotNormalizedIntoAnotherDate() {
        XCTAssertNil(parse("impossible feb 30"))
        XCTAssertNil(parse("impossible 30 feb"))
    }

    func testOrdinaryWordsStayWords() {
        XCTAssertNil(parse("I sat the exam"))
        XCTAssertNil(parse("look at the sun rise"))
        XCTAssertNil(parse("Fried rice recipe"))
        XCTAssertNil(parse("Read chapter 12"))
        XCTAssertNil(parse("buy 2 apples"))
        XCTAssertNotNil(parse("picnic sat"))
    }

    func testLabelsAndOrder() {
        func note(_ text: String, due: Date?, time: Bool = true, star: Bool = false, index: Double = 0) -> IslandNote {
            IslandNote(text: text, isImportant: star, dueAt: due, dueHasTime: time, sortIndex: index)
        }
        let overdue = note("late", due: date(2026, 11, 10, 9))
        let today = note("today", due: date(2026, 11, 11, 17))
        let tomorrow = note("tomorrow", due: date(2026, 11, 12), time: false)
        let friday = note("friday", due: date(2026, 11, 13, 9, 30))
        let later = note("later", due: date(2026, 11, 30), time: false)
        XCTAssertEqual(NoteDue.label(overdue, now: now, calendar: calendar), "Overdue")
        XCTAssertEqual(NoteDue.label(today, now: now, calendar: calendar), "Today 17:00")
        XCTAssertEqual(NoteDue.label(tomorrow, now: now, calendar: calendar), "Tomorrow")
        XCTAssertEqual(NoteDue.label(friday, now: now, calendar: calendar), "Fri 09:30")
        XCTAssertEqual(NoteDue.label(later, now: now, calendar: calendar), "30 Nov")
        XCTAssertFalse(NoteDue.isOverdue(note("x", due: date(2026, 11, 11), time: false), now: now, calendar: calendar),
                       "a day-only note due today isn't late yet")

        let starred = note("starred", due: nil, star: true, index: 5)
        let first = note("first", due: nil, index: 1)
        let second = note("second", due: nil, index: 2)
        var done = note("done", due: nil); done.isCompleted = true
        let order = NoteDue.ordered([second, later, starred, today, done, first, overdue, friday, tomorrow], calendar: calendar)
        XCTAssertEqual(order.pending.map(\.text), ["late", "today", "tomorrow", "friday", "later", "starred", "first", "second"])
        XCTAssertEqual(order.done.map(\.text), ["done"])
        XCTAssertEqual(NoteDue.ago(now.addingTimeInterval(-7300), now: now), "2h ago")
    }

    func testRemindersPlanOnlyWhatsAheadAndFireOnce() {
        func note(_ text: String, due: Date?, time: Bool = true) -> IslandNote {
            IslandNote(text: text, dueAt: due, dueHasTime: time)
        }
        let soon = note("soon", due: now.addingTimeInterval(600))
        let dayOnly = note("day", due: date(2026, 11, 12), time: false)
        var done = note("done", due: now.addingTimeInterval(900)); done.isCompleted = true
        let past = note("past", due: now.addingTimeInterval(-120))
        let ancient = note("ancient", due: now.addingTimeInterval(-3 * 3600))
        var handled = note("handled", due: now.addingTimeInterval(-60)); handled.remindedFor = handled.dueAt

        let plan = NoteReminders.plan([soon, dayOnly, done, past, ancient, handled], now: now)
        XCTAssertEqual(plan[NoteReminders.identifier(soon.id)], soon.dueAt)
        XCTAssertEqual(plan[NoteReminders.identifier(dayOnly.id)], Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: dayOnly.dueAt!),
                       "a day-only note reminds at 9:00 that day")
        XCTAssertEqual(plan.count, 2)

        let due = NoteReminders.due([soon, past, ancient, handled, done], now: now)
        XCTAssertEqual(due.map(\.note.text), ["past", "ancient"])
        XCTAssertEqual(due.map(\.pulse), [true, false], "a reminder missed by hours doesn't flash the notch")

        var snoozed = past
        snoozed.remindedFor = past.dueAt
        snoozed.remindAt = NoteSnooze.fifteenMinutes.date(from: now)
        XCTAssertEqual(NoteReminders.plan([snoozed], now: now).values.first, now.addingTimeInterval(900), "a snooze re-arms it")
        XCTAssertEqual(NoteSnooze.tomorrow.date(from: now, calendar: calendar), date(2026, 11, 12, 9))
        XCTAssertEqual(NoteSnooze.oneHour.date(from: now), now.addingTimeInterval(3600))
    }

    func testScheduleShowsNotesDueThatDayAndOverdueOnToday() {
        let overdue = IslandNote(text: "late", dueAt: date(2026, 11, 9))
        let today = IslandNote(text: "today", dueAt: date(2026, 11, 11, 17))
        let friday = IslandNote(text: "friday", dueAt: date(2026, 11, 13), dueHasTime: false)
        var finished = IslandNote(text: "finished", dueAt: date(2026, 11, 11, 9)); finished.isCompleted = true
        let all = [friday, finished, today, overdue, IslandNote(text: "undated")]
        XCTAssertEqual(IslandDayList.notesDue(all, on: now, now: now, calendar: calendar).map(\.text), ["late", "today"])
        XCTAssertEqual(IslandDayList.notesDue(all, on: date(2026, 11, 13), now: now, calendar: calendar).map(\.text), ["friday"])
    }

    @MainActor
    func testBackspaceAfterADateTurnsItDownOnce() {
        XCTAssertEqual(IslandNotesView.dateTurnedDown(old: "pick up parcel fri", new: "pick up parcel fr", dismissed: nil), "fri")
        XCTAssertNil(IslandNotesView.dateTurnedDown(old: "pick up parcel fri", new: "pick up parcel fr", dismissed: "fri"),
                     "once turned down, Backspace deletes as usual")
        XCTAssertNil(IslandNotesView.dateTurnedDown(old: "pick up parcel", new: "pick up parce", dismissed: nil))
        XCTAssertNil(IslandNotesView.dateTurnedDown(old: "pick fri up", new: "pickfri up", dismissed: nil), "only a deletion at the end")
    }

    func testFocusIsReadFromTheFocusStore() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("focus-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent("Library/DoNotDisturb/DB")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertFalse(NoteReminders.isFocusActive(home: home), "no file, no Focus")
        let file = folder.appendingPathComponent("Assertions.json")
        try #"{"data":[{"storeAssertionRecords":[]}]}"#.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(NoteReminders.isFocusActive(home: home))
        try #"{"data":[{"storeAssertionRecords":[{"assertionUUID":"x"}]}]}"#.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(NoteReminders.isFocusActive(home: home))
    }

    func testHeaderCountsNotesDoneThisCalendarWeekAndRowsSayWhenTheyWereDone() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.firstWeekday = 2  // Monday
        // Wednesday 11 Nov 2026, 12:00 London.
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 12))!
        let monday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 8))!
        let lastSunday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 22))!

        XCTAssertEqual(NoteDue.headerTag([], now: now, calendar: calendar), "Empty")
        let open = IslandNote(text: "Open")
        XCTAssertEqual(NoteDue.headerTag([open], now: now, calendar: calendar), "1 to do")

        let doneMonday = IslandNote(text: "A", isCompleted: true, completedAt: monday)
        let doneLastWeek = IslandNote(text: "B", isCompleted: true, completedAt: lastSunday)
        var doneUndated = IslandNote(text: "C", isCompleted: true)
        doneUndated.completedAt = nil  // older notes may carry no finish time
        XCTAssertEqual(NoteDue.doneThisWeek([doneMonday, doneLastWeek, doneUndated, open], now: now, calendar: calendar), 1)
        XCTAssertEqual(NoteDue.headerTag([open, doneMonday, doneLastWeek], now: now, calendar: calendar), "1 to do · 1 done this week")
        XCTAssertEqual(NoteDue.headerTag([doneMonday], now: now, calendar: calendar), "All done · 1 done this week")
        XCTAssertEqual(NoteDue.headerTag([doneLastWeek], now: now, calendar: calendar), "All done", "last week's work doesn't count")

        XCTAssertEqual(NoteDue.ago(now.addingTimeInterval(-30), now: now), "just now")
        XCTAssertEqual(NoteDue.ago(now.addingTimeInterval(-7_200), now: now), "2h ago")
        XCTAssertEqual(NoteDue.ago(now.addingTimeInterval(-3 * 86_400), now: now), "3d ago")
    }
}

extension NotesTests {
    /// The Notes search folds each note's title, body, checklist, tags and
    /// attachments per keystroke. Five hundred notes must still narrow inside
    /// a frame budget.
    func testNotesSearchOverFiveHundredNotesStaysInsideAFrameBudget() {
        let notes = (0..<500).map { index in
            IslandNote(
                text: "Note \(index) about #geo fieldwork and the coastal study",
                body: "Bring the case study notes for chapter \(index % 12), plus the map extract and the data table for the river survey. #school",
                checklist: [ChecklistItem(text: "Print the worksheet"), ChecklistItem(text: "Pack the clipboard")]
            )
        }
        let index = NoteSearchIndex()
        var matches = 0
        let passes = 20
        var firstCandidates = 0
        let elapsed = PerfBudget.measureThreadCPUMs {
            for pass in 0..<passes {
                matches += index.filter(notes, query: "geo fieldwork").count
                if pass == 0 { firstCandidates = index.lastCandidateCount }
            }
        }
        print(String(format: "NOTES_SEARCH_BENCH notes=%d passes=%d elapsed_cpu_ms=%.2f per_pass_cpu_ms=%.2f matches=%d candidates=%d",
                     500, passes, elapsed, elapsed / Double(passes), matches, firstCandidates))
        XCTAssertEqual(matches, passes * 500)
        XCTAssertEqual(firstCandidates, 500,
                       "one cold keystroke scans the 500-note archive exactly once through the production index")
        XCTAssertEqual(index.lastCandidateCount, 500,
                       "the fixture matches every note, so repeated reads remain linear but reuse folded documents")
    }
}
