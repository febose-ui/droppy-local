import SwiftUI

/// Every coding agent on this Mac, kept basic at the owner's request: one row
/// per session (what it's doing, its state, how long), and when a hooked agent
/// asks to run something, a card with Allow, Always and Deny.
struct IslandAgentsView: View {
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var hub = AgentHub.shared
    var island: IslandState?

    init(island: IslandState? = nil) {
        self.island = island
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let rows = AgentBoard.rows(sessions: monitor.sessions, hook: hub.sessions, pending: hub.pending, now: context.date)
            let tag = Self.headerTag(rows: rows, pending: hub.pending.count)
            IslandPageTemplate(
                icon: AgentsSymbol.name,
                iconTint: DroppyUI.mint,
                title: "Agents",
                subtitle: "",
                card: { list(rows, now: context.date) }
            )
            .orb(OrbMood(AgentBoard.mood(rows)))
            .tag(tag.text, tint: tag.tint)
        }
        .onAppear { monitor.isPageVisible = true }
        .onDisappear {
            monitor.isPageVisible = false
            island?.isEditingText = false
        }
    }

    /// The header's status tag: "2 RUNNING", "1 NEEDS YOU" or "IDLE".
    static func headerTag(rows: [AgentRowModel], pending: Int) -> (text: String, tint: Color) {
        if pending > 0 { return ("\(pending) needs you", DroppyUI.amber) }
        let running = rows.filter { $0.state == .running }.count
        if running > 0 { return ("\(running) running", Color(hex: "#5FD49A")) }
        if rows.contains(where: { $0.state == .stuck || $0.state == .errored }) { return ("Needs a look", AgentDisplayState.stuck.tint) }
        return (rows.isEmpty ? "Idle" : "\(rows.count) idle", .white.opacity(0.4))
    }

    /// "2 running · 1 waiting", or "Nothing running · 2 finished recently".
    static func subtitle(_ rows: [AgentRowModel]) -> String {
        let count = { (state: AgentDisplayState) in rows.filter { $0.state == state }.count }
        var parts: [String] = []
        if count(.running) > 0 { parts.append("\(count(.running)) running") }
        if count(.waiting) > 0 { parts.append("\(count(.waiting)) waiting") }
        if count(.stuck) > 0 { parts.append("\(count(.stuck)) stuck") }
        if count(.errored) > 0 { parts.append("\(count(.errored)) errored") }
        if parts.isEmpty { parts.append(rows.isEmpty ? "Nothing running" : "Nothing running right now") }
        if count(.done) > 0 { parts.append("\(count(.done)) finished recently") }
        if count(.observing) > 0 { parts.append("\(count(.observing)) idle") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The approval card (when one waits) above the list; it all scrolls
    /// inside the page's one fixed height.
    private func list(_ rows: [AgentRowModel], now: Date) -> some View {
        let first = hub.pending.first
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                if let first {
                    ApprovalCard(item: first, island: island)
                        .id(first.id)
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                } else if let done = hub.confirmation, now.timeIntervalSince(done.date) < HubConfirmation.shownFor {
                    ConfirmationLine(confirmation: done).transition(.opacity)
                }
                if rows.isEmpty && first == nil {
                    empty.frame(height: 180)
                } else {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            AgentListRow(row: row, now: now) {
                                if let session = row.monitor { AgentLauncher.open(session) {} }
                            }
                        }
                    }
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: hub.pending.map(\.id))
    }

    private var empty: some View {
        VStack(spacing: 6) {
            AgentOrb(state: .observing, size: 18, breathes: false)
            Text("No agents running")
                .font(DroppyUI.font(11, .semibold))
                .foregroundStyle(.white)
            Text("Claude Code, Codex and other agent sessions show up here.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
    }
}

enum AgentInk {
    /// Text on the emerald and amber fills.
    static let onBright = Color.black.opacity(0.85)
}

private enum AgentsSymbol {
    static let name = NotchHUDView.Tab.agents.icon
}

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

/// One session: the tool's tile, the task, "RUNNING · NPM TEST" in the
/// state's colour, and how long. Clicking opens the agent's terminal or app.
private struct AgentListRow: View {
    let row: AgentRowModel
    let now: Date
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: 11) {
                AgentToolTile(tool: row.toolName, size: 26)
                    .help(row.toolName)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title)
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.white.opacity(row.state == .observing ? 0.75 : 1))
                        .lineLimit(1)
                    CapsText(row.statusLine, tint: lineTint, size: 10)
                }
                Spacer(minLength: 8)
                Text(elapsed)
                    .font(NotchType.mono(11.5))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize()
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background(.white.opacity(hovering ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open \(row.toolName) \u{00B7} \(row.project)")
    }

    private var lineTint: Color {
        switch row.state {
        case .running: return Color(hex: "#5FD49A")
        case .waiting: return DroppyUI.amber
        case .errored: return DroppyUI.test
        case .stuck: return AgentDisplayState.stuck.tint
        case .done: return Color(hex: "#5EE6B8").opacity(0.8)
        case .observing: return .white.opacity(0.38)
        }
    }

    private var elapsed: String {
        let seconds = now.timeIntervalSince(row.since)
        return row.state.isLive || row.state == .stuck
            ? agentDuration(seconds, showsSeconds: row.state.isLive)
            : "\(agentDuration(seconds, showsSeconds: false)) ago"
    }
}

