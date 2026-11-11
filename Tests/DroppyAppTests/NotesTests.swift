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
}
