import SwiftUI

// MARK: Orb

/// A dot in the state's colour. Live states breathe, unless Reduce Motion is on.
struct AgentOrb: View {
    let state: AgentDisplayState
    var size: CGFloat = 8
    var breathes = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inhale = false

    var body: some View {
        let live = breathes && state.isLive && !reduceMotion
        ZStack {
            Circle()
                .fill(state.tint.opacity(0.28))
                .frame(width: size * 2, height: size * 2)
                .scaleEffect(live ? (inhale ? 1 : 0.55) : 0.55)
                .opacity(live ? (inhale ? 0.0 : 0.9) : 0)
            Circle()
                .fill(state.tint)
                .frame(width: size, height: size)
                .scaleEffect(live && inhale ? 1.08 : 1)
        }
        .frame(width: size * 2, height: size * 2)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: state)
        .onAppear { if live { start() } }
        .onChange(of: live) { _, now in if now { start() } else { inhale = false } }
        .accessibilityLabel(state.label)
    }

    private func start() {
        inhale = false
        withAnimation(.easeInOut(duration: state == .waiting ? 0.8 : 1.6).repeatForever(autoreverses: false)) { inhale = true }
    }
}

// MARK: Rows

/// A small action in a row's right-click menu.
struct AgentRowAction: Identifiable {
    let symbol: String
    let title: String
    let action: () -> Void
    var id: String { title }
}

