import SwiftUI

// MARK: - Compact pill
//
// Its own view so the music poll and the focus tick only redraw the pill, not
// the whole island.

struct IslandCompactPill: View {
    @ObservedObject var store: DroppyStore
    let geometry: NotchGeometry
    let onExpand: (Bool) -> Void
    var onOpenAgents: @MainActor @Sendable () -> Void = {}
    /// The width one wing needs (content plus padding), reported so the
    /// window can hug the notch instead of reserving a fixed width.
    var onWingWidth: (CGFloat) -> Void = { _ in }
    let onOpenNotes: () -> Void
    @ObservedObject private var player = NowPlayingService.shared
    @ObservedObject private var calendar = CalendarService.shared
    @State private var battery = SystemStatsService.shared.battery
    @State private var isChargingHUDActive = SystemStatsService.shared.isChargingHUDActive
    @ObservedObject private var live = LiveActivityCenter.shared
    @ObservedObject private var agents = AgentMonitor.shared
    /// Live Timer droplet countdown, fed by `TimerDropletService.onTick`.
    @ObservedObject private var timerPill = TimerPillMirror.shared
    /// The distinct apps doing the work (up to 3 shown on the pill), in the order they last changed.
    private var workingTools: [AgentSession.Tool] {
        var result: [AgentSession.Tool] = []
        result.reserveCapacity(3)
        for session in agents.sessions where session.isWorking {
            // T3 Code threads show the agent doing the work (Claude, Codex…).
            let tool = session.via ?? session.tool
            if !result.contains(tool) {
                result.append(tool)
                if result.count == 3 { break }
            }
        }
        return result
    }
    @ObservedObject private var hub = AgentHub.shared
    @AppStorage(SettingsKey.liveAgents, store: .droppy) private var showAgents = true
    @State private var pillHovering = false
    /// The approval announced in full ("Claude needs you"); after three
    /// seconds the pill collapses to the agent's icon and an amber dot.
    @State private var announcedApproval: String?
    /// Each wing's content at its natural width (capped at `contentCap`).
    @State private var leftWidth: CGFloat = 0
    @State private var rightWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.snapshotNow) private var snapshotNow

    /// Padding at the pill's outer ends, and the gap kept clear of the notch.
    static let outerPad: CGFloat = 10
    static let innerGap: CGFloat = 8
    /// The widest a wing's content may grow; past it, text truncates.
    static let contentCap: CGFloat = 132

    /// Both wings take the wider one's width so the notch stays centred.
    /// Nil until the first measurement lands.
    private var hugWing: CGFloat? {
        let content = max(leftWidth, rightWidth)
        guard content > 0 else { return nil }
        return (content + Self.outerPad + Self.innerGap).rounded(.up)
    }

    var body: some View {
        GeometryReader { proxy in
            let available = max(38, (proxy.size.width - geometry.compactFrame.width) / 2)
            let wing = hugWing.map { min(available, $0) } ?? available
            let pinned = store.pinnedNote
            let rail = live.railActivities(on: geometry.screen)
            let dualActivities = DualLiveActivityLayout.split(rail)
            let activity = dualActivities.left
            let secondaryActivity = dualActivities.right
            let working = showAgents ? agents.summary : nil
            let approval = hub.pending.first
            let agentsLead = approval == nil && activity == nil && working != nil
            let leftID = approval != nil ? "approval\(approval!.id)"
                : activity != nil ? "live\(activity!.id)\(secondaryActivity?.id.uuidString ?? "")"
                : working != nil ? "agents"
                : timerPill.isRunning ? "timer"
                : player.isPlaying ? "music"
                : isChargingHUDActive ? "charging"
                : pinned != nil ? "note"
                : (battery.hasBattery ? "battery" : "notes")
            let announcing = approval != nil && approval?.id == announcedApproval
            let rightID = announcing ? "approvalKeys"
                : activity != nil ? "live\(activity!.id)\(secondaryActivity?.id.uuidString ?? "")"
                : agentsLead && player.isPlaying ? "music"
                : working != nil && timerPill.isRunning ? "timer"
                : "cal"

            HStack(spacing: 0) {
                // Left wing, in the same priority `DroppyStore.compactExtraWidth`
                // sizes the window for: player, charging, pinned note, battery.
                HugWidth(cap: Self.contentCap, alignment: .leading) {
                HStack(spacing: 6) {
                    if let approval {
                        // Needs approval: wins over everything else on the pill.
                        Button(action: onOpenAgents) {
                            HStack(spacing: 5) {
                                AgentToolTile(tool: approval.request.agentType.displayName, size: 15)
                                if announcing {
                                    Text(hub.pending.count > 1 ? L10n.f("%lld need you", hub.pending.count) : L10n.f("%@ needs you", approval.request.agentType.shortName))
                                        .font(DroppyUI.captionFont(.semibold))
                                        .foregroundStyle(DroppyUI.amber)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                                } else {
                                    MoodOrb(mood: .waiting, size: 6)
                                        .frame(width: 12, height: 12)
                                    if hub.pending.count > 1 {
                                        Text("\(hub.pending.count)")
                                            .font(DroppyUI.number(9.5, .semibold))
                                            .foregroundStyle(DroppyUI.amber)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(hub.pending.count > 1
                            ? L10n.f("%lld approvals needed, open Agents", hub.pending.count)
                            : L10n.f("%@ needs approval, open Agents", approval.request.agentType.shortName))
                        .help(L10n.f("%@ needs you \u{00B7} open Agents", approval.request.agentType.shortName))
                    } else if let activity {
                        // One activity occupies this side of the notch. With two
                        // simultaneous activities the second is on the right wing;
                        // with one, this stays exactly the old primary seat.
                        LiveActivityRail(activities: [activity])
                    } else if let working {
                        // Orbs, how many are working and what the latest is on.
                        // A Menu flattens its label to text, so the orbs sit in a
                        // plain button that opens the Agents page; the chevron
                        // beside it lists the sessions and switches to their apps.
                        let waitingCount = agents.sessions.reduce(0) { $0 + ($1.waitingFor != nil ? 1 : 0) }
                        Button(action: onOpenAgents) {
                            // Icons and a count; the task is in the tooltip and
                            // the menu, so the pill stays tight to the notch.
                            HStack(spacing: 4) {
                                WorkingAgentIcons(tools: workingTools)
                                Text("\(working.working)")
                                    .font(DroppyUI.number(10, .semibold))
                                    .foregroundStyle(waitingCount > 0 ? DroppyUI.amber : AgentDisplayState.running.tint)
                                    .fixedSize()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(waitingCount > 0
                            ? L10n.f("%lld agents waiting on you, open Agents", waitingCount)
                            : L10n.f("%lld agents running, open Agents", working.working))
                        .help(waitingCount > 0
                              ? L10n.f("%lld waiting on you \u{00B7} %@ in %@: %@", waitingCount, working.tool.rawValue, working.project, working.task)
                              : L10n.f("%lld running \u{00B7} %@ in %@: %@", working.working, working.tool.rawValue, working.project, working.task))
                        Menu {
                            ForEach(agents.sessions) { session in
                                Button(L10n.f("%@ · %@ — %@", session.tool.rawValue, session.project, String(session.task.prefix(56)))) {
                                    AgentLauncher.open(session, fallback: onOpenAgents)
                                }
                            }
                            Divider()
                            Button(L10n.s("Open Agents"), action: onOpenAgents)
                            Button(L10n.s("Settings…")) {
                                NotificationCenter.default.post(name: .droppyOpenSettings, object: nil)
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(DroppyUI.captionFont(.bold))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel(L10n.s("Switch to an agent's app"))
                        .help(L10n.s("Switch to an agent's app"))
                    } else if timerPill.isRunning {
                        // Live Timer countdown; a tap pauses or resumes it.
                        Button { TimerDropletService.shared.toggle() } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "timer")
                                    .font(DroppyUI.captionFont(.bold))
                                    .foregroundStyle(DroppyUI.amber)
                                Text(timerPill.text)
                                    .font(DroppyUI.number(9.5, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(DroppyUI.whiteForeground(0.86))
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(L10n.f("Timer %@", timerPill.text))
                        .help(L10n.f("%@ · %@", timerPill.phaseLabel, timerPill.text))
                    } else if player.isPlaying {
                        ArtworkTile(cornerRadius: 4.5)
                            .frame(width: 14, height: 14)
                        WaveformBadge(player: player, height: 9, width: 11)
                    } else if isChargingHUDActive {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(DroppyUI.captionFont(.bold))
                                .foregroundStyle(DroppyUI.mint)
                            Text(L10n.f("Charging \u{00B7} %lld%%", battery.level))
                                .font(DroppyUI.captionFont(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(DroppyUI.whiteForeground(0.86))
                                .lineLimit(1)
                        }
                    } else if let pinned {
                        Button(action: onOpenNotes) {
                            HStack(spacing: 4) {
                                Image(systemName: "pin.fill")
                                    .font(DroppyUI.captionFont())
                                    .foregroundStyle(store.accentColor)
                                Text(pinned.text)
                                    .font(DroppyUI.captionFont())
                                    .foregroundStyle(DroppyUI.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: 104, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(L10n.s("Open Notes"))
                        .help(L10n.s("Open Notes"))
                    } else if battery.hasBattery {
                        HStack(spacing: 3) {
                            Image(systemName: battery.symbolName)
                                .font(DroppyUI.captionFont(.bold))
                                .foregroundStyle(battery.isCharging ? DroppyUI.mint : DroppyUI.textTertiary)
                            Text("\(battery.level)%")
                                .font(DroppyUI.captionFont(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(DroppyUI.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(battery.isCharging
                            ? L10n.f("Battery %lld percent, charging", battery.level)
                            : L10n.f("Battery %lld percent", battery.level))
                    } else {
                        Button(action: onOpenNotes) {
                            Image(systemName: "note.text")
                                .font(DroppyUI.captionFont())
                                .foregroundStyle(store.accentColor)
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(L10n.s("Open Notes"))
                        .help(L10n.s("Open Notes"))
                    }
                }
                .id(leftID)
                .transition(.opacity)
                .animation(ListMotion.animation(.easeOut(duration: 0.18), reduceMotion: reduceMotion), value: leftID)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { leftWidth = $0 }
                .padding(.leading, Self.outerPad)
                .frame(width: wing, alignment: .leading)

                Spacer(minLength: geometry.compactFrame.width)

                // Right wing: next calendar event / clock
                HugWidth(cap: Self.contentCap, alignment: .trailing) {
                HStack(spacing: 6) {
                    if announcing, let approval {
                        Text(URL(fileURLWithPath: approval.request.repoPath).lastPathComponent)
                            .font(DroppyUI.captionFont(.medium))
                            .foregroundStyle(DroppyUI.whiteForeground(0.7))
                            .lineLimit(1)
                            .help((AlwaysAllowRule.isShell(approval.request.tool) ? "$ " : "") + approval.request.command)
                    } else if let secondaryActivity {
                        HStack(spacing: 4) {
                            if let tool = secondaryActivity.tool {
                                AgentToolTile(tool: tool, size: 12)
                            } else {
                                Image(systemName: secondaryActivity.symbol)
                                    .font(DroppyUI.captionFont(.bold))
                                    .foregroundStyle(Color(hex: secondaryActivity.tint))
                                    .frame(width: 13, height: 13)
                            }
                            Text(secondaryActivity.title)
                                .font(DroppyUI.captionFont(.semibold))
                                .foregroundStyle(DroppyUI.whiteForeground(0.88))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: 96, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(secondaryActivity.title)
                        .help(secondaryActivity.detail ?? secondaryActivity.title)
                    } else if let activity {
                        LiveActivityDetail(activity: activity)
                    } else if agentsLead && player.isPlaying {
                        WaveformBadge(player: player, height: 9, width: 11)
                        ArtworkTile(cornerRadius: 4.5)
                            .frame(width: 14, height: 14)
                    } else if working != nil && timerPill.isRunning {
                        // Agents own the left wing; the countdown still shows.
                        Button { TimerDropletService.shared.toggle() } label: {
                            HStack(spacing: 4) {
                                Text(timerPill.text)
                                    .font(DroppyUI.number(9.5, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(DroppyUI.whiteForeground(0.86))
                                    .lineLimit(1)
                                Image(systemName: "timer")
                                    .font(DroppyUI.captionFont(.bold))
                                    .foregroundStyle(DroppyUI.amber)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DroppyPressStyle())
                        .accessibilityLabel(L10n.f("Timer %@", timerPill.text))
                        .help(L10n.f("%@ · %@", timerPill.phaseLabel, timerPill.text))
                    } else {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            let now = snapshotNow ?? context.date
                            HStack(spacing: 6) {
                                let dueThisWeek = HomeworkBoard.dueThisWeek(
                                    store.pendingHomework(store.allHomework(from: calendar)), now: now
                                )
                                if dueThisWeek > 0 {
                                    HStack(spacing: 2) {
                                        Image(systemName: "checklist")
                                            .font(DroppyUI.captionFont(.bold))
                                        Text("\(dueThisWeek)")
                                            .font(DroppyUI.captionFont(.bold))
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(DroppyUI.amber)
                                    .padding(.horizontal, DroppyUI.Space.xs)
                                    .padding(.vertical, DroppyUI.Space.xxs)
                                    .background(DroppyUI.amber.opacity(0.15), in: Capsule())
                                    .fixedSize()
                                    .help(L10n.f("%lld homework due this week", dueThisWeek))
                                }
                                let schedule = calendar.pillSchedule(now: now)
                                if let event = schedule.entry {
                                    // The countdown never truncates; the title gives way,
                                    // and drops out beside the homework badge.
                                    HStack(spacing: 3) {
                                        Text(schedule.shortText)
                                            .font(DroppyUI.number(9.5, .semibold))
                                            .foregroundStyle(.white.opacity(0.9))
                                            .fixedSize()
                                            .contentTransition(.numericText(countsDown: true))
                                        if dueThisWeek == 0 {
                                            Text(event.title)
                                                .font(DroppyUI.captionFont(.medium))
                                                .foregroundStyle(.white.opacity(DroppyUI.increasedContrast ? 0.9 : 0.62))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                    }
                                    .frame(maxWidth: 96, alignment: .trailing)
                                    .animation(ListMotion.animation(.easeOut(duration: 0.3), reduceMotion: reduceMotion), value: schedule.shortText)
                                    .help(schedule.longText)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(schedule.longText)
                                    LessonProgressDot(
                                        color: Color(hex: event.colorHex ?? DroppyUI.accentHex),
                                        progress: { if case .inLesson(_, let p, _) = schedule { return p } else { return nil } }()
                                    )
                                } else {
                                    IslandClock()
                                    if store.stayAwakeEnabled {
                                        Image(systemName: "cup.and.saucer.fill")
                                            .font(DroppyUI.captionFont(.semibold))
                                            .foregroundStyle(store.accentColor)
                                            .help(L10n.s("Stay awake active"))
                                    }
                                }
                            }
                        }
                    }
                }
                .id(rightID)
                .transition(.opacity)
                .animation(ListMotion.animation(.easeOut(duration: 0.18), reduceMotion: reduceMotion), value: rightID)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rightWidth = $0 }
                .padding(.trailing, Self.outerPad)
                .frame(width: wing, alignment: .trailing)
            }
            .frame(width: geometry.compactFrame.width + wing * 2, height: proxy.size.height)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: geometry.compactCornerRadius, style: .continuous)
                        .fill(Color.black)
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(pillHovering ? 0.13 : 0.055), location: 0.0),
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
            // The pill's tap target is gesture-only; keep its child buttons
            // reachable while giving VoiceOver a named way to expand it.
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.s("Island"))
            .accessibilityHint(L10n.s("Tap the pill to expand the island"))
            .accessibilityAction(named: L10n.text("Open island")) { onExpand(true) }
            .onHover { hovering in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { pillHovering = hovering }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onChange(of: hugWing) { _, wing in if let wing { onWingWidth(wing) } }
        .onReceive(SystemStatsService.shared.$battery.removeDuplicates()) { battery = $0 }
        .onReceive(SystemStatsService.shared.$isChargingHUDActive.removeDuplicates()) { isChargingHUDActive = $0 }
        // A new approval reads "Claude needs you" for three seconds, then the
        // pill collapses to the icon and dot until it's answered.
        .task(id: hub.pending.first?.id) {
            guard let id = hub.pending.first?.id else { announcedApproval = nil; return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { announcedApproval = id }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { announcedApproval = nil }
        }
    }
}

/// Lays its content out at most `cap` wide and takes only the width the
/// content uses, so the closed pill can measure each wing at its natural size
/// without that size depending on the wing it currently has.
struct HugWidth: Layout {
    var cap: CGFloat
    var alignment: HorizontalAlignment = .leading

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let inner = ProposedViewSize(width: cap, height: proposal.height)
        return subviews.reduce(.zero) { size, view in
            let fit = view.sizeThatFits(inner)
            return CGSize(width: max(size.width, fit.width), height: max(size.height, fit.height))
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let inner = ProposedViewSize(width: cap, height: proposal.height)
        for view in subviews {
            let fit = view.sizeThatFits(inner)
            let leading = alignment == .trailing ? bounds.maxX - fit.width : bounds.minX
            view.place(at: CGPoint(x: leading, y: bounds.midY), anchor: .leading,
                       proposal: ProposedViewSize(width: fit.width, height: proposal.height))
        }
    }
}

/// The right-hand side of a Live Activity on the closed notch.
struct LiveActivityDetail: View {
    let activity: LiveActivityCenter.Activity

    var body: some View {
        if let action = activity.action {
            HStack(spacing: 5) {
                if let detail = activity.detail {
                    Text(detail)
                        .font(DroppyUI.captionFont(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                LiveActivityActionButton(action: action)
            }
        } else if let level = activity.level {
            CleanProgressBar(fraction: level, tint: .white, height: 4, trackOpacity: 0.2)
                .frame(width: 56)
        } else if let volume = activity.ejectVolume {
            Button { LiveActivityCenter.shared.eject(volume) } label: {
                Text(L10n.s("Eject"))
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(height: 16)
                    .background(.white.opacity(0.18), in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
        } else if let detail = activity.detail {
            Text(detail)
                .font(DroppyUI.captionFont(.medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.tail)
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

/// The subject's dot on the pill. During a lesson a ring around it fills as
/// the lesson runs, so how far through you are reads at a glance.
struct LessonProgressDot: View {
    let color: Color
    /// 0…1 through the current lesson; nil when the entry is still to come.
    let progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.snapshotNow) private var snapshotNow

    var body: some View {
        ZStack {
            if let progress {
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: 1.6)
                    .frame(width: 10, height: 10)
                Circle()
                    .trim(from: 0, to: max(0, min(1, progress)))
                    .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 10, height: 10)
                    .rotationEffect(.degrees(-90))
                    .animation(ListMotion.animation(.easeOut(duration: 0.6), reduceMotion: reduceMotion), value: progress)
            }
            Circle()
                .fill(color)
                .frame(width: progress == nil ? 5 : 3.5, height: progress == nil ? 5 : 3.5)
        }
        .frame(width: 11, height: 11)
        .fixedSize()
        .accessibilityHidden(true)
    }
}
