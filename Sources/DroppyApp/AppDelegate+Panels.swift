import AppKit
import Combine
import CoreFoundation
import SwiftUI

extension AppDelegate {
    var activeNotchPanel: NotchPanel? {
        let mouse = NSEvent.mouseLocation
        return notchPanels.first { NotchPanel.pointerHolds(mouse, frame: $0.display.frame, margin: 0) }
            ?? notchPanels.first { $0.display == NSScreen.main }
            ?? notchPanels.first
    }

    @objc func openIsland() {
        activeNotchPanel?.setExpanded(true)
    }

    func openAgents() {
        activeNotchPanel?.open(at: .agents)
    }

    @objc func screensChanged() {
        displaySyncStableChecks = 0
        scheduleDisplaySync()
        syncDisplays()
    }

    /// One island per display, rebuilt when displays are added or removed.
    func setupNotchPanels() {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        func panelPhase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("panel-startup-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        for panel in notchPanels {
            panel.orderOut(nil)
            panel.close()
        }
        notchPanels = IslandDisplays.screens().map { NotchPanel(store: store, screen: $0) }
        panelPhase("notch-panel-init")
        panelChoice = IslandDisplays.choice
        notchPanels.forEach { $0.applySettings() }
        panelPhase("notch-apply-settings")
        panelLayout = DisplayLayout.current()
        displaySummary.count = NSScreen.screens.count
        panelPhase("display-layout")
    }

    func setupPanels() {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        func panelPhase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("panel-startup-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        setupNotchPanels()
        panelPhase("notch-panels-total")
    }

    static func makeCommandCenterMenuPanel() -> CommandCenterMenuPanel {
        let panel = CommandCenterMenuPanel(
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
        return panel
    }

    func installMenuContentIfNeeded(_ panel: CommandCenterMenuPanel) {
        guard panel.makeContent == nil else { return }
        let store = self.store
        let displays = displaySummary
        let presentation = panel.presentation
        panel.onEscape = { [weak self] in self?.hideMenu() }
        // Built when the menu opens and dropped when it closes.
        panel.makeContent = { [weak self, weak panel] in NSHostingView(rootView: MenuBarPopupView(
            store: store,
            displays: displays,
            recipeStore: .shared,
            recipeSession: .shared,
            presentation: presentation,
            onShowNotch: { [weak self] in
                self?.hideMenu()
                self?.activeNotchPanel?.setExpanded(true)
            },
            onQuit: {
                NSApp.terminate(nil)
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onBoardHeightChange: { [weak self, weak panel] height in
                guard let self, let panel else { return }
                self.menuBoardHeightChanged(height, panel: panel)
            },
            onOpenDropRecipes: { [weak self] in
                self?.openDropRecipes()
            }
        )) }
    }

    func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: 30)
        item.autosaveName = "DroppyLocalMain"
        item.button?.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: AppIdentity.displayName)
        item.button?.image?.isTemplate = true
        item.button?.toolTip = L10n.s("Droppy Local")
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        statusItem = item
        iconObserver = store.$menuIcon.sink { [weak item] icon in
            item?.button?.image = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: AppIdentity.displayName)
            item?.button?.image?.isTemplate = true
        }
    }

    func setupHotkeys() {
        ShortcutCenter.shared.perform = { [weak self] in self?.performShortcut($0) }
        ShortcutCenter.shared.registerAll()
        if let path = ProcessInfo.processInfo.environment["DROPPY_VALIDATION_LOG"] {
            let center = ShortcutCenter.shared
            let report: [String: Any] = ["bundleID": Bundle.main.bundleIdentifier ?? "", "bundlePath": Bundle.main.bundlePath,
                "loginEnabled": LaunchAtLoginService.shared.isEnabled,
                "hotkeys": center.combos.map { ["action": $0.key.rawValue, "combo": $0.value.display, "refused": center.refused.contains($0.key)] }]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
        }
    }

    /// Arms the scripted open trigger only for an opted-in, non-isolated launch
    /// with a validation log. The Darwin notify callback hops to the main actor
    /// and re-posts locally, so the handler runs on the same thread as a real
    /// Carbon hotkey and calls the exact same `performShortcut` callback.

}
