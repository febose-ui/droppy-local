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
    @State private var stopArmed = false
    @State private var steerText = ""
    @FocusState private var steerFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                .help(row.title)
            NotchHairline()
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: DroppyUI.Space.l) {
                        stepSection
                        if let reply = row.monitor?.lastReply, !reply.isEmpty { replySection(reply) }
                        if let session, !session.checkpoints.isEmpty { checkpointSection(session) }
                        if !links.isEmpty { linkSection }
                    }
                    .padding(.bottom, DroppyUI.Space.l)
                }
                // An Undo question opening low in the list scrolls into view.
                .onChange(of: confirming, initial: true) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            .bottomScrollFade(16)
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
        let elapsed = agentShortElapsed(now.timeIntervalSince(row.since), finished: quiet)
        return HStack(alignment: .top, spacing: DroppyUI.Space.m) {
            AgentRowIcon(row: row, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.headline)
                    .font(DroppyUI.display(15))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.9)
                    .help(row.headline)
                HStack(spacing: DroppyUI.Space.xs) {
                    AgentOrb(state: row.state, size: 6)
                        .frame(width: 12, height: 12)
                        .padding(.leading, -3)
                        .accessibilityHidden(true)
                    Text(status)
                        .foregroundStyle(row.state.tint)
                        .contentTransition(.opacity)
                        .help(status)
                    Text(L10n.f("\u{00B7}  %@", elapsed))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .monospacedDigit()
                }
                .font(DroppyUI.bodyFont(.medium))
                .lineLimit(1)
                .allowsTightening(true)
                .animation(.easeInOut(duration: 0.25), value: status)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L10n.f("%@, %@, %@", row.toolName, row.headline, status))
            .accessibilityValue(elapsed)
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
            .accessibilityAddTraits(.isHeader)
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

    // MARK: Checkpoints

    private func checkpointSection(_ session: HookSession) -> some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            heading(L10n.s("Checkpoints"))
            ForEach(session.checkpoints.reversed()) { checkpoint in
                VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                    HStack(spacing: DroppyUI.Space.s) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        Text(checkpoint.label)
                            .font(DroppyUI.font(11))
                            .foregroundStyle(DroppyUI.text.opacity(checkpoint.undone ? 0.45 : 0.9))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(checkpoint.label)
                        Spacer(minLength: DroppyUI.Space.s)
                        Text(checkpoint.date, format: .dateTime.hour().minute())
                            .font(DroppyUI.number(9.5, .medium))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .fixedSize()
                        if checkpoint.undone {
                            Text(L10n.s("Undone"))
                                .font(DroppyUI.font(9.5, .semibold))
                                .foregroundStyle(DroppyUI.textTertiary)
                                .fixedSize()
                        } else if confirming != checkpoint.id {
                            Button(L10n.s("Undo to here")) { withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { confirming = checkpoint.id } }
                                .buttonStyle(.plain)
                                .font(DroppyUI.font(11, .semibold))
                                .foregroundStyle(DroppyUI.amber)
                                .fixedSize()
                        }
                    }
                    if confirming == checkpoint.id {
                        VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                            Text(L10n.s("Put the project's files back as they were? What's there now is saved as another checkpoint first."))
                                .font(DroppyUI.font(11))
                                .foregroundStyle(DroppyUI.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: DroppyUI.Space.s) {
                                Spacer(minLength: 0)
                                Button(L10n.s("Cancel")) {
                                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { confirming = nil }
                                }
                                .buttonStyle(.plain)
                                .font(DroppyUI.font(11, .medium))
                                .foregroundStyle(DroppyUI.textSecondary)
                                .padding(.horizontal, DroppyUI.Space.s)
                                .frame(height: 22)
                                Button(L10n.s("Undo")) {
                                    confirming = nil
                                    onUndo(checkpoint)
                                }
                                .buttonStyle(.plain)
                                .font(DroppyUI.font(11, .semibold))
                                .foregroundStyle(AgentInk.onBright)
                                .padding(.horizontal, DroppyUI.Space.m)
                                .frame(height: 22)
                                .background(DroppyUI.amber, in: Capsule())
                            }
                        }
                        .padding(DroppyUI.Space.s + 2)
                        .background(DroppyUI.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                    }
                }
                .id(checkpoint.id)
            }
        }
    }

    // MARK: Hand-offs

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            heading(L10n.s("Hand-offs"))
            ForEach(links) { link in
                Button { onOpenLink(link) } label: {
                    HStack(spacing: DroppyUI.Space.s) {
                        Image(systemName: link.direction == .to ? "arrow.turn.up.right" : "arrow.turn.down.left")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DroppyUI.amber)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        Text(link.direction == .to ? L10n.f("Handed to %@", link.tool) : L10n.f("Handed from %@", link.tool))
                            .font(DroppyUI.font(11, .medium))
                            .foregroundStyle(DroppyUI.text.opacity(0.9))
                            .fixedSize()
                        Text(link.task)
                            .font(DroppyUI.font(11))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                            .help(link.task)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Steer

    private var steerBar: some View {
        let name = AgentNames.short(row.viaName ?? row.toolName)
        let trimmed = steerText.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: DroppyUI.Space.s) {
                TextField(L10n.f("Tell %@ what to do next\u{2026}", name), text: $steerText)
                    .textFieldStyle(.plain)
                    .font(DroppyUI.font(11.5))
                    .foregroundStyle(DroppyUI.text)
                    .focused($steerFocused)
                    .onSubmit(submitSteer)
                Button(action: submitSteer) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(trimmed.isEmpty ? DroppyUI.textTertiary : AgentInk.onBright)
                        .frame(width: 20, height: 20)
                        .background(trimmed.isEmpty ? DroppyUI.card : Color.white.opacity(0.92), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(trimmed.isEmpty)
                .accessibilityLabel(L10n.f("Send instruction to %@", name))
                .help(L10n.f("Send instruction to %@ on its next hook event", name))
            }
            .padding(.leading, DroppyUI.Space.m)
            .padding(.trailing, 5)
            .frame(height: 30)
            .background(DroppyUI.cardSunken, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .strokeBorder(steerFocused ? DroppyUI.strokeStrong : DroppyUI.stroke, lineWidth: 1)
            }
            if let receipt = steerReceipt, now.timeIntervalSince(receipt.date) < 20 {
                let statusText: String = switch receipt.status {
                case .queued: L10n.s("Queued for next step")
                case .delivered: L10n.s("Instruction delivered")
                case .sentWithDenial: L10n.s("Sent instead of approval")
                }
                Text(L10n.f("%@ \u{00B7} %@", statusText, receipt.text))
                    .font(DroppyUI.font(10))
                    .foregroundStyle(receipt.status == .delivered ? AgentDisplayState.done.tint : DroppyUI.amber)
                    .lineLimit(1)
                    .help(L10n.f("%@ \u{00B7} %@", statusText, receipt.text))
            }
        }
    }

    private func submitSteer() {
        let trimmed = steerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSteer?(trimmed)
        steerText = ""
    }

    // MARK: Actions

    private var actionBar: some View {
        HStack(spacing: DroppyUI.Space.s) {
            SheetButton(title: L10n.s("Open terminal"), symbol: "terminal", enabled: canOpenTerminal,
                        hint: canOpenTerminal ? L10n.s("Bring its terminal tab to the front") : L10n.s("It isn't running in a terminal"),
                        action: onOpenTerminal)
                .help(canOpenTerminal ? L10n.s("Bring its terminal tab to the front") : L10n.s("It isn't running in a terminal"))
            SheetButton(title: L10n.s("Jump to"), symbol: "arrow.up.forward.app", enabled: canJump,
                        hint: L10n.s("Switch to the app it runs in"), action: onJump)
                .help(L10n.s("Switch to the app it runs in"))
            Spacer(minLength: 0)
            if canStop {
                SheetButton(title: stopArmed ? L10n.s("Stop it?") : L10n.s("Stop"), symbol: "stop.fill",
                            style: stopArmed ? .destructiveFilled : .destructive,
                            hint: L10n.s("Deny what it's waiting on, or interrupt it as Ctrl-C would")) {
                    if stopArmed {
                        stopArmed = false
                        onStop()
                    } else {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { stopArmed = true }
                    }
                }
                .help(L10n.s("Deny what it's waiting on, or interrupt it as Ctrl-C would"))
                .task(id: stopArmed) {
                    guard stopArmed else { return }
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { stopArmed = false }
                }
            }
        }
    }
}

