import AppKit
import QuickLookUI

/// Read-only system preview in its own window, so collapsing the island does
/// not tear down an active preview. No preview framework work occurs at idle.
@MainActor
final class FilePreviewWindow: NSObject, NSWindowDelegate {
    static let shared = FilePreviewWindow()
    private var window: NSWindow?
    private var preview: QLPreviewView?

    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "This file is no longer available. Check its location in Finder." }
    }

    nonisolated static func validatedURL(_ url: URL) throws -> URL {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]),
              values.isRegularFile == true || values.isDirectory == true,
              FileManager.default.isReadableFile(atPath: url.path) else { throw Failure.unavailable }
        return url
    }

    func show(_ url: URL) {
        do {
            let file = try Self.validatedURL(url)
            if window == nil {
                let frame = NSRect(x: 0, y: 0, width: 720, height: 520)
                let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.delegate = self
                window.center()
                let preview = QLPreviewView(frame: frame, style: .normal)!
                preview.autostarts = false
                preview.autoresizingMask = [.width, .height]
                window.contentView = preview
                self.window = window
                self.preview = preview
            }
            window?.title = file.lastPathComponent
            preview?.previewItem = file as NSURL
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } catch {
            LiveActivityCenter.shared.announce(error.localizedDescription, symbol: "doc.badge.ellipsis", tint: "#FF9F0A")
        }
    }

    func windowWillClose(_ notification: Notification) {
        preview?.previewItem = nil
        preview?.close()
        window?.contentView = nil
        preview = nil
        window = nil
    }
}
