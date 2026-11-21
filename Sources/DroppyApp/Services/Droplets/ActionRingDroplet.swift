import CoreGraphics
import Foundation

// MARK: - Pure ring geometry

struct RingAction: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let symbol: String
}

/// Angles and layout for a radial menu. The first item sits at the top and
/// items run clockwise; everything is pure so the lead can test placement
/// without a window or a shortcut.
enum RingGeometry {
    static func angles(count: Int, startDegrees: Double = -90) -> [Double] {
        guard count > 0 else { return [] }
        return (0..<count).map { startDegrees + Double($0) * 360.0 / Double(count) }
    }

    static func point(index: Int, count: Int, radius: CGFloat, center: CGPoint, startDegrees: Double = -90) -> CGPoint? {
        let all = angles(count: count, startDegrees: startDegrees)
        guard all.indices.contains(index) else { return nil }
        let radians = all[index] * .pi / 180
        return CGPoint(x: center.x + radius * cos(radians),
                       y: center.y + radius * sin(radians))
    }

    /// The item nearest a pointer, or nil when the pointer is too close to the
    /// centre or past the outer edge of the ring.
    static func nearest(points: [CGPoint], to target: CGPoint, center: CGPoint,
                        innerRadius: CGFloat = 26, maxDistance: CGFloat = 46) -> Int? {
        let distance = hypot(target.x - center.x, target.y - center.y)
        guard distance >= innerRadius else { return nil }
        var best: (index: Int, distance: CGFloat)?
        for (index, point) in points.enumerated() {
            let d = hypot(point.x - target.x, point.y - target.y)
            if d <= maxDistance && (best == nil || d < best!.distance) {
                best = (index, d)
            }
        }
        return best?.index
    }
}

// MARK: - Running service

@MainActor
final class ActionRingService: ObservableObject, DropletStartable {
    static let shared = ActionRingService()

    @Published var actions: [RingAction] = []
    @Published private(set) var isVisible = false

    /// The lead registers a handler that performs a chosen action (open a page,
    /// copy something, run a shortcut). The droplet never runs arbitrary text.
    var onSelect: ((RingAction) -> Void)?

    let defaults: UserDefaults
    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        load()
    }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.actionRing) }

    static let defaultActions: [RingAction] = [
        RingAction(id: "notes", title: L10n.s("Notes"), symbol: "note.text"),
        RingAction(id: "clips", title: L10n.s("Clips"), symbol: "doc.on.doc"),
        RingAction(id: "schedule", title: L10n.s("Schedule"), symbol: "calendar"),
        RingAction(id: "copy", title: L10n.s("Copy"), symbol: "doc.on.doc.fill"),
    ]

    func start() {
        load()
        ActionRingTrigger.shared.refresh()
    }

    func stop() {
        isVisible = false
        ActionRingTrigger.shared.stop()
    }

    func settingsChanged() {
        load()
        if !isEnabled { isVisible = false }
        ActionRingTrigger.shared.refresh()
    }

    func show() {
        guard isEnabled else { return }
        load()
        isVisible = true
    }

    func hide() { isVisible = false }

    func select(_ action: RingAction) {
        hide()
        onSelect?(action)
    }

    func setActions(_ newActions: [RingAction]) {
        actions = Array(newActions.prefix(8))
        guard let data = try? JSONEncoder().encode(actions) else { return }
        defaults.set(data, forKey: DropletKeys.ringActions)
    }

    private func load() {
        guard let data = defaults.data(forKey: DropletKeys.ringActions),
              let stored = try? JSONDecoder().decode([RingAction].self, from: data),
              !stored.isEmpty else {
            actions = Self.defaultActions
            return
        }
        actions = Array(stored.prefix(8))
    }
}
