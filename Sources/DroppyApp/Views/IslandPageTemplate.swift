import SwiftUI

/// Standardized layout container that ensures every single tab in the Dynamic Island
/// adheres to the exact same visual format, spacing, card proportions, and typography.
struct IslandPageTemplate<HeroContent: View, SecondaryContent: View, TrailingHeader: View>: View {
    let icon: String
    let iconTint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let trailingHeader: () -> TrailingHeader
    @ViewBuilder let hero: () -> HeroContent
    @ViewBuilder let secondary: () -> SecondaryContent
    /// False on a single-card page, where the hero card takes the secondary's space too.
    var showsSecondary = true
    /// The mood orb before the title (Agents, Ask, Laps).
    var headerOrb: OrbMood?
    /// "5 RUNNING", "NEEDS YOU": the status tag at the header's right.
    var headerTag: (text: String, tint: Color)?

    func orb(_ mood: OrbMood?) -> Self { var copy = self; copy.headerOrb = mood; return copy }
    func tag(_ text: String?, tint: Color = .white.opacity(0.5)) -> Self {
        var copy = self
        copy.headerTag = text.map { ($0, tint) }
        return copy
    }

    static var headerHeight: CGFloat { IslandPageMetrics.headerHeight }
    /// At the default type scale the subtitle fits under the title; larger
    /// type needs the header's horizontal space instead.
    static func headerStacksSubtitle(scale: CGFloat = DroppyUI.typeScale) -> Bool { scale < 1.05 }

    static var heroHeight: CGFloat { IslandPageMetrics.heroHeight }
    static var secondaryHeight: CGFloat { IslandPageMetrics.secondaryHeight }
    static var spacing: CGFloat { IslandPageMetrics.spacing }
    /// The body's height when it is the only section on the page.
    static var singleCardHeight: CGFloat { heroHeight + spacing + secondaryHeight }

    init(
        icon: String,
        iconTint: Color,
        title: String,
        subtitle: String,
        @ViewBuilder trailingHeader: @escaping () -> TrailingHeader = { EmptyView() },
        @ViewBuilder hero: @escaping () -> HeroContent,
        @ViewBuilder secondary: @escaping () -> SecondaryContent
    ) {
        self.icon = icon
        self.iconTint = iconTint
        self.title = title
        self.subtitle = subtitle
        self.trailingHeader = trailingHeader
        self.hero = hero
        self.secondary = secondary
    }

    /// The leading mark always occupies the same column, whether it is a live
    /// mood orb or a translucent Liquid Glass icon squircle, so titles never
    /// shift between tabs.
    @ViewBuilder
    private var headerMark: some View {
        if let headerOrb {
            MoodOrb(mood: headerOrb, size: 13)
        } else {
            let badgeShape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            ZStack {
                badgeShape
                    .fill(
                        LinearGradient(
                            colors: [iconTint.opacity(0.32), iconTint.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                badgeShape
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(0.24), location: 0),
                                .init(color: .clear, location: 0.45),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                badgeShape
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.42), iconTint.opacity(0.34), .white.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.6
                    )
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(iconTint)
            }
            .frame(width: 24, height: 24)
            .shadow(color: iconTint.opacity(0.30), radius: 6, y: 1)
            .accessibilityHidden(true)
        }
    }

    /// Title and subtitle are one predictable stacked block. It truncates
    /// before any control does, and is spoken as one header element.
    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(DroppyUI.display(NotchMetrics.headerTitleSize, .semibold))
                .foregroundStyle(Color.primary)
                .tracking(-0.25)
                .lineLimit(1)
                .truncationMode(.tail)
                .allowsTightening(true)
                .minimumScaleFactor(0.9)
            if !subtitle.isEmpty {
                CapsText(subtitle, tint: Color.secondary, size: NotchMetrics.headerSubtitleSize)
            } else {
                // Keep the two-line block's height identical on pages without
                // a subtitle, so the title does not move between tabs. Width 0
                // is essential: a flexible clear view would eat the header's
                // spare width and squeeze the status tag out of the row.
                Color.clear.frame(width: 0, height: NotchMetrics.headerSubtitleLineHeight)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Title block, then the status tag, then the page's controls. Only the
    /// title and tag give way when the header is crowded; controls keep their
    /// width, so a button never clips at the page's edge.
    private var header: some View {
        HStack(spacing: NotchMetrics.headerSpacing) {
            headerMark
                .frame(width: NotchMetrics.headerMarkSlot, height: Self.headerHeight)

            headerTitle
                .layoutPriority(2)

            Spacer(minLength: NotchMetrics.headerSpacing)

            if let headerTag {
                CapsText(headerTag.text, tint: headerTag.tint, size: NotchMetrics.headerTagSize)
                    .layoutPriority(1)
                    .help(headerTag.text)
            }

            trailingHeader()
                .layoutPriority(3)
        }
        .frame(height: Self.headerHeight)
        .overlay(alignment: .bottom) {
            NotchHairline(faded: true).padding(.horizontal, 2)
        }
    }

    /// Sits straight on the island's black shape, as the shelf's pages do:
    /// sections are set apart by space and a hairline, not by cards.
    var body: some View {
        VStack(spacing: Self.spacing) {
            header

            VStack(spacing: 0) {
                hero()
            }
            .frame(maxWidth: .infinity)
            .frame(height: showsSecondary ? Self.heroHeight : Self.singleCardHeight)

            if showsSecondary {
                VStack(spacing: 0) {
                    secondary()
                }
                .frame(maxWidth: .infinity)
                .frame(height: Self.secondaryHeight)
                .overlay(alignment: .top) {
                    NotchHairline().offset(y: -Self.spacing / 2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension IslandPageTemplate where SecondaryContent == EmptyView {
    /// A page whose body is one card: the card takes the hero and secondary space,
    /// and the page keeps the same total height.
    init(
        icon: String,
        iconTint: Color,
        title: String,
        subtitle: String,
        @ViewBuilder trailingHeader: @escaping () -> TrailingHeader = { EmptyView() },
        @ViewBuilder card: @escaping () -> HeroContent
    ) {
        self.init(
            icon: icon, iconTint: iconTint, title: title, subtitle: subtitle,
            trailingHeader: trailingHeader, hero: card, secondary: { EmptyView() }
        )
        showsSecondary = false
    }
}

/// Height of every templated page: header, hero card and secondary card with
/// their spacing. The island reserves exactly this much so the secondary card
/// never runs under the pager.
enum IslandPageMetrics {
    static var headerHeight: CGFloat { NotchMetrics.headerHeight }
    static var heroHeight: CGFloat { 136 }
    static var secondaryHeight: CGFloat { 180 }
    static var spacing: CGFloat { NotchMetrics.pageSpacing }

    static var totalHeight: CGFloat {
        headerHeight + spacing * 2 + heroHeight + secondaryHeight
    }
}
