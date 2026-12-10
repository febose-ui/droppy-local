import SwiftUI
import UniformTypeIdentifiers

struct TagChip: View {
    static let tint = DroppyUI.Palette.tagLavender
    let tag: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("#" + tag)
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(Self.tint.opacity(active ? 1 : 0.85))
                .padding(.horizontal, 6)
                .frame(minHeight: 17 * DroppyUI.typeScale)
                .background(Self.tint.opacity(active ? 0.28 : 0.12), in: Capsule())
                .fixedSize()
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(active ? L10n.s("Show every note") : L10n.f("Only notes tagged #%@", tag))
    }
}
