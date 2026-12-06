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
                let style: NSWindow.StyleMask = [.titled, .closable, .resizable]
                // An isolated review must not put a window in front of the
                // owner: the same window and preview, ordered in far off
                // screen without activating the app.
                let window = AppRuntime.isIsolated
                    ? OffscreenReviewWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
                    : NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.delegate = self
                if AppRuntime.isIsolated {
                    window.isRestorable = false
                    window.ignoresMouseEvents = true
                    window.setFrameOrigin(OffscreenReviewWindow.origin)
                } else {
                    window.center()
                }
                let preview = QLPreviewView(frame: frame, style: .normal)!
                preview.autostarts = false
                preview.autoresizingMask = [.width, .height]
                window.contentView = preview
                self.window = window
                self.preview = preview
            }
            window?.title = file.lastPathComponent
            preview?.previewItem = file as NSURL
            if AppRuntime.isIsolated {
                window?.orderFrontRegardless()
            } else {
                window?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } catch {
            LiveActivityCenter.shared.announce(error.localizedDescription, symbol: "doc.badge.ellipsis", tint: "#FF9F0A")
        }
    }

    /// Isolated reviews only: what the preview window is showing, and a
    /// picture of it, for `ReviewTrayRoute`.
    func reviewState() -> [String: Any]? {
        guard AppRuntime.isIsolated, let window else { return nil }
        return ["title": window.title,
                "item": (preview?.previewItem?.previewItemURL)?.path ?? "",
                "frame": NSStringFromRect(window.frame),
                "visible": window.isVisible, "key": window.isKeyWindow,
                "onScreen": NSScreen.screens.contains { $0.frame.intersects(window.frame) }]
    }

    func reviewImage() -> Data? {
        guard AppRuntime.isIsolated, let view = window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    func windowWillClose(_ notification: Notification) {
        preview?.previewItem = nil
        preview?.close()
        window?.contentView = nil
        preview = nil
        window = nil
    }
}

/// The preview window in an isolated review: AppKit keeps titled windows on
/// a screen, so this one opts out to stay where it was put, off every screen.
final class OffscreenReviewWindow: NSWindow {
    static let origin = NSPoint(x: -30000, y: -30000)
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
