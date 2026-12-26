import SwiftUI
import UniformTypeIdentifiers

extension IslandNotesView {
    func mutate(_ change: () -> Void) {
        withAnimation(ListMotion.animation(reduceMotion: reduceMotion), change)
    }

    func addNote() {
        let text = trimmedDraft
        guard !text.isEmpty else { return }
        let match = draftMatch
        mutate {
            store.addNote(text: match?.title ?? text, isImportant: important, dueAt: match?.dueAt, dueHasTime: match?.hasTime ?? true)
        }
        draft = ""
        important = false
        dismissedPhrase = nil
    }

    func perform(_ action: NoteRow.Action, on note: IslandNote) {
        island.lastInteraction = Date()
        draggingID = nil // a drag that was let go outside a row never told us
        switch action {
        case .toggleDone: mutate { store.toggleNoteCompleted(note.id) }
        case .toggleStar: mutate { store.toggleNoteImportant(note.id) }
        case .showInIsland: store.pinnedNoteID = note.id
        case .beginEdit: expand(note)
        case .delete:
            if expandedID == note.id { expandedID = nil; confirmDeleteID = nil }
            mutate { store.deleteNote(id: note.id) }
        case .setDue(let date, let hasTime):
            mutate { store.updateNote(id: note.id) { $0.dueAt = date; $0.dueHasTime = hasTime; $0.remindAt = nil; $0.remindedFor = nil } }
        case .snooze(let option): NoteReminders.shared.snooze(note.id, option)
        case .handOff:
            island.isEditingText = true
            withAnimation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) { handoffNoteID = note.id }
        case .filterTag(let tag):
            withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) {
                tagFilter = tagFilter == tag ? nil : tag
            }
        case .openHandoff:
            guard let handoff = note.handoff, let session = NoteHandoffs.session(for: handoff, in: agents.sessions) else { return }
            AgentLauncher.open(session, fallback: {})
        }
    }

    // MARK: Agents

    /// The live state of the session a note was handed to.
    func handoffStatus(_ note: IslandNote) -> NoteHandoffs.Status? {
        guard let handoff = note.handoff, !note.isCompleted else { return nil }
        _ = handoffSessionsDigest
        return NoteHandoffs.status(handoff, session: NoteHandoffs.session(for: handoff, in: agents.sessions), now: clockNow)
    }

    /// Folders of earlier hand-offs, then where agents have worked lately, newest first.
    var recentFolders: [String] {
        _ = handoffSessionsDigest
        let fromAgents = agents.sessions.sorted { $0.statusSince > $1.statusSince }.compactMap(\.repoPath)
        let fromNotes = store.notes.compactMap(\.handoff).sorted { $0.launchedAt > $1.launchedAt }.map(\.folder)
        var seen = Set<String>()
        return (fromNotes + fromAgents).filter { path in
            var isFolder: ObjCBool = false
            return seen.insert(path).inserted && FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
        }.prefix(6).map { $0 }
    }

    func startHandoff(_ note: IslandNote, tool: AgentSession.Tool, folder: URL) {
        switch NoteHandoffs.start(note, tool: tool, folder: folder) {
        case .success(let handoff):
            store.updateNote(id: note.id) { $0.handoff = handoff }
            LiveActivityCenter.shared.announce(L10n.f("Handed to %@", tool.rawValue), symbol: "paperplane.fill", tint: DroppyUI.cautionHex)
        case .failure(let error):
            let message = switch error {
            case .notInstalled: L10n.f("%@ isn't installed", tool.rawValue)
            case .folderMissing: L10n.s("That folder is gone")
            case .couldNotWrite, .terminalFailed: L10n.s("Couldn't open Terminal")
            }
            LiveActivityCenter.shared.announce(message, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.dangerHex)
        }
        withAnimation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) { handoffNoteID = nil }
        island.isEditingText = false
    }

    /// Remembers when a handed-off agent finished, so the note still says so once its session is gone.
    func recordFinishedHandoffs(_ sessions: [AgentSession]) {
        let now = clockNow
        for note in store.notes where !note.isCompleted {
            guard let handoff = note.handoff, handoff.finishedAt == nil,
                  NoteHandoffs.status(handoff, session: NoteHandoffs.session(for: handoff, in: sessions), now: now) == .finished else { continue }
            store.updateNote(id: note.id) { $0.handoff?.finishedAt = now }
        }
    }

    // MARK: Keyboard

    /// Rows in the order they're drawn.
    /// The notes on screen, top to bottom: arrow keys must not step into Done
    /// notes the list is hiding.
}
