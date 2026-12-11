import AppKit
import SwiftUI

extension IslandFilesView {
    // MARK: - File rows and direct actions

    func fileRow(_ item: ClipboardItem, batchSelected: Bool, chosenSelection: [ClipboardItem]) -> some View {
        let urls = item.fileURLs
        let url = urls.first ?? URL(fileURLWithPath: item.text)
        let selected = batchSelected || selectedID == item.id || Self.previewSelectedID == item.id
        return HStack(spacing: 8) {
            Button { toggleSelection(item) } label: {
                Image(systemName: batchSelected ? "checkmark.circle.fill" : "circle")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(batchSelected ? Self.tint : DroppyUI.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.f(batchSelected ? "Deselect %@" : "Select %@", Self.displayName(for: item)))

            Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                .resizable()
                .frame(width: 22, height: 22)
                .padding(DroppyUI.Space.xxs)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.displayName(for: item))
                    .font(DroppyUI.bodyFont(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.timeFormatted)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            quickLookButton(item, url: url)
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.Space.s)
        .modifier(HoverRowStyle(base: selected ? 0.105 : 0.05, hover: selected ? 0.13 : 0.085, radius: 10))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Self.tint.opacity(0.72), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Self.tint)
                    .frame(width: 3)
                    .padding(.vertical, DroppyUI.Space.sm)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        }
        .onDrag {
            selectedID = item.id
            return NSItemProvider(object: url as NSURL)
        }
        .contextMenu {
            Button(L10n.f(batchSelected ? "Deselect %@" : "Select %@", Self.displayName(for: item))) { toggleSelection(item) }
            Button(L10n.s("Quick Look")) {
                selectedID = item.id
                FilePreviewWindow.shared.show(url)
            }
            Button(L10n.s("Review in Drop Recipes")) {
                startReview(batchSelected ? chosenSelection : [item])
            }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.rowAccessibilityLabel(for: item))
        .accessibilityHint(L10n.s("Opens Quick Look. Drag to copy this file."))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: L10n.s("Quick Look")) {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        }
    }

    private func quickLookButton(_ item: ClipboardItem, url: URL) -> some View {
        Button {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        } label: {
            Image(systemName: "eye")
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.whiteForeground(0.78))
                .frame(width: Self.actionTargetSize, height: Self.actionTargetSize)
                .background(Color.white.opacity(0.065), in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 0.7)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Self.quickLookLabel(for: item))
        .help(L10n.s("Quick Look"))
    }
}
