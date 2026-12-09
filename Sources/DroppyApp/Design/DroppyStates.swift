import SwiftUI

// MARK: - Shared empty and loading states

struct EmptyState: View {
    let icon: String
    let title: String
    var subtitle: String?
    var actionTitle: String?
    var action: (() -> Void)?
    var secondaryActionTitle: String?
    var secondaryAction: (() -> Void)?
    /// Pages keep a tint of identity without re-rolling the layout: the icon
    /// wash, and an accent capsule for the primary action instead of the
    /// default white one.
    var iconTint: Color?
    var accent: Color?
    var actionHint: String?
    var subtitleWidth: CGFloat = 260

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(iconTint ?? DroppyUI.textTertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(DroppyUI.font(12.5, .semibold))
                .foregroundStyle(DroppyUI.text)
            if let subtitle {
                Text(subtitle)
                    .font(DroppyUI.font(11))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: subtitleWidth)
            }
            if let actionTitle, let action {
                HStack(spacing: DroppyUI.Space.sm) {
                    Button(actionTitle, action: action)
                        .buttonStyle(DroppyPressStyle())
                        .font(DroppyUI.font(11, .semibold))
                        .foregroundStyle(accent != nil ? .white : Color(hex: "#0D0D10"))
                        .padding(.horizontal, DroppyUI.Space.ml)
                        .frame(height: 28)
                        .background(accent ?? .white.opacity(0.92), in: Capsule())
                        .accessibilityHint(actionHint ?? "")
                    if let secondaryActionTitle, let secondaryAction {
                        Button(secondaryActionTitle, action: secondaryAction)
                            .buttonStyle(DroppyPressStyle())
                            .font(DroppyUI.font(11, .semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .padding(.horizontal, DroppyUI.Space.ml)
                            .frame(height: 28)
                            .background(DroppyUI.cardRaised, in: Capsule())
                    }
                }
                .padding(.top, DroppyUI.Space.xxs)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A restrained loading state for fixed-height island panels: visible enough
/// that the page is never blank, quiet enough not to compete with the content.
struct QuietLoadingState: View {
    let title: String

    var body: some View {
        HStack(spacing: DroppyUI.Space.sm) {
            ProgressView().controlSize(.small)
            Text(title)
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

