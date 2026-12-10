import AppKit
import SwiftUI

extension SettingsUsagePane {
    func metricCard(title: String, value: String, detail: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(SettingsMetrics.secondary)
            }
            Text(value)
                .font(DroppyUI.font(21, .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.white)
            Text(detail)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DroppyUI.Space.l)
        .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
    }

    func bucketRow(_ bucket: UsageBucket, symbol: String, showBreakdown: Bool) -> some View {
        let sessionWord = bucket.sessions == 1 ? L10n.s("1 session") : L10n.f("%lld sessions", bucket.sessions)
        var parts: [String] = []
        if let sub = bucket.subtitle, !sub.isEmpty { parts.append(sub) }
        if bucket.sessions > 0 { parts.append(sessionWord) }
        if bucket.agentMinutes >= 0.5 { parts.append(L10n.f("%lld min", Int(bucket.agentMinutes.rounded()))) }
        if bucket.commits > 0 { parts.append(L10n.f("%lld commits", bucket.commits)) }

        return SRow(
            title: bucket.name,
            subtitle: parts.isEmpty ? nil : parts.joined(separator: " · "),
            symbol: symbol,
            height: 54
        ) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(bucket.tokens.isEmpty ? "—" : L10n.f("%@ tok", UsageFormatting.compact(bucket.tokens.total)))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                if showBreakdown && !bucket.tokens.isEmpty {
                    Text(L10n.f("in %@ · cache %@ · out %@",
                                UsageFormatting.compact(bucket.tokens.input),
                                UsageFormatting.compact(bucket.tokens.cachedRead + bucket.tokens.cacheWrite),
                                UsageFormatting.compact(bucket.tokens.output)))
                        .font(DroppyUI.bodyFont())
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            }
        }
    }

    func emptyRow(_ message: String) -> some View {
        Text(message)
            .font(DroppyUI.emphasisFont())
            .foregroundStyle(SettingsMetrics.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DroppyUI.Space.l)
            .padding(.vertical, DroppyUI.Space.l)
    }

    func expandRow(showingAll: Bool, total: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(showingAll ? L10n.s("Show fewer") : L10n.f("Show all (%lld)", total))
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.info)
                Spacer()
                Image(systemName: showingAll ? "chevron.up" : "chevron.down")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
            .padding(.horizontal, DroppyUI.Space.l)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { SRowSeparator() }
    }

    func agentSymbol(for name: String) -> String {
        switch name {
        case AgentSession.Tool.claude.rawValue: "sparkles"
        case AgentSession.Tool.codex.rawValue: "chevron.left.forwardslash.chevron.right"
        case AgentSession.Tool.t3.rawValue: "square.stack.3d.up.fill"
        default: "bolt.horizontal.circle.fill"
        }
    }

    func statusColor(for status: CLIProxyAccountStatus) -> Color {
        switch status {
        case .active: DroppyUI.success
        case .coolingDown: DroppyUI.caution
        case .disabled: DroppyUI.Palette.disabledGray
        case .unavailable: DroppyUI.danger
        }
    }

    func statusLabel(for status: CLIProxyAccountStatus) -> String? {
        switch status {
        case .active: nil
        case .coolingDown: L10n.s("Cooling down")
        case .disabled: L10n.s("Disabled")
        case .unavailable: L10n.s("Unavailable")
        }
    }

    func quotaBarColor(remainingFraction: Double) -> Color {
        switch CLIProxyQuotaTier.forFraction(remainingFraction) {
        case .healthy: DroppyUI.success
        case .warning: DroppyUI.caution
        case .critical: DroppyUI.danger
        }
    }

    func connectCLIProxy() {
        let key = managementKeyDraft
        let target = urlDraft
        Task {
            let ok = await cliProxy.connect(baseURL: target, managementKey: key)
            if ok {
                managementKeyDraft = ""
                model.show(L10n.s("Connected to CLIProxyAPI"))
            }
        }
    }

    @MainActor
    func reload(window targetWindow: UsageWindow) async {
        isLoading = true
        let workspace = await DroppyWorkspaceUsage.liveSnapshot(window: targetWindow, notes: notesProvider())
        let fresh = await UsageReader.shared.report(window: targetWindow, workspace: workspace)
        guard !Task.isCancelled, targetWindow == window else { return }
        report = fresh
        isLoading = false
    }
}
