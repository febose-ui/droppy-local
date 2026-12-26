import AppKit
import Combine
import CoreFoundation
import SwiftUI

extension AppDelegate {
    func installOpenProbe() {
        guard OpenLatencyProbe.isEnabled(
            isolated: AppRuntime.isIsolated,
            environment: ProcessInfo.processInfo.environment
        ) else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                onMain { NotificationCenter.default.post(name: .droppyProbeOpenIsland, object: nil) }
            },
            OpenLatencyProbe.notificationName as CFString,
            nil,
            .deliverImmediately
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(probeOpenIsland),
            name: .droppyProbeOpenIsland,
            object: nil
        )
    }

    @objc func probeOpenIsland() {
        ValidationRecorder.openTrigger(sequence: probeSequence)
        probeSequence += 1
        // The same callback the ⇧⌘D hotkey uses; no shortcut key is pressed.
        performShortcut(.toggleIsland)
    }

    /// Isolated-review-only page probe. The Darwin notification carries no
    /// payload; the destination is read back from a small file inside the
    /// isolated root and must be one of `NotchHUDView.Tab`'s fixed raw values.
    func installPageProbe() {
        guard PageSwitchProbe.isEnabled(
            isolated: AppRuntime.isIsolated,
            environment: ProcessInfo.processInfo.environment
        ) else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                onMain { NotificationCenter.default.post(name: .droppyProbePageSwitch, object: nil) }
            },
            PageSwitchProbe.notificationName as CFString,
            nil,
            .deliverImmediately
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(probePageSwitch),
            name: .droppyProbePageSwitch,
            object: nil
        )
    }

    @objc func probePageSwitch() {
        guard let review = AppRuntime.review,
              let target = PageSwitchProbe.target(in: review.root),
              let panel = activeNotchPanel else { return }
        ValidationRecorder.pageSwitchTrigger(sequence: probeSequence, target: target.rawValue)
        probeSequence += 1
        // The probe measures page switching, not opening. While the panel is
        // already expanded, setting the destination directly keeps each step a
        // pure tab change; `open(at:)` would re-run the whole open path in the
        // offscreen review harness and flood the measurement with morph work.
        if panel.island.isExpanded {
            panel.island.destination = .page(target)
        } else {
            panel.open(at: .page(target))
        }
    }

    /// Isolated-review-only runtime energy probe. The notification is only a
    /// wake-up; the allowlisted action itself is read from the isolated root.
    func installRuntimeEnergyProbe() {
        guard RuntimeEnergyProbe.isEnabled(
            isolated: AppRuntime.isIsolated,
            environment: ProcessInfo.processInfo.environment
        ) else { return }
        MainRunLoopActivityProbe.shared.start()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                onMain { NotificationCenter.default.post(name: .droppyProbeRuntimeEnergy, object: nil) }
            },
            RuntimeEnergyProbe.notificationName as CFString,
            nil,
            .deliverImmediately
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(probeRuntimeEnergy),
            name: .droppyProbeRuntimeEnergy,
            object: nil
        )
    }

    @objc func probeRuntimeEnergy() {
        guard let review = AppRuntime.review,
              let data = try? Data(contentsOf: RuntimeEnergyProbe.actionURL(root: review.root)),
              let raw = String(data: data, encoding: .utf8),
              let action = RuntimeEnergyProbe.action(from: raw) else { return }
        ValidationRecorder.event(RuntimeEnergyProbe.actionEvent, fields: ["action": action.logName])
        switch action {
        case .reset:
            MainRunLoopActivityProbe.shared.reset()
        case .snapshot(let state):
            MainRunLoopActivityProbe.shared.snapshot(state: state)
        case .collapse:
            activeNotchPanel?.setExpanded(false)
        case .page(let tab):
            guard let panel = activeNotchPanel else { return }
            if panel.island.isExpanded {
                panel.island.destination = .page(tab)
            } else {
                panel.open(at: .page(tab))
            }
        case .presentBasket:
            basket?.presentFromNotch()
        case .dismissBasket:
            basket?.putAway()
        case .openSettings:
            let window = settingsWindow.prepareWindow()
            presentOffscreenForProbe(window)
        case .closeSettings:
            settingsWindow.close()
        case .openIntro:
            let panel = IntroWindowController.shared.prepare(openIsland: {}, openSettings: {})
            presentOffscreenForProbe(panel)
        case .closeIntro:
            IntroWindowController.shared.close()
        case .openWhatsNew:
            let panel = WhatsNewWindowController.shared.prepare(version: "runtime-probe+1")
            presentOffscreenForProbe(panel)
        case .closeWhatsNew:
            WhatsNewWindowController.shared.close()
        case .openLockPlayer:
            let panel = NowPlayingLockWindowController.shared.preparePanel()
            presentOffscreenForProbe(panel)
        case .closeLockPlayer:
            NowPlayingLockWindowController.shared.hide()
        case .openTransform:
            guard let review = AppRuntime.review,
                  let panel = TransformWindowController.shared.prepare([RuntimeEnergyProbe.ensureTransformFixture(root: review.root)]) else { return }
            presentOffscreenForProbe(panel)
        case .closeTransform:
            TransformWindowController.shared.close()
        case .openFloatingPlayer:
            let panel = optionalPanels.floatingPanelForUse()
            presentOffscreenForProbe(panel)
        case .closeFloatingPlayer:
            optionalPanels.floatingPanel?.orderOut(nil)
        case .openLauncher:
            LauncherCenter.shared.presentOffscreenForRuntimeProbe()
        case .closeLauncher:
            LauncherCenter.shared.close()
        case .openCommandCenter:
            let panel = optionalPanels.menuPanelForUse()
            installMenuContentIfNeeded(panel)
            presentOffscreenForProbe(panel)
        case .closeCommandCenter:
            optionalPanels.menuPanel?.orderOut(nil)
        }
    }

    /// Keeps every isolated runtime-probe window transparent, click-through,
    /// shadow-free, offscreen, and ordered behind other windows so automated
    /// probes never flash visibly or steal focus on the owner's display.
    private func presentOffscreenForProbe(_ window: NSWindow) {
        window.alphaValue = 0
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
    }

    /// `droppy-local:` URLs from Shortcuts, Alfred or the command line. The
    /// router validates every command; nothing here opens arbitrary files or
    /// runs arbitrary code.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch DroppyURLRouter.parse(url) {
            case .success(let command):
                onMain { DroppyURLActionHandler.shared.handle(command) }
            case .failure:
                break
            }
        }
    }

    func performShortcut(_ action: ShortcutAction) {
        ValidationRecorder.event("shortcut", fields: ["action": action.rawValue])
        switch action {
        case .toggleIsland: activeNotchPanel?.toggle()
        case .shelfNowPlaying: activeNotchPanel?.open(at: .shelf(.nowPlaying))
        case .floatingPlayer: optionalPanels.floatingPanelForUse().toggle()
        case .lockNowPlaying: NowPlayingLockWindowController.shared.toggle()
        case .callBasket: basket?.callToPointer()
        case .closeBaskets: basket?.putAway()
        case .newBasket: basket?.newAtPointer()
        case .gatherBaskets: basket?.gatherAtPointer()
        case .openClipboard: activeNotchPanel?.open(at: .clipboard)
        case .pauseClipboard: ClipboardService.shared.isPaused.toggle()
        case .clearClipboard: ClipboardService.shared.clearAll()
        case .newNote: activeNotchPanel?.open(at: .newNote)
        }
    }

    /// Clipboard pane's "Menu bar" location.
    func applyClipboardStatusItem() {
        let wanted = SettingsKey.bool(SettingsKey.clipboardMenuBar, default: false)
        if wanted, clipboardStatusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: L10n.s("Clipboard"))
            item.button?.image?.isTemplate = true
            item.button?.target = self
            item.button?.action = #selector(clipboardItemClicked)
            clipboardStatusItem = item
        } else if !wanted, let item = clipboardStatusItem {
            NSStatusBar.system.removeStatusItem(item)
            clipboardStatusItem = nil
        }
    }

    @objc func clipboardItemClicked() {
        activeNotchPanel?.open(at: .clipboard)
    }

    @objc func statusItemClicked() {
        switch optionalPanels.menuRequest() {
        case .hide:
            hideMenu()
        case .show(let panel):
            showMenu(panel)
        }
    }

}
