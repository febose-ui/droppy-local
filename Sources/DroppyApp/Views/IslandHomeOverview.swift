import SwiftUI

/// Home's overview of Droppy: one tile per part of the app (Schedule,
/// Homework, Agents, Notes, Clips) and one for the Mac. Each page tile opens
/// its page. Tiles that watch busy services (agents, clips, system stats) are
/// their own views, so a poll redraws one tile, not the grid.
struct HomeOverviewGrid: View {
    @ObservedObject var store: DroppyStore
    let open: (NotchHUDView.Tab) -> Void

    var body: some View {
        Grid(horizontalSpacing: DroppyUI.Space.s + 2, verticalSpacing: DroppyUI.Space.s + 2) {
            GridRow {
                HomeScheduleTile { open(.today) }
                HomeHomeworkTile(store: store) { open(.homework) }
                HomeAgentsTile { open(.agents) }
            }
            GridRow {
                HomeNotesTile(store: store) { open(.notes) }
                HomeClipsTile { open(.clipboard) }
                HomeMacTile()
            }
        }
    }
}

/// One overview tile: an icon and label, a value, and a line of detail.
struct HomeTile: View {
    let icon: String
    let label: String
    var tint: Color = DroppyUI.textSecondary
    let value: String
    let detail: String
    var action: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(DroppyPressStyle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.15), value: hovering)
                .help("Open \(label)")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DroppyUI.Space.xs + 1) {
                // The tint painted through the symbol's shape. In the shelf,
                // a symbol's own foreground style came out white for some
                // glyphs (checklist, sparkles, note.text); a mask can't.
                tint
                    .frame(width: 13, height: 12)
                    .mask {
                        Image(systemName: icon)
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .accessibilityHidden(true)
                CapsText(label, tint: DroppyUI.textTertiary, size: 9.5)
                Spacer(minLength: 0)
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .opacity(hovering ? 1 : 0)
                }
            }
            Spacer(minLength: DroppyUI.Space.xs)
            Text(value)
                .font(DroppyUI.font(12.5, .semibold))
                .foregroundStyle(DroppyUI.text)
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(.opacity)
            Text(detail)
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
        }
        .padding(DroppyUI.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(hovering ? DroppyUI.cardRaised : DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The lesson you're in (and when it ends), else the next one.
private struct HomeScheduleTile: View {
    let action: () -> Void
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let next = calendar.islandSchedule(on: now).first { !$0.isAllDay && $0.end > now }
            if let next {
                let current = next.start <= now
                HomeTile(icon: "calendar", label: current ? "Now" : "Next",
                         tint: Color(hex: next.colorHex ?? "#3B82F6"), value: next.title,
                         detail: current ? "ends in \(islandTimeLeft(next.end.timeIntervalSince(now)))"
                                         : "\(islandShortTime(next.start)) \u{00B7} in \(islandTimeLeft(next.start.timeIntervalSince(now)))",
                         action: action)
            } else {
                HomeTile(icon: "calendar", label: "Schedule", value: "Done for today",
                         detail: now.formatted(.dateTime.weekday(.wide)), action: action)
            }
        }
    }
}

/// How much is left, and what's overdue or next.
private struct HomeHomeworkTile: View {
    @ObservedObject var store: DroppyStore
    let action: () -> Void
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        let pending = store.pendingHomework(store.allHomework(calendar.homework)).sorted { $0.start < $1.start }
        let overdue = pending.filter { $0.start < Date() }.count
        HomeTile(icon: "checklist", label: "Homework",
                 tint: overdue > 0 ? DroppyUI.test : (pending.isEmpty ? DroppyUI.mint : DroppyUI.amber),
                 value: pending.isEmpty ? "All done" : "\(pending.count) to do",
                 detail: overdue > 0 ? "\(overdue) overdue" : (pending.first?.homeworkDisplayTitle ?? "Nothing due"),
                 action: action)
    }
}

/// Who needs you, else how many are working and on what.
private struct HomeAgentsTile: View {
    let action: () -> Void
    @ObservedObject private var monitor = AgentMonitor.shared
    @ObservedObject private var hub = AgentHub.shared

    var body: some View {
        let working = monitor.sessions.filter(\.isWorking)
        if let waiting = hub.pending.first {
            HomeTile(icon: "sparkles", label: "Agents", tint: DroppyUI.amber,
                     value: hub.pending.count > 1 ? "\(hub.pending.count) need you" : "\(waiting.request.agentType.shortName) needs you",
                     detail: "Wants to run \(waiting.request.tool)", action: action)
        } else if let first = working.first {
            HomeTile(icon: "sparkles", label: "Agents", tint: AgentDisplayState.running.tint,
                     value: "\(working.count) running", detail: "\(first.project) \u{00B7} \(first.task)", action: action)
        } else {
            HomeTile(icon: "sparkles", label: "Agents", value: "None running",
                     detail: "Start one from Agents", action: action)
        }
    }
}

/// To-dos left and the one due soonest.
private struct HomeNotesTile: View {
    @ObservedObject var store: DroppyStore
    let action: () -> Void

    var body: some View {
        let pending = NoteDue.ordered(store.notes).pending
        let overdue = pending.contains { NoteDue.isOverdue($0) }
        HomeTile(icon: "note.text", label: "Notes",
                 tint: overdue ? DroppyUI.test : (pending.isEmpty ? DroppyUI.mint : DroppyUI.amber),
                 value: pending.isEmpty ? (store.notes.isEmpty ? "No notes" : "All done") : "\(pending.count) to do",
                 detail: pending.first?.text.components(separatedBy: .newlines).first ?? "Add one from Notes",
                 action: action)
    }
}

/// Where Home's Clips tile reads from: the live history, or fixtures in snapshots.
@MainActor
enum HomeClipsSource {
    static var service: ClipboardService = .shared
}

/// How many clips are kept, and the newest.
private struct HomeClipsTile: View {
    let action: () -> Void
    @ObservedObject private var clipboard = HomeClipsSource.service

    var body: some View {
        let latest = clipboard.items.first
        HomeTile(icon: "doc.on.clipboard", label: "Clips", tint: DroppyUI.accent,
                 value: clipboard.items.isEmpty ? "Nothing yet" : "\(clipboard.items.count) \(clipboard.items.count == 1 ? "clip" : "clips")",
                 detail: latest.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first ?? "" }
                    ?? (clipboard.isPaused ? "History paused" : "Copy something"),
                 action: action)
    }
}

/// Battery (or CPU on a Mac without one), CPU and memory.
private struct HomeMacTile: View {
    @ObservedObject private var stats = SystemStatsService.shared

    var body: some View {
        let cpu = "CPU \(Int((stats.cpuUsageFraction * 100).rounded()))%"
        // Used memory only: "9.6 / 16 GB" didn't fit beside the CPU.
        let memory = String(format: "%.1f GB", Double(stats.memory.usedBytes) / 1_073_741_824)
        if stats.battery.hasBattery {
            HomeTile(icon: stats.battery.symbolName, label: "Mac",
                     tint: stats.battery.isCharging ? DroppyUI.mint : (stats.battery.level <= 20 ? DroppyUI.test : DroppyUI.textSecondary),
                     value: "\(stats.battery.level)%\(stats.battery.isCharging ? " \u{00B7} charging" : "")",
                     detail: "\(cpu) \u{00B7} \(memory)")
        } else {
            HomeTile(icon: "cpu", label: "Mac", value: cpu, detail: memory)
        }
    }
}
