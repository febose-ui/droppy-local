import SwiftUI

/// Live CLIProxyAPI account quota limits and compact local usage summary
/// styled cleanly for the dynamic notch panel.
struct IslandUsageView: View {
    @ObservedObject private var cliProxy: CLIProxyStore
    var island: IslandState?
    @State private var window: UsageWindow = .today
    @State private var report: UsageReport
    @State private var isLoadingReport: Bool
    private let previewMode: Bool

    @MainActor private static var warmReports: [UsageWindow: (at: Date, report: UsageReport)] = [:]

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
        if let previewReport {
            _report = State(initialValue: previewReport)
            _isLoadingReport = State(initialValue: false)
        } else if let warm = Self.warmReports[.today], Date().timeIntervalSince(warm.at) < 10 {
            _report = State(initialValue: warm.report)
            _isLoadingReport = State(initialValue: false)
        } else {
            _report = State(initialValue: .empty(window: .today))
            _isLoadingReport = State(initialValue: true)
        }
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
        .orb(overallMood)
        .tag(tag.text, tint: tag.tint)
        .environment(\.colorScheme, .dark)
        .task(id: window) {
            guard !previewMode else { return }
            async let refreshProxy: Void = cliProxy.refreshIfNeeded()
            async let refreshLocal: Void = reloadReport(window: window, force: false)
            _ = await (refreshProxy, refreshLocal)
        }
    }

    // MARK: - Header

    private var overallMood: OrbMood {
        if let snap = cliProxy.snapshot {
            let lowest = snap.accounts.flatMap(\.windows).map(\.remainingPercent).min()
            if let lowest, lowest <= 10 { return .error }
            if let lowest, lowest <= 25 { return .waiting }
            return .done
        }
        if cliProxy.errorMessage != nil { return .error }
        return cliProxy.hasKey && cliProxy.isLoading ? .working : .idle
    }

    private var headerTag: (text: String, tint: Color) {
        if let snap = cliProxy.snapshot {
            let lowest = snap.accounts.flatMap(\.windows).map(\.remainingPercent).min()
            if let lowest, lowest <= 20 {
                return (L10n.f("%lld%% low", lowest), DroppyUI.amber)
            }
            return (L10n.f("%lld accounts", snap.accounts.count), DroppyUI.textSecondary)
        }
        if cliProxy.hasKey && cliProxy.isLoading {
            return (L10n.s("Syncing"), DroppyUI.activity)
        }
        return (report.tokens.isEmpty ? L10n.s("Local") : report.presentation.compactTotalTokens, DroppyUI.textTertiary)
    }

    private var headerControls: some View {
        HStack(spacing: DroppyUI.Space.xs) {
            Button {
                island?.lastInteraction = Date()
                NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
            } label: {
                Image(systemName: "arrow.up.forward.app")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(DroppyUI.cardRaised, in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Open Usage in Settings"))
            .accessibilityLabel(L10n.s("Open Usage in Settings"))

            Button {
                guard !previewMode else { return }
                island?.lastInteraction = Date()
                Task {
                    async let refreshProxy: Void = cliProxy.refreshIfConfigured()
                    async let refreshLocal: Void = reloadReport(window: window, force: true)
                    _ = await (refreshProxy, refreshLocal)
                }
            } label: {
                Group {
                    if cliProxy.isLoading || isLoadingReport {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(DroppyUI.bodyFont(.semibold))
                    }
                }
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(width: 22, height: 22)
                .background(DroppyUI.cardRaised, in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .disabled(cliProxy.isLoading || isLoadingReport || previewMode)
            .help(L10n.s("Refresh usage"))
            .accessibilityLabel(L10n.s("Refresh usage"))
        }
    }

    // MARK: - Body

    private var contentScroll: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                limitsSection
                summaryBar
            }
            .padding(.bottom, DroppyUI.Space.s)
        }
        .bottomScrollFade()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var limitsSection: some View {
        if !cliProxy.hasKey {
            HStack(spacing: DroppyUI.Space.m) {
                AgentToolTile(tool: "claude", size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Connect CLIProxyAPI"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(L10n.s("See remaining quotas for all your accounts here."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                Spacer(minLength: DroppyUI.Space.s)
                Button(L10n.s("Connect…")) {
                    island?.lastInteraction = Date()
                    NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.usage)
                }
                .buttonStyle(.plain)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.Palette.usageInk)
                .padding(.horizontal, DroppyUI.Space.m)
                .frame(height: 24)
                .background(.white.opacity(0.92), in: Capsule())
            }
            .padding(DroppyUI.Space.m)
            .notchSurface(tint: DroppyUI.Palette.usageSky)
        } else {
            if let error = cliProxy.errorMessage {
                HStack(spacing: DroppyUI.Space.s) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.amber)
                    Text(error)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, DroppyUI.Space.m)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .notchSurface(tint: DroppyUI.amber, corner: DroppyUI.rSmall)
            }

            if let snap = cliProxy.snapshot {
                let ordered = Self.sortedAccounts(snap.accounts)
                if ordered.isEmpty {
                    Text(L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .padding(DroppyUI.Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .notchSurface()
                } else {
                    ForEach(ordered) { account in
                        accountRow(account, referenceDate: snap.fetchedAt)
                    }
                }
            } else if cliProxy.isLoading {
                HStack(spacing: DroppyUI.Space.s) {
                    ProgressView().controlSize(.small)
                    Text(L10n.s("Reading account limits from CLIProxyAPI…"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                .padding(DroppyUI.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .notchSurface()
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func accountRow(_ account: CLIProxyAccountLimit, referenceDate: Date) -> some View {
        let lowest = account.windows.map(\.remainingFraction).min()
        let tint = surfaceTint(for: account, lowestFraction: lowest)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: DroppyUI.Space.m) {
                AgentToolTile(tool: account.provider, size: 26)

                VStack(alignment: .leading, spacing: 1) {
                    Text(account.displayName)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(metaSubtitle(for: account))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(subtitleColor(for: account))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                statusView(for: account)
            }

            if account.windows.isEmpty {
                HStack(spacing: DroppyUI.Space.s) {
                    Text("—")
                        .font(DroppyUI.number(11, .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                    Text(account.quotaUnavailableMessage)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            } else {
                VStack(spacing: 5) {
                    ForEach(account.windows) { win in
                        gaugeRow(win, now: referenceDate)
                    }
                }
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchSurface(tint: tint, highlighted: (lowest ?? 1.0) <= 0.20, corner: DroppyUI.rTile)
    }

    private func gaugeRow(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let barColor = quotaBarColor(remainingFraction: win.remainingFraction)
        let countdown = win.resetCountdown(now: now)

        return HStack(spacing: 8) {
            Text(shortWindowTitle(win.label))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(width: 58 * DroppyUI.typeScale, alignment: .leading)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [barColor.opacity(0.85), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * win.remainingFraction))
                }
            }
            .frame(height: 5)

            Text("\(win.remainingPercent)%")
                .font(DroppyUI.number(11, .semibold))
                .monospacedDigit()
                .foregroundStyle(barColor)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 34 * DroppyUI.typeScale, alignment: .trailing)

            Text(countdown ?? "—")
                .font(DroppyUI.number(9.5))
                .monospacedDigit()
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 44 * DroppyUI.typeScale, alignment: .trailing)
        }
        .frame(minHeight: 15 * DroppyUI.typeScale)
    }

    /// Quiet, one-line summary footer with inline range switcher.
    private var summaryBar: some View {
        HStack(spacing: DroppyUI.Space.s) {
            HStack(spacing: 5) {
                Text(report.tokens.isEmpty ? "—" : L10n.f("%@ tok", report.presentation.compactTotalTokens))
                    .font(DroppyUI.number(11, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text("·")
                    .foregroundStyle(DroppyUI.textTertiary)
                Text(L10n.f("%lld sess", report.summary.sessions))
                    .font(DroppyUI.number(10.5))
                    .foregroundStyle(DroppyUI.textSecondary)
                Text("·")
                    .foregroundStyle(DroppyUI.textTertiary)
                Text(L10n.f("%lldm", Int(report.summary.agentMinutes.rounded())))
                    .font(DroppyUI.number(10.5))
                    .foregroundStyle(DroppyUI.textSecondary)
            }
            .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                ForEach(UsageWindow.allCases) { option in
                    Button {
                        island?.lastInteraction = Date()
                        window = option
                    } label: {
                        Text(shortWindowLabel(option))
                            .font(DroppyUI.captionFont(window == option ? .semibold : .regular))
                            .foregroundStyle(window == option ? DroppyUI.text : DroppyUI.textTertiary)
                            .padding(.horizontal, 6)
                            .frame(minHeight: 18 * DroppyUI.typeScale)
                            .background(
                                window == option ? Color.white.opacity(0.12) : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.localizedTitle)
                    .accessibilityAddTraits(window == option ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(minHeight: 28 * DroppyUI.typeScale)
        .notchSurface(corner: DroppyUI.rSmall)
    }

    @ViewBuilder
    private func statusView(for account: CLIProxyAccountLimit) -> some View {
        switch account.status {
        case .active:
            if account.windows.isEmpty {
                CapsText(L10n.s("Connected"), tint: DroppyUI.textTertiary, size: 9)
            }
        case .coolingDown:
            CapsText(L10n.s("Cooldown"), tint: DroppyUI.amber, size: 9)
        case .disabled:
            CapsText(L10n.s("Off"), tint: DroppyUI.textTertiary, size: 9)
        case .unavailable:
            CapsText(L10n.s("Error"), tint: DroppyUI.danger, size: 9)
        }
    }

    private func metaSubtitle(for account: CLIProxyAccountLimit) -> String {
        if case .unavailable(let message) = account.status {
            let err = account.quotaError ?? message ?? L10n.s("Quota unavailable")
            return "\(account.provider) · \(err)"
        }
        if let plan = account.plan, !plan.isEmpty {
            return "\(account.provider) · \(plan.capitalized)"
        }
        return account.provider
    }

    private func subtitleColor(for account: CLIProxyAccountLimit) -> Color {
        if case .unavailable = account.status { return DroppyUI.danger.opacity(0.9) }
        return DroppyUI.textSecondary
    }

    private func shortWindowTitle(_ raw: String) -> String {
        switch raw {
        case "5h session": return L10n.s("5h limit")
        case "7d weekly", "7d limit": return L10n.s("7d limit")
        case "Gemini Flash": return "Flash"
        default: return raw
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

    private func surfaceTint(for account: CLIProxyAccountLimit, lowestFraction: Double?) -> Color {
        if case .unavailable = account.status { return DroppyUI.danger }
        if case .coolingDown = account.status { return DroppyUI.amber }
        if let lowestFraction, lowestFraction <= 0.20 { return DroppyUI.amber }
        return Color.white
    }

    private func quotaBarColor(remainingFraction: Double) -> Color {
        switch CLIProxyQuotaTier.forFraction(remainingFraction) {
        case .healthy: DroppyUI.mint
        case .warning: DroppyUI.amber
        case .critical: DroppyUI.danger
        }
    }

    private func shortWindowLabel(_ w: UsageWindow) -> String {
        switch w {
        case .today: L10n.s("1d")
        case .sevenDays: L10n.s("7d")
        case .thirtyDays: L10n.s("30d")
        case .all: L10n.s("All")
        }
    }

    @MainActor
    private func reloadReport(window target: UsageWindow, force: Bool = false) async {
        if !force, let warm = Self.warmReports[target], Date().timeIntervalSince(warm.at) < 10 {
            report = warm.report
            isLoadingReport = false
            return
        }
        isLoadingReport = true
        let fresh = await UsageReader.shared.report(window: target, forceRefresh: force)
        guard !Task.isCancelled, target == window else { return }
        Self.warmReports[target] = (Date(), fresh)
        report = fresh
        isLoadingReport = false
    }
}
