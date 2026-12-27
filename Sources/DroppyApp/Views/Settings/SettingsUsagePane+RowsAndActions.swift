import AppKit
import os
import SwiftUI

extension SettingsUsagePane {
    func quotaHero(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let fraction = clampedRemaining(win.remainingFraction)
        let tint = quotaBarColor(remainingFraction: fraction)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(win.label)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
                    .help(win.label)
                Spacer(minLength: 4)
                Text(L10n.f("%lld%% left", win.remainingPercent))
                    .font(DroppyUI.font(20, .semibold, rounded: true))
                    .monospacedDigit()
                    .foregroundStyle(fraction <= 0.25 ? tint : Color.white)
                    .fixedSize()
            }
            CleanProgressBar(fraction: fraction, tint: tint, height: 6, trackOpacity: 0.12)
            if let countdown = win.resetCountdown(now: now) {
                Text(L10n.f("Resets in %@", countdown))
                    .font(DroppyUI.bodyFont())
                    .monospacedDigit()
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(DroppyUI.Opacity.a045), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quotaBarAccessibilityLabel(win, now: now))
    }

    /// Every window after the worst one stays comparable but compact.
    func compactQuotaRow(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let fraction = clampedRemaining(win.remainingFraction)
        let tint = quotaBarColor(remainingFraction: fraction)
        return HStack(spacing: 8) {
            Text(win.label)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)
                .help(win.label)
            CleanProgressBar(fraction: fraction, tint: tint, height: 4, trackOpacity: 0.10)
            Text(L10n.f("%lld%% left", win.remainingPercent))
                .font(DroppyUI.bodyFont(.medium))
                .monospacedDigit()
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize()
            if let countdown = win.resetCountdown(now: now) {
                Text(L10n.f("Resets in %@", countdown))
                    .font(DroppyUI.bodyFont())
                    .monospacedDigit()
                    .foregroundStyle(SettingsMetrics.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quotaBarAccessibilityLabel(win, now: now))
    }

    func quotaBarAccessibilityLabel(_ win: CLIProxyLimitWindow, now: Date) -> String {
        var parts = [L10n.f("%@ quota, %lld%% left", win.label, win.remainingPercent)]
        if let countdown = win.resetCountdown(now: now) {
            parts.append(L10n.f("Resets in %@", countdown))
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Building blocks

    func metricCard(title: String, value: String, detail: String, symbol: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: symbol)
                    .font(DroppyUI.systemFont(.s10_5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 22, height: 22)
                    .background(accent.opacity(DroppyUI.Opacity.a14), in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
                    .accessibilityHidden(true)
            }
            Text(value)
                .font(DroppyUI.font(22, .semibold, rounded: true))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
            Text(detail)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .padding(14)
        .background(
            LinearGradient(
                colors: [accent.opacity(DroppyUI.Opacity.a08), SettingsMetrics.card],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(DroppyUI.Opacity.a06), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    func bucketRow(_ bucket: UsageBucket, symbol: String, showBreakdown: Bool) -> some View {
        let sessionWord = bucket.sessions == 1 ? L10n.s("1 session") : L10n.f("%lld sessions", bucket.sessions)
        var parts: [String] = []
        if let sub = bucket.subtitle, !sub.isEmpty { parts.append(sub) }
        if bucket.sessions > 0 { parts.append(sessionWord) }
        if bucket.agentMinutes >= 0.5 { parts.append(UsageFormatting.minutes(bucket.agentMinutes)) }
        if bucket.commits > 0 { parts.append(L10n.f("%lld commits", bucket.commits)) }

        let tokenText = bucket.tokens.isEmpty
            ? L10n.s("No tokens")
            : L10n.f("%@ tok", UsageFormatting.compact(bucket.tokens.total))
        let breakdown = L10n.f("in %@ · cache %@ · out %@",
                               UsageFormatting.compact(bucket.tokens.input),
                               UsageFormatting.compact(bucket.tokens.cachedRead + bucket.tokens.cacheWrite),
                               UsageFormatting.compact(bucket.tokens.output))

        return SRow(
            title: bucket.name,
            subtitle: parts.isEmpty ? nil : parts.joined(separator: " · "),
            symbol: symbol,
            height: 56
        ) {
            VStack(alignment: .trailing, spacing: 3) {
                Text(tokenText)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(bucket.tokens.isEmpty ? SettingsMetrics.tertiary : Color.white)
                    .fixedSize(horizontal: true, vertical: false)
                if showBreakdown, !bucket.tokens.isEmpty {
                    Text(breakdown)
                        .font(DroppyUI.bodyFont())
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(breakdown)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    func emptyRow(_ message: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message)
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.secondary)
            if let detail {
                Text(detail)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    func inlineMessage(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(DroppyUI.systemFont(.s11))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    func expandRow(showingAll: Bool, total: Int, action: @escaping () -> Void) -> some View {
        Button {
            if reduceMotion {
                action()
            } else {
                withAnimation(.easeOut(duration: 0.16)) { action() }
            }
        } label: {
            HStack {
                Text(showingAll ? L10n.s("Show fewer") : L10n.f("Show all (%lld)", total))
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.info)
                Spacer()
                Image(systemName: showingAll ? "chevron.up" : "chevron.down")
                    .font(DroppyUI.systemFont(.s10, weight: .semibold))
                    .foregroundStyle(SettingsMetrics.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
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
        if remainingFraction >= 0.50 { return DroppyUI.success }
        if remainingFraction >= 0.20 { return DroppyUI.caution }
        return DroppyUI.danger
    }

    /// Quotas older than this show an amber stale line. Nothing refetches on
    /// its own; the age is only a hint to press Refresh quotas.
    static let quotaStaleAfter: TimeInterval = 10 * 60

    static func compactAge(since date: Date, now: Date) -> String {
        let raw = now.timeIntervalSince(date)
        guard raw.isFinite, raw > 0 else { return "<1m" }
        let seconds = min(raw, Double(Int32.max - 1) * 60)
        if seconds < 60 { return "<1m" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }

    func copyReport() {
        var text = UsageFormatting.markdown(report, accountLimits: cliProxy.snapshot)
        // Provenance only; timestamps keep full paths out of the export.
        var provenance = "> Report generated: \(Self.exportStamp(report.generatedAt))"
        if let snapshot = cliProxy.snapshot {
            provenance += " · Quotas fetched: \(Self.exportStamp(snapshot.fetchedAt))"
        }
        var lines = text.components(separatedBy: "\n")
        if lines.count > 2 {
            lines.insert(contentsOf: [provenance, ""], at: 2)
            text = lines.joined(separator: "\n")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.show(L10n.s("Usage report copied"))
    }

    private static let exportStampFormatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()

    static func exportStamp(_ date: Date) -> String {
        exportStampFormatterLock.withLock { $0.string(from: date) }
    }

    var trimmedKey: String {
        managementKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func connectCLIProxy() {
        guard previewReport == nil else { return }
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
