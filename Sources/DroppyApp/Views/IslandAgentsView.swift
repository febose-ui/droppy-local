import SwiftUI

/// Every coding agent on this Mac, Aria-style: a list with live state, the
/// approval card on top when one is waiting, a steer field, and a numbered
/// replay per session.
struct IslandAgentsView: View {
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var hub = AgentHub.shared
    var island: IslandState?
    @State private var openRowID: String?
    /// Switches the island to the Laps tab.
    var openLaps: () -> Void = {}
    /// The agent whose approval card is being steered, for "STEERING CODEX".
    @State private var steeringName: String?

    init(island: IslandState? = nil, initialReplay: String? = nil, openLaps: @escaping () -> Void = {}) {
        self.island = island
        self.openLaps = openLaps
        _openRowID = State(initialValue: initialReplay)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let rows = AgentBoard.rows(sessions: monitor.sessions, hook: hub.sessions, pending: hub.pending, now: context.date)
            let open = openRowID.flatMap { id in rows.first { $0.id == id } }
            IslandPageTemplate(
                icon: AgentsSymbol.name,
                iconTint: DroppyUI.mint,
                title: "Agents",
                subtitle: "",
                trailingHeader: {
                    if open != nil {
                        Button { withAnimation(.snappy(duration: 0.22)) { openRowID = nil } } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.7))
                                .frame(width: 24, height: 24)
                                .background(.white.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .keyboardShortcut(.cancelAction)
                        .help("Back to Agents")
                    }
                },
                card: {
                    if let open {
                        AgentReplayView(row: open, session: open.hookID.flatMap { hub.sessions[$0] }, now: context.date, island: island)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else {
                        list(rows, now: context.date)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
            )
            .orb(OrbMood(AgentBoard.mood(rows)))
            .tag(Self.headerTag(rows: rows, replay: open != nil, laps: false, steering: steeringName, pending: hub.pending.count).text,
                 tint: Self.headerTag(rows: rows, replay: open != nil, laps: false, steering: steeringName, pending: hub.pending.count).tint)
        }
        .onAppear { monitor.isPageVisible = true }
        .onDisappear {
            monitor.isPageVisible = false
            island?.isEditingText = false
        }
    }

    /// The header's status tag: "5 RUNNING", "1 NEEDS YOU", "STEERING CODEX",
    /// "REPLAY", "MEASURED" or "IDLE".
    static func headerTag(rows: [AgentRowModel], replay: Bool, laps: Bool, steering: String?, pending: Int) -> (text: String, tint: Color) {
        let blue = Color(hex: "#9DB6FF")
        if replay { return ("Replay", blue) }
        if laps { return ("Measured", blue) }
        if let steering { return ("Steering \(steering)", blue) }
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

    @ViewBuilder
    private func list(_ rows: [AgentRowModel], now: Date) -> some View {
        VStack(spacing: 8) {
            if let away = hub.awaySummary {
                AwayBanner(summary: away) { withAnimation { hub.awaySummary = nil } }
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(hub.overlaps.prefix(1)) {
                OverlapBanner(overlap: $0, rows: rows) { id in
                    withAnimation(.snappy(duration: 0.22)) { openRowID = id }
                }
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hub.pending.isEmpty, let done = hub.confirmation, now.timeIntervalSince(done.date) < HubConfirmation.shownFor {
                ConfirmationLine(confirmation: done)
                    .transition(.opacity)
            }
            if let first = hub.pending.first {
                // Aria's order: the agent that asked, highlighted, then its card.
                if let asker = rows.first(where: { $0.hookID?.lowercased() == first.request.agentId.lowercased() }) {
                    rowView(asker, now: now, highlighted: true)
                }
                ApprovalCard(item: first, position: 1, total: hub.pending.count, island: island) { name in
                    steeringName = name
                }
                .fixedSize(horizontal: false, vertical: true)
                .id(first.id)
                .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
            }
            if rows.isEmpty {
                empty
            } else {
                GeometryReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(rows.filter { row in
                                !hub.pending.contains { $0.request.agentId.lowercased() == row.hookID?.lowercased() && $0.id == hub.pending.first?.id }
                            }) { row in
                                rowView(row, now: now, highlighted: false)
                            }
                            // A quiet page shows the day, pinned to the bottom,
                            // instead of leaving the lower half empty.
                            if hub.pending.isEmpty && rows.count <= 4 {
                                Spacer(minLength: 14)
                                AgentsTodayPanel(rows: rows) {
                                    openLaps()
                                }
                            }
                        }
                        .frame(minHeight: proxy.size.height, alignment: .top)
                    }
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: hub.pending.map(\.id))
    }

    private func rowView(_ row: AgentRowModel, now: Date, highlighted: Bool) -> some View {
        AgentListRow(row: row, now: now, highlighted: highlighted, openApp: {
            if let session = row.monitor {
                AgentLauncher.open(session) { withAnimation(.snappy(duration: 0.22)) { openRowID = row.id } }
            } else {
                withAnimation(.snappy(duration: 0.22)) { openRowID = row.id }
            }
        }, openReplay: {
            withAnimation(.snappy(duration: 0.22)) { openRowID = row.id }
        })
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            AgentOrb(state: .observing, size: 18, breathes: false)
            Text("No agents running")
                .font(DroppyUI.font(11, .semibold))
                .foregroundStyle(.white)
            Text(hub.isListening
                 ? "Claude Code, Codex, T3 Code and Grok Bot sessions show up here. Install bin/agent-hook to approve and steer them."
                 : "Claude Code, Codex, T3 Code and Grok Bot sessions show up here.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// One session, Aria-style: the tool's tile, the task, "RUNNING · NPM TEST"
/// in the state's colour, and the elapsed time with the repo under it.
/// Clicking opens the agent's terminal or app; the chevron opens its replay.
private struct AgentListRow: View {
    let row: AgentRowModel
    let now: Date
    var highlighted = false
    let openApp: () -> Void
    let openReplay: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            Button(action: openApp) {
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
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(elapsed)
                            .font(NotchType.mono(11.5))
                            .foregroundStyle(.white.opacity(0.5))
                            .fixedSize()
                        CapsText(row.project, tint: .white.opacity(0.3), size: 9)
                            .frame(maxWidth: 90, alignment: .trailing)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(row.toolName) \u{00B7} \(row.title)")

            Button(action: openReplay) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(hovering ? 0.7 : 0.3))
                    .frame(width: 18, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .help("Replay")
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(highlighted ? DroppyUI.amber.opacity(0.07) : .white.opacity(hovering ? 0.045 : 0))
        }
        .overlay(alignment: .leading) {
            if highlighted {
                UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, style: .continuous)
                    .fill(DroppyUI.amber)
                    .frame(width: 3)
            }
        }
        .onHover { hovering = $0 }
    }

    private var lineTint: Color {
        if highlighted { return DroppyUI.amber }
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

/// Under a short list: today's totals from the laps database (tap for Laps),
/// and which agents Droppy can approve and steer versus only watch.
private struct AgentsTodayPanel: View {
    let rows: [AgentRowModel]
    let openLaps: () -> Void
    @ObservedObject private var hub = AgentHub.shared
    @State private var laps: [Lap] = LapsView.preview

    var body: some View {
        let totals = LapExport.totals(laps)
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("Today")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
                Button(action: openLaps) {
                    HStack(spacing: 3) {
                        Text("Laps")
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(DroppyPressStyle())
            }
            HStack(spacing: 6) {
                stat(laps.isEmpty ? "\u{2014}" : "\(totals.laps)", "laps")
                stat(laps.isEmpty ? "\u{2014}" : "\(totals.agentMinutes)", "agent min")
                stat(laps.isEmpty ? "\u{2014}" : "\(totals.stepIns)", "step-ins")
                stat(laps.isEmpty ? "\u{2014}" : "\(totals.commits)", "commits")
            }
            .help(laps.isEmpty ? "Claude Code and Codex sessions that use the hook become laps" : "Today's laps")
            HStack(spacing: 6) {
                capability("checkmark.shield.fill", "Approve & steer", "Claude Code \u{00B7} Codex", live: hub.isListening)
                capability("eye.fill", "Watch", "T3 \u{00B7} Gemini \u{00B7} Cursor \u{00B7} Copilot", live: true)
            }
        }
        .task { await reload() }
        .task(id: hub.sessions.count) { await reload() }
    }

    private func reload() async {
        guard LapsView.preview.isEmpty, let recorder = hub.lapRecorder else { return }
        laps = await recorder.laps(since: Calendar.current.startOfDay(for: Date()))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(value == "\u{2014}" ? 0.35 : 1))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }

    private func capability(_ symbol: String, _ title: String, _ tools: String, live: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(live ? AgentDisplayState.running.tint : .white.opacity(0.35))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(tools)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }
}

/// "Overlap · checkout.ts": two agents on one file. Message opens the agent
/// that edited last so you can tell it something, Claim asks every agent on
/// the file to leave it to you, Hold asks only the latest to stand off.
private struct OverlapBanner: View {
    let overlap: AgentOverlap
    let rows: [AgentRowModel]
    let onMessage: (String) -> Void
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        let name = URL(fileURLWithPath: overlap.file).lastPathComponent
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(DroppyUI.amber)
                CapsText("Overlap \u{00B7} \(shortPath)", tint: DroppyUI.amber, size: 10.5)
                Spacer(minLength: 0)
                Button { withAnimation { hub.dismissOverlap(overlap.file) } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(DroppyPressStyle())
                .help("Dismiss")
            }
            Text("Two agents on the same file \u{00B7} review before continuing")
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.9))
            CapsText("\(overlap.agents.count) agents \u{00B7} \(latestName) edited it last", tint: .white.opacity(0.35), size: 9.5)
            HStack(spacing: 7) {
                if let row = latestRow, row.canSteer {
                    KeycapButton(title: "Message", key: "") { onMessage(row.id) }
                        .help("Open \(latestName) to tell it something")
                }
                if !hub.steerableAgents(on: overlap).isEmpty {
                    KeycapButton(title: "Claim", key: "") { withAnimation { hub.claim(overlap) } }
                        .help("Take \(name): every agent on it is asked to leave it alone")
                }
                if hub.canHold(overlap) {
                    KeycapButton(title: "Hold", key: "", style: .primary) { withAnimation { hub.hold(overlap) } }
                        .help("Ask \(latestName) to leave \(name) alone until you say so")
                }
                if hub.steerableAgents(on: overlap).isEmpty {
                    CapsText("Observe only \u{00B7} can't be held", tint: .white.opacity(0.3), size: 9.5)
                }
            }
        }
        .notchCard(highlight: DroppyUI.amber)
        .help(overlap.file)
    }

    private var latestRow: AgentRowModel? {
        overlap.latest.flatMap { id in rows.first { $0.hookID == id } }
    }

    private var latestName: String {
        overlap.latest.flatMap { id in hub.sessions[id]?.kind.shortName ?? rows.first { $0.hookID == id }?.toolName } ?? "Another agent"
    }

    /// The path inside its repository, e.g. src/checkout.ts.
    private var shortPath: String {
        if let id = overlap.latest, let repo = hub.sessions[id]?.repoPath, overlap.file.hasPrefix(repo + "/") {
            return String(overlap.file.dropFirst(repo.count + 1))
        }
        return URL(fileURLWithPath: overlap.file).lastPathComponent
    }

    private func pill(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint == .white ? Color.white.opacity(0.75) : tint)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }
}

