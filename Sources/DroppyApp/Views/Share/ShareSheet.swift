import AppKit
import SwiftUI

/// One row in the share sheet. Holds a cached size so a snapshot never has to
/// touch the filesystem or report a size it might not have.
struct ShareItem: Sendable, Equatable, Identifiable {
    let url: URL
    let name: String
    let size: Int64
    let isDirectory: Bool

    var id: String { url.absoluteString }

    init(url: URL, name: String, size: Int64, isDirectory: Bool) {
        self.url = url
        self.name = name
        self.size = size
        self.isDirectory = isDirectory
    }

    init(url: URL) {
        self.url = url
        self.name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        self.isDirectory = values?.isDirectory ?? false
        self.size = values?.fileSize.map(Int64.init) ?? 0
    }
}

/// The local share sheet: list what was selected, make one zip, copy it, and
/// offer the native share picker. The hosted row is present but honestly
/// disabled — it explains what a hosted build would need.
struct ShareSheet: View {
    let items: [ShareItem]
    let uploader: any ShareUploading
    var onClose: (() -> Void)?

    @State private var progress: ShareProgress?
    @State private var lastArchive: URL?
    @State private var status: String?
    @State private var isBusy = false

    @Environment(\.dismiss) private var dismiss

    init(items: [ShareItem], uploader: any ShareUploading = UnconfiguredShareUploader(), onClose: (() -> Void)? = nil) {
        self.items = items
        self.uploader = uploader
        self.onClose = onClose
    }

    init(urls: [URL], uploader: any ShareUploading = UnconfiguredShareUploader(), onClose: (() -> Void)? = nil) {
        self.init(items: urls.map(ShareItem.init(url:)), uploader: uploader, onClose: onClose)
    }

    /// Deterministic content for offscreen snapshots — fake paths, fixed sizes.
    static func fixtureItems() -> [ShareItem] {
        [
            ShareItem(url: URL(fileURLWithPath: "/Users/ops/Pictures/Harbour.jpg"),
                      name: "Harbour.jpg", size: 2_400_000, isDirectory: false),
            ShareItem(url: URL(fileURLWithPath: "/Users/ops/Documents/Notes.pdf"),
                      name: "Notes.pdf", size: 860_000, isDirectory: false),
            ShareItem(url: URL(fileURLWithPath: "/Users/ops/Projects/Posters"),
                      name: "Posters", size: 14_500_000, isDirectory: true),
        ]
    }

    static func snapshot(items: [ShareItem] = fixtureItems(),
                         uploader: any ShareUploading = UnconfiguredShareUploader()) -> ShareSheet {
        ShareSheet(items: items, uploader: uploader)
    }

    private var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    private var sharePayload: [Any] {
        if let archive = lastArchive { return [archive as NSURL] }
        return items.map { $0.url as NSURL }
    }

    private var canShare: Bool { !items.isEmpty && !isBusy }

    private var statusText: String? {
        if let status { return status }
        guard let progress else { return nil }
        switch progress {
        case .validating: return L10n.s("Checking files…")
        case .zipping: return L10n.s("Making the zip…")
        case .copying: return L10n.s("Copying to clipboard…")
        case .finished(let url): return L10n.f("Zipped and copied %@.", url.lastPathComponent)
        case .failed(let message): return message
        }
    }

    private enum StatusTone {
        case progress, success, failure, info
    }

    private var statusTone: StatusTone {
        if let progress {
            switch progress {
            case .validating, .zipping, .copying: return .progress
            case .finished: return .success
            case .failed: return .failure
            }
        }
        return .info
    }

    private var statusTint: Color {
        switch statusTone {
        case .success: return DroppyUI.mint
        case .failure: return DroppyUI.amber
        case .progress, .info: return DroppyUI.textSecondary
        }
    }

    private var statusIcon: String {
        switch statusTone {
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.triangle.fill"
        case .progress: return "clock"
        case .info: return "info.circle.fill"
        }
    }

