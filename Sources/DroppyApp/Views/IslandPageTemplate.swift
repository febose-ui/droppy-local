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

    var body: some View {
        VStack(spacing: 9) {
            // 1. UNIFORM HEADER ROW (Height 28pt)
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(iconTint.opacity(0.18))
                        .frame(width: 24, height: 24)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(iconTint)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(DroppyUI.font(12.5, .bold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(DroppyUI.font(8.5, .medium))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                trailingHeader()
            }
            .frame(height: 28)
            .padding(.horizontal, 2)

            // 2. UNIFORM HERO CARD (Height 136pt)
            VStack(spacing: 0) {
                hero()
            }
            .frame(maxWidth: .infinity)
            .frame(height: 136)
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.10), location: 0),
                                .init(color: Color.white.opacity(0.04), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.16), location: 0),
                                        .init(color: Color.white.opacity(0.05), location: 1)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
            )

            // 3. UNIFORM SECONDARY CARD (Height 180pt)
            VStack(spacing: 0) {
                secondary()
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    )
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
