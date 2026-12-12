import AppKit
import Foundation
import os

/// Pure interpretation of public ownership signals (CGWindowList owners plus
/// their bundle identifiers). A known recorder's window is a hint that a
/// recording may be in progress, not proof of what it captures; the copy says
/// so rather than inventing a certainty.
struct ScreenRecordingDetector {
    struct Recorder: Equatable, Sendable {
        let owner: String
        let bundleID: String?
    }

    static func detect(from windows: [[String: Any]],
                       knownBundleIDs: Set<String>,
                       bundleIDForOwner: (String) -> String?) -> [Recorder] {
        var seen: Set<String> = []
        var result: [Recorder] = []
        for window in windows {
            guard let owner = window[kCGWindowOwnerName as String] as? String, !owner.isEmpty else { continue }
            guard (window[kCGWindowIsOnscreen as String] as? Bool) == true else { continue }
            guard let id = bundleIDForOwner(owner), knownBundleIDs.contains(id) else { continue }
            guard seen.insert(owner).inserted else { continue }
            result.append(Recorder(owner: owner, bundleID: id))
        }
        return result.sorted { $0.owner < $1.owner }
    }

    /// Only a stream this app started has a public stop. Every other recorder
    /// must be stopped from the app that owns it, so no Stop control is drawn.
    static func canStop(_ recorder: Recorder, ownBundleID: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard let ownBundleID, let id = recorder.bundleID,
              ScreenRecordingReader.ownsPubliclyStoppableStream else { return false }
        return id == ownBundleID
    }

    static func detail(for recorders: [Recorder], ownBundleID: String? = Bundle.main.bundleIdentifier) -> String {
        guard !recorders.isEmpty else { return "" }
        if recorders.allSatisfy({ canStop($0, ownBundleID: ownBundleID) }) {
            return "Droppy can stop this recording"
        }
        return "Droppy can't stop another app's recording · use its own Stop"
    }
}

enum ScreenRecordingReader {
    /// Well-known recorders. Ownership alone cannot tell whether the window is
    /// actually capturing, so the activity copy stays deliberately careful.
    static let knownBundleIDs: Set<String> = [
        "com.apple.QuickTimePlayerX",
        "com.apple.screencapture",
        "com.obsproject.obs-studio",
    ]

    /// Set only while this app owns a CGDisplayStream it started. It never
    /// starts one today, so the rail offers no Stop control it cannot honour.
    private static let ownsStreamLock = OSAllocatedUnfairLock(initialState: false)
    static var ownsPubliclyStoppableStream: Bool {
        get { ownsStreamLock.withLock { $0 } }
        set { ownsStreamLock.withLock { $0 = newValue } }
    }

    static func currentRecorders() -> [ScreenRecordingDetector.Recorder] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return ScreenRecordingDetector.detect(from: windows, knownBundleIDs: knownBundleIDs) { owner in
            NSWorkspace.shared.runningApplications.first { $0.localizedName == owner }?.bundleIdentifier
        }
    }

    static func stopOwnStreamIfAny() {
        // No display stream is ever created by this app, so there is nothing
        // to release. The Stop control is gated by `canStop`, which checks the
        // same flag, and therefore never appears while this is false.
    }
}
