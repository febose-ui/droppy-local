import AppKit
import CoreImage
import SwiftUI

/// Borderless snapshot windows are never real key windows. Refusing a non-nil
/// first responder keeps native text fields in their unfocused, caretless
/// layout; otherwise AppKit occasionally promotes one while SwiftUI settles,
/// and its placeholder baseline shifts by a few pixels between matrix passes.
private final class SnapshotRenderWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Never let macOS clamp the offscreen capture origin back onto a visible display.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard responder == nil else { return false }
        return super.makeFirstResponder(responder)
    }
}

extension SnapshotRenderer {
    /// Shared mutable fixture state for the screen-family render passes. The
    /// passes run in the same order as the old single function, so state that
    /// one scenario repairs before returning still repairs it for the next.
    @MainActor
    final class Scene {
        let url: URL
        let store: DroppyStore
        let island = IslandState()
        let screenModel = IslandScreenModel(screen: NotchDetector.currentScreen())
        let geometry = NotchDetector.geometry()
        let compactSize: CGSize
        var agentsNow = SnapshotRenderer.fixtureNow

        init(url: URL, store: DroppyStore) {
            self.url = url
            self.store = store
            compactSize = CGSize(
                width: geometry.compactFrame.width + store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: false),
                height: geometry.compactFrame.height
            )
        }

