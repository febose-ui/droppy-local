import AppKit
import Combine
import CoreFoundation
import SwiftUI

extension AppDelegate {
    func showMenu(_ menuPanel: CommandCenterMenuPanel) {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return }
        installMenuContentIfNeeded(menuPanel)
        menuDismissalGeneration &+= 1
        menuPanel.presentation.isDismissing = false
        let wasMounted = menuPanel.isContentMounted
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        menuPanel.mountContent()
        let size = NSSize(width: 360, height: ceil(menuPanel.contentView?.fittingSize.height ?? 510))
        menuContentResizeGeneration &+= 1
        if !wasMounted {
            let configuration = CommandCenterConfiguration.load()
            let initialBoardHeight = CommandCenterMetrics.boardHeight(
                tileCount: configuration.tiles(on: .playback).count,
                layout: configuration.layout
            )
            menuContentOverhead = MenuContentResize.overhead(windowHeight: size.height, boardHeight: initialBoardHeight)
        }
        let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let x = min(max(buttonRect.midX - size.width / 2, screen.visibleFrame.minX + 10), screen.visibleFrame.maxX - size.width - 10)
        let y = max(screen.visibleFrame.minY + 10, buttonRect.minY - size.height - 8)
        let finalFrame = NSRect(origin: NSPoint(x: x, y: y), size: size)
        // The window is final-sized before it appears. MenuBarPopupView scales
        // and fades its SwiftUI content inside it, so presentation never forces
        // a full-window layout pass on every frame the way the old animated
        // window resize did.
        menuPanel.alphaValue = 1
        menuPanel.setFrame(finalFrame, display: false)
        menuPanel.makeKeyAndOrderFront(nil)
        if wasMounted {
            // A mid-dismissal reopen already has a view tree, so there is no
            // `onAppear` to drive it. Start the reversal only once the panel is
            // visible again; otherwise the first frames are spent offscreen.
            withAnimation(IslandMotion.menuPresentationAnimation(reduceMotion: IslandMotion.systemReduceMotion)) {
                menuPanel.presentation.presented = true
            }
        }

        if menuOutsideMonitors.isEmpty {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            var monitors: [Any] = []
            if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
                Task { @MainActor in self?.hideMenu() }
            }) {
                monitors.append(global)
            }
            // A global monitor never sees clicks inside Droppy itself. The
            // local one closes the menu when the owner clicks the island or
            // Settings, while preserving clicks on the menu panel.
            if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self, weak menuPanel] event in
                if let menuPanel, MenuOutsideClick.shouldHide(eventWindow: event.window, menuWindow: menuPanel) {
                    Task { @MainActor in self?.hideMenu() }
                }
                return event
            }) {
                monitors.append(local)
            }
            menuOutsideMonitors = monitors
        }
    }

    func menuBoardHeightChanged(_ boardHeight: CGFloat, panel: CommandCenterMenuPanel) {
        guard panel.isVisible else { return }
        if menuContentOverhead == nil {
            menuContentOverhead = MenuContentResize.overhead(windowHeight: panel.frame.height, boardHeight: boardHeight)
        }
        guard let overhead = menuContentOverhead else { return }
        let targetHeight = MenuContentResize.targetHeight(overhead: overhead, boardHeight: boardHeight)
        guard abs(targetHeight - panel.frame.height) > 0.5 else { return }

        let reduceMotion = IslandMotion.systemReduceMotion
        let delay = MenuContentResize.resizeDelay(
            targetHeight: targetHeight,
            currentHeight: panel.frame.height,
            reduceMotion: reduceMotion
        )
        let screenMinimumY = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.minY
        let minimumY = (screenMinimumY ?? 0) + 10
        // A real board-height change supersedes any pending shrink even when the
        // new target already matches the window (for example large → small →
        // large again before the first delayed shrink lands).
        menuContentResizeGeneration &+= 1
        let generation = menuContentResizeGeneration

        let targetFrame = MenuContentResize.framePreservingTop(
            currentFrame: panel.frame,
            targetHeight: targetHeight,
            minimumY: minimumY
        )
        guard targetFrame.height != panel.frame.height else { return }

        if delay == 0 {
            panel.setFrame(targetFrame, display: false)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak panel] in
                guard let self, let panel, panel.isVisible,
                      self.menuContentResizeGeneration == generation else { return }
                panel.setFrame(targetFrame, display: false)
            }
        }
    }

    func hideMenu() {
        menuContentResizeGeneration &+= 1
        for monitor in menuOutsideMonitors { NSEvent.removeMonitor(monitor) }
        menuOutsideMonitors.removeAll()
        menuDismissalGeneration &+= 1
        let generation = menuDismissalGeneration
        optionalPanels.hideMenuIfPresent { panel in
            let plan = MenuDismissalPlan.make(isVisible: panel.isVisible, isDismissing: panel.presentation.isDismissing)
            guard plan.schedulesCompletion else { return }
            let reduceMotion = IslandMotion.systemReduceMotion
            let duration = IslandMotion.menuDismissalUnmountDelay(reduceMotion: reduceMotion)
            if plan.beginsMorph {
                panel.presentation.isDismissing = true
                withAnimation(IslandMotion.menuDismissalAnimation(reduceMotion: reduceMotion)) {
                    panel.presentation.presented = false
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak panel] in
                guard let self, let panel, self.menuDismissalGeneration == generation else { return }
                panel.orderOut(nil)
                panel.presentation.isDismissing = false
            }
        }
    }

}
