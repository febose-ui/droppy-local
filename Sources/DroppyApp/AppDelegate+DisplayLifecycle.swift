import AppKit
import Combine
import CoreFoundation
import SwiftUI

extension AppDelegate {
    func startDisplaySync() {
        displaySyncStableChecks = 0
        scheduleDisplaySync()
    }

    /// macOS already posts `didChangeScreenParametersNotification`; the timer
    /// is only a bounded recovery pass for displays still settling after launch
    /// or a rebuild. Once the layout has stayed stable for a minute it stops,
    /// leaving no permanent display polling timer in the idle app.
    func scheduleDisplaySync() {
        guard let interval = DisplaySyncSchedule.interval(stableChecks: displaySyncStableChecks) else {
            displaySyncTimer?.invalidate()
            displaySyncTimer = nil
            return
        }
        if let displaySyncTimer, abs(displaySyncTimer.timeInterval - interval) < 0.01 { return }
        displaySyncTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncDisplays() }
        }
        timer.tolerance = DisplaySyncSchedule.tolerance(forInterval: interval)
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.display-sync")
        displaySyncTimer = timer
    }

    func syncDisplays() {
        NotchCover.shared.apply()
        displaySummary.count = NSScreen.screens.count
        // Screen-parameter notifications also fire for changes that don't move
        // any display; rebuilding then would close an open island mid-use.
        if DisplayLayout.current() != panelLayout {
            setupNotchPanels()
            displaySyncStableChecks = 0
        } else {
            displaySyncStableChecks += 1
        }
        scheduleDisplaySync()
    }

    /// "While you were gone": once a minute, how long since the last keyboard
    /// or mouse input. Reads a system counter; needs no permission.
    func startAwayWatch() {
        let timer = Timer(timeInterval: 60, repeats: true) { _ in
            let any = CGEventType(rawValue: ~0) ?? .null
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
            onMain { AgentHub.shared.noteIdle(idle) }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.away-watch")
    }

    /// "Clear history on quit" empties the history file the running copy uses,
    /// so only the copy that owns it may do that.
    static func clearsClipboardOnQuit(ownsSharedState: Bool, clearOnQuit: Bool) -> Bool {
        ownsSharedState && clearOnQuit
    }

    func applicationWillTerminate(_ notification: Notification) {
        if ownsSharedState {
            AgentHub.shared.stopServer()
            store.flushNotes()
        }
        AwakeService.shared.setActive(false)
        AwakeService.shared.setLidClosedActive(false)
        ShortcutCenter.shared.stop()
        LauncherCenter.shared.stop()
        CallMonitor.shared.stop()
        DropletRegistry.shared.stopAll()
        DropletsParityB.stopAll()
        MCPServer.shared.stop()
        if Self.clearsClipboardOnQuit(
            ownsSharedState: ownsSharedState,
            clearOnQuit: SettingsKey.bool(SettingsKey.clearOnQuit, default: false)
        ) {
            ClipboardService.shared.clearAll()
        }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        for monitor in menuOutsideMonitors { NSEvent.removeMonitor(monitor) }
        menuOutsideMonitors.removeAll()
        displaySyncTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        activeNotchPanel?.setExpanded(true)
        return false
    }

    /// The island on the display the pointer is using, or the main display.

}
