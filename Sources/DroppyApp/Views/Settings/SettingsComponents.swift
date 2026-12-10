import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsMetrics {
    static let contentWidth: CGFloat = 704
    static let innerWidth: CGFloat = 684
    // Sampled from the recording.
    static let backgroundRGB: UInt32 = 0x181818
    static let background = Color(hex: backgroundRGB)
    static let card = DroppyUI.Palette.settingsCard
    static let separator = Color.white.opacity(0.06)
    static let chip = DroppyUI.Palette.settingsChip
    static let secondaryOpacity: Double = 0.55
    static let tertiaryOpacity: Double = 0.5
    static let secondary = Color.white.opacity(secondaryOpacity)
    static let tertiary = Color.white.opacity(tertiaryOpacity)
    static let cardRadius: CGFloat = 12
    static let chipRadius: CGFloat = 7
}

// MARK: - Page shells

struct SPage<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(width: SettingsMetrics.contentWidth)
                .padding(.top, DroppyUI.Space.xl)
                .padding(.bottom, DroppyUI.Space.xxl)
                .frame(maxWidth: .infinity)
        }
    }
}

/// A page whose preview banner stays put while the rows scroll under it.
struct SPinnedPage<Banner: View, Content: View>: View {
    let caption: String
    @ViewBuilder var banner: () -> Banner
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    VStack(alignment: .leading, spacing: 0) { content() }
                        .padding(.bottom, DroppyUI.Space.xxl)
                } header: {
                    VStack(spacing: 9) {
                        banner()
                        Text(caption)
                            .font(DroppyUI.emphasisFont(.medium))
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                    .padding(.bottom, DroppyUI.Space.sm)
                    .background(SettingsMetrics.background)
                }
            }
            .frame(width: SettingsMetrics.contentWidth)
            .padding(.top, DroppyUI.Space.xl)
            .frame(maxWidth: .infinity)
        }
    }
}

struct SHero: View {
    let route: SettingsRoute
    let subtitle: String
    var help: String?

    var body: some View {
        VStack(spacing: 0) {
            SettingsTile(route: route, size: 64)
            Text(route.localizedTitle)
                .font(DroppyUI.font(24, .bold))
                .padding(.top, 13)
            HStack(spacing: 5) {
                Text(subtitle)
                if let help { SInfo(help: help) }
            }
            .font(DroppyUI.emphasisFont())
            .foregroundStyle(SettingsMetrics.secondary)
            .padding(.top, 5)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 60)
    }
}

// MARK: - Sections and cards

struct SSection<Content: View>: View {
    var title: String?
    var subtitle: String?
    var trailingSpace: CGFloat = 29
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(DroppyUI.emphasisFont(.bold))
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.emphasisFont())
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                }
                .padding(.leading, DroppyUI.Space.m)
            }
            content()
        }
        .padding(.bottom, trailingSpace)
    }
}

/// Rows draw a hairline along their top edge; the card clips the first one.
struct SCard<Content: View>: View {
    var bottomGap: CGFloat = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .padding(.top, -1)
            .background(SettingsMetrics.card)
            .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
            .padding(.bottom, bottomGap)
    }
}

/// A plain, honest note for a page whose controls are kept but not wired to a
/// reader yet (see `ComingLater`). Deliberately not a control: it says clearly
/// that the feature isn't available in this build.
struct SComingLaterNotice: View {
    let notice: ComingLater.Notice

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(DroppyUI.titleFont())
                .foregroundStyle(DroppyUI.caution)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.s(notice.title))
                    .font(DroppyUI.emphasisFont(.semibold))
                Text(L10n.s(notice.detail))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(DroppyUI.Space.ml)
        .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@. %@", notice.title, notice.detail))
    }
}

/// A compact empty-results card for searchable Settings pages. Static
/// preference panes do not need artificial load/error machinery, but a search
/// that filters everything away still explains itself and offers the way back.
struct SettingsEmptyResults: View {
    let title: String
    let subtitle: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.font(18, .medium))
                .foregroundStyle(SettingsMetrics.tertiary)
            Text(title)
                .font(DroppyUI.emphasisFont(.semibold))
            Text(subtitle)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .multilineTextAlignment(.center)
            Button(actionTitle, action: action)
                .buttonStyle(.plain)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.info)
                .padding(.horizontal, DroppyUI.Space.ml)
                .frame(height: 24)
                .background(DroppyUI.info.opacity(0.14), in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, DroppyUI.Space.xl)
        .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Rows

struct SInfo: View {
    let help: String

    var body: some View {
        Image(systemName: "info.circle.fill")
            .font(DroppyUI.bodyFont())
            .foregroundStyle(SettingsMetrics.tertiary)
            .help(help)
            .accessibilityLabel(L10n.s("More information"))
            .accessibilityHint(help)
    }
}

struct SRowSeparator: View {
    var body: some View {
        Rectangle().fill(SettingsMetrics.separator).frame(height: 1).padding(.horizontal, DroppyUI.Space.m)
    }
}

/// Shared title/subtitle text column used by the standard settings row and
/// the denser shortcut rows, so the two layouts can't drift apart.
struct SRowText: View {
    let title: String
    var subtitle: String?
    var secondary: Color = SettingsMetrics.secondary
    var help: String?
    var symbol: String?
    var tile: AnyView?
    var symbolInsideTitle = true
    var titleLineLimit: Int?
    var subtitleLineLimit: Int?
    var wrapsSubtitle = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                if symbolInsideTitle, let symbol {
                    Image(systemName: symbol)
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(secondary)
                        .frame(width: 15)
                }
                if let tile { tile }
                Text(title)
                    .font(DroppyUI.emphasisFont())
                    .lineLimit(titleLineLimit)
                    .truncationMode(.tail)
                if let help { SInfo(help: help) }
            }
            if let subtitle {
                Text(subtitle)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(secondary)
                    .lineLimit(subtitleLineLimit)
                    .fixedSize(horizontal: false, vertical: wrapsSubtitle)
            }
        }
    }
}

struct SRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var help: String?
    var symbol: String?
    var tile: AnyView?
    var height: CGFloat?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            SRowSeparator()
            HStack(spacing: 0) {
                SRowText(title: title, subtitle: subtitle, help: help, symbol: symbol, tile: tile, wrapsSubtitle: true)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, DroppyUI.Space.m)
            .padding(.vertical, DroppyUI.typeScale > 1 && subtitle != nil ? 6 : 0)
            .frame(minHeight: (height ?? (subtitle == nil ? 36 : 52)) * DroppyUI.typeScale)
        }
    }
}

/// System switch, at the size the recording shows.
