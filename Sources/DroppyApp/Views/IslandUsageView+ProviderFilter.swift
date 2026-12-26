import SwiftUI

extension IslandUsageView {
    // MARK: - Provider filter

    struct ProviderSummary: Identifiable {
        let name: String
        let count: Int
        let lowestFraction: Double?
        var id: String { name }
    }

    static func providerSummaries(_ accounts: [CLIProxyAccountLimit]) -> [ProviderSummary] {
        var grouped: [String: (count: Int, lowest: Double?)] = [:]
        for account in accounts {
            var entry = grouped[account.provider] ?? (0, nil)
            entry.count += 1
            for window in account.windows {
                if let current = entry.lowest {
                    if window.remainingFraction < current { entry.lowest = window.remainingFraction }
                } else {
                    entry.lowest = window.remainingFraction
                }
            }
            grouped[account.provider] = entry
        }
        return grouped.keys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { key in
                let entry = grouped[key]!
                return ProviderSummary(name: key, count: entry.count, lowestFraction: entry.lowest)
            }
    }

    func providerFilter(
        _ providers: [ProviderSummary],
        activeProvider: String?,
        totalCount: Int
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                filterTab(
                    title: L10n.s("All"),
                    count: totalCount,
                    alertColor: nil,
                    isSelected: activeProvider == nil,
                    accessibilityValue: "\(totalCount)"
                ) {
                    island?.lastInteraction = Date()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { selectedProvider = nil }
                }

                ForEach(providers) { provider in
                    // Only show a status dot when a provider actually needs attention.
                    let alertColor: Color? = {
                        guard let low = provider.lowestFraction, low <= Self.lowQuotaThreshold else { return nil }
                        return quotaBarColor(remainingFraction: low)
                    }()
                    filterTab(
                        title: provider.name,
                        count: provider.count > 1 ? provider.count : nil,
                        alertColor: alertColor,
                        isSelected: activeProvider == provider.name,
                        accessibilityValue: "\(provider.count)"
                    ) {
                        island?.lastInteraction = Date()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                            selectedProvider = activeProvider == provider.name ? nil : provider.name
                        }
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.vertical, 1)

            // Keep every provider reachable when scaled labels outgrow the row.
            Menu {
                Picker(L10n.s("Provider"), selection: Binding(
                    get: { activeProvider },
                    set: { value in
                        island?.lastInteraction = Date()
                        selectedProvider = value
                    }
                )) {
                    Text(L10n.f("%@ · %@", L10n.s("All"), "\(totalCount)")).tag(String?.none)
                    ForEach(providers) { provider in
                        Text(L10n.f("%@ · %@", provider.name, "\(provider.count)")).tag(Optional(provider.name))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Text(activeProvider ?? L10n.s("All")).lineLimit(1)
                    Image(systemName: "chevron.down")
                        .accessibilityHidden(true)
                }
                .font(DroppyUI.bodyFont(.medium))
                .padding(.horizontal, 9)
                .frame(minHeight: 18 * DroppyUI.typeScale)
                .background(Color.white.opacity(0.13), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(L10n.s("Provider"))
            .accessibilityValue(Text(activeProvider ?? L10n.s("All")))
        }
        .frame(height: 20 * DroppyUI.typeScale)
    }

    func filterTab(
        title: String,
        count: Int?,
        alertColor: Color?,
        isSelected: Bool,
        accessibilityValue: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let alertColor {
                    Circle().fill(alertColor).frame(width: 4.5, height: 4.5)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(DroppyUI.bodyFont(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : DroppyUI.textSecondary)
                    .lineLimit(1)
                if let count {
                    Text("\(count)")
                        .font(DroppyUI.number(9.5, .medium))
                        .foregroundStyle(isSelected ? .white.opacity(0.72) : DroppyUI.textTertiary)
                }
            }
            .padding(.horizontal, 7.5)
            .frame(height: 18 * DroppyUI.typeScale)
            .background(isSelected ? Color.white.opacity(0.13) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }


}
