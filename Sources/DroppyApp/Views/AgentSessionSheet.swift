import SwiftUI

/// One session in a sheet over the Agents list: a header (icon, project,
/// status, time), its recent steps, the checkpoints taken before approved
/// commands (each with Undo to here), its hand-offs, and Open terminal,
/// Jump to and Stop.
struct AgentSessionSheet: View {
    let row: AgentRowModel
    /// What the hook reported; nil for an agent seen only from its files.
    let session: HookSession?
    var now: Date
    var links: [AgentSessionLink]
    var canOpenTerminal: Bool
    var canJump: Bool
    var canStop: Bool
    var steerReceipt: SteerReceipt?
    let onClose: () -> Void
    var onUndo: (AgentCheckpoint) -> Void
    var onOpenLink: (AgentSessionLink) -> Void
    var onOpenTerminal: () -> Void
    var onJump: () -> Void
    var onStop: () -> Void
    var onSteer: ((String) -> Void)?
    var onEditingChanged: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var confirming: String?
    /// Stop asks once: the first click arms it for a few seconds.
    @State var stopArmed = false
    @State var steerText = ""
    @FocusState var steerFocused: Bool

    /// Snapshots can open with a checkpoint's undo question showing.
    init(row: AgentRowModel, session: HookSession?, now: Date = Date(), links: [AgentSessionLink] = [],
         canOpenTerminal: Bool = false, canJump: Bool = false, canStop: Bool = false, confirming: String? = nil,
         steerReceipt: SteerReceipt? = nil,
         onClose: @escaping () -> Void, onUndo: @escaping (AgentCheckpoint) -> Void = { _ in },
         onOpenLink: @escaping (AgentSessionLink) -> Void = { _ in }, onOpenTerminal: @escaping () -> Void = {},
         onJump: @escaping () -> Void = {}, onStop: @escaping () -> Void = {},
         onSteer: ((String) -> Void)? = nil, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.row = row
        self.session = session
        self.now = now
        self.links = links
        self.canOpenTerminal = canOpenTerminal
        self.canJump = canJump
        self.canStop = canStop
        self.steerReceipt = steerReceipt
        self.onClose = onClose
        self.onUndo = onUndo
        self.onOpenLink = onOpenLink
        self.onOpenTerminal = onOpenTerminal
        self.onJump = onJump
        self.onStop = onStop
        self.onSteer = onSteer
        self.onEditingChanged = onEditingChanged
        _confirming = State(initialValue: confirming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            header
            Text(row.title)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(DroppyUI.stroke).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: DroppyUI.Space.l) {
                        stepSection
                        if let reply = row.monitor?.lastReply, !reply.isEmpty { replySection(reply) }
                        if let session, !session.checkpoints.isEmpty { checkpointSection(session) }
                        if !links.isEmpty { linkSection }
                    }
                    .padding(.bottom, DroppyUI.Space.s)
                }
                // An Undo question opening low in the list scrolls into view.
                .onChange(of: confirming, initial: true) { _, id in
                    guard let id else { return }
                    withAnimation(DroppyUI.Motion.adaptive(.snappy(duration: 0.25), reduceMotion: reduceMotion)) { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            .bottomScrollFade(14)
            if canShowSteer { steerBar }
            actionBar
        }
        .agentSheetChrome()
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: steerFocused) { _, focused in onEditingChanged(focused) }
        .onDisappear { onEditingChanged(false) }
    }

    var canShowSteer: Bool {
        onSteer != nil && row.canSteer && (row.state == .running || row.state == .waiting)
    }

    // MARK: Header

    var header: some View {
        let quiet = row.state == .done || row.state == .observing
        let status = AgentListRow.status(row)
        return HStack(alignment: .top, spacing: DroppyUI.Space.m) {
            AgentRowIcon(row: row, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.headline)
                    .font(DroppyUI.display(15))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                HStack(spacing: DroppyUI.Space.xs) {
                    AgentOrb(state: row.state, size: 6)
                        .frame(width: 12, height: 12)
                        .padding(.leading, -3)
                    Text(status)
                        .foregroundStyle(row.state.tint)
                        .contentTransition(.opacity)
                    Text(L10n.f("\u{00B7}  %@", agentShortElapsed(now.timeIntervalSince(row.since), finished: quiet)))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .monospacedDigit()
                }
                .font(DroppyUI.bodyFont(.medium))
                .lineLimit(1)
                .animation(DroppyUI.Motion.adaptive(.easeInOut(duration: 0.25), reduceMotion: reduceMotion), value: status)
            }
            Spacer(minLength: DroppyUI.Space.s)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(DroppyUI.card, in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(L10n.s("Close session"))
            .help(L10n.s("Close"))
        }
    }

    func heading(_ text: String) -> some View {
        Text(text)
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(DroppyUI.textTertiary)
    }

    // MARK: Steps & Reply

    var stepSection: some View {
        let steps = (session?.steps.isEmpty == false ? session?.steps : nil) ?? row.monitor?.recentSteps ?? []
        return VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            heading(L10n.s("Recent steps"))
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    // Newest first, so what it's doing now is at the top; six,
                    // so the checkpoints (and their Undo) stay in view below.
                    ForEach(Array(steps.suffix(6).reversed())) { step in
                        StepLine(step: step)
                    }
                }
            } else {
                Text(session == nil
                     ? L10n.s("Recent steps appear once the session writes activity.")
                     : L10n.s("Steps appear as the agent works."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func replySection(_ reply: String) -> some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            heading(L10n.s("Last reply"))
            Text(reply)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DroppyUI.Space.m)
                .padding(.vertical, DroppyUI.Space.s + 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
    }
}