/// One step: an icon for its kind, what happened, and when.
private struct StepLine: View {
    let step: ReplayStep

    var body: some View {
        HStack(spacing: DroppyUI.Space.s) {
            // A rail behind the icons ties the steps into one timeline. The
            // opaque node punches a gap in it so each step reads as a point.
            ZStack {
                Rectangle()
                    .fill(tint.opacity(0.32))
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                Circle()
                    .fill(DroppyUI.panel)
                    .frame(width: 15, height: 15)
                Circle()
                    .fill(tint.opacity(0.16))
                    .frame(width: 12, height: 12)
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            .frame(width: 16)
            Text(step.text)
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.text.opacity(step.isStepIn ? 0.95 : 0.72))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: DroppyUI.Space.s)
            Text(step.date, format: .dateTime.hour().minute())
                .font(DroppyUI.number(9.5, .medium))
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize()
        }
        .frame(height: 22)
        .help(step.text)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch step.kind {
        case .prompt: "text.bubble"
        case .read: "doc.text"
        case .edit: "pencil"
        case .ran: "terminal"
        case .failed: "xmark.octagon"
        case .askedToRun: "questionmark.circle"
        case .allowed, .alwaysAllowed, .autoAllowed: "checkmark.circle"
        case .denied: "hand.raised"
        case .steered: "arrow.turn.down.right"
        case .committed: "arrow.triangle.branch"
        case .other: "circle.dashed"
        }
    }

    private var tint: Color {
        switch step.kind {
        case .failed, .denied: DroppyUI.test
        case .askedToRun: DroppyUI.amber
        case .allowed, .alwaysAllowed, .autoAllowed, .committed: AgentDisplayState.done.tint
        case .prompt, .steered: DroppyUI.rest
        default: DroppyUI.textSecondary
        }
    }
}

/// A button in the sheet's action bar.
private struct SheetButton: View {
    enum Style { case plain, destructive, destructiveFilled }
    let title: String
    let symbol: String
    var enabled = true
    var style: Style = .plain
    /// Why it is unavailable, when it is: VoiceOver gets the same words as the tooltip.
    var hint: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if let hint {
                button.accessibilityHint(hint)
            } else {
                button
            }
        }
    }

    private var button: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(DroppyUI.font(11, .semibold))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .foregroundStyle(foreground)
                .padding(.horizontal, DroppyUI.Space.m)
                .frame(height: 28)
                .background(background.opacity(hovering && enabled ? 0.8 : 1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                .fixedSize()
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch style {
        case .plain: DroppyUI.text.opacity(0.9)
        case .destructive: DroppyUI.test
        case .destructiveFilled: AgentInk.onBright
        }
    }

    private var background: Color {
        switch style {
        case .plain: DroppyUI.cardRaised
        case .destructive: DroppyUI.test.opacity(0.14)
        case .destructiveFilled: DroppyUI.test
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