/// "Approved · Codex resumed", for a few seconds after a decision.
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
/// (Return), Always allow (Shift+Return), Deny (Esc) and a steer field.
struct ApprovalCard: View {
    let item: PendingApproval
    let position: Int
    let total: Int
    var island: IslandState?
    /// Called with the agent's name while the steer field is in use, nil after.
    var onSteering: (String?) -> Void = { _ in }
    @ObservedObject private var hub = AgentHub.shared
    @State private var steer = ""
    @FocusState private var focus: Field?
    enum Field: Hashable { case card, steer }

    var body: some View {
        let request = item.request
        let rule = item.proposedRule
        let steering = focus == .steer || !steer.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CapsText("\(request.tool) \u{00B7} \(request.agentType.shortName) wants to run", tint: .white.opacity(0.5), size: 10.5)
                Spacer(minLength: 0)
                CapsText(total > 1 ? "\(position) of \(total) \u{00B7} \(project)" : project, tint: .white.opacity(0.3), size: 9.5)
            }
            Text((AlwaysAllowRule.isShell(request.tool) ? "$ " : "") + request.command)
                .font(NotchType.mono(13))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(request.command)

            VStack(alignment: .leading, spacing: 5) {
                if steering {
                    CapsText("Tell it what to do instead", tint: Color(hex: "#9DB6FF"), size: 9.5)
                }
                HStack(spacing: 6) {
                    TextField("", text: $steer, prompt: Text("Tell it what to do instead\u{2026}").foregroundStyle(.white.opacity(0.35)))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white)
                        .focused($focus, equals: .steer)
                        .onSubmit(sendSteer)
                        .onKeyPress(.escape) {
                            steer = ""
                            focus = .card
                            return .handled
                        }
                    if !steer.isEmpty {
                        Button(action: sendSteer) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(AgentInk.onBright)
                                .frame(width: 20, height: 20)
                                .background(Color.white.opacity(0.95), in: Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Deny and send this instruction (Return)")
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, steering ? 9 : 7)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(steering ? Color(hex: "#9DB6FF").opacity(0.35) : .white.opacity(0.08), lineWidth: 1)
            }

            if !steering {
                HStack(spacing: 6) {
                    KeycapButton(title: "Allow", key: "\u{21B5}", style: .primary) { decide(.allow) }
                    KeycapButton(title: "Always", key: "\u{21E7}\u{21B5}", enabled: rule != nil) { decide(.alwaysAllow) }
                        .help(rule.map { "Always allow \u{201C}\($0.label)\u{201D} in \(project)" } ?? "Not offered for commands that chain, redirect or can do too much")
                    KeycapButton(title: "Deny", key: "esc", style: .destructive) { decide(.deny) }
                    if total > 1 {
                        KeycapButton(title: "All \(total)", key: "\u{2318}\u{21B5}") { hub.approveAll() }
                            .help("Approve all \(total) waiting requests")
                    }
                    Spacer(minLength: 0)
                    Button { decide(.ask) } label: {
                        Image(systemName: "terminal")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(width: 26, height: 26)
                            .background(.white.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Answer in the terminal instead")
                }
            }
        }
        .notchCard(highlight: focus == .card ? DroppyUI.amber : nil)
        .onChange(of: steering) { _, now in onSteering(now ? request.agentType.shortName : nil) }
        .onDisappear { onSteering(nil) }
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .card)
        .onKeyPress(phases: .down) { press in
            guard focus == .card else { return .ignored }
            switch press.key {
            case .return:
                if press.modifiers.contains(.command), total > 1 {
                    hub.approveAll()
                } else if press.modifiers.contains(.shift) {
                    guard rule != nil else { return .handled }
                    decide(.alwaysAllow)
                } else { decide(.allow) }
                return .handled
            case .escape:
                decide(.deny)
                return .handled
            default:
                return .ignored
            }
        }
        .simultaneousGesture(TapGesture().onEnded {
            // Clicking the card takes the keyboard; until then the terminal keeps it.
            island?.makeKey()
            if focus == nil { focus = .card }
        })
        .onChange(of: focus) { _, value in
            island?.isEditingText = value != nil
            island?.lastInteraction = Date()
        }
        .onAppear {
            // Only when the island already has the keyboard (opened by shortcut or click).
            if NSApp.keyWindow is NotchPanel { focus = .card }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(request.agentType.shortName) wants to run \(request.command)")
    }

    private var project: String { URL(fileURLWithPath: item.request.repoPath).lastPathComponent }
    private var steerOpacity: Double { focus == .steer ? 0.25 : 0.06 }

    private func sendSteer() {
        let text = steer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        hub.decide(item.id, .deny, message: text)
    }

    private func decide(_ kind: ApprovalDecision.Kind) {
        hub.decide(item.id, kind, message: kind == .deny ? steer : nil)
    }

    private func decisionButton(_ title: String, key: String, filled: Bool, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Text(key).font(.system(size: 9.5, weight: .medium)).opacity(0.6)
            }
            .foregroundStyle(filled ? AgentInk.onBright : Color.white)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .fixedSize()
            .background(filled ? AnyShapeStyle(AgentDisplayState.running.tint) : AnyShapeStyle(Color.white.opacity(0.09)), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

// MARK: Replay

/// One session's numbered steps, and the steer field.
private struct AgentReplayView: View {
    let row: AgentRowModel
    let session: HookSession?
    let now: Date
    var island: IslandState?
    @ObservedObject private var hub = AgentHub.shared
    @State private var steer = ""
    @FocusState private var steerFocused: Bool

    var body: some View {
        let steps = session?.steps ?? fallbackSteps
        VStack(alignment: .leading, spacing: 10) {
            AgentListRow(row: row, now: now, highlighted: false, openApp: {
                if let monitor = row.monitor { AgentLauncher.open(monitor) {} }
            }, openReplay: {})
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    CapsText("Replay \u{00B7} \(row.title)", tint: .white.opacity(0.5), size: 10.5)
                    Spacer(minLength: 6)
                }
                if steps.count > 1 { ReplayScrubber(steps: steps) }
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                                ReplayStepRow(number: index + 1, step: step).id(step.id)
                            }
                            if session == nil || steps.isEmpty {
                                Text(row.canSteer || row.hookID != nil
                                     ? "Steps appear here as the agent works."
                                     : "Observe only. A full replay needs bin/agent-hook in Claude Code or Codex.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.4))
                                    .padding(.top, 6)
                            }
                        }
                    }
                    .onAppear { if let last = steps.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                    .onChange(of: session?.steps.last?.id) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .notchCard()
            steerBar
        }
    }

    private var fallbackSteps: [ReplayStep] {
        guard let monitor = row.monitor else { return [] }
        var steps = [ReplayStep(id: 0, kind: .prompt, text: "Asked: \(monitor.task)", date: monitor.startedAt)]
        if let activity = monitor.activity {
            steps.append(ReplayStep(id: 1, kind: .other, text: activity, date: monitor.statusSince))
        }
        return steps
    }

    private func stats(_ session: HookSession) -> String {
        var parts = ["\(session.steps.count) steps"]
        if session.stepIns > 0 { parts.append("\(session.stepIns) step-in\(session.stepIns == 1 ? "" : "s")") }
        if session.commits > 0 { parts.append("\(session.commits) commit\(session.commits == 1 ? "" : "s")") }
        return parts.joined(separator: " \u{00B7} ")
    }

    private var fallback: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let monitor = row.monitor {
                ReplayStepRow(number: 1, step: ReplayStep(id: 0, kind: .prompt, text: "Asked: \(monitor.task)", date: monitor.startedAt))
                if let activity = monitor.activity {
                    ReplayStepRow(number: 2, step: ReplayStep(id: 1, kind: .other, text: activity, date: monitor.statusSince))
                }
            }
            Text(row.canSteer || row.hookID != nil
                 ? "Steps appear here as the agent works."
                 : "A full replay needs bin/agent-hook in Claude Code or Codex (docs/agent-hook.md).")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.top, 6)
        }
    }

    @ViewBuilder
    private var steerBar: some View {
        if let hookID = row.hookID, row.canSteer {
            VStack(alignment: .leading, spacing: 4) {
                if let receipt = hub.receipts[hookID] {
                    Text(receiptText(receipt))
                        .font(.system(size: 11))
                        .foregroundStyle(receipt.status == .queued ? DroppyUI.amber : AgentDisplayState.running.tint)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                    TextField("", text: $steer, prompt: Text("Steer \(row.toolName)\u{2026}").foregroundStyle(.white.opacity(0.35)))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white)
                        .focused($steerFocused)
                        .onSubmit { send(hookID) }
                    if !steer.isEmpty {
                        Button { send(hookID) } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(AgentInk.onBright)
                                .frame(width: 18, height: 18)
                                .background(AgentDisplayState.running.tint, in: Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onTapGesture { island?.makeKey(); steerFocused = true }
            }
            .onChange(of: steerFocused) { _, focused in
                island?.isEditingText = focused
                island?.lastInteraction = Date()
            }
        } else {
            Text(row.hookID == nil ? "Observe only" : "Observe only \u{00B7} \(row.toolName) can't be steered")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.4))
                .frame(height: 22)
        }
    }

    private func receiptText(_ receipt: SteerReceipt) -> String {
        switch receipt.status {
        case .queued: "Queued \u{00B7} goes to \(row.toolName) after its next step"
        case .delivered: "Instruction sent \u{00B7} \(row.toolName) is running again"
        case .sentWithDenial: "Instruction sent \u{00B7} \(row.toolName) is running again"
        }
    }

    private func send(_ hookID: String) {
        hub.steer(hookID, text: steer)
        steer = ""
    }
}