        /// The pill's window is as wide as the real one; the pill hugs its
        /// content inside it, as it does once the panel follows its measurement.
        func renderPill(_ size: CGSize, _ name: String) {
            island.compactSize = size
            SnapshotRenderer.render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }),
                size: size,
                to: url.appendingPathComponent(name)
            )
        }
    }

    static func snapshotDynamicTypeSize() -> DynamicTypeSize {
        let env = ProcessInfo.processInfo.environment
        switch env["DROPPY_SNAPSHOT_TYPE_SIZE"] {
        case "large": return .large
        case "xLarge": return .xLarge
        case "xxLarge": return .xxLarge
        case "xxxLarge": return .xxxLarge
        case "accessibility1": return .accessibility1
        case "accessibility2": return .accessibility2
        case "accessibility3": return .accessibility3
        case "accessibility4": return .accessibility4
        case "accessibility5": return .accessibility5
        default: return env["DROPPY_SNAPSHOT_XLARGE_TYPE"] == "1" ? .accessibility3 : .large
        }
    }

    static func notchSize() -> CGSize {
        let geometry = NotchDetector.geometry()
        return CGSize(width: min(460, geometry.expandedFrame.width), height: geometry.expandedFrame.height)
    }

    /// A link, a real file, a file that is gone (Missing), code, a pinned line and a fresh copy.
    static func addClipFixtures(to clipboard: ClipboardService) {
        // Oldest first: each one added lands in front of the last.
        let now = SnapshotRenderer.fixtureNow
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        clipboard.addItem(ClipboardItem(type: .images, text: "/Users/example/Desktop/Screenshot 09.41.png", detail: "Copied file", date: ago(190)))
        clipboard.addItem(ClipboardItem(type: .files, text: "/etc/hosts", detail: "Added file", date: ago(64)))
        clipboard.addItem(ClipboardItem(type: .code, text: "git checkout -b feature/clips-files", detail: "Copied text", date: ago(21)))
        clipboard.addItem(ClipboardItem(type: .all, text: "Bring the calculator for Thursday’s maths test", detail: "Copied text", date: ago(14)))
        clipboard.addItem(ClipboardItem(type: .all, text: "#6E7BF2", detail: "Copied text", date: ago(9)))
        clipboard.addItem(ClipboardItem(type: .all, text: "https://getdroppy.app/island", detail: "Copied text", date: ago(6)))
        clipboard.addItem(ClipboardItem(
            type: .all, text: "Physics Chapter 4: electric potential and capacitance",
            detail: "Copied text", date: ago(2), isPinned: true
        ))
    }

    /// Synthetic today's-files rows: several types, one very long pt-PT name,
    /// plus yesterday/non-file entries that the page must leave out. The files
    /// themselves are disposable zero-byte fixtures, never user data.
    @discardableResult
    static func addFilesFixtures(to clipboard: ClipboardService) -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyFilesSnapshot-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = SnapshotRenderer.fixtureNow
        let startOfToday = Calendar.current.startOfDay(for: now)
        // Never slip into yesterday near midnight: the populated render must be
        // populated at whatever hour the snapshot is taken.
        func ago(_ minutes: Double) -> Date { max(now.addingTimeInterval(-minutes * 60), startOfToday) }
        func fixture(_ name: String) -> String {
            let file = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: Data())
            }
            return file.path
        }
        let rows: [(String, Date)] = [
            ("orçamento-dezembro.xlsx", ago(190)),
            ("Apontamentos de Matemática 9709 — diferenciação implícita e taxas de variação.pdf", ago(74)),
            ("Relatório final de Geografia — erosão costeira, gestão do litoral e proteção das praias.pdf", ago(38)),
            ("roteiro-estudo.txt", ago(12)),
        ]
        for (name, date) in rows {
            clipboard.addItem(ClipboardItem(type: .files, text: fixture(name), detail: "Added file", date: date))
        }
        clipboard.addItem(ClipboardItem(type: .files, text: fixture("ontem.pdf"), detail: "Added file", date: startOfToday.addingTimeInterval(-1)))
        clipboard.addItem(ClipboardItem(type: .all, text: "Isto é texto, não um ficheiro", detail: "Copied text", date: ago(4)))
        return folder
    }

    /// `DROPPY_SNAPSHOT_WALLPAPER=<image>` lays a desktop under every render so
    /// the glass finishes can be judged (`GlassSnapshot`).
    private static let wallpaper: NSImage? = ProcessInfo.processInfo
        .environment["DROPPY_SNAPSHOT_WALLPAPER"].flatMap(NSImage.init(contentsOfFile:))

    /// The slice of the wallpaper under the notch: top centre, at the scale
    /// it has on a 1512-point-wide desktop.
    private static func notchSlice(of image: NSImage, size: CGSize) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = CGFloat(cg.width) / 1512
        let width = min(CGFloat(cg.width), size.width * scale)
        let height = min(CGFloat(cg.height), size.height * scale)
        let rect = CGRect(x: (CGFloat(cg.width) - width) / 2, y: 0, width: width, height: height).integral
        guard let slice = cg.cropping(to: rect) else { return nil }
        return NSImage(cgImage: slice, size: size)
    }

    private static let ciContext = CIContext()

    /// Blurred and a little saturated, as glass bends the light behind it.
    /// Done in Core Image because the capture below (`cacheDisplay`) skips
    /// Core Animation filters, so a SwiftUI `.blur` would never show.
    private static func frosted(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(cg.width) / image.size.width * 14)
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.65,
                kCIInputBrightnessKey: 0.02,
            ])
            .cropped(to: input.extent)
        guard let result = ciContext.createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: result, size: image.size)
    }

    nonisolated static func snapshotColorScheme(environment: [String: String] = ProcessInfo.processInfo.environment) -> ColorScheme {
        environment["DROPPY_SNAPSHOT_COLOR_SCHEME"] == "light" ? .light : .dark
    }

    /// Render the same island page or settings pane in both system schemes.
    /// Screen families use this for focused before/after evidence without
    /// duplicating their fixture setup.
    static func renderThemePair<V: View>(_ view: V, size: CGSize, baseName: String, in directory: URL) {
        render(view, size: size, colorScheme: .dark, to: directory.appendingPathComponent("\(baseName)-dark.png"))
        render(view, size: size, colorScheme: .light, to: directory.appendingPathComponent("\(baseName)-light.png"))
    }

    static func render<V: View>(_ view: V, size: CGSize, colorScheme: ColorScheme = snapshotColorScheme(), to url: URL) {
        let app = NSApplication.shared
        let previousAppearance = app.appearance
        app.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        defer { app.appearance = previousAppearance }
        let wallpaper = wallpaper.flatMap { notchSlice(of: $0, size: size) }
        GlassSnapshot.wallpaper = wallpaper.flatMap(frosted)
        GlassSnapshot.canvas = size
        let backdrop = wallpaper.map { image in
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: size.width, height: size.height, alignment: .top).clipped()
        }
        // Display-variant matrix injection (scripts/render-a11y-matrix.sh):
        // the runner sets these per pass, so every scene renders under the
        // same accessibility environment the system would apply. Off when
        // unset, so ordinary snapshot runs stay byte-identical.
        let env = ProcessInfo.processInfo.environment
        let dynamicTypeSize = snapshotDynamicTypeSize()
        // Set the type scale before any body evaluates: fonts are fixed at
        // body evaluation time, so the root view's onAppear would come too
        // late for the first render of the process.
        let reduceTransparency = env["DROPPY_SNAPSHOT_REDUCE_TRANSPARENCY"] == "1"
        let increaseContrast = env["DROPPY_SNAPSHOT_INCREASE_CONTRAST"] == "1"
        DroppyUI.typeScale = DroppyUI.typeScale(for: dynamicTypeSize)
        DroppyUI.increasedContrast = increaseContrast
        let hosting = NSHostingView(rootView: ZStack(alignment: .topLeading) {
            backdrop
            view
        }
        .environment(\.colorScheme, colorScheme)
        .environment(\.dynamicTypeSize, dynamicTypeSize)
        .environment(\.snapshotReduceTransparency, reduceTransparency)
        .environment(\.snapshotIncreaseContrast, increaseContrast)
        .environment(\.snapshotNow, SnapshotRenderer.fixtureNow)
        .transaction { transaction in transaction.animation = nil })
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = SnapshotRenderWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.setFrame(NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: size), display: true)
        window.orderBack(nil)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        window.makeFirstResponder(nil)

        // Let SwiftUI settle (scroll layout, font application, onAppear
        // animations) before capture. A fixed number of run-loop turns is not
        // enough on a loaded host: a native text field can still be carrying
        // its first, pre-font layout, which moves an empty field's baseline
        // without moving the surrounding surface. Capture once per turn after
        // the original six-turn wait and stop only when two consecutive
        // captures are byte-identical. The cap keeps a genuinely animated
        // fixture from hanging the matrix; every matrix scene is meant to be
        // static, so reaching it is diagnostic rather than normal operation.
        func capturePNG() -> Data? {
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            return rep.representation(using: .png, properties: [:])
        }

        var settledData: Data?
        var previousData: Data?
        var turn = 0
        while turn < 14 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            window.makeFirstResponder(nil)
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            turn += 1
            guard turn >= 6, let data = capturePNG() else { continue }
            if data == previousData {
                settledData = data
                break
            }
            previousData = data
            settledData = data
        }

        guard let data = settledData else {
            print("snapshot failed: \(url.lastPathComponent)")
            window.orderOut(nil)
            return
        }
        try? data.write(to: url)
        window.orderOut(nil)
        print("wrote \(url.lastPathComponent)")
    }
}
