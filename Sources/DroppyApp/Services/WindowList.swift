import CoreGraphics
import Foundation

/// A plain list of on-screen windows, using the public CGWindowList API. This
/// is what the DockDoor droplet can honestly offer: names, not live previews.
/// Drawing another app's window contents needs ScreenCaptureKit and the
/// owner's Screen Recording permission, so it is not done here.
struct WindowEntry: Identifiable, Equatable, Sendable {
    let number: Int
    let owner: String
    let title: String
    var id: Int { number }
}

enum WindowList {
    /// Pure filter so the list can be tested without a live desktop.
    static func entries(from raw: [[String: Any]]?) -> [WindowEntry] {
        (raw ?? []).compactMap { info in
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0,
                  let title = info[kCGWindowName as String] as? String, !title.isEmpty,
                  let owner = info[kCGWindowOwnerName as String] as? String, !owner.isEmpty else { return nil }
            let number = (info[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
            return WindowEntry(number: number, owner: owner, title: title)
        }
    }

    static func onScreen() -> [WindowEntry] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return entries(from: raw)
    }
}
