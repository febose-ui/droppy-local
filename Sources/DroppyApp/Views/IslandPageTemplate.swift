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

    static var headerHeight: CGFloat { 30 }
    /// At the default type scale the subtitle tucks under the title inside the
    /// 30pt header. From the first larger Dynamic Type step on, the stacked
    /// pair is taller than that frame and the subtitle would be struck through
    /// by the header's hairline, so it moves beside the title instead.
    static func headerStacksSubtitle(scale: CGFloat = DroppyUI.typeScale) -> Bool {
        scale < 1.05
    }
    static var heroHeight: CGFloat { 136 }
    static var secondaryHeight: CGFloat { 180 }
    static var cardPadding: CGFloat { 0 }
    static var spacing: CGFloat { 12 }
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

    private var headerTitle: some View {
        Text(title)
            .font(DroppyUI.display(15.5, .semibold))
            .foregroundStyle(Color.primary)
            .tracking(-0.25)
            .lineLimit(1)
    }

    private var headerSubtitle: some View {
        CapsText(subtitle, tint: Color.secondary, size: 9.5)
    }

    /// Sits straight on the island's black shape, as the shelf's pages do:
    /// sections are set apart by space and a hairline, not by cards.
    var body: some View {        VStack(spacing: Self.spacing) {
            HStack(spacing: 8) {
                if let headerOrb {
                    MoodOrb(mood: headerOrb, size: 13).padding(.leading, -4)
                } else {
                    // A small colour signature, so each page has its own accent
                    // even where there is no live mood orb to show.
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(LinearGradient(colors: [iconTint, iconTint.opacity(0.35)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 4, height: 15)
                        .shadow(color: iconTint.opacity(0.45), radius: 4, y: 0)
                        .padding(.leading, 2)
                }
                // The stacked title and subtitle are taller than the fixed
                // header at accessibility sizes; by then the subtitle moves
                // beside the title (and, if even that is too wide, drops out
                // with the title alone) instead of being struck through by the
                // hairline at the header's bottom edge.
                if Self.headerStacksSubtitle() {
                    VStack(alignment: .leading, spacing: 1) {
                        headerTitle
                        if !subtitle.isEmpty { headerSubtitle }
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            headerTitle
                            if !subtitle.isEmpty { headerSubtitle }
                        }
                        headerTitle
                    }
                }

                Spacer(minLength: 0)

                // The status chips keep their width; the subtitle beside the
                // title is what gives way when the header is crowded.
                trailingHeader().layoutPriority(1)
                if let headerTag { CapsText(headerTag.text, tint: headerTag.tint, size: 10.5).fixedSize() }
            }
            .frame(height: Self.headerHeight)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, Color.primary.opacity(0.12), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 0.5)
                    .padding(.horizontal, 2)
            }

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
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5).offset(y: -Self.spacing / 2)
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
/// their padding and spacing. The island reserves exactly this much so the
/// secondary card never runs under the tab bar.
enum IslandPageMetrics {
    static let totalHeight: CGFloat = {
        typealias T = IslandPageTemplate<EmptyView, EmptyView, EmptyView>
        return T.headerHeight + T.spacing * 2
            + T.heroHeight + T.secondaryHeight + T.cardPadding * 4
    }()
}