/// The steps as dots on a line: amber where you stepped in, green where it
/// committed, red where something failed.
private struct ReplayScrubber: View {
    let steps: [ReplayStep]

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let marks = Array(steps.suffix(24).enumerated())
            let gap = marks.count > 1 ? (width - 10) / CGFloat(marks.count - 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: "#7EA2F5").opacity(0.75)).frame(height: 2)
                ForEach(marks, id: \.offset) { index, step in
                    Circle()
                        .fill(color(step))
                        .frame(width: 9, height: 9)
                        .offset(x: CGFloat(index) * gap)
                }
                Capsule().fill(.white).frame(width: 2, height: 16)
                    .offset(x: width - 2)
                    .shadow(color: .white.opacity(0.6), radius: 3)
            }
            .frame(height: proxy.size.height)
        }
        .frame(height: 16)
    }

    private func color(_ step: ReplayStep) -> Color {
        if step.isStepIn { return DroppyUI.amber }
        switch step.kind {
        case .committed: return Color(hex: "#5FD49A")
        case .failed, .denied: return DroppyUI.test
        default: return Color(hex: "#9DB6FF")
        }
    }
}

/// "1. → Read src/billing/v2.ts", monospace.
private struct ReplayStepRow: View {
    let number: Int
    let step: ReplayStep

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).")
                .font(NotchType.mono(11.5))
                .foregroundStyle(.white.opacity(0.4))
                .frame(width: 26, alignment: .trailing)
            Text("\u{2192}")
                .font(NotchType.mono(11.5))
                .foregroundStyle(tint)
            Text(step.text)
                .font(NotchType.mono(11.5, step.isStepIn ? .medium : .regular))
                .foregroundStyle(.white.opacity(step.isStepIn ? 1 : 0.85))
                .lineLimit(2)
            Spacer(minLength: 0)
            Text(step.date, format: .dateTime.hour().minute())
                .font(NotchType.mono(9.5))
                .foregroundStyle(.white.opacity(0.28))
        }
        .padding(.vertical, 3.5)
        .help(step.text)
    }

    private var symbol: String {
        switch step.kind {
        case .prompt: "text.bubble"
        case .read: "doc.text"
        case .edit: "pencil"
        case .ran: "terminal"
        case .failed: "xmark.octagon"
        case .askedToRun: "hand.raised"
        case .allowed, .alwaysAllowed, .autoAllowed: "checkmark"
        case .denied: "nosign"
        case .steered: "arrow.turn.down.right"
        case .committed: "arrow.triangle.branch"
        case .other: "circle.dotted"
        }
    }

    private var tint: Color {
        switch step.kind {
        case .failed, .denied: DroppyUI.test
        case .askedToRun: DroppyUI.amber
        case .allowed, .alwaysAllowed, .autoAllowed, .committed: AgentDisplayState.running.tint
        case .steered, .prompt: DroppyUI.rest
        default: .white.opacity(0.45)
        }
    }
}

