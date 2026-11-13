import SwiftUI

// MARK: - Compact pill
//
// Its own view so the music poll and the focus tick only redraw the pill, not
// the whole island.

struct IslandCompactPill: View {
    @ObservedObject var store: DroppyStore
    let geometry: NotchGeometry
    let onExpand: (Bool) -> Void
    var onOpenAgents: () -> Void = {}
    let onOpenNotes: () -> Void
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var stats = SystemStatsService.shared
    @ObservedObject private var live = LiveActivityCenter.shared
    @ObservedObject private var agents = AgentMonitor.shared
    /// The distinct apps doing the work, in the order they last changed.
    private var workingTools: [AgentSession.Tool] {
        var seen = Set<AgentSession.Tool>()
        // T3 Code threads show the agent doing the work (Claude, Codex…).
        return agents.sessions.filter(\.isWorking).map { $0.via ?? $0.tool }.filter { seen.insert($0).inserted }
    }
    @ObservedObject private var hub = AgentHub.shared
    @AppStorage("settings.live.agents", store: .droppy) private var showAgents = true
    @State private var pillHovering = false
    /// The approval announced in full ("Claude needs you"); after three
    /// seconds the pill collapses to the agent's icon and an amber dot.
    @State private var announcedApproval: String?

    var body: some View {
        GeometryReader { proxy in
            let wing = max(38, (proxy.size.width - geometry.compactFrame.width) / 2)
            let pinned = store.pinnedNote
            let activity = live.isShown(on: geometry.screen) ? live.current : nil
            let working = showAgents ? agents.summary : nil
            let approval = hub.pending.first
            let agentsLead = approval == nil && activity == nil && working != nil
            let leftID = approval != nil ? "approval\(approval!.id)"
                : activity != nil ? "live\(activity!.id)"
                : working != nil ? "agents"
                : player.isPlaying ? "music"
                : stats.isChargingHUDActive ? "charging"
                : pinned != nil ? "note"
                : (stats.battery.hasBattery ? "battery" : "notes")
            let announcing = approval != nil && approval?.id == announcedApproval
            let rightID = announcing ? "approvalKeys"
                : activity != nil ? "live\(activity!.id)"
                : agentsLead && player.isPlaying ? "music"
                : "cal"

            HStack(spacing: 0) {
                // Left wing, in the same priority `DroppyStore.compactExtraWidth`
                // sizes the window for: player, charging, pinned note, battery.
                HStack(spacing: 6) {
                    if let approval {
                        // Needs approval: wins over everything else on the pill.
                        Button(action: onOpenAgents) {
                            HStack(spacing: 5) {
                                AgentToolTile(tool: approval.request.agentType.displayName, size: 15)
                                if announcing {
                                    Text(hub.pending.count > 1 ? "\(hub.pending.count) need you" : "\(approval.request.agentType.shortName) needs you")
                                        .font(DroppyUI.font(9.5, .semibold))
                                        .foregroundStyle(DroppyUI.amber)
                                        .lineLimit(1)
                                        .fixedSize()
                                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                                } else {
                                    MoodOrb(mood: .waiting, size: 6)
                                        .frame(width: 12, height: 12)
                                    if hub.pending.count > 1 {
                                        Text("\(hub.pending.count)")
                                            .font(DroppyUI.number(9.5, .semibold))
                                            .foregroundStyle(DroppyUI.amber)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("\(approval.request.agentType.shortName) needs you \u{00B7} open Agents")
                    } else if let activity {
                        HStack(spacing: 5) {
                            if let tool = activity.tool {
                                AgentToolTile(tool: tool, size: 15)
                            } else {
                                Image(systemName: activity.symbol)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Color(hex: activity.tint))
                            }
                            Text(activity.title)
                                .font(DroppyUI.font(9, .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                                // An agent's short title ("Codex done") stays whole;
                                // anything longer truncates rather than running
                                // under the notch.
                                .fixedSize(horizontal: activity.tool != nil, vertical: false)
                        }
                    } else if let working {
                        // Orbs, how many are working and what the latest is on.
                        // A Menu flattens its label to text, so the orbs sit in a
                        // plain button that opens the Agents page; the chevron
                        // beside it lists the sessions and switches to their apps.
                        Button(action: onOpenAgents) {
                            // The task goes when the wing is too narrow for more than "…".
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 4) {
                                    WorkingAgentIcons(tools: workingTools)
                                    Text("\(working.working) running")
                                        .font(DroppyUI.font(9.5, .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(AgentDisplayState.running.tint)
                                        .fixedSize()
                                    Text(working.task)
                                        .font(DroppyUI.font(9))
                                        .foregroundStyle(DroppyUI.textSecondary)
                                        .lineLimit(1)
                                        .frame(minWidth: 60, alignment: .leading)
                                }
                                HStack(spacing: 4) {
                                    WorkingAgentIcons(tools: workingTools)
                                    Text("\(working.working) running")
                                        .font(DroppyUI.font(9.5, .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(AgentDisplayState.running.tint)
                                        .fixedSize()
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("\(working.working) working \u{00B7} \(working.tool.rawValue) in \(working.project)")
                        Menu {
                            ForEach(agents.sessions) { session in
                                Button("\(session.tool.rawValue) · \(session.project) — \(session.task.prefix(56))") {
                                    AgentLauncher.open(session, fallback: onOpenAgents)
                                }
                            }
                            Divider()
                            Button("Open Agents", action: onOpenAgents)
                            Button("Settings…") {
                                NotificationCenter.default.post(name: .droppyOpenSettings, object: nil)
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7, weight: .bold))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Switch to an agent's app")
                    } else if player.isPlaying {
                        ArtworkTile(cornerRadius: 4.5)
                            .frame(width: 14, height: 14)
                        WaveformBadge(player: player, height: 9, width: 11)
                    } else if stats.isChargingHUDActive {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(DroppyUI.mint)
                            Text("Charging \u{00B7} \(stats.battery.level)%")
                                .font(DroppyUI.font(9, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.86))
                                .lineLimit(1)
                        }
                    } else if let pinned {
                        Button(action: onOpenNotes) {
                            HStack(spacing: 4) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 7.5))
                                    .foregroundStyle(store.accentColor)
                                Text(pinned.text)
                                    .font(DroppyUI.font(9))
                                    .foregroundStyle(DroppyUI.textSecondary)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Open Notes")
                    } else if stats.battery.hasBattery {
                        HStack(spacing: 3) {
                            Image(systemName: stats.battery.symbolName)
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(stats.battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                            Text("\(stats.battery.level)%")
                                .font(DroppyUI.font(8.5, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                    } else {
                        Button(action: onOpenNotes) {
                            Image(systemName: "note.text")
                                .font(.system(size: 7.5))
                                .foregroundStyle(store.accentColor)
                        }
                        .buttonStyle(DroppyPressStyle())
                        .help("Open Notes")
                    }
                }
                .id(leftID)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.18), value: leftID)
                .padding(.leading, 12)
                .frame(width: wing, alignment: .leading)

                Spacer(minLength: geometry.compactFrame.width)

                // Right wing: next calendar event / clock
                HStack(spacing: 6) {
                    if announcing, let approval {
                        Text(URL(fileURLWithPath: approval.request.repoPath).lastPathComponent)
                            .font(DroppyUI.font(9, .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                            .help((AlwaysAllowRule.isShell(approval.request.tool) ? "$ " : "") + approval.request.command)
                    } else if let activity {
                        LiveActivityDetail(activity: activity)
                    } else if agentsLead && player.isPlaying {
                        WaveformBadge(player: player, height: 9, width: 11)
                        ArtworkTile(cornerRadius: 4.5)
                            .frame(width: 14, height: 14)
                    } else {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            HStack(spacing: 6) {
                                let dueThisWeek = HomeworkBoard.dueThisWeek(
                                    store.pendingHomework(store.allHomework(calendar.homework)), now: context.date
                                )
                                if dueThisWeek > 0 {
                                    HStack(spacing: 2) {
                                        Image(systemName: "checklist")
                                            .font(.system(size: 7.5, weight: .bold))
                                        Text("\(dueThisWeek)")
                                            .font(DroppyUI.font(9, .bold))
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize()
                                    .help("\(dueThisWeek) homework due this week")
                                }
                                if let event = calendar.upcomingEvent(after: context.date) {
                                    // The wing can't hold the badge and a title; the time stays.
                                    Text(dueThisWeek > 0 ? islandShortTime(event.start) : "\(islandShortTime(event.start)) \(event.title)")
                                        .font(DroppyUI.font(9.5, .medium))
                                        .foregroundStyle(.white.opacity(0.76))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .help("\(islandShortTime(event.start)) \(event.title)")
                                    Circle()
                                        .fill(Color(hex: event.colorHex ?? "#6E7BF2"))
                                        .frame(width: 5, height: 5)
                                        .shadow(color: Color(hex: event.colorHex ?? "#6E7BF2").opacity(0.8), radius: 3)
                                } else {
                                    IslandClock()
                                    if store.stayAwakeEnabled {
                                        Image(systemName: "cup.and.saucer.fill")
                                            .font(.system(size: 8, weight: .semibold))
                                            .foregroundStyle(store.accentColor)
                                            .help("Stay awake active")
                                    } else {
                                        Circle()
                                            .fill(DroppyUI.mint)
                                            .frame(width: 5, height: 5)
                                            .shadow(color: DroppyUI.mint.opacity(0.8), radius: 3)
                                    }
                                }
                            }
                        }
                    }
                }
                .id(rightID)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.18), value: rightID)
                .padding(.trailing, 12)
                .frame(width: wing, alignment: .trailing)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: geometry.compactCornerRadius, style: .continuous)
                        .fill(Color.black)
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(pillHovering ? 0.08 : 0.03), location: 0.0),
                            .init(color: .clear, location: 0.5)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: geometry.compactCornerRadius, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: geometry.compactCornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(pillHovering ? 0.24 : 0.12), location: 0.0),
                                .init(color: .white.opacity(pillHovering ? 0.10 : 0.04), location: 0.35),
                                .init(color: .white.opacity(0.02), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
            .onTapGesture { onExpand(true) }
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.18)) { pillHovering = hovering }
            }
        }
        // A new approval reads "Claude needs you" for three seconds, then the
        // pill collapses to the icon and dot until it's answered.
        .task(id: hub.pending.first?.id) {
            guard let id = hub.pending.first?.id else { announcedApproval = nil; return }
            withAnimation(.snappy(duration: 0.25)) { announcedApproval = id }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.3)) { announcedApproval = nil }
        }
    }
}

/// Up to four orbs, one per session that is running or waiting, coloured by state.
struct AgentPillOrbs: View {
    let sessions: [AgentSession]

    var body: some View {
        let live = sessions.filter(\.isWorking).prefix(4)
        HStack(spacing: -2) {
            ForEach(Array(live)) { _ in
                AgentOrb(state: .running, size: 5)
                    .frame(width: 10, height: 10)
            }
        }
    }
}

/// The right-hand side of a Live Activity on the closed notch.
struct LiveActivityDetail: View {
    let activity: LiveActivityCenter.Activity

    var body: some View {
        if let level = activity.level {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: proxy.size.width * level)
                }
            }
            .frame(width: 56, height: 4)
        } else if let volume = activity.ejectVolume {
            Button { LiveActivityCenter.shared.eject(volume) } label: {
                Text("Eject")
                    .font(DroppyUI.font(9, .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(height: 16)
                    .background(.white.opacity(0.18), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        } else if let detail = activity.detail {
            Text(detail)
                .font(DroppyUI.font(9, .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
    }
}

/// Up to three working agents' app icons side by side, so the closed pill
/// shows who is working at a glance.
struct WorkingAgentIcons: View {
    let tools: [AgentSession.Tool]
    var size: CGFloat = 15

    var body: some View {
        let shown = Array(tools.prefix(3))
        HStack(spacing: 3) {
            if shown.isEmpty {
                MoodOrb(mood: .working, size: 8).frame(width: 15, height: 15)
            }
            ForEach(shown, id: \.self) { tool in
                AgentToolTile(tool: tool.rawValue, size: size)
            }
        }
        .fixedSize()
        .accessibilityLabel(tools.map(\.rawValue).joined(separator: ", "))
    }
}
