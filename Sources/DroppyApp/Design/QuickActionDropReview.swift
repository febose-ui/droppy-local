import AppKit
import SwiftUI

@MainActor
enum QuickActionDropReview {
    struct Scenario: Identifiable {
        let label: String
        let target: QuickAction?
        let state: QuickActionDropFeedback
        var id: String { label }
    }

    private static let tiles: [QuickAction] = [.clips, .shareLink, .ocr, .reveal, .transform]
    static let scenarios: [Scenario] = [
        Scenario(label: "Highlighted", target: .shareLink, state: .highlighted),
        Scenario(label: "Unavailable", target: .ocr, state: .unavailable),
        Scenario(label: "Moved away", target: nil, state: .idle),
    ]

    static func runIfRequested() -> Bool {
        guard let dir = ProcessInfo.processInfo.environment["DROPPY_DROP_TARGET_SNAPSHOT_DIR"] else { return false }
        guard AppRuntime.isIsolated else {
            fputs("DROPPY_DROP_TARGET_SNAPSHOT_DIR requires DROPPY_ISOLATED_REVIEW_ROOT; refusing real preferences.\n", stderr)
            exit(2)
        }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            print("drop-target snapshot failed: \(error.localizedDescription)")
            return true
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let size = CGSize(width: 600, height: 250)
        for scheme in [ColorScheme.dark, .light] {
            render(
                QuickActionDropReviewSheet(tiles: tiles, scenarios: scenarios, reduceMotion: false),
                size: size,
                scheme: scheme,
                reduceMotion: false,
                to: url.appendingPathComponent("quick-action-feedback-\(scheme == .dark ? "dark" : "light").png")
            )
        }
        render(
            QuickActionDropReviewSheet(tiles: tiles, scenarios: scenarios, reduceMotion: true),
            size: size,
            scheme: .dark,
            reduceMotion: true,
            to: url.appendingPathComponent("quick-action-feedback-dark-reduced-motion.png")
        )
        return true
    }

    private static func render<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, reduceMotion: Bool, to url: URL) {
        let hosting = NSHostingView(rootView: view
            .environment(\.colorScheme, scheme))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        for _ in 0..<4 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            print("drop-target snapshot failed: \(url.lastPathComponent)")
            window.close()
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]) else {
            window.close()
            return
        }
        do {
            try data.write(to: url, options: Data.WritingOptions.atomic)
        } catch {
            print("drop-target snapshot write failed: \(url.lastPathComponent): \(error.localizedDescription)")
        }
        window.close()
    }
}

private struct QuickActionDropReviewSheet: View {
    let tiles: [QuickAction]
    let scenarios: [QuickActionDropReviewScenario]
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Text(verbatim: "State")
                    .frame(width: 82, alignment: .leading)
                Text(verbatim: "Before")
                    .frame(width: 230)
                Text(verbatim: "After")
                    .frame(width: 230)
            }
            .font(DroppyUI.systemFont(.s10, weight: .semibold))
            .foregroundStyle(.secondary)

            ForEach(scenarios) { scenario in
                HStack(spacing: 10) {
                    Text(verbatim: scenario.label)
                        .font(DroppyUI.systemFont(.s10, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 82, alignment: .leading)
                    LegacyQuickActionsBarPreview(tiles: tiles, highlighted: scenario.target)
                        .frame(width: 230, height: 62)
                    QuickActionsBarPresentation(
                        tiles: tiles,
                        syntheticFeedback: scenario.target.map { [$0: scenario.state] } ?? [:],
                        reduceMotionOverride: reduceMotion
                    )
                    .frame(width: 230, height: 62)
                }
            }
        }
        .padding(16)
        .frame(width: 600, height: 250)
        .background(colorScheme == .dark ? Color(hex: "#101015") : Color(nsColor: .windowBackgroundColor))
    }
}

private typealias QuickActionDropReviewScenario = QuickActionDropReview.Scenario

private struct LegacyQuickActionsBarPreview: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency
    let tiles: [QuickAction]
    let highlighted: QuickAction?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tiles) { action in
                LegacyQuickActionTilePreview(action: action, isTargeted: action == highlighted)
            }
        }
        .padding(3)
        .background(.black.opacity(0.55), in: Capsule())
        .background(reduceTransparency || snapshotReduceTransparency ? AnyShapeStyle(DroppyUI.Palette.hudSurface) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1) }
    }
}

private struct LegacyQuickActionTilePreview: View {
    let action: QuickAction
    let isTargeted: Bool

    var body: some View {
        Image(systemName: action.symbol)
            .font(DroppyUI.systemFont(.s13, weight: .semibold))
            .foregroundStyle(action == .transform ? DroppyUI.accent : .white)
            .frame(width: 42, height: 32)
            .background(.white.opacity(isTargeted ? 0.28 : 0), in: Capsule())
            .scaleEffect(isTargeted ? 1.08 : 1)
    }
}
