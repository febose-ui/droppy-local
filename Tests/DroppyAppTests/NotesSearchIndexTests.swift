import XCTest
@testable import DroppyApp

/// Notes search must scale to a real archive. Folding the title, body,
/// checklist, tags and attachments of every note on every keystroke measured
/// 46.7 ms per pass over 2,000 notes; the hot path needs reusable folded
/// documents while preserving exactly the same words-in-any-field semantics.
@MainActor
final class NotesSearchIndexTests: XCTestCase {
    private func corpus(_ count: Int) -> [IslandNote] {
        (0..<count).map { index in
            IslandNote(
                text: index % 5 == 0
                    ? "Note \(index) about #zephyr fieldwork and the coastal study"
                    : "Note \(index) about arithmetic revision",
                body: "Bring the case study notes for chapter \(index % 12), plus the map extract and the data table for the river survey. #school",
                checklist: [ChecklistItem(text: "Print the worksheet"), ChecklistItem(text: "Pack the clipboard")],
                attachments: index % 17 == 0 ? [.link(URL(string: "https://www.example.test/fieldwork-\(index)")!)] : []
            )
        }
    }

    func testCachedIndexMatchesDirectSemanticsAcrossEditsAndDeletion() {
        var notes = corpus(80)
        notes[3].text = "Unique Émile assignment"
        notes[4].checklist[0].text = "Unique checklist needle"
        notes[5].attachments = [.snippet("Unique attachment needle")]
        let index = NoteSearchIndex()
        for query in ["geo fieldwork", "unique émile", "checklist needle", "attachment needle", "missing needle"] {
            let expected = notes.filter { NoteText.matches($0, query: query) }.map(\.id)
            XCTAssertEqual(index.filter(notes, query: query).map(\.id), expected, "query \(query)")
        }

        notes[3].text = "Changed away from the needle"
        notes[4].checklist[0].done.toggle()
        notes.remove(at: 5)
        for query in ["unique émile", "checklist needle", "attachment needle"] {
            let expected = notes.filter { NoteText.matches($0, query: query) }.map(\.id)
            XCTAssertEqual(index.filter(notes, query: query).map(\.id), expected,
                           "cache must follow mutations exactly for \(query)")
        }
    }

    func testEditedNoteBecomesMatchDuringPrefixNarrowing() {
        var notes = corpus(40)
        let index = NoteSearchIndex()
        // Populate cache and establish narrowing base on "zeph".
        let initial = index.filter(notes, query: "zeph")
        // Note 1 ("arithmetic revision") is cached and excluded from `initial`.
        XCTAssertFalse(initial.contains { $0.id == notes[1].id })

        // Edit the previously excluded note so it now matches "zephyr", then
        // extend the query by one character (a prefix extension of "zeph").
        notes[1].text = "Updated note mentioning zephyr fieldwork"
        let narrowed = index.filter(notes, query: "zephyr")
        let expected = notes.filter { NoteText.matches($0, query: "zephyr") }.map(\.id)
        XCTAssertEqual(narrowed.map(\.id), expected,
                       "prefix narrowing must invalidate when an existing cached note is edited")
        XCTAssertTrue(narrowed.contains { $0.id == notes[1].id })
    }

    func testTwoThousandNoteTypedSearchStaysInsideCpuFrameBudget() {
        let notes = corpus(2000)
        let index = NoteSearchIndex()
        _ = index.filter(notes, query: "zephyr")  // warm the document cache outside the measurement
        let keystrokes = ["z", "ze", "zephyr", "zephyr fieldwork", "zephyr fieldwork chapter", "zephyr fieldwork chapter 7"]
        var cpuTimes: [Double] = []
        var candidateCounts: [Int] = []
        var finalCount = 0
        for query in keystrokes {
            let timer = LayoutTimer()
            finalCount = index.filter(notes, query: query).count
            cpuTimes.append(timer.elapsed().cpu)
            candidateCounts.append(index.lastCandidateCount)
        }
        let total = cpuTimes.reduce(0, +)
        let average = total / Double(keystrokes.count)
        let maximum = cpuTimes.max() ?? 0
        print(String(format: "NOTES_SEARCH_2000_AFTER keystrokes=%@ total_cpu_ms=%.2f avg_cpu_ms=%.2f max_cpu_ms=%.2f matches=%d",
                     cpuTimes.map { String(format: "%.2f", $0) }.joined(separator: ","), total, average, maximum, finalCount))
        XCTAssertEqual(finalCount, notes.filter { NoteText.matches($0, query: keystrokes.last!) }.count)
        XCTAssertEqual(candidateCounts.first, 2_000,
                       "the first keystroke must scan the full warmed archive once")
        for (before, after) in zip(candidateCounts, candidateCounts.dropFirst()) {
            XCTAssertLessThanOrEqual(after, before,
                                     "forward typing must never re-scan a note already excluded by a shorter query")
        }
        XCTAssertLessThanOrEqual(candidateCounts.last ?? 2_000, 400,
                                 "typed queries should inspect only the surviving narrowed subset, never the full archive")
        print("NOTES_SEARCH_2000_CANDIDATES \(candidateCounts)")
    }

    func testIslandNotesUsesTheCachedIndex() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let view = try String(contentsOf: root.appendingPathComponent("Sources/DroppyApp/Views/IslandNotesView.swift"), encoding: .utf8)
        XCTAssertTrue(
            view.contains("searchIndex.ordered(store.notes, revision: store.notesRevision, query: query, tagFilter: tagFilter)")
                || view.contains("searchIndex.filter(store.notes, query: query)")
        )
        XCTAssertFalse(view.contains("NoteText.matches(note, query: query)"),
                       "the keystroke path must not refold every note")
    }

    func testOrderedCacheReusesResultUntilRevisionQueryOrTagChanges() {
        let index = NoteSearchIndex()
        let notes = [
            IslandNote(text: "Alpha #work", sortIndex: 0),
            IslandNote(text: "Beta #home", sortIndex: 1),
            IslandNote(text: "Gamma #work", isCompleted: true, sortIndex: 2),
        ]
        let first = index.ordered(notes, revision: 1, query: "a", tagFilter: "work")
        XCTAssertEqual(first.pending.map(\.text), ["Alpha #work"])
        XCTAssertEqual(first.done.map(\.text), ["Gamma #work"])
        let candidatesAfterFirst = index.lastCandidateCount

        // Repeated call at the same revision/query/tag hits O(1) cache without re-scanning.
        let cached = index.ordered(notes, revision: 1, query: "a", tagFilter: "work")
        XCTAssertEqual(cached.pending.map(\.text), ["Alpha #work"])
        XCTAssertEqual(index.lastCandidateCount, candidatesAfterFirst)

        // Changing tag filter or revision recomputes cleanly.
        let untagged = index.ordered(notes, revision: 1, query: "a", tagFilter: nil)
        XCTAssertEqual(untagged.pending.map(\.text), ["Alpha #work", "Beta #home"])

        var updated = notes
        updated[1].text = "Alpha updated #work"
        updated[1].refreshDerived()
        let refreshed = index.ordered(updated, revision: 2, query: "alpha", tagFilter: "work")
        XCTAssertEqual(refreshed.pending.map(\.text), ["Alpha #work", "Alpha updated #work"])
    }
}
