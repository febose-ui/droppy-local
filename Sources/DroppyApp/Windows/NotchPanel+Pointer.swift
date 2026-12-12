import AppKit
import Combine
import SwiftUI

/// Following the pointer at the notch: hover to open, leave to close.
extension NotchPanel {
    // MARK: Pointer

    /// Far from the notch the pointer is followed by its move events; this slow
    /// tick only catches anything they miss. Near it, or with the island open,
    /// the fast tick runs the hover dwell and auto-collapse.
    static let idlePointerInterval: TimeInterval = 30
    static let activePointerInterval: TimeInterval = 0.04
    static let pointerGrace: TimeInterval = 5
    /// A short rest on the notch, so brushing past doesn't flash it open.
    static let hoverDwell: TimeInterval = 0.12

    func schedulePointerTimer(every interval: TimeInterval) {
        guard interval != pointerInterval else { return }
        pointerInterval = interval
        pointerTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pointerMoved() }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.notch.pointer")
        pointerTimer = timer
    }

    /// Mouse moves anywhere (global) and over our own windows (local). Neither
    /// needs Accessibility permission, unlike key monitors.
    func installPointerMonitors() {
        guard !AppRuntime.isIsolated else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.pointerEvent()
        }) { pointerMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.pointerEvent()
            return event
        }) { pointerMonitors.append(local) }
    }

    /// Moves arrive at the display's refresh rate; one check per frame is plenty.
    func pointerEvent() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPointerEvent >= 1.0 / 60 else { return }
        lastPointerEvent = now
        pointerMoved()
    }

    /// The closed pill on this display, whatever size the window is right now.
    var compactHotZone: NSRect {
        compactHotZone(for: NotchDetector.geometry(for: display))
    }

    private func compactHotZone(for geometry: NotchGeometry) -> NSRect {
        let size = island.compactSize
        return NSRect(x: geometry.compactFrame.midX - size.width / 2, y: geometry.compactFrame.maxY - size.height,
                      width: size.width, height: size.height).insetBy(dx: -6, dy: -5)
    }

    func pointerMoved() {
        guard !AppRuntime.isIsolated else { return }
        if IslandMenuTracking.shared.isTracking {
            hoverStartedAt = nil
            collapseWorkItem?.cancel()
            collapseWorkItem = nil
            return
        }
        guard !isHiddenByUser, !isHiddenForApp else {
            schedulePointerTimer(every: Self.idlePointerInterval)
            NapGate.shared.hold(napGateKey, false)
            return
        }
        if !isBuiltinDisplay { applyHiddenAlpha() }

        let mouse = NSEvent.mouseLocation
        let screenFrame = display.frame

        // Fast-path reject for closed panels when the pointer is far below the top
        // band or on another monitor — skips AppKit NotchDetector geometry queries
        // on >95% of mouse moves across the screen.
        if !island.isPanelMounted && !island.isExpanded {
            let inTopBand = mouse.x >= screenFrame.minX - 20
                && mouse.x <= screenFrame.maxX + 20
                && mouse.y >= screenFrame.maxY - 120
                && mouse.y <= screenFrame.maxY + 20
            if !inTopBand {
                hoverStartedAt = nil
                schedulePointerTimer(every: Self.idlePointerInterval)
                NapGate.shared.hold(napGateKey, false)
                return
            }
        }

        // Sample geometry once per tick and reuse for hot-zone, top-band, and wing checks.
        let currentGeometry = NotchDetector.geometry(for: display)
        let hotZone = compactHotZone(for: currentGeometry)
        // `contains` leaves out a rect's top and right edges: a pointer parked
        // at the very top of the screen read as far, kept the 30s tick and
        // never finished its hover dwell.
        let isNear = island.isPanelMounted || Self.pointerHolds(mouse, frame: hotZone, margin: 20)
        schedulePointerTimer(every: isNear ? Self.activePointerInterval : Self.idlePointerInterval)
        NapGate.shared.hold(napGateKey, isNear)

        if island.isExpanded && island.isEditingText && isKeyWindow {
            collapseWorkItem?.cancel()
            collapseWorkItem = nil
            return
        }

        if island.isExpanded {
            let now = Date()
            // Stay open if the pointer is inside the card, or in the area the card
            // just vacated by shrinking (a tab switch shouldn't close it).
            if Self.pointerHolds(mouse, frame: frame)
                || Self.vacatedAreaContains(mouse, guardFrame: guardFrame,
                                            lastInteraction: island.lastInteraction, now: now) {
                waitingForPointerUntil = nil
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                return
            }
            if let until = waitingForPointerUntil {
                if now < until { return }
                waitingForPointerUntil = nil
            }
            if now.timeIntervalSince(island.lastInteraction) > 0.4,
               SettingsKey.bool(SettingsKey.autoCollapse, default: true) {
                scheduleCollapse()
            }
            return
        }

        // Closed. The window can still be large while it finishes closing, so
        // only the pill's own area counts. The hot zone reaches the display's
        // top edge, which `NSRect.contains` leaves out — the inclusive test
        // keeps a pointer pushed against the top able to hover the island open.
        guard Self.pointerHolds(mouse, frame: screenFrame, margin: 0),
              Self.pointerHolds(mouse, frame: hotZone, margin: 0),
              NotchDetector.isPointerAtTop(
                  mouse: mouse,
                  screenFrame: screenFrame,
                  visibleFrame: display.visibleFrame,
                  hasPhysicalNotch: currentGeometry.hasPhysicalNotch,
                  compactFrame: currentGeometry.compactFrame,
                  pillWidth: island.compactSize.width
              ) else {
            hoverStartedAt = nil
            return
        }

        // Agent actions are an interactive control, not a hover-open target.
        // Leave enough time to reach the disclosure instead of replacing it
        // with the expanded panel after the normal 120ms dwell.
        // Same condition the pill uses to put agents on the left wing
        // (`IslandCompactPill.agentsLead`): music and charging move aside for
        // working agents, so they must not switch the dead zone off.
        if SettingsKey.bool(SettingsKey.liveAgents, default: true), AgentMonitor.shared.summary != nil,
           AgentHub.shared.pending.isEmpty,
           !LiveActivityCenter.shared.isShown(on: display) {
            let size = island.compactSize
            let wing = max(0, (size.width - currentGeometry.compactFrame.width) / 2)
            let control = NSRect(x: currentGeometry.compactFrame.midX - size.width / 2,
                                 y: currentGeometry.compactFrame.maxY - size.height, width: wing, height: size.height)
            if Self.pointerHolds(mouse, frame: control, margin: 0) {
                hoverStartedAt = nil
                return
            }
        }

        // The screenshot HUD sits where the pill was; resting on its buttons
        // must not open the island underneath them.
        guard store.hoverToExpand, !ScreenshotMonitorService.shared.isHUDVisible else { return }

        let now = Date()
        if let hoverStartedAt {
            if now.timeIntervalSince(hoverStartedAt) >= Self.hoverDwell {
                self.hoverStartedAt = nil
                setExpanded(true, byPointer: true)
            }
        } else {
            hoverStartedAt = now
        }
    }

    /// Room around the open island that still counts as on it, so a pointer
    /// that wobbles just past an edge while moving between controls stays put.
    nonisolated static let leaveMargin: CGFloat = 14
    /// Collapse delay when the Shelf pane's slider was never moved.
    static let defaultCollapseDelay: TimeInterval = 0.5

    /// Inclusive on every edge: `NSRect.contains` leaves out the top edge, and
    /// a pointer pushed against the top of the screen sits exactly there, so
    /// the island closed under it and the pill reopened it, over and over.
    /// `NSMouseInRect` also excludes a rect's bottom and right edges, so
    /// screen picks use this too. Pure, so any actor can call it.
    nonisolated static func pointerHolds(_ mouse: NSPoint, frame: NSRect, margin: CGFloat = leaveMargin) -> Bool {
        let area = frame.standardized.insetBy(dx: -margin, dy: -margin)
        guard !area.isNull else { return false }
        return mouse.x >= area.minX && mouse.x <= area.maxX && mouse.y >= area.minY && mouse.y <= area.maxY
    }

    /// The area a shrinking card just vacated counts as inside for a second,
    /// through the same inclusive `pointerHolds` — at the top of the screen
    /// the pointer sits exactly on the vacated frame's top edge, which
    /// `NSRect.contains` excluded, so the island closed under a still
    /// pointer.
    static func vacatedAreaContains(_ mouse: NSPoint, guardFrame: NSRect?,
                                    lastInteraction: Date, now: Date) -> Bool {
        guard let guardFrame, pointerHolds(mouse, frame: guardFrame) else { return false }
        return vacatedAreaHolds(lastInteraction: lastInteraction, now: now)
    }

    func scheduleCollapse() {
        guard collapseWorkItem == nil else { return }
        let delay = SettingsKey.double(SettingsKey.collapseDelay, default: Self.defaultCollapseDelay)
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.collapseWorkItem = nil
                guard !IslandMenuTracking.shared.isTracking, !(self.island.isEditingText && self.isKeyWindow) else { return }
                // Came back during the delay: stay open.
                guard !Self.pointerHolds(NSEvent.mouseLocation, frame: self.frame) else { return }
                self.setExpanded(false)
            }
        }
        collapseWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }
}