/// "Needs you 2": a section's name and how many rows it holds.
struct AgentSectionHeading: View {
    let title: String
    let count: Int
    let tint: Color
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: DroppyUI.Space.s) {
            Text(title)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .allowsTightening(true)
                .accessibilityAddTraits(.isHeader)
            Text("\(count)")
                .font(DroppyUI.number(9.5, .semibold))
                .foregroundStyle(DroppyUI.textTertiary)
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(DroppyUI.card, in: Capsule())
                .contentTransition(.numericText())
                .fixedSize()
            Spacer(minLength: 0)
            if let actionTitle, let onAction {
                Button(action: onAction) {
                    Text(actionTitle)
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(AgentInk.onBright)
                        .lineLimit(1)
                        .padding(.horizontal, DroppyUI.Space.s + 3)
                        .frame(height: 20)
                        .background {
                            ZStack {
                                Capsule().fill(
                                    LinearGradient(
                                        colors: [AgentDisplayState.done.tint, AgentDisplayState.done.tint.opacity(0.84)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                Capsule().fill(
                                    LinearGradient(
                                        colors: [.white.opacity(0.22), .clear],
                                        startPoint: .top,
                                        endPoint: .center
                                    )
                                )
                                Capsule().strokeBorder(
                                    LinearGradient(
                                        colors: [.white.opacity(0.45), .white.opacity(0.12)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.75
                                )
                            }
                        }
                        .fixedSize()
                }
                .buttonStyle(DroppyPressStyle())
                .help(actionTitle)
            }
        }
        .padding(.leading, 2)
    }
}

/// The agent's app icon; a host app (T3 Code) rides as a badge on it.
struct AgentRowIcon: View {
    let row: AgentRowModel
    var size: CGFloat = 28

    var body: some View {
        AgentToolTile(tool: row.viaName ?? row.toolName, size: size)
            .overlay(alignment: .bottomTrailing) {
                if row.viaName != nil {
                    AgentToolTile(tool: row.toolName, size: size * 0.46)
                        .background(.black, in: RoundedRectangle(cornerRadius: 4, style: .continuous).inset(by: -1.5))
                        .offset(x: 4, y: 4)
                }
            }
            .help(row.viaName.map { L10n.f("%@ in %@", $0, row.toolName) } ?? row.toolName)
    }
}

/// What every row shows, in three fixed lines so nothing jumps: the project
/// and how long; the status dot and what it's doing; the last thing it did.
struct AgentRowSummary: View {
    let row: AgentRowModel
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let quiet = row.state == .done || row.state == .observing
        let status = AgentListRow.status(row)
        let last = row.caption(now: now)
        let elapsed = agentShortElapsed(now.timeIntervalSince(row.since), finished: quiet)
        HStack(alignment: .top, spacing: DroppyUI.Space.m) {
            AgentRowIcon(row: row)
                .opacity(quiet ? 0.8 : 1)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: DroppyUI.Space.s) {
                    Text(row.headline)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text.opacity(quiet ? 0.7 : 1))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                        .help(row.headline)
                    Spacer(minLength: DroppyUI.Space.s)
                    Text(elapsed)
                        .font(DroppyUI.number(11, .medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .fixedSize()
                }
                HStack(spacing: DroppyUI.Space.xs) {
                    AgentOrb(state: row.state, size: 6)
                        .frame(width: 12, height: 12)
                        .padding(.leading, -3)
                        .accessibilityHidden(true)
                    Text(status)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(row.state.tint.opacity(quiet ? 0.85 : 1))
                        .lineLimit(1)
                        .allowsTightening(true)
                        .contentTransition(.opacity)
                        .help(status)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: status)
                Text(last)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .allowsTightening(true)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: last)
                    .help(last)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@, %@, %@. %@", row.toolName, row.headline, status, last))
        .accessibilityValue(elapsed)
        .accessibilityHint(L10n.s("Open session"))
    }
}

/// One session as a soft card. Clicking opens its session sheet; the
/// right-click menu has Open terminal, Hand to… and Resume.
struct AgentListRow: View {
    let row: AgentRowModel
    let now: Date
    var actions: [AgentRowAction] = []
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let quiet = row.state == .done || row.state == .observing
        Button(action: open) {
            AgentRowSummary(row: row, now: now)
                .padding(DroppyUI.Space.m)
                .notchSurface(tint: row.state.tint, highlighted: hovering)
                .overlay(alignment: .leading) {
                    if !quiet {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(row.state.tint)
                            .frame(width: 2.5, height: 26)
                            .shadow(color: row.state.tint.opacity(0.5), radius: 4)
                            .padding(.leading, 3)
                    }
                }
                .overlay {
                    if row.state == .errored {
                        RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                            .strokeBorder(DroppyUI.test.opacity(0.38), lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
        .contextMenu {
            Button(L10n.s("Open session"), action: open)
            if !actions.isEmpty { Divider() }
            ForEach(actions) { item in Button(item.title, action: item.action) }
        }
        // The row-level actions the right-click menu offers, for VoiceOver and
        // the keyboard rotor, so they don't depend on a pointer.
        .accessibilityActions {
            ForEach(actions) { item in Button(item.title, action: item.action) }
        }
        .help(agentRowHelp(row))
    }

    /// The row's short status, the state's word first where it matters:
    /// "Thinking", "Editing 3 files", "Waiting for you", "Stuck · quiet for
    /// 12m", "Failed", "Done".
    static func status(_ row: AgentRowModel) -> String {
        let detail = row.detail?.trimmingCharacters(in: .whitespaces)
        let said = (detail?.isEmpty ?? true) ? nil : detail
        switch row.state {
        case .waiting:
            return L10n.s("Waiting for you")
        case .running:
            guard let said else { return L10n.s("Thinking") }
            if row.filesEdited > 1, said.lowercased().hasPrefix("editing") { return L10n.f("Editing %lld files", row.filesEdited) }
            return capitalizedFirst(said)
        case .stuck:
            return said.map { L10n.f("Stuck \u{00B7} %@", $0) } ?? L10n.s("Stuck")
        case .errored:
            return said.map { L10n.f("Failed \u{00B7} %@", $0) } ?? L10n.s("Failed")
        case .done:
            return said == "stopped" ? L10n.s("Stopped") : L10n.s("Done")
        case .observing:
            return L10n.s("Idle")
        }
    }

    /// "Running a command", "Editing checkout.ts", "Waiting for you", "Done":
    /// the state's word only when the detail doesn't already say it.
    static func doing(_ row: AgentRowModel) -> String {
        if row.state == .waiting {
            guard let detail = row.detail, !detail.isEmpty else { return L10n.s("Waiting for you") }
            return capitalizedFirst(detail)
        }
        guard let detail = row.detail?.trimmingCharacters(in: .whitespaces), !detail.isEmpty,
              row.state == .running || row.state == .stuck || row.state == .errored
        else { return row.state == .observing ? L10n.s("Idle") : row.state.label }
        if row.state == .running { return capitalizedFirst(detail) }
        return L10n.f("%@ \u{00B7} %@", row.state.label, detail)
    }

    private static func capitalizedFirst(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}
