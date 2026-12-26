import SwiftUI

extension IslandUsageView {
    // MARK: - This Mac (local report)

    func thisMacCard(snapshot: CLIProxySnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .accessibilityHidden(true)
                Text(L10n.s("This Mac"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 4)
                windowPills
            }

            HStack(alignment: .top, spacing: 8) {
                metric(
                    value: report.tokens.isEmpty ? "0" : UsageFormatting.compact(report.tokens.total),
                    caption: L10n.s("Tokens")
                )
                metric(value: "\(report.summary.sessions)", caption: L10n.s("Sessions"))
                metric(
                    value: UsageFormatting.minutes(report.summary.agentMinutes),
                    caption: L10n.s("Agent time")
                )
                if let requests = snapshot?.proxyRequests, requests > 0 {
                    metric(value: "\(requests)", caption: L10n.s("req"))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    func metric(value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(DroppyUI.number(13, .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            CapsText(caption, tint: DroppyUI.textTertiary, size: 9.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The local report's range. It only reloads local usage; quotas are never
    /// touched by this control.
    var windowPills: some View {
        HStack(spacing: 1) {
            ForEach(UsageWindow.allCases) { option in
                let isSelected = window == option
                Button {
                    island?.lastInteraction = Date()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        window = option
                    }
                } label: {
                    Text(shortWindowLabel(option))
                        .font(DroppyUI.captionFont(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.white : DroppyUI.textTertiary)
                        .padding(.horizontal, 5.5)
                        .frame(height: 17)
                        .background(isSelected ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L10n.s(option.rawValue)))
                .accessibilityHint(Text(L10n.s("Reloads local usage from this Mac. Quotas stay as they are.")))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(L10n.s("Reloads local usage from this Mac. Quotas stay as they are."))
            }
        }
    }

    // MARK: - Shared helpers

    static func splitHandle(_ raw: String) -> (primary: String, domain: String?) {
        guard let at = raw.firstIndex(of: "@"), at > raw.startIndex else {
            return (raw, nil)
        }
        return (String(raw[..<at]), String(raw[at...]))
    }

    func trimmed(_ message: String?) -> String? {
        guard let value = message?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    func cardTint(for account: CLIProxyAccountLimit) -> Color? {
        switch account.status {
        case .unavailable:
            return DroppyUI.test
        case .coolingDown:
            return DroppyUI.amber
        case .disabled, .active:
            return nil
        }
    }

    func isCoolingDown(_ status: CLIProxyAccountStatus) -> Bool {
        if case .coolingDown = status { return true }
        return false
    }

    func shortWindowTitle(_ raw: String) -> String {
        switch raw {
        case "5h session", "5h limit": return L10n.s("5h limit")
        case "7d weekly", "7d limit": return L10n.s("7d limit")
        case "Gemini Flash": return "Flash"
        default: return raw
        }
    }

    static func planLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: " ")
        guard !trimmed.isEmpty else { return trimmed }
        guard trimmed == trimmed.lowercased() else { return trimmed }
        return trimmed.prefix(1).uppercased() + String(trimmed.dropFirst())
    }

    static func providerAccent(_ provider: String) -> Color {
        switch provider.lowercased() {
        case let p where p.contains("claude"): DroppyUI.Palette.providerClaude
        case let p where p.contains("codex") || p.contains("openai"): DroppyUI.Palette.providerCodex
        case let p where p.contains("antigravity"): DroppyUI.Palette.usageSky
        case let p where p.contains("gemini"): DroppyUI.Palette.screenshotBlue
        case let p where p.contains("devin"): DroppyUI.Palette.providerDevin
        default: DroppyUI.Palette.integrationLavender
        }
    }

    static func sortedAccounts(_ accounts: [CLIProxyAccountLimit]) -> [CLIProxyAccountLimit] {
        accounts.sorted { lhs, rhs in
            let lHas = !lhs.windows.isEmpty
            let rHas = !rhs.windows.isEmpty
            if lHas != rHas { return lHas && !rHas }
            let lActive = lhs.status == .active
            let rActive = rhs.status == .active
            if lActive != rActive { return lActive && !rActive }
            if lhs.provider != rhs.provider {
                return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    // MARK: - Freshness

    struct Freshness {
        let label: String
        let stale: Bool
    }

    /// "Synced 2m ago", "Stale · 2h ago" past ten minutes. Pure display math —
    /// nothing here asks CLIProxyAPI for anything.
    static func freshness(forAge age: TimeInterval) -> Freshness {
        let safeAge = (age.isFinite && age > 0) ? min(age, Double(Int32.max - 1) * 86_400) : 0
        let stale = safeAge >= 10 * 60
        let relative: String
        if safeAge < 60 {
            relative = L10n.s("just now")
        } else if safeAge < 3_600 {
            relative = L10n.f("%@ ago", L10n.f("%lldm", max(1, Int(safeAge / 60))))
        } else if safeAge < 86_400 {
            relative = L10n.f("%@ ago", L10n.f("%lldh", max(1, Int(safeAge / 3_600))))
        } else {
            relative = L10n.f("%@ ago", L10n.f("%lldd", max(1, Int(safeAge / 86_400))))
        }
        return Freshness(
            label: stale ? L10n.f("Stale · %@", relative) : L10n.f("Synced %@", relative),
            stale: stale
        )
    }

    // MARK: - Quota maths and colours

    static let lowQuotaThreshold: Double = 0.25
    static let criticalQuotaThreshold: Double = 0.15

    /// Accounts (not windows) that need attention. Disabled accounts are left
    /// out: their old windows are history, not a live warning.
    static func lowQuotaCount(_ accounts: [CLIProxyAccountLimit]) -> Int {
        accounts.reduce(0) { count, account in
            guard account.status != .disabled else { return count }
            let isLow = account.windows.contains { $0.remainingFraction <= lowQuotaThreshold }
            return count + (isLow ? 1 : 0)
        }
    }

    /// The lowest live percentage, ignoring disabled accounts so the header orb
    /// does not stay red for an account that is switched off.
    static func lowestRemainingPercent(_ accounts: [CLIProxyAccountLimit]) -> Int? {
        var lowest: Int?
        for account in accounts where account.status != .disabled {
            for window in account.windows {
                let percent = window.remainingPercent
                lowest = min(lowest ?? percent, percent)
            }
        }
        return lowest
    }

    enum QuotaLevel {
        case normal, low, critical
    }

    static func quotaLevel(_ fraction: Double) -> QuotaLevel {
        if fraction <= criticalQuotaThreshold { return .critical }
        if fraction <= lowQuotaThreshold { return .low }
        return .normal
    }

    func quotaBarColor(remainingFraction: Double) -> Color {
        if remainingFraction > Self.lowQuotaThreshold { return DroppyUI.mint }
        if remainingFraction > Self.criticalQuotaThreshold { return DroppyUI.amber }
        return DroppyUI.test
    }

    func quotaNumberColor(remainingFraction: Double) -> Color {
        if remainingFraction <= Self.criticalQuotaThreshold { return DroppyUI.test }
        if remainingFraction <= Self.lowQuotaThreshold { return DroppyUI.amber }
        return .white.opacity(0.95)
    }

    // MARK: - Reset countdowns

    enum ResetState {
        case none
        case counting(TimeInterval)
        case resetting
    }

    /// Live reset time: `resetAt` when known, otherwise the fetched
    /// `remainingSeconds` carried forward from the snapshot's date. A reset that
    /// has already happened reads "Resetting", never "<1m".
    static func resetState(
        for win: CLIProxyLimitWindow,
        now: Date,
        referenceDate: Date
    ) -> ResetState {
        let remaining: TimeInterval?
        if let resetAt = win.resetAt {
            remaining = resetAt.timeIntervalSince(now)
        } else if let seconds = win.remainingSeconds {
            remaining = seconds - now.timeIntervalSince(referenceDate)
        } else {
            remaining = nil
        }
        guard let remaining, remaining.isFinite else { return .none }
        return remaining > 0 ? .counting(remaining) : .resetting
    }

    static func resetPhrase(
        for win: CLIProxyLimitWindow,
        now: Date,
        referenceDate: Date
    ) -> String? {
        switch resetState(for: win, now: now, referenceDate: referenceDate) {
        case .none:
            return nil
        case .resetting:
            return L10n.s("Resetting")
        case .counting(let seconds):
            return L10n.f("Resets in %@", compactDuration(seconds))
        }
    }

    /// "2h 5m", "3d", "45m". Minutes round up so a countdown never shows "<1m".
    static func compactDuration(_ seconds: TimeInterval) -> String {
        let safeSeconds = (seconds.isFinite && seconds > 0) ? min(seconds, Double(Int32.max - 1) * 60) : 0
        let totalMinutes = max(1, Int((safeSeconds / 60).rounded(.up)))
        let days = totalMinutes / 1_440
        let hours = (totalMinutes % 1_440) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            let dayText = L10n.f("%lldd", days)
            return hours > 0 ? L10n.f("%@ %@", dayText, L10n.f("%lldh", hours)) : dayText
        }
        if hours > 0 {
            let hourText = L10n.f("%lldh", hours)
            return mins > 0 ? L10n.f("%@ %@", hourText, L10n.f("%lldm", mins)) : hourText
        }
        return L10n.f("%lldm", mins)
    }

    static func quotaAccessibilityLabel(
        provider: String,
        account: String,
        window: String,
        percent: Int,
        level: QuotaLevel,
        reset: String?
    ) -> String {
        var parts = [provider, account, window, L10n.f("%lld%%", percent)]
        if level != .normal { parts.append(L10n.s("Low")) }
        if let reset { parts.append(reset) }
        return parts.joined(separator: " · ")
    }

    func shortWindowLabel(_ w: UsageWindow) -> String {
        switch w {
        case .today: L10n.s("1d")
        case .sevenDays: L10n.s("7d")
        case .thirtyDays: L10n.s("30d")
        case .all: L10n.s("All")
        }
    }

    // MARK: - Local report

    @MainActor
    func reloadReport(window target: UsageWindow, force: Bool) async {
        if !force, let fresh = IslandUsageReportCache.freshReport(for: target) {
            report = fresh
            return
        }
        if let cached = IslandUsageReportCache.entries[target]?.report {
            report = cached
        }
        let fresh = await UsageReader.shared.report(window: target)
        guard !Task.isCancelled, target == window else { return }
        IslandUsageReportCache.store(fresh, for: target)
        report = fresh
    }

}
