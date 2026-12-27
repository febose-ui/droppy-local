import SwiftUI

extension IslandUsageView {
    // MARK: - Grouped accounts

    struct QuotaGroup: Identifiable {
        let provider: String
        let accounts: [CLIProxyAccountLimit]
        let worstFraction: Double?
        var id: String { provider }
    }

    static func worstFraction(in account: CLIProxyAccountLimit) -> Double? {
        account.windows.map(\.remainingFraction).min()
    }

    /// Provider groups, the neediest first. Disabled accounts don't drag a
    /// group's headline down while a live account still has something to say.
    static func groupWorst(_ accounts: [CLIProxyAccountLimit]) -> Double? {
        let live = accounts.filter { $0.status != .disabled }
        let pool = live.isEmpty ? accounts : live
        return pool.compactMap { worstFraction(in: $0) }.min()
    }

    static func groupedAccounts(
        _ accounts: [CLIProxyAccountLimit],
        filter: String?
    ) -> [QuotaGroup] {
        let filtered = filter.map { name in accounts.filter { $0.provider == name } } ?? accounts
        let grouped = Dictionary(grouping: filtered, by: \.provider)
        return grouped.map { provider, list in
            QuotaGroup(
                provider: provider,
                accounts: list.sorted(by: accountOrder),
                worstFraction: groupWorst(list)
            )
        }
        .sorted { lhs, rhs in
            let left = lhs.worstFraction ?? .infinity
            let right = rhs.worstFraction ?? .infinity
            if left != right { return left < right }
            return lhs.provider.localizedCaseInsensitiveCompare(rhs.provider) == .orderedAscending
        }
    }

    /// Lowest remaining first, disabled accounts last, then by name.
    static func accountOrder(_ lhs: CLIProxyAccountLimit, _ rhs: CLIProxyAccountLimit) -> Bool {
        let leftDisabled = lhs.status == .disabled
        let rightDisabled = rhs.status == .disabled
        if leftDisabled != rightDisabled { return !leftDisabled }
        let left = worstFraction(in: lhs) ?? .infinity
        let right = worstFraction(in: rhs) ?? .infinity
        if left != right { return left < right }
        return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
    }

