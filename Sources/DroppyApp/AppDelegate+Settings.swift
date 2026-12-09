import AppKit
import Combine
import CoreFoundation
import SwiftUI

extension AppDelegate {
    /// Pushes the Settings window's choices onto the live app.
    func applySettings(includeServiceSettings: Bool = true) {
        if IslandDisplays.choice != panelChoice, !notchPanels.isEmpty { setupNotchPanels() }
        AgentMonitor.shared.settingsChanged()
        basket?.applySettings()
        NotchCover.shared.apply()
        LyricsService.shared.settingsChanged()
        if includeServiceSettings { applyServiceSettings() }
        applyClipboardStatusItem()
        // Setting isVisible writes to defaults itself, which would land back here.
        let visibility = AppVisibilityGuard.resolved(
            menuBar: SettingsKey.bool(SettingsKey.menuBarIcon, default: true),
            dock: SettingsKey.bool(SettingsKey.dockIcon, default: AppVisibilityGuard.dockIconVisibleByDefault)
        )
        if visibility.repaired {
            UserDefaults.droppy.set(true, forKey: SettingsKey.menuBarIcon)
        }
        if statusItem?.isVisible != visibility.menuBar {
            statusItem?.isVisible = visibility.menuBar
            agentMenuBarItem.refreshPresentation()
        }
        if appliedDockIcon != visibility.dock,
           ReviewTrayRoute.active == nil,
           !FilePreviewWindow.shared.isFullScreen {
            appliedDockIcon = visibility.dock
            NSApp.setActivationPolicy(visibility.dock ? .regular : .accessory)
        }
        notchPanels.forEach { $0.applySettings() }
    }

    /// Settings for services that are not needed to construct the first
    /// island frame. Preference changes still apply them immediately; only
    /// the initial launch defers this once.
    func applyServiceSettings() {
        ClipboardSync.shared.apply()
        ScreenshotMonitorService.shared.applySettings()
        TrackedFolders.shared.applySettings()
        ShortcutCenter.shared.reloadIfChanged()
    }

    @objc func openSettings(_ sender: Any? = nil) {
        hideMenu()
        settingsWindow.show((sender as? Notification)?.object as? SettingsRoute)
    }

    @objc func openDropRecipes() {
        hideMenu()
        DropRecipesWindowController.shared.show()
    }

    /// Key equivalents for the Settings window, including paste in its search
    /// fields; an accessory app has none of these by default.
    func setupMainMenu() {
        let main = NSMenu()
        if #available(macOS 15.2, *) { main.automaticallyInsertsWritingToolsItems = false }
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            if #available(macOS 15.2, *) { menu.automaticallyInsertsWritingToolsItems = false }
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        let settings = NSMenuItem(title: L10n.s("Settings…"), action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.target = self
        submenu(AppIdentity.displayName, [settings, .separator(), NSMenuItem(title: L10n.f("Quit %@", AppIdentity.displayName), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")])
        submenu(L10n.s("File"), [NSMenuItem(title: L10n.s("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")])
        submenu(L10n.s("Edit"), [
            NSMenuItem(title: L10n.s("Undo"), action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: L10n.s("Redo"), action: Selector(("redo:")), keyEquivalent: "Z"),
            .separator(),
            NSMenuItem(title: L10n.s("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: L10n.s("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: L10n.s("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: L10n.s("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        let fullScreen = NSMenuItem(title: L10n.s("Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        submenu(L10n.s("View"), [
            NSMenuItem(title: L10n.s("Toggle Sidebar"), action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s"),
            fullScreen,
        ])
        submenu(L10n.s("Window"), [NSMenuItem(title: L10n.s("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"), NSMenuItem(title: L10n.s("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")])
        submenu(L10n.s("Help"), HelpMenuPlan.makeItems(target: self))
        NSApp.mainMenu = main
    }

    @objc func openKeyboardShortcuts(_ sender: Any? = nil) {
        openSettingsRoute(.shortcuts)
    }

    @objc func openTroubleshooting(_ sender: Any? = nil) {
        openSettingsRoute(.about)
    }

    @objc func showWhatsNewFromMenu(_ sender: Any? = nil) {
        WhatsNewWindowController.shared.showCurrentVersion()
    }

    func openSettingsRoute(_ route: SettingsRoute) {
        hideMenu()
        settingsWindow.show(route)
    }

    func showIntroIfNeeded() {
        guard IntroCenter.shouldShow() else { return }
        IntroCenter.markShown()
        showIntro()
    }

    func showIntro() {
        IntroWindowController.shared.show(
            openIsland: { [weak self] in self?.activeNotchPanel?.setExpanded(true) },
            openSettings: { [weak self] in self?.openSettingsRoute(.general) }
        )
    }

    /// Displays can arrive late or be rearranged without a notification we see.
    /// Reconcile the island set every few seconds so every screen always has one.

}
