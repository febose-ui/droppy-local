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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency

    var body: some View {
        let flat = reduceTransparency || snapshotReduceTransparency
        VStack(spacing: 0) { content() }
            .background {
                if colorScheme == .dark {
                    Color.clear.notchSurface(corner: 13)
                } else {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(DropRecipeWorkflowUI.card.opacity(flat ? 1 : 0.78))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 0.85)
                        )
                }
            }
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
                    .accessibilityHidden(true)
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
                .accessibilityHidden(true)
            Text(notice.message)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(notice.kind == .warning ? DroppyUI.amber : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A 20pt target in a 14pt slot, so the cross stays on the first
            // line of text and a one-line banner keeps its height.
            .padding(-3)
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            // A ZStack rather than an overlay on a fixed-height shape: the
            // prompt and the two-line hint grow with Dynamic Type and long
            // recipe names/translations instead of clipping.
            ZStack {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(
                        isTargeted ? DropRecipeWorkflowUI.accent : Color.primary.opacity(isDark ? 0.16 : 0.2),
                        style: StrokeStyle(lineWidth: isTargeted ? 1.5 : 1, dash: isTargeted ? [] : [6, 5])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                            .fill(isTargeted ? DroppyUI.mint.opacity(0.1) : (isDark ? Color.black.opacity(0.24) : DropRecipeWorkflowUI.quietFill))
                    )
                VStack(spacing: compact ? 3 : 5) {
                    Image(systemName: isTargeted ? "arrow.down.doc.fill" : "wand.and.stars")
                        .font(.system(size: compact ? 14 : 18, weight: .semibold))
                        .foregroundStyle(isTargeted ? DropRecipeWorkflowUI.accent : Color.primary)
                        .accessibilityHidden(true)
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
                .padding(.vertical, compact ? 7 : DroppyUI.Space.m)
                .allowsHitTesting(false)
            }
            .frame(minHeight: compact ? 68 : 108)
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous))
            .onDrop(of: [.fileURL], isTargeted: $isTargeted, perform: onDrop)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L10n.f("Drop PNG or JPEG files for %@", recipeName))
            .accessibilityHint(L10n.s("Preview filenames first. Originals are never modified."))

            HStack(spacing: 8) {
                Button(action: onChooseFiles) {
                    Label(L10n.s("Choose screenshots…"), systemImage: "photo.on.rectangle.angled")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 28)
                        .background {
                            if isDark {
                                Color.clear.liquidGlassPill(in: Capsule(style: .continuous), interactive: true, darkVeil: 0.26)
                            } else {
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 0.75)
                                    }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                Spacer(minLength: 0)
            }
        }
    }
}
