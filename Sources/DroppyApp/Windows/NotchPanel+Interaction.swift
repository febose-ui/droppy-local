import AppKit
import Combine
import SwiftUI

extension NotchPanel {
    /// `byPointer` is false for the keyboard, the menu and the intro, where the
    /// pointer is somewhere else and mustn't count as having left.
    func setExpanded(_ expanded: Bool, animated: Bool = true, byPointer: Bool = false) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        if expanded {
            let policy = Self.openRevealsHiddenPill(isHiddenByUser: isHiddenByUser, isHiddenForApp: isHiddenForApp)
            if policy.reveal { isHiddenByUser = false }
            guard policy.canOpen else { return }
        }
        guard island.isExpanded != expanded || !isVisible else {
            if expanded {
                if AppRuntime.isIsolated { orderBack(nil) } else { orderFrontRegardless() }
            }
            return
        }

        if expanded { DroppyHaptics.perform(.generic) }

        unmountWorkItem?.cancel()
        unmountWorkItem = nil
        let timing = IslandMotion.panelTiming(baseResponse: SettingsKey.islandSpringResponse, opening: expanded)
        let spring = IslandMotion.panelAnimation(timing: timing, reduceMotion: IslandMotion.systemReduceMotion)
        if expanded {
            // Keyboard/menu opens have no mouse event to wake the idle watch.
            // Hold responsiveness through the morph, then back off on unmount.
            NapGate.shared.hold("notch-\(displayID)", true)
            schedulePointerTimer(every: Self.activePointerInterval)
            NotchFocus.isClosed = false
            waitingForPointerUntil = byPointer ? nil : Date().addingTimeInterval(Self.pointerGrace)
            schedulePointerGraceFollowup()
            withAnimation(spring) {
                island.isPanelMounted = true
                island.isExpanded = true
            }
            // Large before the morph starts; the window itself never animates.
            updateGeometry(animated: false)
            if AppRuntime.isIsolated {
                orderBack(nil)
            } else {
                orderFrontRegardless()
            }
            installOutsideClickMonitor()
            // Opt-in only: a validation log can now time an open against the
            // preceding shortcut without changing normal-launch behaviour.
            ValidationRecorder.islandOpened(display: displayID)
            // A second stop signal once this turn's Core Animation transaction
            // (the first frame of the open) has been committed. A main-queue block
            // can run before that commit in the same run-loop pass, so use a
            // one-shot beforeWaiting observer ordered after Core Animation's
            // commit observer (order 2,000,000). Gated on the log env: a normal
            // launch adds no observer.
            if ValidationRecorder.isEnabled {
                let display = displayID
                let observer = CFRunLoopObserverCreateWithHandler(
                    kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_000_001
                ) { _, _ in
                    ValidationRecorder.islandOpenCommitted(display: display)
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            }
        } else {
            NotchFocus.isClosed = true
            ValidationRecorder.islandCloseStarted(display: displayID)
            cancelPointerFollowups()
            waitingForPointerUntil = nil
            removeOutsideClickMonitor()
            withAnimation(spring) { island.isExpanded = false }
            guard animated else {
                unmountPanel()
                return
            }
            let item = DispatchWorkItem { [weak self] in
                onMain { self?.unmountPanel() }
            }
            unmountWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + timing.unmountDelay, execute: item)
        }
    }

    /// The notch reopens on the shelf, so start from the shelf's height. A stale
    /// taller value would make the first resize look like a tab shrinking, and
    /// leave an invisible area holding the panel open.
    static func restingHeight(shelfEnabled: Bool, current: CGFloat) -> CGFloat {
        shelfEnabled ? ShelfMetrics.windowHeight : current
    }

    /// Room a card just gave up only counts for a moment after the tab change.
    static func vacatedAreaHolds(lastInteraction: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastInteraction) < 1
    }

    func unmountPanel() {
        unmountWorkItem = nil
        if island.isPanelMounted { ValidationRecorder.islandCloseCommitted(display: displayID) }
        island.isPanelMounted = false
        measuredHeight = Self.restingHeight(shelfEnabled: SettingsKey.bool(SettingsKey.shelfEnabled, default: true), current: measuredHeight)
        reportedHeight = measuredHeight
        updateGeometry(animated: false)
        pointerMoved()
    }

    /// Without auto-collapse, or before the pointer arrives, a click elsewhere
    /// is the way out.
    func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.island.isExpanded,
                      !Self.pointerHolds(NSEvent.mouseLocation, frame: self.frame, margin: 0),
                      !self.island.isEditingText else { return }
                if self.waitingForPointerUntil != nil || !SettingsKey.bool(SettingsKey.autoCollapse, default: true) {
                    self.setExpanded(false)
                }
            }
        }
    }

    func removeOutsideClickMonitor() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    /// Opens at a particular place; used by shortcuts and the menu bar.
    /// Revealing a user-hidden pill is handled by `setExpanded(true)`.
    func open(at destination: NotchHUDView.Destination) {
        island.destination = destination
        setExpanded(true)
    }

    func toggle() {
        setExpanded(!island.isExpanded)
    }

    /// Screenshot and Mission Control choices from the Settings window.
    func applySettings() {
        sharingType = SettingsKey.bool(SettingsKey.hideFromScreenshots, default: false) ? .none : .readOnly
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        behavior.insert(SettingsKey.bool(SettingsKey.hideInMissionControl, default: false) ? .transient : .stationary)
        collectionBehavior = behavior
        frontmostAppChanged()
    }

    /// General pane's Hide in apps: invisible and click-through while one of
    /// those apps is in front.
    @objc func frontmostAppChanged() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let hide = SettingsKey.bundleIDs(SettingsKey.hideInApps).contains(front)
        guard hide != isHiddenForApp else { return }
        isHiddenForApp = hide
        if hide, island.isExpanded { setExpanded(false, animated: false) }
        ignoresMouseEvents = hide
        applyHiddenAlpha()
    }

    func applyHiddenAlpha() {
        if AppRuntime.isIsolated {
            if alphaValue != 0 { alphaValue = 0 }
            if !ignoresMouseEvents { ignoresMouseEvents = true }
            return
        }
        let hiddenOnExternal = isHiddenOnExternal
        let target: CGFloat = isHiddenForApp || hiddenOnExternal ? 0 : isHiddenByUser ? 0.01 : 1
        if alphaValue != target { alphaValue = target }
        // Alpha 0 still takes clicks. On an external display the closed pill
        // sits over the top of other windows, so a hidden one must let them through.
        let passes = Self.passesClicksThrough(hiddenForApp: isHiddenForApp, hiddenOnExternal: hiddenOnExternal)
        if ignoresMouseEvents != passes { ignoresMouseEvents = passes }
    }

    /// Hidden for the app or on an external display: nothing is shown, so
    /// nothing should be clickable. Hidden by the user (right-click reveal)
    /// keeps its window, which is why it is not part of this.
    static func passesClicksThrough(hiddenForApp: Bool, hiddenOnExternal: Bool) -> Bool {
        hiddenForApp || hiddenOnExternal
    }

    /// Live Activities pane's "Show on external displays". The built-in screen
    /// always has its island, and so does a Mac with no built-in screen open.
    var isHiddenOnExternal: Bool {
        // A display picked in "Show the island on" always shows it.
        guard IslandDisplays.choice == IslandDisplays.every, CGDisplayIsBuiltin(displayID) == 0,
              NSScreen.screens.contains(where: { screen in
                  ((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value).map { CGDisplayIsBuiltin($0) != 0 } ?? false
              })
        else { return false }
        switch UserDefaults.droppy.string(forKey: SettingsKey.liveExternal) ?? "When active" {
        case "Never": return true
        case "Always": return false
        default:
            // A waiting approval or a working agent counts as busy, so the
            // pill on an external display never hides one.
            let busy = NowPlayingService.shared.isPlaying
                || LiveActivityCenter.shared.isShown(on: display)
                || !AgentHub.shared.pending.isEmpty
                || AgentMonitor.shared.summary != nil
            return !busy && !island.isPanelMounted
                && !NSMouseInRect(NSEvent.mouseLocation, compactHotZone.insetBy(dx: -40, dy: -40), false)
        }
    }

    /// Right-clicking the closed notch does what the General pane says.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !island.isExpanded, SettingsKey.bool(SettingsKey.holdToReveal, default: false) {
            startHold()
        } else if event.type == .leftMouseUp {
            holdWorkItem?.cancel()
            holdWorkItem = nil
        }
        if event.type == .rightMouseDown, !island.isExpanded {
            if isHiddenByUser {
                if SettingsKey.bool(SettingsKey.rightClickReveal, default: true) { isHiddenByUser = false }
                return
            }
            if (UserDefaults.droppy.string(forKey: SettingsKey.rightClickNotch) ?? "Open settings") == "Open settings" {
                NotificationCenter.default.post(name: .droppyOpenSettings, object: nil)
            } else {
                isHiddenByUser = true
            }
            return
        }
        super.sendEvent(event)
    }

    /// Hold to reveal: a press that lasts opens the notch, and brings it back
    /// first if it was hidden.
    func startHold() {
        holdWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, NSEvent.pressedMouseButtons & 1 != 0,
                      Self.pointerHolds(NSEvent.mouseLocation, frame: self.frame, margin: 0) else { return }
                self.setExpanded(true)
            }
        }
        holdWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    // MARK: Layout

    func preferredWidthChanged(_ width: CGFloat) {
        guard abs(width - preferredWidth) > 1 else { return }
        preferredWidth = width
        if island.isExpanded { updateGeometry(animated: false) }
    }

    func contentHeightChanged(_ height: CGFloat) {
        guard abs(height - reportedHeight) > 0.5 else { return }
        reportedHeight = height
        heightWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.island.isPanelMounted else { return }
            self.measuredHeight = height
            self.updateGeometry(animated: false)
        }
        heightWorkItem = workItem
        // Growing comes first so the shape has room to spring into. Shrinking
        // waits for it, or the window would cut the shape off mid-animation.
        let delay = height < measuredHeight ? SettingsKey.islandSpringResponse : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func scheduleCompactWingGraceEnd() {
        let delay = max(0, compactWingGraceUntil.timeIntervalSinceNow)
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.island.isPanelMounted else { return }
                self.updateGeometry(animated: true)
            }
        }
        compactWingGraceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

}
