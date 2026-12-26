import AppKit

/// Native menus must not lose their SwiftUI anchor to hover-open or collapse.
@MainActor
final class IslandMenuTracking {
    static let shared = IslandMenuTracking()
    private var menus: Set<ObjectIdentifier> = []
    private var observers: [NSObjectProtocol] = []
    var isTracking: Bool { !menus.isEmpty }

    init() {
        for (name, opening) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let menu = note.object as? NSMenu else { return }
                let id = ObjectIdentifier(menu)
                onMain {
                    if opening { self?.menus.insert(id) } else { self?.menus.remove(id) }
                }
            })
        }
    }

    isolated deinit {
        stop()
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        menus.removeAll()
    }
}
