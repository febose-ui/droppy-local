import AppKit
import Combine
import CoreAudio
import Network

extension LiveActivityCenter {
    func announce(_ title: String, symbol: String, tint: String) {
        show(Activity(symbol: symbol, tint: tint, title: title), for: 2.4)
    }

    /// `key` is the Live Activities pane's switch for this kind of activity.
    func post(_ key: String, symbol: String, tint: String, title: String, detail: String? = nil, level: Double? = nil, ejectVolume: URL? = nil, tool: String? = nil, kind: ActivityKind = .generic, action: ActivityAction? = nil, duration: TimeInterval = 2.4) {
        guard LiveActivitySettings.enabled(key, defaults: defaults), !hiddenByFullscreen else { return }
        show(Activity(symbol: symbol, tint: tint, title: title, detail: detail, level: level,
                      ejectVolume: ejectVolume, tool: tool, kind: kind, action: action), for: duration)
    }

    func show(_ activity: Activity, for duration: TimeInterval) {
        queue = LiveActivityQueue.inserting(activity, into: queue, capacity: Self.railCapacity)
        // `current` is the just-posted activity for announcement sinks: two
        // approvals raised in one poll must both become current so the second
        // is not silenced. The rail keeps its own priority order separately.
        current = activity
        hideWorkItems[activity.id]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            onMain { self?.expire(activity) }
        }
        hideWorkItems[activity.id] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    func expire(_ activity: Activity) {
        guard hideWorkItems[activity.id] != nil else { return }
        hideWorkItems[activity.id] = nil
        queue.removeAll { $0.id == activity.id }
        current = queue.first
    }

    func eject(_ volume: URL) {
        for activity in queue where activity.ejectVolume == volume || activity.action == .eject(volume) {
            hideWorkItems[activity.id]?.cancel()
            hideWorkItems[activity.id] = nil
        }
        queue.removeAll { $0.ejectVolume == volume || $0.action == .eject(volume) }
        current = queue.first
        // Deliberately detached user action: ejecting the volume must finish even if the activity card expires; it publishes nothing back.
        Task.detached(priority: .userInitiated) {
            try? NSWorkspace.shared.unmountAndEjectDevice(at: volume)
        }
    }

    /// Public stop for a screen stream this app started. No Stop control is
    /// drawn unless `ScreenRecordingDetector.canStop` says one exists, and
    /// Droppy never starts a display stream today.
    func stopScreenRecording() {
        ScreenRecordingReader.stopOwnStreamIfAny()
        for activity in queue where activity.action == .stopScreenRecording {
            hideWorkItems[activity.id]?.cancel()
            hideWorkItems[activity.id] = nil
        }
        queue.removeAll { $0.action == .stopScreenRecording }
        current = queue.first
    }

    /// The rail for one island, highest priority first and capped to four.
    func railActivities(on screen: NSScreen) -> [Activity] {
        guard isShown(on: screen) else { return [] }
        return queue
    }

    func isShown(on screen: NSScreen) -> Bool {
        guard current != nil else { return false }
        if previewShowsEverywhere { return true }
        switch defaults.string(forKey: SettingsKey.liveHudDisplay) ?? "Under pointer" {
        case "Main display": return screen == NSScreen.screens.first
        case "All displays": return true
        default:
            let mouse = NSEvent.mouseLocation
            return NotchPanel.pointerHolds(mouse, frame: screen.frame, margin: 0)
        }
    }

    /// A normal-layer window covering the whole display is a fullscreen app.
    var hiddenByFullscreen: Bool {
        guard (defaults.string(forKey: SettingsKey.liveFullscreen) ?? "Hide all") == "Hide all",
              let screen = NSScreen.main else { return false }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return bounds["Width"] == screen.frame.width && bounds["Height"] == screen.frame.height
        }
    }

    // MARK: Opt-in readers

}
