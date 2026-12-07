import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Today's dropped/copied files. This is intentionally a focused view over
/// Clips rather than a resurrection of the removed shelf Tray page.
struct IslandFilesView: View {
    @ObservedObject var clipboard: ClipboardService
    let island: IslandState
    @State private var isDropTargeted = false
    @State private var selectedID: ClipboardItem.ID?

    private static let tint = Color(hex: "#64D2FF")
    static let actionTargetSize: CGFloat = 28
    static let trayTargetWidth: CGFloat = 58
    /// Snapshot-only selected row; unset in the running app.
    static var previewSelectedID: ClipboardItem.ID?

    static func todaysFiles(from items: [ClipboardItem], now: Date = Date(), calendar: Calendar = .current) -> [ClipboardItem] {
        items.filter { $0.type == .files && calendar.isDate($0.date, inSameDayAs: now) }
    }

    static func displayName(for item: ClipboardItem) -> String {
        let first = previewedFileName(for: item)
        guard item.fileURLs.count > 1 else { return first }
        return L10n.f("%lld files · %@", item.fileURLs.count, first)
    }

    static func previewedFileName(for item: ClipboardItem) -> String {
        item.fileURLs.first?.lastPathComponent ?? (item.text as NSString).lastPathComponent
    }

    static func headerSubtitle(forCount count: Int) -> String {
        guard count > 0 else { return L10n.s("Today only") }
        if count == 1 { return L10n.f("%lld file · today only", count) }
        return L10n.f("%lld files · today only", count)
    }

    static func quickLookLabel(for item: ClipboardItem) -> String {
        L10n.f("Quick Look %@", previewedFileName(for: item))
    }

    static func rowAccessibilityLabel(for item: ClipboardItem) -> String {
        L10n.f("File %@, %@", displayName(for: item), item.timeFormatted)
    }

    private var files: [ClipboardItem] { Self.todaysFiles(from: clipboard.items) }

    var body: some View {
        IslandPageTemplate(
            icon: "folder.fill",
            iconTint: Self.tint,
            title: L10n.s("Files"),
            subtitle: Self.headerSubtitle(forCount: files.count),
            trailingHeader: { trayButton },
            card: { content }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: clipboard.acceptDrop)
        .overlay {
            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Self.tint, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    VStack(spacing: 5) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 14, weight: .semibold))
                        Text(L10n.s("Drops go to Clips"))
                            .font(DroppyUI.font(11, .semibold))
                    }
                    .foregroundStyle(Self.tint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.72), in: Capsule())
                }
                .padding(4)
                .allowsHitTesting(false)
            }
        }
        .onChange(of: files.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
        }
    }

    private var trayButton: some View {
        Button {
            BasketController.active?.presentFromNotch()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(L10n.s("Tray"))
                    .font(DroppyUI.font(9.5, .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Self.tint)
            .padding(.horizontal, 9)
            .frame(minWidth: Self.trayTargetWidth, minHeight: Self.actionTargetSize)
            .background(Self.tint.opacity(0.13), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Self.tint.opacity(0.28), lineWidth: 0.7)
            }
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Open floating tray"))
        .accessibilityHint(L10n.s("Opens the separate floating tray"))
        .help(L10n.s("Open floating tray"))
    }

    private var content: some View {
        VStack(spacing: 6) {
            scopeStrip
            Group {
                if files.isEmpty {
                    EmptyState(
                        icon: "tray",
                        title: L10n.s("No files today"),
                        subtitle: L10n.s("Drop files here or on the notch for Clips.\nThe floating tray is separate from this list.")
                    )
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(files) { fileRow($0) }
                        }
                        .padding(2)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var scopeStrip: some View {
        HStack(spacing: 5) {
            scopeLabel("calendar", L10n.s("Today only"))
                .layoutPriority(2)
            Spacer(minLength: 6)
            scopeLabel("doc.on.clipboard", L10n.s("Drop here for Clips"))
                .layoutPriority(1)
            scopeLabel("tray.and.arrow.down", L10n.s("Tray is separate"))
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func scopeLabel(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
            Text(text)
                .font(DroppyUI.font(9.5, .medium))
                .lineLimit(1)
        }
        .foregroundStyle(DroppyUI.textTertiary)
    }

    private func fileRow(_ item: ClipboardItem) -> some View {
        let url = URL(fileURLWithPath: item.text)
        let selected = selectedID == item.id || Self.previewSelectedID == item.id
        return HStack(spacing: 8) {
            Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                .resizable()
                .frame(width: 22, height: 22)
                .padding(3)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.displayName(for: item))
                    .font(DroppyUI.font(11, .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.timeFormatted)
                    .font(DroppyUI.font(9.5))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            Spacer(minLength: 4)
            quickLookButton(item, url: url)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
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
                    .padding(.vertical, 7)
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
            Button(L10n.s("Quick Look")) {
                selectedID = item.id
                FilePreviewWindow.shared.show(url)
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
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))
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

/// Order and direction for the compact three-page horizontal swipe journey.
enum IslandSwipeOrder {
    static let tabs: [NotchHUDView.Tab] = [.shelf, .files, .clipboard]

    enum Direction { case forward, backward }

    static func target(from current: NotchHUDView.Tab, horizontalTranslation: CGFloat, threshold: CGFloat = 48) -> (tab: NotchHUDView.Tab, direction: Direction)? {
        guard abs(horizontalTranslation) >= threshold, let index = tabs.firstIndex(of: current) else { return nil }
        if horizontalTranslation < 0, index + 1 < tabs.count { return (tabs[index + 1], .forward) }
        if horizontalTranslation > 0, index > 0 { return (tabs[index - 1], .backward) }
        return nil
    }

    static func insertionEdge(_ direction: Direction) -> Edge {
        direction == .forward ? .trailing : .leading
    }

    static func removalEdge(_ direction: Direction) -> Edge {
        direction == .forward ? .leading : .trailing
    }
}
