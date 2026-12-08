import SwiftUI

/// Live CLIProxyAPI account quota limits and local token/lap usage right inside
/// the dynamic notch panel.
struct IslandUsageView: View {
    @ObservedObject private var cliProxy: CLIProxyStore
    var island: IslandState?
    @State private var window: UsageWindow = .today
    @State private var report: UsageReport
    @State private var isLoadingReport: Bool
    private let previewMode: Bool

    @MainActor
    init(
        island: IslandState? = nil,
        cliProxy: CLIProxyStore? = nil,
        previewReport: UsageReport? = nil
    ) {
        self.island = island
        self.cliProxy = cliProxy ?? .shared
        let hasPreview = previewReport != nil
        self.previewMode = hasPreview
        _report = State(initialValue: previewReport ?? .empty(window: .today))
        _isLoadingReport = State(initialValue: !hasPreview)
    }

    var body: some View {
        let tag = headerTag
        IslandPageTemplate(
            icon: NotchHUDView.Tab.usage.icon,
            iconTint: NotchHUDView.Tab.usage.tint,
            title: L10n.s("Usage"),
            subtitle: "",
            trailingHeader: { headerControls },
            card: { contentScroll }
        )
        .tag(tag.text, tint: tag.tint)
        .environment(\.colorScheme, .dark)
        .task(id: window) {
            guard !previewMode else { return }
            async let refreshProxy: Void = cliProxy.refreshIfConfigured()
            async let refreshLocal: Void = reloadReport(window: window)
            _ = await (refreshProxy, refreshLocal)
        }
    }

    // MARK: - Header

    private var headerTag: (text: String, tint: Color) {
        if let snap = cliProxy.snapshot {
            let lowest = snap.accounts.flatMap(\.windows).map(\.remainingPercent).min()
            if let lowest, lowest <= 15 {
                return (L10n.f("%lld%% low", lowest), DroppyUI.amber)
            }
            return (L10n.f("%lld accounts", snap.accounts.count), DroppyUI.mint)
        }
        if cliProxy.hasKey && cliProxy.isLoading {
            return (L10n.s("Syncing"), Color(hex: "#38BDF8"))
        }
        return (report.tokens.isEmpty ? L10n.s("Local") : UsageFormatting.compact(report.tokens.total), DroppyUI.textTertiary)
    }

    private var headerControls: some View {
        HStack(spacing: 6) {
            Button {
                island?.lastInteraction = Date()
                NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DroppyUI.text.opacity(0.82))
                    .frame(width: 24, height: 22)
                    .background(DroppyUI.cardRaised, in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Open Usage in Settings"))
            .accessibilityLabel(L10n.s("Open Usage in Settings"))

            Button {
                guard !previewMode else { return }
                island?.lastInteraction = Date()
                Task {
                    async let refreshProxy: Void = cliProxy.refreshIfConfigured()
                    async let refreshLocal: Void = reloadReport(window: window)
                    _ = await (refreshProxy, refreshLocal)
                }
            } label: {
                Group {
                    if cliProxy.isLoading || isLoadingReport {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(DroppyUI.text.opacity(0.88))
                .frame(width: 24, height: 22)
                .background(DroppyUI.cardRaised, in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .disabled(cliProxy.isLoading || isLoadingReport || previewMode)
            .help(L10n.s("Refresh usage"))
            .accessibilityLabel(L10n.s("Refresh usage"))
        }
    }

    // MARK: - Scroll Body

    private var contentScroll: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                limitsSection
                localUsageSection
            }
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var limitsSection: some View {
        if !cliProxy.hasKey {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Connect CLIProxyAPI"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(L10n.s("See remaining quotas for all your accounts here."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                Spacer(minLength: 6)
                Button(L10n.s("Connect…")) {
                    island?.lastInteraction = Date()
                    NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .notchCard()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if let error = cliProxy.errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(2)
                    }
                    .padding(10)
                    .notchCard()
                }

                if let snap = cliProxy.snapshot {
                    if snap.accounts.isEmpty {
                        Text(L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .notchCard()
                    } else {
                        ForEach(snap.accounts) { account in
                            accountCard(account, referenceDate: snap.fetchedAt)
                        }
                    }
                } else if cliProxy.isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.s("Reading account limits from CLIProxyAPI…"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(DroppyUI.textSecondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .notchCard()
                }
            }
        }
    }

    private func accountCard(_ account: CLIProxyAccountLimit, referenceDate: Date) -> some View {
        let lowPercent = account.windows.map(\.remainingPercent).min()
        let highlight: Color? = (lowPercent ?? 100) <= 15 ? DroppyUI.amber : nil

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor(for: account.status))
                    .frame(width: 6, height: 6)
                Text(account.provider)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.08), in: Capsule())
                Text(account.displayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                if let plan = account.plan {
                    Text(plan)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.06), in: Capsule())
                }
                Spacer(minLength: 4)
                if case .coolingDown = account.status {
                    CapsText(L10n.s("Cooling down"), tint: DroppyUI.amber, size: 9)
                } else if case .disabled = account.status {
                    CapsText(L10n.s("Disabled"), tint: DroppyUI.textTertiary, size: 9)
                } else if case .unavailable = account.status {
                    CapsText(L10n.s("Unavailable"), tint: Color(hex: "#FF6B6B"), size: 9)
                }
            }

