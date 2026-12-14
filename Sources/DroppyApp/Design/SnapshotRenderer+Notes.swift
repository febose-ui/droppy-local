import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderNotesScenes(scene: Scene) {
        let store = scene.store
        let island = scene.island
        let screenModel = scene.screenModel
        let url = scene.url

        if let review = store.notes.first(where: { $0.text.hasPrefix("Review") }) {
            store.deleteNote(id: review.id)
            IslandNotesView.previewShowsUndo = true
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
                size: notchSize(),
                to: url.appendingPathComponent("notch-notes-undo.png")
            )
            IslandNotesView.previewShowsUndo = false
            store.undoNoteRemoval()
        }

        let trip = store.addNote(text: "Plan the Lisbon trip", dueAt: Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: SnapshotRenderer.fixtureNow)),
                                 dueHasTime: false, body: "Flights are cheapest on Tuesdays.\nAsk Sam about the flat.")
        store.updateNote(id: trip.id) {
            $0.checklist = [ChecklistItem(text: "Book flights", done: true), ChecklistItem(text: "Renew passport", done: true),
                            ChecklistItem(text: "Find a flat"), ChecklistItem(text: "Travel insurance"), ChecklistItem(text: "Pack")]
            let itinerary = FileManager.default.temporaryDirectory.appendingPathComponent("itinerary.pdf")
            try? Data("snapshot".utf8).write(to: itinerary)
            $0.attachments = [.link(URL(string: "https://www.tap.pt/lisbon")!), .file(itinerary)]
        }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-checklist.png")
        )
        // A static render can't scroll to the open card, so this one shows a short list.
        let fullList = store.notes
        store.notes = fullList.filter { $0.id == trip.id || $0.text.hasPrefix("Bring") }
        IslandNotesView.previewExpanded = trip.id
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-expanded.png")
        )
        IslandNotesView.previewExpanded = nil
        store.notes = fullList.filter { $0.id != trip.id }

        // Notes handed to agents: one Codex run still working, one Claude run finished.
        let seededSessions = AgentMonitor.shared.sessions
        let shop = FileManager.default.temporaryDirectory.appendingPathComponent("shop")
        try? FileManager.default.createDirectory(at: shop, withIntermediateDirectories: true)
        let handoffList = store.notes
        let launched = SnapshotRenderer.fixtureNow.addingTimeInterval(-240)
        AgentMonitor.shared.seedForPreview([
            AgentSession(id: "codex-h", tool: .codex, project: "shop", task: "Fix the flaky checkout test", activity: "Running swift test",
                         isWorking: true, startedAt: launched.addingTimeInterval(3), statusSince: launched.addingTimeInterval(3), repoPath: shop.path),
            AgentSession(id: "claude-h", tool: .claude, project: "shop", task: "Write the release notes", activity: nil,
                         isWorking: false, startedAt: launched.addingTimeInterval(2), statusSince: SnapshotRenderer.fixtureNow.addingTimeInterval(-30),
                         nativeSessionID: "preview-session", repoPath: shop.path),
        ])
        var flaky = IslandNote(text: "Fix the flaky checkout test", body: "Fails about 1 in 5 runs on CI.", sortIndex: 0)
        flaky.handoff = NoteHandoff(tool: "Codex", folder: shop.path, launchedAt: launched)
        var release = IslandNote(text: "Write the release notes for 1.1", sortIndex: 1)
        release.handoff = NoteHandoff(tool: "Claude Code", folder: shop.path, launchedAt: launched, sessionID: "preview-session")
        store.notes = [flaky, release] + handoffList.filter { $0.text.hasPrefix("Bring") }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-handoff.png")
        )
        IslandNotesView.previewHandoff = flaky.id
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-handoff-chooser.png")
        )
        IslandNotesView.previewHandoff = nil
        store.notes = handoffList
        AgentMonitor.shared.seedForPreview(seededSessions)

        // Enough notes for the search row, with #tags as chips; then filtered by one.
        let searchList = store.notes
        store.notes = [
            "Book the band for the party #party", "Order the cake #party", "Renew the car insurance #admin",
            "Send invoice to Northwind #work #admin", "Draft the Q4 plan #work", "Call the plumber", "Return the library books",
            "Pick up dry cleaning", "Water the plants",
        ].enumerated().map { IslandNote(text: $0.element, sortIndex: Double($0.offset)) }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-search.png")
        )
        IslandNotesView.previewTag = "admin"
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-tag.png")
        )
        IslandNotesView.previewTag = nil
        store.notes = searchList

        // The Done section with finish times: one pending note above three finished ones.
        let doneList = store.notes
        func finished(_ text: String, _ ago: TimeInterval) -> IslandNote {
            var note = IslandNote(text: text, isCompleted: true)
            note.completedAt = SnapshotRenderer.fixtureNow.addingTimeInterval(-ago)
            return note
        }
        store.notes = doneList.filter { $0.text.hasPrefix("Bring") } + [
            finished("Pack school bag", 2 * 3600), finished("Hand in the chemistry write-up", 25 * 60),
            finished("Print the bus timetable", 2 * 86_400),
        ]
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-done.png")
        )
        store.notes = doneList

        IslandNotesView.previewDraft = "call mum tomorrow 5pm"
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-compose.png")
        )
        IslandNotesView.previewDraft = nil

        store.notes = []
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .notes),
            size: notchSize(),
            to: url.appendingPathComponent("notch-notes-empty.png")
        )
    }
}
