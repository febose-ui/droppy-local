import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Opens one shelf page in a plain window, with nothing else running, so it
/// can be captured: `DROPPY_SHELF_REVIEW=widgets .build/release/DroppyApp`.
@MainActor
enum ShelfReview {
    static func runIfRequested() -> Bool {
        guard let name = ProcessInfo.processInfo.environment["DROPPY_SHELF_REVIEW"],
              let page = ShelfPage(rawValue: name) else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // With DROPPY_SHELF_FINISH=<IslandFinish rawValue> the window is clear
        // and sits on the desktop, so a capture shows the glass over the
        // wallpaper. Without it the backing is a flat grey, as before.
        let finish = ProcessInfo.processInfo.environment["DROPPY_SHELF_FINISH"].flatMap(IslandFinish.init(rawValue:))
        let height = max(ShelfMetrics.windowHeight, page.size.height + ShelfMetrics.pagerGap + ShelfMetrics.pagerHeight + 4)
        let panel = ShelfPanel(
            topInset: 32,
            collapsedSize: CGSize(width: 200, height: 32),
            accent: .blue,
            finish: finish ?? .dynamic,
            initialPage: page,
            startsOpen: true,
            onClipboard: {},
            onAudioControl: {}
        )
        .frame(width: ShelfMetrics.windowWidth, height: height)
        .background(finish == nil ? Color(hex: "#1A1A1A") : Color.clear)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: ShelfMetrics.windowWidth, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        if finish != nil {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            if let screen = NSScreen.main {
                window.setFrameOrigin(NSPoint(x: screen.frame.midX - ShelfMetrics.windowWidth / 2, y: screen.frame.midY))
            }
        }
        window.contentView = NSHostingView(rootView: panel)
        // DROPPY_SHELF_FRONT=1 shows it above other windows without taking
        // focus and prints its rectangle for `screencapture -R`, the only
        // capture that includes what the glass blurs.
        if finish != nil, ProcessInfo.processInfo.environment["DROPPY_SHELF_FRONT"] == "1", let screen = NSScreen.main {
            window.level = .floating
            window.orderFrontRegardless()
            let frame = window.frame
            print("rect \(Int(frame.minX)),\(Int(screen.frame.maxY - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))")
            fflush(stdout)
        } else {
            window.orderBack(nil)
        }
        withExtendedLifetime(window) { app.run() }
        return true
    }
}
