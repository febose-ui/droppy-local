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
    static let separator = Color.white.opacity(DroppyUI.Opacity.a06)
    static let chip = DroppyUI.Palette.settingsChip
    static let chipRadius: CGFloat = 6
    static let controlRadius: CGFloat = 7
    static let iconTileRadius: CGFloat = 8
    static let cardRadius: CGFloat = 12
    static let secondaryOpacity: Double = 0.55
    static let tertiaryOpacity: Double = 0.5
    static var secondary: Color { DroppyUI.whiteForeground(secondaryOpacity) }
    static var tertiary: Color { DroppyUI.whiteForeground(tertiaryOpacity) }
}

// MARK: - Page shells

struct SPage<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { content() }
                // Cap at the 704pt column but let it shrink with the detail
                // column instead of clipping when the sidebar is wide.
                .frame(maxWidth: SettingsMetrics.contentWidth)
                .padding(.top, 20)
                .padding(.bottom, 24)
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
                    content()
                } header: {
                    VStack(spacing: 9) {
                        banner()
                        Text(caption)
                            .font(DroppyUI.emphasisFont(.medium))
                            .foregroundStyle(SettingsMetrics.secondary)
                    }
                    .padding(.bottom, 8)
                    .background(SettingsMetrics.background)
                }
            }
            .padding(.bottom, 24)
            .frame(maxWidth: SettingsMetrics.contentWidth)
            .padding(.top, 20)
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
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 13)
            HStack(spacing: 5) {
                Text(subtitle)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let help { SInfo(help: help) }
            }
            .font(DroppyUI.emphasisFont())
            .foregroundStyle(SettingsMetrics.secondary)
            .padding(.top, 5)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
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
                    Text(title)
                        .font(DroppyUI.emphasisFont(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .font(DroppyUI.emphasisFont())
                            .foregroundStyle(SettingsMetrics.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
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
        let shape = RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
        VStack(spacing: 0) { content() }
            .frame(maxWidth: .infinity)
            .padding(.top, -1)
            .background(SettingsMetrics.card)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            DroppyUI.whiteForeground(DroppyUI.Opacity.a10),
                            DroppyUI.whiteForeground(DroppyUI.Opacity.a04),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            }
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
                .font(DroppyUI.systemFont(.s15))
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
        .padding(12)
        .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@. %@", notice.title, notice.detail))
    }
}