private struct ConfirmationLine: View {
    let confirmation: HubConfirmation

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
            Text(confirmation.text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(AgentDisplayState.running.tint)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(AgentDisplayState.running.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }
}

// MARK: Approval card

/// "Bash · Codex wants to run $ psql production -f migrate.sql", with Allow
/// (Return), Always (Shift+Return) and Deny (Esc). Keys only reach the card
/// after it's clicked, so an arriving request never takes the terminal's typing.
struct ApprovalCard: View {
    let item: PendingApproval
    var island: IslandState?
    @ObservedObject private var hub = AgentHub.shared
    @FocusState private var focused: Bool

    var body: some View {
        let request = item.request
        let rule = item.proposedRule
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CapsText("\(request.tool) \u{00B7} \(request.agentType.shortName) wants to run", tint: .white.opacity(0.5), size: 10.5)
                Spacer(minLength: 0)
                CapsText(project, tint: .white.opacity(0.3), size: 9.5)
            }
            Text((AlwaysAllowRule.isShell(request.tool) ? "$ " : "") + request.command)
                .font(NotchType.mono(13))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(request.command)
            HStack(spacing: 6) {
                KeycapButton(title: "Allow", key: "\u{21B5}", style: .primary) { hub.decide(item.id, .allow) }
                KeycapButton(title: "Always", key: "\u{21E7}\u{21B5}", enabled: rule != nil) { hub.decide(item.id, .alwaysAllow) }
                    .help(rule.map { "Always allow \u{201C}\($0.label)\u{201D} in \(project)" } ?? "Not offered for commands that chain, redirect or can do too much")
                KeycapButton(title: "Deny", key: "esc", style: .destructive) { hub.decide(item.id, .deny) }
                Spacer(minLength: 0)
            }
        }
        .notchCard(highlight: focused ? DroppyUI.amber : nil)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down) { press in
            guard focused else { return .ignored }
            switch press.key {
            case .return:
                if press.modifiers.contains(.shift) {
                    if rule != nil { hub.decide(item.id, .alwaysAllow) }
                } else {
                    hub.decide(item.id, .allow)
                }
                return .handled
            case .escape:
                hub.decide(item.id, .deny)
                return .handled
            default:
                return .ignored
            }
        }
        .simultaneousGesture(TapGesture().onEnded {
            island?.makeKey()
            focused = true
        })
        .onChange(of: focused) { _, value in
            island?.isEditingText = value
            island?.lastInteraction = Date()
        }
        .onAppear {
            // Only when the island already has the keyboard (opened by shortcut or click).
            if NSApp.keyWindow is NotchPanel { focused = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(request.agentType.shortName) wants to run \(request.command)")
    }

    private var project: String { URL(fileURLWithPath: item.request.repoPath).lastPathComponent }
}

func agentDuration(_ interval: TimeInterval, showsSeconds: Bool = true) -> String {
    let total = max(0, Int(interval))
    if total < 60 { return "\(total)s" }
    if total < 3600 { return showsSeconds ? "\(total / 60)m \(total % 60)s" : "\(total / 60)m" }
    if total < 86400 { return "\(total / 3600)h \((total % 3600) / 60)m" }
    return "\(total / 86400)d \((total % 86400) / 3600)h"
}

