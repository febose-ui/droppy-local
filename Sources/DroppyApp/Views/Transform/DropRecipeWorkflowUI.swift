import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared presentation components (reused by Settings and everyday runner)

enum DropRecipeWorkflowUI {
    static let accent = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let cardStroke = Color.primary.opacity(0.09)
    static let quietFill = Color.primary.opacity(0.035)
}

struct DropRecipeWorkflowCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(DropRecipeWorkflowUI.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 1)
            )
    }
}

struct DropRecipeProgressiveSection<Content: View>: View {
    let title: String
    let count: Int
    let systemImage: String
    let tint: Color
    let initiallyExpanded: Bool
    @ViewBuilder var content: () -> Content
    @State private var expanded: Bool

    init(title: String, count: Int, systemImage: String, tint: Color,
         initiallyExpanded: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.count = count
        self.systemImage = systemImage
        self.tint = tint
        self.initiallyExpanded = initiallyExpanded
        self.content = content
        self._expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(.top, 6)
                .padding(.leading, 2)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 14)
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 6)
                Text(String(count))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.12), in: Capsule())
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .tint(Color.secondary)
        .accessibilityLabel(title)
        .accessibilityValue(String(count))
        .accessibilityHint(expanded ? L10n.s("Collapse details") : L10n.s("Expand details"))
    }
}

struct DropRecipeNoticeBanner: View {
    let notice: DropRecipeSession.ActionNotice
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: notice.kind == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(notice.kind == .warning ? DroppyUI.amber : DroppyUI.mint)
            Text(notice.message)
                .font(.system(size: 11))
                .foregroundStyle(notice.kind == .warning ? DroppyUI.amber : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.s("Dismiss notice"))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (notice.kind == .warning ? DroppyUI.amber : DroppyUI.mint).opacity(0.11),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }
}

struct DropRecipeDropZone: View {
    let recipeName: String
    var compact: Bool = false
    @Binding var isTargeted: Bool
    let onDrop: ([NSItemProvider]) -> Bool
    let onChooseFiles: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A ZStack rather than an overlay on a fixed-height shape: the
            // prompt and the two-line hint grow with Dynamic Type, and a fixed
            // 96/110pt zone clipped them to one ellipsised line. `minHeight`
            // keeps the reference proportions at the default scale.
            ZStack {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(
                        isTargeted ? DropRecipeWorkflowUI.accent : Color.primary.opacity(0.22),
                        style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                            .fill(isTargeted ? DroppyUI.mint.opacity(0.08) : DropRecipeWorkflowUI.quietFill)
                    )
                VStack(spacing: 5) {
                    Image(systemName: "wand.and.stars")
                        .font(DroppyUI.font(compact ? 18 : 20))
                        .foregroundStyle(isTargeted ? DropRecipeWorkflowUI.accent : Color.primary)
                    Text(L10n.f("Drop PNG or JPEG files for %@", recipeName))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.s("Preview filenames first. Originals are never modified."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, DroppyUI.Space.ml)
                .padding(.vertical, DroppyUI.Space.m)
            }
            .frame(minHeight: compact ? 96 : 110)
            .onDrop(of: [.fileURL], isTargeted: $isTargeted, perform: onDrop)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L10n.f("Drop PNG or JPEG files for %@", recipeName))

            HStack {
                if compact {
                    Button(action: onChooseFiles) {
                        Label(L10n.s("Choose screenshots…"), systemImage: "photo.on.rectangle.angled")
                            .font(DroppyUI.emphasisFont(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                } else {
                    SLooseButton(title: L10n.s("Choose screenshots…"), action: onChooseFiles)
                }
                Spacer()
            }
        }
    }
}
