import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Notch-only app: one island per display, a menu bar item for preferences,
/// and the floating player. There is deliberately no application window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = DroppyStore()
    private var statusItem: NSStatusItem?
    private var iconObserver: AnyCancellable?
    private var notchPanels: [NotchPanel] = []
    private var floatingPlayerPanel: FloatingPlayerPanel?
    private var menuPanel: NSPanel?
    private let hotKeys = HotKeyCenter()
    /// Display IDs and frames the current islands were built for.
    private var panelLayout: [DisplayLayout] = []
    private var menuOutsideMonitor: Any?
    private var displaySyncTimer: Timer?
    private let displaySummary = DisplaySummary()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One island per Mac: a second copy would stack panels on the notch.
        if let identifier = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)
        setupPanels()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(openIsland),
            name: .droppyOpenNotch,
            object: nil
        )
        setupStatusItem()
        setupHotkeys()
        startDisplaySync()
        showIntroIfNeeded()
    }

    private func showIntroIfNeeded() {
        let key = "didShowIntro"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        activeNotchPanel?.setExpanded(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            // Leave it open if the user is already using it.
            guard let panel = self?.activeNotchPanel,
                  !panel.frame.contains(NSEvent.mouseLocation),
                  !panel.island.isEditingNotes else { return }
            panel.setExpanded(false)
        }
    }

    /// Displays can arrive late or be rearranged without a notification we see.
    /// Reconcile the island set every few seconds so every screen always has one.
    private func startDisplaySync() {
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncDisplays() }
        }
        RunLoop.main.add(timer, forMode: .common)
        displaySyncTimer = timer
    }

    private func syncDisplays() {
        displaySummary.count = NSScreen.screens.count
        // Screen-parameter notifications also fire for changes that don't move
        // any display; rebuilding then would close an open island mid-use.
        if DisplayLayout.current() != panelLayout {
            setupNotchPanels()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AwakeService.shared.setActive(false)
        hotKeys.unregisterAll()
        if let menuOutsideMonitor { NSEvent.removeMonitor(menuOutsideMonitor) }
        displaySyncTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        activeNotchPanel?.setExpanded(true)
        return false
    }

    /// The island on the display the pointer is using, or the main display.
    private var activeNotchPanel: NotchPanel? {
        let mouse = NSEvent.mouseLocation
        return notchPanels.first { NSMouseInRect(mouse, $0.display.frame, false) }
            ?? notchPanels.first { $0.display == NSScreen.main }
            ?? notchPanels.first
    }

    @objc private func openIsland() {
        activeNotchPanel?.setExpanded(true)
    }

    @objc private func screensChanged() {
        syncDisplays()
    }

    /// One island per display, rebuilt when displays are added or removed.
    private func setupNotchPanels() {
        for panel in notchPanels {
            panel.orderOut(nil)
            panel.close()
        }
        notchPanels = NSScreen.screens.map { NotchPanel(store: store, screen: $0) }
        panelLayout = DisplayLayout.current()
        displaySummary.count = NSScreen.screens.count
    }

    private func setupPanels() {
        setupNotchPanels()
        floatingPlayerPanel = FloatingPlayerPanel()

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 510),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isFloatingPanel = true
        // isFloatingPanel resets the level, so set it afterwards.
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: MenuBarPopupView(
            store: store,
            displays: displaySummary,
            onShowNotch: { [weak self] in
                self?.hideMenu()
                self?.activeNotchPanel?.setExpanded(true)
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        ))
        menuPanel = panel
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: 30)
        item.button?.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Droppy")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "Droppy · ⇧⌘D"
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        statusItem = item
        iconObserver = store.$menuIcon.sink { [weak item] icon in
            item?.button?.image = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: "Droppy")
            item?.button?.image?.isTemplate = true
        }
    }

    private func setupHotkeys() {
        let modifiers = cmdKey | shiftKey
        hotKeys.register(keyCode: kVK_ANSI_D, modifiers: modifiers) { [weak self] in
            self?.activeNotchPanel?.toggle()
        }
        hotKeys.register(keyCode: kVK_ANSI_P, modifiers: modifiers) { [weak self] in
            self?.floatingPlayerPanel?.toggle()
        }
    }

    @objc private func statusItemClicked() {
        guard let menuPanel else { return }
        if menuPanel.isVisible {
            hideMenu()
            return
        }
        showMenu()
    }

    private func showMenu() {
        guard let menuPanel, let button = statusItem?.button, let buttonWindow = button.window else { return }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = NSSize(width: 360, height: ceil(menuPanel.contentView?.fittingSize.height ?? 510))
        let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let x = min(max(buttonRect.midX - size.width / 2, screen.visibleFrame.minX + 10), screen.visibleFrame.maxX - size.width - 10)
        let y = max(screen.visibleFrame.minY + 10, buttonRect.minY - size.height - 8)
        menuPanel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        menuPanel.makeKeyAndOrderFront(nil)

        if menuOutsideMonitor == nil {
            menuOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.hideMenu() }
            }
        }
    }

    private func hideMenu() {
        menuPanel?.orderOut(nil)
        if let menuOutsideMonitor {
            NSEvent.removeMonitor(menuOutsideMonitor)
            self.menuOutsideMonitor = nil
        }
    }
}


extension Notification.Name {
    static let droppyOpenNotch = Notification.Name("droppy.openNotch")
}

/// One display as the islands see it; a change in either value needs a rebuild.
struct DisplayLayout: Equatable {
    let id: CGDirectDisplayID
    let frame: NSRect

    @MainActor
    static func current() -> [DisplayLayout] {
        NSScreen.screens.map { screen in
            DisplayLayout(
                id: (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                frame: screen.frame
            )
        }
    }
}