            if account.windows.isEmpty {
                Text(account.quotaError ?? L10n.s("No quota windows reported for this account."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(DroppyUI.textTertiary)
            } else {
                ForEach(account.windows) { win in
                    let tint = quotaBarColor(remainingFraction: win.remainingFraction)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(win.label)
                                .font(.system(size: 10.5))
                                .foregroundStyle(DroppyUI.textSecondary)
                            Spacer()
                            if let reset = win.resetCountdown(now: referenceDate) {
                                Text(L10n.f("Resets in %@", reset))
                                    .font(.system(size: 9.5))
                                    .monospacedDigit()
                                    .foregroundStyle(DroppyUI.textTertiary)
                            }
                            Text(L10n.f("%lld%% left", win.remainingPercent))
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(tint)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule()
                                    .fill(tint)
                                    .frame(width: max(3, geo.size.width * win.remainingFraction))
                            }
                        }
                        .frame(height: 4.5)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .notchCard(highlight: highlight)
    }

    private var localUsageSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                CapsText(L10n.s("Local usage"), tint: DroppyUI.textTertiary, size: 9.5)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(UsageWindow.allCases) { option in
                        Button {
                            island?.lastInteraction = Date()
                            window = option
                        } label: {
                            Text(shortWindowLabel(option))
                                .font(.system(size: 9.5, weight: window == option ? .semibold : .regular))
                                .foregroundStyle(window == option ? Color.white : DroppyUI.textTertiary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    window == option ? Color.white.opacity(0.14) : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 2)

            HStack(spacing: 6) {
                miniMetric(L10n.s("Tokens"), report.tokens.isEmpty ? "0" : UsageFormatting.compact(report.tokens.total))
                miniMetric(L10n.s("Sessions"), "\(report.summary.sessions)")
                miniMetric(L10n.s("Agent"), L10n.f("%lldm", Int(report.summary.agentMinutes.rounded())))
                miniMetric(L10n.s("Commits"), "\(report.summary.commits)")
            }

            if !report.byAgent.isEmpty {
                VStack(spacing: 4) {
                    ForEach(report.byAgent.prefix(4)) { bucket in
                        HStack(spacing: 6) {
                            Text(bucket.name)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(DroppyUI.text)
                            Spacer()
                            if bucket.sessions > 0 {
                                Text(L10n.f("%lld sess", bucket.sessions))
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                    .foregroundStyle(DroppyUI.textTertiary)
                            }
                            Text(bucket.tokens.isEmpty ? "—" : UsageFormatting.compact(bucket.tokens.total))
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.white)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .notchCard()
            }
        }
    }

    private func miniMetric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .notchCard()
    }

    private func shortWindowLabel(_ w: UsageWindow) -> String {
        switch w {
        case .today: L10n.s("1d")
        case .sevenDays: L10n.s("7d")
        case .thirtyDays: L10n.s("30d")
        case .all: L10n.s("All")
        }
    }

    private func statusColor(for status: CLIProxyAccountStatus) -> Color {
        switch status {
        case .active: DroppyUI.mint
        case .coolingDown: DroppyUI.amber
        case .disabled: Color(hex: "#8E8E93")
        case .unavailable: Color(hex: "#FF6B6B")
        }
    }

    private func quotaBarColor(remainingFraction: Double) -> Color {
        if remainingFraction >= 0.50 { return DroppyUI.mint }
        if remainingFraction >= 0.20 { return DroppyUI.amber }
        return Color(hex: "#FF6B6B")
    }

    @MainActor
    private func reloadReport(window target: UsageWindow) async {
        isLoadingReport = true
        let fresh = await UsageReader.shared.report(window: target)
        guard !Task.isCancelled, target == window else { return }
        report = fresh
        isLoadingReport = false
    }
}
