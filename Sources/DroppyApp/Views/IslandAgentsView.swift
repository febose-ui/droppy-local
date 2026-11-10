import SwiftUI

/// Every coding agent on this Mac: what it was asked, what it's doing, and for how long.
struct IslandAgentsView: View {
    @ObservedObject private var monitor = AgentMonitor.shared

    var body: some View {
        let working = monitor.sessions.filter(\.isWorking)
        let idle = monitor.sessions.filter { !$0.isWorking }

        IslandPageTemplate(
            icon: AgentsSymbol.name,
            iconTint: DroppyUI.mint,
            title: "Agents",
            subtitle: "\(working.count) working \u{00B7} \(idle.count) idle",
            trailingHeader: {
                if !working.isEmpty {
                    TagPill(text: "\(working.count) working", tint: DroppyUI.mint)
                }
            },
            card: {
                if monitor.sessions.isEmpty {
                    empty
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 8) {
                                section("Working", tint: DroppyUI.mint, working, now: context.date)
                                section("Idle", tint: .white.opacity(0.55), idle, now: context.date)
                            }
                        }
                    }
                }
            }
        )
        .task {
            while !Task.isCancelled {
                await monitor.refresh()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, tint: Color, _ sessions: [AgentSession], now: Date) -> some View {
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(height: 18)
                ForEach(sessions) { AgentRow(session: $0, now: now) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            Image(systemName: AgentsSymbol.name)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(DroppyUI.textTertiary)
            Text("No agents running")
                .font(DroppyUI.font(11, .semibold))
                .foregroundStyle(.white)
            Text("Claude Code and Codex sessions show up here.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum AgentsSymbol {
    static let name = NotchHUDView.Tab.agents.icon
}

private struct AgentRow: View {
    let session: AgentSession
    let now: Date

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(session.isWorking ? DroppyUI.mint : Color.white.opacity(0.3))
                .frame(width: 6, height: 6)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(session.task)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .help(session.task)
                Text(([session.project, session.tool.rawValue] + (session.activity.map { [$0] } ?? [])).joined(separator: " \u{00B7} "))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(statusTime)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(session.isWorking ? DroppyUI.mint : .white.opacity(0.55))
                Text("Open \(agentDuration(now.timeIntervalSince(session.startedAt), showsSeconds: false))")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .monospacedDigit()
            .fixedSize()
        }
        .padding(.vertical, 5)
        .opacity(session.isWorking ? 1 : 0.7)
    }

    private var statusTime: String {
        let elapsed = now.timeIntervalSince(session.statusSince)
        return session.isWorking ? agentDuration(elapsed) : "Idle \(agentDuration(elapsed, showsSeconds: false))"
    }
}

func agentDuration(_ interval: TimeInterval, showsSeconds: Bool = true) -> String {
    let total = max(0, Int(interval))
    if total < 60 { return "\(total)s" }
    if total < 3600 { return showsSeconds ? "\(total / 60)m \(total % 60)s" : "\(total / 60)m" }
    if total < 86400 { return "\(total / 3600)h \((total % 3600) / 60)m" }
    return "\(total / 86400)d \((total % 86400) / 3600)h"
}
