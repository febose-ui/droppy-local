import AppKit
import SwiftUI

struct EmptyState: View {
    let icon: String
    let title: String
    var subtitle: String?
    var actionTitle: String?
    var action: (() -> Void)?
    var secondaryActionTitle: String?
    var secondaryAction: (() -> Void)?
    var iconTint: Color?
    var accent: Color?
    var actionHint: String?
    var subtitleWidth: CGFloat = 260

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(DroppyUI.font(24, .light))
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
