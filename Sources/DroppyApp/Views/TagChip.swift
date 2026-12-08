import SwiftUI
import UniformTypeIdentifiers

struct TagChip: View {
    static let tint = Color(hex: "#C4A7FF")
    let tag: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("#" + tag)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Self.tint.opacity(active ? 1 : 0.85))
                .padding(.horizontal, 6)
                .frame(height: 17)
                .background(Self.tint.opacity(active ? 0.28 : 0.12), in: Capsule())
                .fixedSize()
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(active ? L10n.s("Show every note") : L10n.f("Only notes tagged #%@", tag))
    }
}
