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
