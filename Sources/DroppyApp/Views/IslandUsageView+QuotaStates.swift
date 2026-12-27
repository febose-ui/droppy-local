import SwiftUI

extension IslandUsageView {
    // MARK: - Quota content

    @ViewBuilder
    func quotaContent(
        snapshot: CLIProxySnapshot?,
        activeProvider: String?,
        cooling: Bool
    ) -> some View {
        if !cliProxy.hasKey {
            connectCard
        } else {
            if cooling {
                cooldownBanner
            } else if let error = cliProxy.errorMessage {
                errorBanner(error)
            }

            if let snap = snapshot {
                let groups = Self.groupedAccounts(snap.accounts, filter: activeProvider)
                if groups.isEmpty {
                    if snap.accounts.isEmpty {
                        emptyAccountsCard
                    } else {
                        emptyFilterCard(activeProvider: activeProvider)
                    }
                } else {
                    let needsClock = groups.contains { group in
                        group.accounts.contains { account in
                            account.windows.contains { $0.resetAt != nil || $0.remainingSeconds != nil }
                        }
                    }
                    let labelNow = snapshotNow ?? Date()
                    if needsClock {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            let tickNow = snapshotNow ?? context.date
                            ForEach(groups) { group in
                                quotaGroup(group, referenceDate: snap.fetchedAt, cooling: cooling, now: tickNow, labelNow: labelNow)
                            }
                        }
                    } else {
                        ForEach(groups) { group in
                            quotaGroup(group, referenceDate: snap.fetchedAt, cooling: cooling, now: labelNow, labelNow: labelNow)
                        }
                    }
                }
            } else if cliProxy.isLoading {
                loadingPlaceholders
            } else if cliProxy.errorMessage == nil && !cooling {
                readyToRefreshCard
            }
        }
    }

    // MARK: - Connect / ready / cooldown / error

    var providerTiles: some View {
        HStack(spacing: -6) {
            AgentToolTile(tool: "claude", size: 22)
            AgentToolTile(tool: "codex", size: 22)
            AgentToolTile(tool: "antigravity", size: 22)
        }
    }

    var connectCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                providerTiles
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Connect CLIProxyAPI"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(L10n.s("Connect CLIProxyAPI to see remaining quotas for all your accounts."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Text(cliProxy.baseURL)
                    .font(NotchType.mono(10, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button {
                    openUsageSettings()
                } label: {
                    capsuleLabel(L10n.s("Connect…"), icon: "link")
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Open Usage in Settings"))
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    var readyToRefreshCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                providerTiles
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Quotas haven’t been fetched yet. Use Refresh quotas when you want them."))
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Live quotas from your local CLIProxyAPI accounts."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Text(cliProxy.baseURL)
                    .font(NotchType.mono(10, .regular))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                CooldownClock(retryAfter: cliProxy.retryAfter) { cooling, _ in
                    Button {
                        triggerManualRefresh()
                    } label: {
                        capsuleLabel(L10n.s("Refresh quotas"), icon: "arrow.clockwise")
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(previewMode || cooling)
                    .opacity(cooling ? 0.5 : 1)
                    .accessibilityHint(Text(L10n.s("Fetches account quotas from CLIProxyAPI now.")))
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    var cooldownBanner: some View {
        let retryAfter = cliProxy.retryAfter
        let staticLabel: String = {
            guard let retryAfter else { return L10n.s("Cooling down") }
            return L10n.f(
                "%@ · %@",
                L10n.s("Cooling down"),
                CLIProxyError.retryAfterLabel(max(0, retryAfter.timeIntervalSinceNow))
            )
        }()

        return CooldownClock(retryAfter: retryAfter) { cooling, remaining in
            HStack(spacing: 8) {
                Image(systemName: "clock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.amber)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(cooling ? L10n.s("Cooling down") : L10n.s("Ready to refresh"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(cooling ? DroppyUI.amber : DroppyUI.textSecondary)
                    if cooling {
                        Text(L10n.f(
                            "%@ · %@",
                            L10n.s("Retry"),
                            CLIProxyError.retryAfterLabel(remaining)
                        ))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                    } else if let error = cliProxy.errorMessage {
                        Text(error)
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                            .lineLimit(2)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(cooling ? staticLabel : L10n.s("Ready to refresh")))

                Spacer(minLength: 4)

                if !cooling {
                    Button(L10n.s("Retry")) {
                        triggerManualRefresh()
                    }
                    .buttonStyle(DroppyPressStyle())
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.amber)
                    .disabled(previewMode)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .notchSurface(tint: DroppyUI.amber, highlighted: true, corner: DroppyUI.rSmall)
        }
    }

    func errorBanner(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(DroppyUI.amber)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(error)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if cliProxy.snapshot != nil {
                    Text(L10n.s("Refresh to update"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.amber.opacity(0.78))
                }
            }
            Spacer(minLength: 4)
            Button(L10n.s("Retry")) {
                triggerManualRefresh()
            }
            .buttonStyle(DroppyPressStyle())
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(DroppyUI.amber)
            .disabled(previewMode)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: DroppyUI.amber, highlighted: true, corner: DroppyUI.rSmall)
        .help(error)
    }

    var emptyAccountsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.s("Add an account in CLIProxyAPI, then refresh quotas."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 4)
                CooldownClock(retryAfter: cliProxy.retryAfter) { cooling, _ in
                    Button {
                        triggerManualRefresh()
                    } label: {
                        capsuleLabel(L10n.s("Refresh quotas"), icon: "arrow.clockwise")
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(previewMode || cooling)
                    .opacity(cooling ? 0.5 : 1)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    func emptyFilterCard(activeProvider: String?) -> some View {
        HStack(spacing: 8) {
            Text(activeProvider ?? "")
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
            Text(L10n.s("Empty"))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
            Spacer(minLength: 4)
            Button(L10n.s("Show all")) {
                island?.lastInteraction = Date()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { selectedProvider = nil }
            }
            .buttonStyle(DroppyPressStyle())
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(DroppyUI.accent)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(corner: 12)
    }

    func capsuleLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
        }
        .font(DroppyUI.bodyFont(.semibold))
        .foregroundStyle(.white.opacity(0.95))
        .padding(.horizontal, 11)
        .frame(height: 24)
        .background(Color.white.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
    }

    var loadingPlaceholders: some View {
        VStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { index in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.white.opacity(0.10))
                                .frame(width: index == 0 ? 120 : 96, height: 9)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.white.opacity(0.05))
                                .frame(width: 68, height: 7)
                        }
                        Spacer()
                    }
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.04))
                            .frame(height: 30)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.04))
                            .frame(height: 30)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .notchSurface(corner: 12)
            }
        }
    }


}
