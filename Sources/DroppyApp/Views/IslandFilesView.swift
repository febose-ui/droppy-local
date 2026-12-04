import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Today's dropped/copied files. This is intentionally a focused view over
/// Clips rather than a resurrection of the removed shelf Tray page.
struct IslandFilesView: View {
    @ObservedObject var clipboard: ClipboardService
    let island: IslandState
    @State private var isDropTargeted = false

    static func todaysFiles(from items: [ClipboardItem], now: Date = Date(), calendar: Calendar = .current) -> [ClipboardItem] {
        items.filter { $0.type == .files && calendar.isDate($0.date, inSameDayAs: now) }
    }

    private var files: [ClipboardItem] { Self.todaysFiles(from: clipboard.items) }

    var body: some View {
        IslandPageTemplate(
            icon: "folder.fill",
            iconTint: Color(hex: "#64D2FF"),
            title: L10n.s("Files"),
            subtitle: files.isEmpty ? L10n.s("Nothing dropped today") : L10n.f(files.count == 1 ? "%lld file today" : "%lld files today", files.count),
            trailingHeader: {
                Button {
                    BasketController.active?.presentFromNotch()
                } label: {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(hex: "#64D2FF"))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Open floating tray"))
            },
            card: { content }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: clipboard.acceptDrop)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(hex: "#64D2FF"), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
    }

    private var content: some View {
        Group {
            if files.isEmpty {
                EmptyState(icon: "tray", title: L10n.s("No files today"), subtitle: L10n.s("Drop files here or on the notch"))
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

    private func fileRow(_ item: ClipboardItem) -> some View {
        let url = URL(fileURLWithPath: item.text)
        return HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.text))
                .resizable()
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(DroppyUI.font(10, .semibold))
                    .lineLimit(1)
                Text(item.timeFormatted)
                    .font(DroppyUI.font(8))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            Spacer(minLength: 4)
            Button { FilePreviewWindow.shared.show(url) } label: {
                Image(systemName: "eye").font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Quick Look"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { FilePreviewWindow.shared.show(url) }
        .onDrag { NSItemProvider(object: url as NSURL) }
        .contextMenu {
            Button(L10n.s("Quick Look")) { FilePreviewWindow.shared.show(url) }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        }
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