func agentDuration(_ interval: TimeInterval, showsSeconds: Bool = true) -> String {
    let total = max(0, Int(interval))
    if total < 60 { return "\(total)s" }
    if total < 3600 { return showsSeconds ? "\(total / 60)m \(total % 60)s" : "\(total / 60)m" }
    if total < 86400 { return "\(total / 3600)h \((total % 3600) / 60)m" }
    return "\(total / 86400)d \((total % 86400) / 3600)h"
}


// MARK: While you were gone

private struct AwayBanner: View {
    let summary: AwaySummary
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DroppyUI.rest)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("While you were gone \u{00B7} \(agentDuration(summary.until.timeIntervalSince(summary.since), showsSeconds: false))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 18, height: 18)
                    .background(.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(DroppyUI.rest.opacity(0.1), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
    }

    private var detail: String { summary.sentences }
}

// MARK: Laps

/// Today's laps: totals, one lane per agent session with a mark each time you
/// stepped in, and sharing as Stats only, Summary or Replay. All local.
struct LapsView: View {
    let now: Date
    @ObservedObject private var hub = AgentHub.shared
    @State private var laps: [Lap] = LapsView.preview
    @State private var copied: String?
    /// Fixed laps for snapshots, which can't wait for the database.
    static var preview: [Lap] = []

    var body: some View {
        let totals = LapExport.totals(laps)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                stat("\(totals.agentMinutes)", "agent min")
                stat("\(totals.handsOnMinutes)", "hands-on min")
                stat(totals.leverageText, "leverage")
                    .help("Agent minutes for each hands-on minute")
                stat("\(totals.stepIns)", "step-ins")
                stat("\(totals.commits)", "commits")
            }
            if laps.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Text("No laps yet today")
                        .font(DroppyUI.font(11, .semibold))
                        .foregroundStyle(.white)
                    Text("Sessions that talk through bin/agent-hook become laps, kept in ~/.notchagent/data.db on this Mac.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(laps) { LapLane(lap: $0, window: window) }
                    }
                }
                .frame(maxHeight: .infinity)
                HStack(spacing: 8) {
                    Text("\(laps.count) lap\(laps.count == 1 ? "" : "s") \u{00B7} secrets masked \u{00B7} stored on this Mac")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.4))
                    Spacer(minLength: 0)
                    if let copied {
                        Text(copied)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AgentDisplayState.running.tint)
                            .transition(.opacity)
                    }
                    shareMenu
                }
            }
        }
        .task(id: hub.sessions.count) { await reload() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await reload()
            }
        }
    }

    private var window: ClosedRange<Date> {
        let start = laps.map(\.startedAt).min() ?? now.addingTimeInterval(-3600)
        return start...max(now, start.addingTimeInterval(600))
    }

    private func reload() async {
        hub.flushNow()
        guard let recorder = hub.lapRecorder else { return }
        try? await Task.sleep(for: .milliseconds(150))
        let loaded = await recorder.laps(since: Calendar.current.startOfDay(for: Date()))
        if loaded != laps { laps = loaded }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.system(size: 19, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shareMenu: some View {
        Menu {
            Section("Copy as Markdown") {
                ForEach(LapExport.Level.allCases) { level in
                    Button(level.title) { copy(level, .markdown) }
                }
            }
            Section("Copy as JSON") {
                ForEach(LapExport.Level.allCases) { level in
                    Button(level.title) { copy(level, .json) }
                }
            }
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
                .font(.system(size: 11, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Copy today's laps, with secrets masked")
    }

    private func copy(_ level: LapExport.Level, _ format: LapExport.Format) {
        let text = LapExport.render(laps, level: level, format: format)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation { copied = "Copied \(level.title.lowercased())" }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            withAnimation { copied = nil }
        }
    }
}

/// One lap: its span across the day, amber marks where you stepped in, green
/// dots where it committed.
private struct LapLane: View {
    let lap: Lap
    let window: ClosedRange<Date>

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(lap.kind.shortName) \u{00B7} \(lap.project)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                Text("\(Int((lap.agentSeconds / 60).rounded()))m \u{00B7} \(lap.stepIns) in \u{00B7} \(lap.commits.count) \u{2713}")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.45))
            }
            .frame(width: 104, alignment: .leading)
            GeometryReader { proxy in
                let width = proxy.size.width
                let x = { (date: Date) -> CGFloat in position(date) * width }
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.06)).frame(height: 6)
                    Capsule()
                        .fill(AgentDisplayState.running.tint.opacity(0.45))
                        .frame(width: max(4, x(lap.endedAt) - x(lap.startedAt)), height: 6)
                        .offset(x: x(lap.startedAt))
                    ForEach(Array(lap.steps.enumerated()), id: \.offset) { _, step in
                        if step.isStepIn {
                            Rectangle().fill(DroppyUI.amber).frame(width: 2, height: 14).offset(x: x(step.date) - 1)
                        } else if step.kind == .committed {
                            Circle().fill(AgentDisplayState.running.tint).frame(width: 7, height: 7).offset(x: x(step.date) - 3.5)
                        }
                    }
                }
                .frame(height: proxy.size.height)
            }
            .frame(height: 18)
        }
        .help(lap.task ?? lap.project)
    }

    private func position(_ date: Date) -> CGFloat {
        let span = window.upperBound.timeIntervalSince(window.lowerBound)
        guard span > 0 else { return 0 }
        return CGFloat(min(1, max(0, date.timeIntervalSince(window.lowerBound) / span)))
    }
}
