import SwiftUI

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
            Text("\(count)")
                .font(DroppyUI.number(9.5, .semibold))
                .foregroundStyle(DroppyUI.textTertiary)
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(DroppyUI.card, in: Capsule())
                .contentTransition(.numericText())
            Spacer(minLength: 0)
            if let actionTitle, let onAction {
                Button(actionTitle, action: onAction)
                    .buttonStyle(.plain)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(AgentInk.onBright)
                    .padding(.horizontal, DroppyUI.Space.s + 2)
                    .frame(height: 18)
                    .background(AgentDisplayState.done.tint, in: Capsule())
            }
        }
        .padding(.leading, DroppyUI.Space.xxs)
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

    private var fadeMotion: Animation? {
        DroppyUI.Motion.adaptive(DroppyUI.Motion.fade, reduceMotion: reduceMotion)
    }

    var body: some View {
        let quiet = row.state == .done || row.state == .observing
        let status = AgentListRow.status(row)
        let last = row.caption(now: now)
        HStack(alignment: .top, spacing: DroppyUI.Space.m) {
            AgentRowIcon(row: row)
                .opacity(quiet ? 0.8 : 1)
                .padding(.top, DroppyUI.Space.xxs)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: DroppyUI.Space.s) {
                    Text(row.headline)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text.opacity(quiet ? 0.7 : 1))
                        .lineLimit(1)
                    Spacer(minLength: DroppyUI.Space.s)
                    Text(agentShortElapsed(now.timeIntervalSince(row.since), finished: quiet))
                        .font(DroppyUI.number(11, .medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .fixedSize()
                }
                HStack(spacing: DroppyUI.Space.xs) {
                    AgentOrb(state: row.state, size: 6)
                        .frame(width: 12, height: 12)
                        .padding(.leading, -3)
                    Text(status)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(row.state.tint.opacity(quiet ? 0.85 : 1))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
                .animation(fadeMotion, value: status)
                Text(last)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.opacity)
                    .animation(fadeMotion, value: last)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@, %@, %@. %@", row.toolName, row.headline, status, last))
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
                            .strokeBorder(DroppyUI.danger.opacity(0.38), lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering = $0 }
        .animation(DroppyUI.Motion.adaptive(.easeOut(duration: 0.15), reduceMotion: reduceMotion), value: hovering)
        .contextMenu {
            Button(L10n.s("Open session"), action: open)
            ForEach(actions) { item in Button(item.title, action: item.action) }
        }
        .help(L10n.f("%@ \u{00B7} %@ \u{00B7} click for the session", row.toolName, row.hasRealProject ? row.project : L10n.s("no project")))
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

/// A row whose agent is waiting on you: the row itself, softly lit amber, the
/// command it wants to run, and Deny / Approve. Return approves, Esc denies,
/// Shift-Return always allows (also in the right-click menu), once the row
/// has been clicked, so an arriving request never takes the terminal's typing.
