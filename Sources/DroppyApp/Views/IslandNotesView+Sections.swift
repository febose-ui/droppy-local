import SwiftUI
import UniformTypeIdentifiers

extension IslandNotesView {
    /// "To do", or, once the notes are due at different times, Overdue / Today /
    /// Upcoming / Anytime. A short list of undated notes keeps its plain "To do".
    @ViewBuilder
    func pendingSections(_ pending: [IslandNote]) -> some View {
        let groups = NoteDue.groups(pending)
        if groups.count > 1 {
            ForEach(groups, id: \.group) { entry in
                section(Self.title(for: entry.group), entry.notes, tint: Self.tint(for: entry.group))
            }
        } else {
            section(L10n.s("To do"), pending)
        }
    }

    static func title(for group: NoteDue.Group) -> String {
        switch group {
        case .overdue: L10n.s("Overdue")
        case .today: L10n.s("Today")
        case .upcoming: L10n.s("Upcoming")
        case .anytime: L10n.s("Anytime")
        }
    }

    static func tint(for group: NoteDue.Group) -> Color {
        switch group {
        case .overdue: DroppyUI.danger
        case .today: DroppyUI.amber
        case .upcoming, .anytime: .white.opacity(0.45)
        }
    }

    /// Everything while searching, filtering or short; otherwise the latest few.
    var showsAllDone: Bool { doneExpanded || !query.isEmpty || tagFilter != nil }

    func shownDone(_ done: [IslandNote]) -> [IslandNote] {
        showsAllDone || done.count <= NoteDue.doneShownByDefault ? done : Array(done.prefix(NoteDue.doneShownByDefault))
    }

    @ViewBuilder
    func doneSection(_ done: [IslandNote]) -> some View {
        let hidden = done.count - shownDone(done).count
        let collapsible = query.isEmpty && tagFilter == nil && done.count > NoteDue.doneShownByDefault
        section(L10n.s("Done"), shownDone(done), total: done.count, trailing: {
            HStack(spacing: 10) {
                if collapsible {
                    Button {
                        withAnimation(ListMotion.animation(reduceMotion: reduceMotion)) { doneExpanded.toggle() }
                    } label: {
                        Text(hidden > 0 ? L10n.f("Show %lld more", hidden) : L10n.s("Show less"))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(DroppyUI.whiteForeground(0.5))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .accessibilityValue(doneExpanded ? L10n.s("Expanded") : L10n.s("Collapsed"))
                }
                clearDoneButton
            }
        })
    }

    @ViewBuilder
    func section<Trailing: View>(_ title: String, _ notes: [IslandNote],
                                         tint: Color = .white.opacity(0.45), total: Int? = nil,
                                         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(tint)
                    Text("\(total ?? notes.count)")
                        .font(DroppyUI.bodyFont(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(DroppyUI.whiteForeground(0.35))
                        .padding(.horizontal, DroppyUI.Space.xs)
                        .frame(height: 15)
                        .background(.white.opacity(0.07), in: Capsule())
                    Spacer(minLength: 0)
                    trailing()
                }
                .padding(.horizontal, DroppyUI.Space.xxs)
                ForEach(notes) { note in
                    Group {
                        if expandedID == note.id {
                            NoteEditorCard(note: note, title: $editTitle, focus: $editing,
                                           confirmingDelete: confirmDeleteID == note.id,
                                           update: { change in store.updateNote(id: note.id, change) },
                                           close: {
                                               guard collapse(note.id) else { return }
                                               selectedID = note.id
                                               editing = .list
                                           },
                                           toggleDone: { perform(.toggleDone, on: note) },
                                           toggleStar: { perform(.toggleStar, on: note) },
                                           confirmDelete: {
                                               confirmDeleteID = nil
                                               expandedID = nil
                                               perform(.delete, on: note)
                                           },
                                           keepNote: {
                                               confirmDeleteID = nil
                                               editTitle = note.text
                                               collapse(note.id)
                                           })
                        } else {
                            NoteRow(note: note, isShown: note.id == shownNoteID,
                                    canShowInIsland: store.showPinnedNote && note.isImportant && !note.isCompleted,
                                    isSelected: selectedID == note.id && editing == .list,
                                    handoff: handoffStatus(note),
                                    activeTag: tagFilter,
                                    act: { perform($0, on: note) })
                                .opacity(draggingID == note.id ? 0.5 : 1)
                                .onDrag {
                                    draggingID = note.id
                                    let provider = NSItemProvider()
                                    provider.registerDataRepresentation(forTypeIdentifier: Self.noteDragType.identifier, visibility: .ownProcess) { done in
                                        done(Data(note.id.uuidString.utf8), nil)
                                        return nil
                                    }
                                    return provider
                                }
                                .onDrop(of: [Self.noteDragType], delegate: NoteReorderDrop(target: note.id, store: store, dragging: $draggingID))
                        }
                    }
                    .id(note.id)
                    .transition(ListMotion.row)
                }
            }
            .transition(ListMotion.fade)
        }
    }

}
