import SwiftUI
import UniformTypeIdentifiers

struct DueChip: View {
    let label: String
    let urgency: NoteDue.Urgency?

    var body: some View {
        let tint: Color = switch urgency {
        case .overdue: Color(hex: "#FF6B6B")
        case .today: DroppyUI.amber
        default: .white.opacity(0.55)
        }
        HStack(spacing: 3) {
            Image(systemName: urgency == .overdue ? "exclamationmark.circle.fill" : "calendar")
                .font(.system(size: 9, weight: .semibold))
            Text(label).font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(tint.opacity(urgency == .overdue || urgency == .today ? 0.14 : 0.08), in: Capsule())
        .fixedSize()
    }
}

/// Reordering by drag: the dragged note moves as it passes over a row of its
/// own group (undated, starred or plain), and the order is saved on drop.
struct NoteReorderDrop: DropDelegate {
    let target: UUID
    let store: DroppyStore
    @Binding var dragging: UUID?

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        withAnimation(.snappy(duration: 0.18)) { _ = store.moveNote(dragging, to: target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// Picks the agent and the folder for a hand-off, over the Notes list.