    /// The sheet and its floating panel follow Dynamic Type, capped so the
    /// sheet never takes over the screen.
    static func sheetWidth(scale: CGFloat = DroppyUI.typeScale) -> CGFloat {
        360 * DroppyUI.windowScale(scale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            NotchHairline()
            if items.isEmpty {
                EmptyState(icon: "square.and.arrow.up", title: L10n.s("Nothing selected"),
                           subtitle: L10n.s("Drop a file on the notch to share it."))
                    .frame(minHeight: 120)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                NotchHairline()
                                    .padding(.leading, 42)
                            }
                            row(item)
                        }
                    }
                    .notchSurface(corner: 14)
                    .padding(.bottom, items.count > 3 ? 6 : 0)
                }
                .frame(maxHeight: 176)
                .bottomScrollFade(items.count > 3 ? 14 : 0)
                totalRow
            }
            actions
            if let statusText {
                statusLine(statusText)
            }
        }
        .padding(16)
        .frame(minWidth: Self.sheetWidth(), maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            LiquidGlassPanelSurface(
                cornerRadius: DroppyUI.rPanel,
                tint: DroppyUI.accent,
                veilOpacity: 0.38,
                opaqueFill: DroppyUI.window
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous))
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Share"))
                    .font(DroppyUI.display(DroppyUI.TextSize.title))
                    .foregroundStyle(DroppyUI.text)
                Text(L10n.s("One zip, copied, then send it your way."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 26, height: 26)
                    .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.18)
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help(L10n.s("Close"))
            .accessibilityLabel(L10n.s("Close"))
            .keyboardShortcut(.cancelAction)
        }
    }

    private func row(_ item: ShareItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                .font(.system(size: 16))
                .foregroundStyle(DroppyUI.accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(DroppyUI.emphasisFont(.medium))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.isDirectory ? L10n.s("Folder") : L10n.s("File"))
                    .font(DroppyUI.font(DroppyUI.TextSize.caption))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            Spacer(minLength: 8)
            Text(ShareSize.formatted(item.size))
                .font(DroppyUI.number(11))
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .help(item.url.path)
        .accessibilityElement(children: .combine)
    }

    private var totalRow: some View {
        HStack {
            Text(L10n.f(items.count == 1 ? "%lld item" : "%lld items", items.count))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(DroppyUI.textSecondary)
            Spacer()
            Text(ShareSize.formatted(totalSize))
                .font(DroppyUI.number(12, .semibold))
                .foregroundStyle(DroppyUI.text)
        }
        .accessibilityElement(children: .combine)
    }

    private func statusLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: statusIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(statusTone == .failure ? DroppyUI.amber : DroppyUI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        VStack(spacing: 8) {
            Button { zipAndCopy() } label: {
                HStack(spacing: 7) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "doc.zipper")
                    }
                    Text(items.count > 1 ? L10n.f("Zip %lld items and copy", items.count) : L10n.s("Zip and copy"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .font(DroppyUI.emphasisFont(.semibold))
                .foregroundStyle(DroppyUI.text)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .liquidGlassPill(
                in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous),
                tint: canShare ? DroppyUI.accent : nil,
                interactive: true,
                darkVeil: 0.16
            )
            .disabled(!canShare)
            .opacity(items.isEmpty ? 0.45 : 1)
            .keyboardShortcut(.defaultAction)

            NativeShareButton(items: sharePayload, title: L10n.s("Share…"), isEnabled: canShare)
                .frame(height: 32)
                .liquidGlassPill(
                    in: RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous),
                    interactive: true,
                    darkVeil: 0.18
                )
                .opacity(items.isEmpty ? 0.45 : 1)

            // The hosted half: a real hook, but unconfigured here. Presented as
            // a quiet footer note rather than competing visually with the local actions.
            Button { requestHosted() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(HostedShare.label)
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                        Spacer(minLength: 6)
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    Text(HostedShare.reason)
                        .font(DroppyUI.font(DroppyUI.TextSize.caption))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(DroppyPressStyle())
            .overlay(alignment: .top) { NotchHairline() }
            .disabled(items.isEmpty || isBusy)
            .opacity(items.isEmpty ? 0.5 : 1)
            .accessibilityLabel(HostedShare.label)
            .accessibilityHint(HostedShare.reason)
        }
    }

    @MainActor
    private func zipAndCopy() {
        guard !isBusy, !items.isEmpty else { return }
        isBusy = true
        status = nil
        Task {
            let result = await ShareLinks.zipAndCopy(urls: items.map(\.url)) { progress = $0 }
            switch result {
            case .success(let url): lastArchive = url
            case .failure(let message): status = message
            }
            isBusy = false
        }
    }

    @MainActor
    private func requestHosted() {
        guard !items.isEmpty else { return }
        let candidate = lastArchive ?? items[0].url
        progress = nil
        Task {
            let result = await ShareLinks.requestHostedLink(archive: candidate, uploader: uploader)
            status = result.message
        }
    }

    @MainActor
    private func close() {
        onClose?()
        dismiss()
    }
}
