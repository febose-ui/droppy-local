import AppKit
import QuickLookUI

@MainActor
final class PreviewWindowStateMachine {
    enum Phase: Equatable {
        case windowed
        case pendingFullScreenEntry
        case enteringFullScreen
        case fullScreen
        case exitingFullScreen
        case closed
    }

    enum EscapeAction: Equatable {
        case close
        case exitFullScreen
        case waitForFullScreenExit
        case cancelPendingFullScreenEntryAndClose
    }

    private(set) var phase: Phase = .windowed

    func beginPendingFullScreenEntry() -> Bool {
        guard phase == .windowed else { return false }
        phase = .pendingFullScreenEntry
        return true
    }

    func finishPendingFullScreenEntry() -> Bool {
        guard phase == .pendingFullScreenEntry else { return false }
        phase = .enteringFullScreen
        return true
    }

    func cancelPendingFullScreenEntry() {
        if phase == .pendingFullScreenEntry { phase = .windowed }
    }

    func beginFullScreenEntry() {
        if phase == .windowed { phase = .enteringFullScreen }
    }

    func willEnterFullScreen() {
        if phase != .closed { phase = .enteringFullScreen }
    }

    func didEnterFullScreen() {
        phase = .fullScreen
    }

    func didFailToEnterFullScreen() {
        phase = .windowed
    }

    func willExitFullScreen() {
        phase = .exitingFullScreen
    }

    func didExitFullScreen() {
        phase = .windowed
    }

    func didFailToExitFullScreen() {
        phase = .fullScreen
    }

    func close() {
        phase = .closed
    }

    func escapeAction() -> EscapeAction {
        switch phase {
        case .pendingFullScreenEntry:
            return .cancelPendingFullScreenEntryAndClose
        case .fullScreen:
            return .exitFullScreen
        case .exitingFullScreen:
            return .waitForFullScreenExit
        case .windowed, .enteringFullScreen, .closed:
            return .close
        }
    }
}

/// Read-only system preview in its own window, so collapsing the island does
/// not tear down an active preview. No preview framework work occurs at idle.
@MainActor
final class FilePreviewWindow: NSObject, NSWindowDelegate {
    static let shared = FilePreviewWindow()
    private(set) var window: NSWindow?
    private var preview: QLPreviewView?
    private var fullScreenButton: NSButton?
    private var elevatedForFullScreen = false
    fileprivate let fullScreenState = PreviewWindowStateMachine()
    var defaults: UserDefaults = .droppy

