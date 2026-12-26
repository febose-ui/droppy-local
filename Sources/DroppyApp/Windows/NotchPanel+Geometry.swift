import AppKit
import SwiftUI

extension NotchPanel {
    func updateGeometry(animated: Bool) {
        var phaseBegan = ProcessInfo.processInfo.systemUptime
        func geometryPhase(_ name: String) {
            guard ValidationRecorder.isEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            ValidationRecorder.event("notch-geometry-phase", fields: [
                "phase": name,
                "milliseconds": String((now - phaseBegan) * 1000),
            ])
            phaseBegan = now
        }
        let geometry = NotchDetector.geometry(for: display)
        geometryPhase("detector")
        self.geometry = geometry
        if screenModel.screen !== display { screenModel.screen = display }

        let isCompact = !island.isPanelMounted
        var targetFrame = isCompact ? geometry.compactFrame : geometry.expandedFrame

        // Hug the content: height comes from the measured SwiftUI card.
        if !isCompact {
            let width = min(geometry.expandedFrame.width, preferredWidth)
            let height = measuredHeight > 0
                ? min(geometry.expandedFrame.height, measuredHeight + 2)
                : geometry.expandedFrame.height
            targetFrame = NSRect(
                x: geometry.expandedFrame.midX - width / 2,
                y: geometry.expandedFrame.maxY - height,
                width: width,
                height: height
            )
        }

        // The compact pill always reaches past the notch so its content can sit on
        // either side of the camera housing, rather than underneath it.
        let extra = store.compactExtraWidth(hasPhysicalNotch: geometry.hasPhysicalNotch, isPlaying: NowPlayingService.shared.isPlaying, isLive: LiveActivityCenter.shared.isShown(on: display), agentsWorking: AgentMonitor.shared.summary != nil && SettingsKey.bool(SettingsKey.liveAgents, default: true), approvalPending: !AgentHub.shared.pending.isEmpty)
        geometryPhase("service-extra")
        // Once the pill has measured its wings it hugs them; the fixed
        // allowance only covers the first frame.
        let wing = CompactWingSettling.width(
            measured: island.compactWing,
            fallback: extra / 2,
            launchFloor: compactWingLaunchFloor,
            inGrace: Date() < compactWingGraceUntil
        )
        let pillSize = CGSize(width: geometry.compactFrame.width + wing * 2,
                              height: geometry.compactFrame.height)
        if island.compactSize != pillSize { island.compactSize = pillSize }

        if isCompact, ScreenshotMonitorService.shared.isHUDVisible {
            let topInset = geometry.hasPhysicalNotch ? max(30, geometry.compactFrame.height) : 12
            let size = NSSize(width: Self.screenshotHUDSize.width, height: topInset + Self.screenshotHUDSize.height)
            targetFrame = NSRect(
                x: targetFrame.midX - size.width / 2,
                y: targetFrame.maxY - size.height,
                width: size.width,
                height: size.height
            )
        } else if isCompact {
            targetFrame = Self.compactFrame(baseFrame: geometry.compactFrame, wing: wing, isolated: false)
        }

        if AppRuntime.isIsolated { targetFrame.origin = NSPoint(x: -10000, y: -10000) }
        if ValidationRecorder.isEnabled {
            ValidationRecorder.event("notch-geometry-target", fields: [
                "frame": NSStringFromRect(frame),
                "target": NSStringFromRect(targetFrame),
                "compact": isCompact ? "1" : "0",
                "fallbackWing": String(describing: extra / 2),
                "launchFloorWing": String(describing: compactWingLaunchFloor),
                "measuredWing": island.compactWing.map { String(describing: $0) } ?? "none",
                "wing": String(describing: wing),
                "agentsWorking": (AgentMonitor.shared.summary != nil && SettingsKey.bool(SettingsKey.liveAgents, default: true)) ? "1" : "0",
            ])
        }
        geometryPhase("target-frame")
        guard Self.frameNeedsUpdate(frame, targetFrame) else { return }

        if isCompact {
            guardFrame = nil
        } else if targetFrame.height < frame.height - 1 {
            guardFrame = frame
        } else if targetFrame.height > frame.height + 1 {
            guardFrame = nil
        }

        // Only the pill's own width ever animates. The open and close morph is
        // SwiftUI inside a window already at its final size, so nothing can
        // land late and overwrite a newer frame.
        switch NotchFrameAnimationPolicy.path(animated: animated, isCompact: isCompact, compactAnimationActive: compactFrameAnimationActive, suppressForLaunchSettling: Date() < compactLaunchAnimationSuppressedUntil) {
        case .animateCompact:
            compactFrameAnimationGeneration += 1
            compactFrameAnimationActive = true
            let generation = compactFrameAnimationGeneration
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().setFrame(targetFrame, display: NotchFrameDisplay.synchronously)
            }
            let finishItem = DispatchWorkItem { [weak self] in
                guard let self, self.compactFrameAnimationGeneration == generation else { return }
                self.compactFrameAnimationActive = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.23, execute: finishItem)
        case .cancelCompactAnimation:
            compactFrameAnimationGeneration += 1
            compactFrameAnimationActive = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().setFrame(targetFrame, display: NotchFrameDisplay.synchronously)
            }
        case .direct:
            setFrame(targetFrame, display: NotchFrameDisplay.synchronously)
        }
        geometryPhase("set-frame")
    }

    @objc func screenParametersDidChange() {
        updateGeometry(animated: false)
    }

    /// Re-reads the display geometry and makes sure the panel is frontmost on
    /// its display; called by the display sync timer.
    func refreshGeometry() {
        updateGeometry(animated: false)
        if !isVisible {
            if AppRuntime.isIsolated {
                orderBack(nil)
            } else {
                orderFrontRegardless()
            }
        }
    }

}

enum CompactWingSettling {
    static let launchGrace: TimeInterval = 1.5
    /// Width changes caused by first measurements are correctness settling,
    /// not a user-facing state change. Keep them off the animated window-frame
    /// path; ordinary later changes still animate.
    static let launchAnimationSuppression: TimeInterval = 1.9

    /// The first service-state allowance is a floor while the first SwiftUI
    /// measurements arrive, so a half-populated clock cannot shrink the pill
    /// and immediately grow it again. Later service-state guesses are not a
    /// growth trigger, though: once content is measured, only a genuinely
    /// wider measurement may resize the window during the grace period.
    static func width(measured: CGFloat?, fallback: CGFloat, launchFloor: CGFloat, inGrace: Bool) -> CGFloat {
        guard let measured else { return fallback }
        guard inGrace else { return measured }
        return max(measured, launchFloor)
    }
}


enum NotchFrameAnimationPolicy {
    enum Path {
        case animateCompact
        case cancelCompactAnimation
        case direct
    }

    static func path(animated: Bool, isCompact: Bool, compactAnimationActive: Bool, suppressForLaunchSettling: Bool = false) -> Path {
        if animated && isCompact && !suppressForLaunchSettling { return .animateCompact }
        return compactAnimationActive ? .cancelCompactAnimation : .direct
    }
}


enum NotchFrameDisplay {
    static let synchronously = false
}
