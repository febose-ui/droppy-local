import AppKit
import SwiftUI

extension SettingsUsagePane {
    @ViewBuilder
    func accountsContent(now: Date) -> some View {
        if let snap = cliProxy.snapshot {
            if snap.accounts.isEmpty {
                SCard {
                    VStack(alignment: .leading, spacing: 8) {
                        emptyRow(
                            L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."),
                            detail: L10n.s("Add an account in CLIProxyAPI, then refresh quotas.")
                        )
                        if canRefreshQuotas {
                            Button(L10n.s("Refresh quotas")) { refreshQuotas() }
                                .buttonStyle(.plain)
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(DroppyUI.info)
                                .padding(.horizontal, 14)
                                .padding(.bottom, 12)
                                .accessibilityHint(L10n.s("Fetches account quotas from CLIProxyAPI now."))
                        }
                    }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(providerGroups(snap.accounts)) { group in
                        providerGroupCard(group, now: now)
                    }
                }
            }
        }
    }

    func connectedFooter(_ snapshot: CLIProxySnapshot?) -> some View {
        let label: String
        if cliProxy.errorMessage != nil || snapshot == nil {
            label = L10n.s("Management key saved")
        } else if let snapshot, !snapshot.accounts.isEmpty {
            label = L10n.f("%@ · %@", L10n.s("Connected"), snapshot.accountCountLabel)
        } else {
            label = L10n.s("Connected")
        }
        return HStack(spacing: 10) {
            Text(label)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.tertiary)
                .lineLimit(1)
            Spacer()
            Button(L10n.s("Disconnect")) {
                managementKeyDraft = ""
                cliProxy.disconnect()
            }
            .buttonStyle(.plain)
            .font(DroppyUI.bodyFont(.medium))
            .foregroundStyle(SettingsMetrics.secondary)
            .fixedSize()
        }
        .padding(.horizontal, 10)
    }

    // MARK: - Account grouping

    /// One provider's accounts, ordered worst first so the most constrained
    /// provider reads at the top of the section.
    struct ProviderGroup: Identifiable {
        let id: String
        let provider: String
        let accounts: [CLIProxyAccountLimit]
        let worstFraction: Double?
    }

    func clampedRemaining(_ fraction: Double) -> Double {
        guard fraction.isFinite else { return 0 }
        return max(0, min(1, fraction))
    }

    func lowestWindowFraction(of account: CLIProxyAccountLimit) -> Double? {
        account.windows.map { clampedRemaining($0.remainingFraction) }.min()
    }

    /// Worst window first; ties keep the provider's own order.
    func orderedWindows(_ windows: [CLIProxyLimitWindow]) -> [CLIProxyLimitWindow] {
        windows.enumerated()
            .sorted { lhs, rhs in
                let left = clampedRemaining(lhs.element.remainingFraction)
                let right = clampedRemaining(rhs.element.remainingFraction)
                if left != right { return left < right }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    func accountOrder(_ lhs: CLIProxyAccountLimit, _ rhs: CLIProxyAccountLimit) -> Bool {
        let left = lowestWindowFraction(of: lhs)
        let right = lowestWindowFraction(of: rhs)
        switch (left, right) {
        case let (l?, r?):
            if l != r { return l < r }
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        default:
            break
        }
        return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
    }

    func groupOrder(_ lhs: ProviderGroup, _ rhs: ProviderGroup) -> Bool {
        switch (lhs.worstFraction, rhs.worstFraction) {
        case let (l?, r?):
            if l != r { return l < r }
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        default:
            break
        }
        return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
    }

    func providerGroups(_ accounts: [CLIProxyAccountLimit]) -> [ProviderGroup] {
        Dictionary(grouping: accounts) { $0.provider }
            .map { provider, list in
                let ordered = list.sorted(by: accountOrder)
                return ProviderGroup(
                    id: provider,
                    provider: provider,
                    accounts: ordered,
                    worstFraction: ordered.compactMap { lowestWindowFraction(of: $0) }.min()
                )
            }
            .sorted(by: groupOrder)
    }

    func providerAccent(_ provider: String) -> Color {
        switch provider.lowercased() {
        case let p where p.contains("claude"): DroppyUI.Palette.providerClaude
        case let p where p.contains("codex") || p.contains("openai"): DroppyUI.Palette.providerCodex
        case let p where p.contains("antigravity"): DroppyUI.Palette.usageSky
        case let p where p.contains("gemini"): DroppyUI.Palette.screenshotBlue
        case let p where p.contains("devin"): DroppyUI.Palette.providerDevin
        default: DroppyUI.Palette.integrationLavender
        }
    }

    func providerGroupCard(_ group: ProviderGroup, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            providerGroupHeader(group)
            SCard {
                LazyVStack(spacing: 0) {
                    ForEach(group.accounts) { account in
                        accountCard(
                            account,
                            now: now,
                            isUpdating: cliProxy.loadingAccountIDs.contains(account.id)
                        )
                    }
                }
            }
        }
    }

    func providerGroupHeader(_ group: ProviderGroup) -> some View {
        HStack(spacing: 8) {
            AgentToolTile(tool: group.provider, size: 18)
            Text(group.provider)
                .font(DroppyUI.emphasisFont(.semibold))
                .lineLimit(1)
            if group.accounts.count > 1 {
                Text(L10n.f("%lld accounts", group.accounts.count))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            if let worst = group.worstFraction {
                percentPill(worst)
            }
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    func percentPill(_ fraction: Double) -> some View {
        let clamped = clampedRemaining(fraction)
        let pct = Int((clamped * 100).rounded())
        let tint = quotaBarColor(remainingFraction: clamped)
        return Text(L10n.f("%lld%% left", pct))
            .font(DroppyUI.bodyFont(.bold))
            .monospacedDigit()
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(DroppyUI.Opacity.a14), in: Capsule())
            .fixedSize()
    }

    // MARK: - One account

    func accountCard(_ account: CLIProxyAccountLimit, now: Date, isUpdating: Bool) -> some View {
        let detail = accountStatusDetail(account)
        return VStack(alignment: .leading, spacing: 10) {
            accountHeader(account, isUpdating: isUpdating)

            if let detail {
                accountStatusLine(text: detail.text, symbol: detail.symbol, tint: detail.tint)
            }

            if account.windows.isEmpty {
                emptyWindowsBlock(account, isUpdating: isUpdating, hasStatusDetail: detail != nil)
            } else {
                let ordered = orderedWindows(account.windows)
                if let hero = ordered.first {
                    quotaHero(hero, now: now)
                }
                if ordered.count > 1 {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(ordered.dropFirst()) { win in
                            compactQuotaRow(win, now: now)
                        }
                    }
                }
                if let error = account.quotaError {
                    accountStatusLine(text: error, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.caution)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .overlay(alignment: .top) { SRowSeparator() }
    }

    func accountHeader(_ account: CLIProxyAccountLimit, isUpdating: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                AgentToolTile(tool: account.provider, size: 26)
                Circle()
                    .fill(statusColor(for: account.status))
                    .frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(SettingsMetrics.card, lineWidth: 1.5))
                    .offset(x: 2, y: 2)
                    .accessibilityHidden(true)
            }

            HStack(spacing: 6) {
                Text(account.displayNameForDisplay)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(account.displayNameForDisplay)
                if let plan = account.plan, !plan.isEmpty {
                    Text(plan.uppercased())
                        .font(DroppyUI.captionFont(.bold))
                        .tracking(0.4)
                        .foregroundStyle(providerAccent(account.provider))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 150, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(plan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(providerAccent(account.provider).opacity(DroppyUI.Opacity.a16), in: Capsule())
                }
            }

            Spacer(minLength: 8)

            if isUpdating {
                syncingBadge
            } else if let badge = statusLabel(for: account.status) {
                statusBadge(badge, tint: statusColor(for: account.status))
            }
        }
        .accessibilityElement(children: .combine)
    }

    var syncingBadge: some View {
        HStack(spacing: 5) {
            ProgressView().controlSize(.mini)
            Text(L10n.s("Syncing"))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.activity)
        }
        .fixedSize()
    }

    func statusBadge(_ label: String, tint: Color) -> some View {
        Text(label)
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(DroppyUI.Opacity.a14), in: Capsule())
            .fixedSize()
    }

    @ViewBuilder
    func emptyWindowsBlock(_ account: CLIProxyAccountLimit, isUpdating: Bool, hasStatusDetail: Bool) -> some View {
        if isUpdating {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(L10n.s("Loading quota…"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
            }
        } else if let error = account.quotaError {
            accountStatusLine(text: error, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.caution)
        } else if !hasStatusDetail {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("No quota windows reported for this account."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary)
                Text(L10n.s("CLIProxyAPI may not expose limits for this provider."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.tertiary.opacity(DroppyUI.Opacity.a80))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    func accountStatusDetail(_ account: CLIProxyAccountLimit) -> (text: String, symbol: String, tint: Color)? {
        switch account.status {
        case .active:
            return nil
        case .coolingDown(let message):
            return (
                trimmed(message) ?? L10n.s("This account is cooling down before its quota resets."),
                "clock.fill",
                DroppyUI.caution
            )
        case .disabled:
            return (
                L10n.s("This account is disabled in CLIProxyAPI."),
                "pause.circle.fill",
                DroppyUI.Palette.disabledGray
            )
        case .unavailable(let message):
            return (
                trimmed(message) ?? L10n.s("CLIProxyAPI can’t use this account right now."),
                "exclamationmark.triangle.fill",
                DroppyUI.danger
            )
        }
    }

    func trimmed(_ message: String?) -> String? {
        guard let value = message?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    func accountStatusLine(text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(DroppyUI.systemFont(.s10, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(tint.opacity(DroppyUI.Opacity.a92))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    /// The worst window, given the space it deserves: a large remaining
    /// percentage, a full-width bar and the reset countdown.

}