    var previewItemURL: URL? {
        preview?.previewItem?.previewItemURL
    }

    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { L10n.s("This file is no longer available. Check its location in Finder.") }
    }

    nonisolated static func preferredWindowStyle() -> NSWindow.StyleMask {
        [.titled, .closable, .miniaturizable, .resizable]
    }

    nonisolated static func windowCollectionBehavior(isolated: Bool) -> NSWindow.CollectionBehavior {
        isolated ? [.ignoresCycle] : [.fullScreenPrimary]
    }

    nonisolated static func validatedURL(_ url: URL) throws -> URL {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]),
              values.isRegularFile == true || values.isDirectory == true,
              FileManager.default.isReadableFile(atPath: url.path) else { throw Failure.unavailable }
        return url
    }

    var isFullScreen: Bool {
        window?.styleMask.contains(.fullScreen) == true || elevatedForFullScreen
    }

    func show(_ url: URL) {
        do {
            let file = try Self.validatedURL(url)
            if window == nil {
                let frame = NSRect(x: 0, y: 0, width: 720, height: 520)
                let style = Self.preferredWindowStyle()
                // An isolated review must not put a window in front of the
                // owner: the same window and preview, ordered in far off
                // screen without activating the app.
                let window: NSWindow
                if AppRuntime.isIsolated {
                    window = OffscreenReviewWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
                } else {
                    let host = PreviewHostWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
                    host.fullScreenState = fullScreenState
                    host.prepareFullScreen = { [weak self] in self?.elevateActivationPolicyForFullScreen() }
                    window = host
                }
                window.collectionBehavior = Self.windowCollectionBehavior(isolated: AppRuntime.isIsolated)
                window.minSize = NSSize(width: 420, height: 320)
                window.isReleasedWhenClosed = false
                window.delegate = self
                if AppRuntime.isIsolated {
                    window.isRestorable = false
                    window.ignoresMouseEvents = true
                    window.setFrameOrigin(OffscreenReviewWindow.origin)
                } else {
                    window.center()
                    installFullScreenAccessory(on: window)
                }
                let preview = QLPreviewView(frame: frame, style: .normal)!
                preview.autostarts = false
                preview.autoresizingMask = [.width, .height]
                window.contentView = preview
                self.window = window
                self.preview = preview
            }
            window?.title = file.lastPathComponent
            window?.representedURL = file
            preview?.previewItem = file as NSURL
            preview?.refreshPreviewItem()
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

    @objc private func toggleFullScreenClicked(_ sender: Any?) {
        window?.toggleFullScreen(sender)
    }

    private func installFullScreenAccessory(on window: NSWindow) {
        let enterTitle = L10n.s("Enter Full Screen")
        let button = NSButton(
            image: NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: enterTitle) ?? NSImage(),
            target: self,
            action: #selector(toggleFullScreenClicked(_:))
        )
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.toolTip = "\(enterTitle) (⌃⌘F)"
        button.frame = NSRect(x: 0, y: 0, width: 28, height: 22)
        let accessory = NSTitlebarAccessoryViewController()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 34, height: 24))
        button.frame.origin = NSPoint(x: 2, y: 1)
        container.addSubview(button)
        accessory.view = container
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
        fullScreenButton = button
    }

    private func updateFullScreenButton(isFullScreen: Bool) {
        let symbol = isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        let title = L10n.s(isFullScreen ? "Exit Full Screen" : "Enter Full Screen")
        fullScreenButton?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        fullScreenButton?.toolTip = "\(title) (⌃⌘F)"
    }

    /// Accessory apps cannot enter macOS Space full screen while `.accessory`,
    /// so temporarily promote to `.regular` only while this preview is fullscreen.
    private func elevateActivationPolicyForFullScreen() {
        guard !AppRuntime.isIsolated,
              ReviewTrayRoute.active == nil,
              NSApp.activationPolicy() != .regular else { return }
        elevatedForFullScreen = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func restoreActivationPolicyIfNeeded() {
        let wasElevated = elevatedForFullScreen
        elevatedForFullScreen = false
        guard wasElevated || defaults.object(forKey: SettingsKey.dockIcon) != nil,
              !AppRuntime.isIsolated,
              ReviewTrayRoute.active == nil else { return }
        let showDock = defaults.object(forKey: SettingsKey.dockIcon) as? Bool ?? AppVisibilityGuard.dockIconVisibleByDefault
        let target: NSApplication.ActivationPolicy = showDock ? .regular : .accessory
        if NSApp.activationPolicy() != target {
            NSApp.setActivationPolicy(target)
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        fullScreenState.willEnterFullScreen()
        elevateActivationPolicyForFullScreen()
        updateFullScreenButton(isFullScreen: true)
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        fullScreenState.didEnterFullScreen()
        updateFullScreenButton(isFullScreen: true)
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        fullScreenState.didFailToEnterFullScreen()
        updateFullScreenButton(isFullScreen: false)
        restoreActivationPolicyIfNeeded()
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        fullScreenState.willExitFullScreen()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        fullScreenState.didFailToExitFullScreen()
        updateFullScreenButton(isFullScreen: window.styleMask.contains(.fullScreen))
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        fullScreenState.didExitFullScreen()
        updateFullScreenButton(isFullScreen: false)
        restoreActivationPolicyIfNeeded()
        if !AppRuntime.isIsolated,
           let previewWindow = (notification.object as? NSWindow) ?? window,
           previewWindow.isVisible {
            previewWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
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
        fullScreenState.close()
        restoreActivationPolicyIfNeeded()
        fullScreenButton = nil
        preview?.previewItem = nil
        preview?.close()
        window?.contentView = nil
        preview = nil
        window = nil
    }
}

private final class PreviewHostWindow: NSWindow {
    var prepareFullScreen: (() -> Void)?
    var fullScreenState = PreviewWindowStateMachine()

    override func toggleFullScreen(_ sender: Any?) {
        if !styleMask.contains(.fullScreen) {
            if NSApp.activationPolicy() != .regular {
                guard fullScreenState.beginPendingFullScreenEntry() else { return }
                prepareFullScreen?()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self, self.fullScreenState.finishPendingFullScreenEntry() else { return }
                    guard self.isVisible, !self.styleMask.contains(.fullScreen) else { return }
                    self.performSuperToggleFullScreen()
                }
                return
            }
            prepareFullScreen?()
            fullScreenState.beginFullScreenEntry()
        }
        super.toggleFullScreen(sender)
    }

    private func performSuperToggleFullScreen() {
        super.toggleFullScreen(nil)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command, .control],
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            toggleFullScreen(nil)
            return true
        }
        let escapeDisallowed: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        if flags.intersection(escapeDisallowed).isEmpty,
           event.keyCode == 53,
           attachedSheet == nil,
           !(firstResponder is NSTextView) {
            cancelOperation(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        switch fullScreenState.escapeAction() {
        case .cancelPendingFullScreenEntryAndClose:
            fullScreenState.cancelPendingFullScreenEntry()
            performClose(sender)
        case .exitFullScreen:
            toggleFullScreen(sender)
        case .waitForFullScreenExit:
            // Wait for the macOS Space exit animation to settle before closing.
            return
        case .close:
            performClose(sender)
        }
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
