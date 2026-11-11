import SwiftUI

/// One hooked session in a small sheet over the Agents list: its recent
/// steps, the checkpoints taken before approved commands (each with Undo to
/// here), and the sessions it was handed to or from.
struct AgentSessionSheet: View {
    let title: String
    let session: HookSession
    var links: [AgentSessionLink] = []
    let onClose: () -> Void
    let onUndo: (AgentCheckpoint) -> Void
    var onOpenLink: (AgentSessionLink) -> Void = { _ in }

    @State private var confirming: String?

    /// Snapshots can open with a checkpoint's undo question showing.
    init(title: String, session: HookSession, links: [AgentSessionLink] = [], confirming: String? = nil,
         onClose: @escaping () -> Void, onUndo: @escaping (AgentCheckpoint) -> Void, onOpenLink: @escaping (AgentSessionLink) -> Void = { _ in }) {
        self.title = title
        self.session = session
        self.links = links
        self.onClose = onClose
        self.onUndo = onUndo
        self.onOpenLink = onOpenLink
        _confirming = State(initialValue: confirming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(session.kind.displayName) \u{00B7} \(session.project)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.cancelAction)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    if !links.isEmpty { linkSection }
                    checkpointSection
                    stepSection
                }
            }
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0x141416), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1) }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
    }

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Hand-offs")
            ForEach(links) { link in
                Button { onOpenLink(link) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: link.direction == .to ? "arrow.turn.up.right" : "arrow.turn.down.left")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(DroppyUI.amber)
                        Text(link.direction == .to ? "Handed to \(link.tool)" : "Handed from \(link.tool)")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        Text(link.task).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var checkpointSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Checkpoints")
            if session.checkpoints.isEmpty {
                Text("None yet. One is saved before each command you approve in a git project.")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4))
            }
            ForEach(session.checkpoints.reversed()) { checkpoint in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                        Text(checkpoint.label).font(.system(size: 12)).foregroundStyle(.white.opacity(checkpoint.undone ? 0.45 : 0.9)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(checkpoint.date, format: .dateTime.hour().minute()).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.white.opacity(0.35))
                        if checkpoint.undone {
                            Text("Undone").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                        } else if confirming != checkpoint.id {
                            Button("Undo to here") { withAnimation(.snappy(duration: 0.15)) { confirming = checkpoint.id } }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DroppyUI.amber)
                        }
                    }
                    if confirming == checkpoint.id {
                        HStack(spacing: 8) {
                            Text("Put the project's files back as they were? What's there now is saved as another checkpoint first.")
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button("Cancel") { confirming = nil }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                            Button("Undo") {
                                confirming = nil
                                onUndo(checkpoint)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AgentInk.onBright)
                            .padding(.horizontal, 10).frame(height: 22)
                            .background(DroppyUI.amber, in: Capsule())
                        }
                        .padding(8)
                        .background(DroppyUI.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }

    private var stepSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading("Recent steps")
            ForEach(Array(session.steps.suffix(14).enumerated()), id: \.element.id) { _, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(step.date, format: .dateTime.hour().minute()).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.white.opacity(0.3))
                    Text(step.text).font(.system(size: 11.5)).foregroundStyle(.white.opacity(step.isStepIn ? 0.95 : 0.7)).lineLimit(2)
                }
            }
            if session.steps.isEmpty {
                Text("Steps appear as the agent works.").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4))
            }
        }
    }
}

/// A hand-off between two sessions, as the sheet shows it.
struct AgentSessionLink: Identifiable, Equatable {
    enum Direction { case to, from }
    let id: String
    let direction: Direction
    let tool: String
    let task: String
    /// The other session's row, when it's on the list.
    let rowID: String?
}