    func quotaGroup(
        _ group: QuotaGroup,
        referenceDate: Date,
        cooling: Bool,
        now: Date,
        labelNow: Date
    ) -> some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            groupHeader(group)
            ForEach(group.accounts) { account in
                accountCard(
                    account,
                    referenceDate: referenceDate,
                    isUpdating: cliProxy.loadingAccountIDs.contains(account.id),
                    cooling: cooling,
                    now: now,
                    labelNow: labelNow
                )
            }
        }
    }

    func groupHeader(_ group: QuotaGroup) -> some View {
        let worst = group.worstFraction.map { Int((max(0, min(1, $0)) * 100).rounded()) }
        return HStack(spacing: 6) {
            Circle()
                .fill(Self.providerAccent(group.provider))
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)
            Text(group.provider)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
            Text("\(group.accounts.count)")
                .font(DroppyUI.number(9.5, .medium))
                .foregroundStyle(DroppyUI.textTertiary)
                .padding(.horizontal, 4.5)
                .frame(minHeight: 14 * DroppyUI.typeScale)
                .background(Color.white.opacity(0.06), in: Capsule())
            Spacer(minLength: 4)
            if let worst {
                Text(L10n.f("%lld%%", worst))
                    .font(DroppyUI.number(9.5, .semibold))
                    .foregroundStyle(quotaBarColor(remainingFraction: group.worstFraction ?? 0))
            }
        }
        .frame(minHeight: 16 * DroppyUI.typeScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(group.provider))
        .accessibilityValue(Text(worst.map { "\(group.accounts.count) · \($0)%" } ?? "\(group.accounts.count)"))
    }

    // MARK: - Account card

    func accountCard(
        _ account: CLIProxyAccountLimit,
        referenceDate: Date,
        isUpdating: Bool,
        cooling: Bool,
        now: Date,
        labelNow: Date
    ) -> some View {
        let handle = Self.splitHandle(account.displayNameForDisplay)
        // Low quota is encoded on the percentage and the bar; only a status
        // problem tints the whole card.
        let cardTint = cardTint(for: account)

        return VStack(alignment: .leading, spacing: 7) {
            identityRow(account, handle: handle, isUpdating: isUpdating)

            if !account.windows.isEmpty {
                windowsBlock(account, referenceDate: referenceDate, now: now, labelNow: labelNow)
                let note = statusNote(for: account)
                if let note {
                    statusNoteRow(note.text, tint: note.tint)
                }
                if let error = trimmed(account.quotaError), error != note?.text {
                    quotaErrorRow(error, cooling: cooling)
                }
            } else if isUpdating {
                loadingQuotaRow
            } else if let error = trimmed(account.quotaError) {
                quotaErrorRow(error, cooling: cooling)
            } else if account.status == .active || isCoolingDown(account.status) {
                emptyWindowsRow(for: account, cooling: cooling)
            } else if let note = statusNote(for: account) {
                statusNoteRow(note.text, tint: note.tint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: cardTint, highlighted: cardTint != nil, corner: 12)
    }

    func identityRow(
        _ account: CLIProxyAccountLimit,
        handle: (primary: String, domain: String?),
        isUpdating: Bool
    ) -> some View {
        HStack(spacing: 8) {
            AgentToolTile(tool: account.provider, size: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(handle.primary)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                    if let domain = handle.domain {
                        Text(domain)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)

                if let plan = account.plan, !plan.isEmpty {
                    planChip(plan, accent: Self.providerAccent(account.provider))
                }
            }

            Spacer(minLength: 5)

            trailingAccountStatus(account: account, isUpdating: isUpdating)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.identityAccessibilityLabel(account, isUpdating: isUpdating)))
        .help(account.displayNameForDisplay)
    }

    /// One spoken identity per card: the tile is decorative, so the provider
    /// is named here, followed by the handle, plan and state.
    static func identityAccessibilityLabel(
        _ account: CLIProxyAccountLimit,
        isUpdating: Bool
    ) -> String {
        var parts = [account.provider, account.displayNameForDisplay]
        if let plan = account.plan, !plan.isEmpty {
            parts.append(planLabel(plan))
        }
        if isUpdating {
            parts.append(L10n.s("Syncing"))
        } else {
            switch account.status {
            case .active:
                if account.windows.isEmpty { parts.append(L10n.s("Connected")) }
            case .coolingDown:
                parts.append(L10n.s("Cooling down"))
            case .disabled:
                parts.append(L10n.s("Disabled"))
            case .unavailable:
                parts.append(L10n.s("Unavailable"))
            }
        }
        return parts.joined(separator: " · ")
    }

    func planChip(_ plan: String, accent: Color) -> some View {
        Text(Self.planLabel(plan).uppercased())
            .font(NotchType.caps(9.5))
            .tracking(0.5)
            .foregroundStyle(accent)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(accent.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(accent.opacity(0.2), lineWidth: 0.5))
    }

    @ViewBuilder
    func trailingAccountStatus(account: CLIProxyAccountLimit, isUpdating: Bool) -> some View {
        if isUpdating {
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel(Text(L10n.s("Syncing")))
        } else {
            switch account.status {
            case .active:
                if account.windows.isEmpty {
                    Text(L10n.s("Connected"))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            case .coolingDown:
                statusBadge(L10n.s("Cooling down"), tint: DroppyUI.amber)
            case .disabled:
                statusBadge(L10n.s("Disabled"), tint: DroppyUI.textSecondary)
            case .unavailable:
                statusBadge(L10n.s("Unavailable"), tint: DroppyUI.test)
            }
        }
    }

    func statusBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
    }


}
