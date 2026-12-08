import AppKit
import SwiftUI

struct ShakeDetector {
    var minimumTravel: CGFloat
    var requiredReversals = 3
    var window: TimeInterval = 0.6

    private var extreme: CGFloat?
    private var direction: CGFloat = 0
    private var reversals: [TimeInterval] = []

    init(minimumTravel: CGFloat) {
        self.minimumTravel = minimumTravel
    }

    /// Basket pane's Shake sensitivity, Gentle through Strong.
    static let sensitivityLabels = [L10n.s("Gentle"), L10n.s("Soft"), L10n.s("Balanced"), L10n.s("Firm"), L10n.s("Strong")]

    /// The pane's label must clamp like `travel` does. A saved value outside
    /// 0...4 (an older build, or an imported settings file) must not trap when
    /// the Basket pane draws its sensitivity chip.
    static func sensitivityLabel(for level: Int) -> String {
        sensitivityLabels[min(max(level, 0), sensitivityLabels.count - 1)]
    }

    static func travel(forSensitivity level: Int) -> CGFloat {
        [25, 40, 60, 90, 130][min(max(level, 0), 4)]
    }

    mutating func reset() {
        extreme = nil
        direction = 0
        reversals.removeAll()
    }

    /// True on the sample that completes a shake.
    mutating func feed(x: CGFloat, at time: TimeInterval) -> Bool {
        guard let last = extreme else {
            extreme = x
            return false
        }
        let delta = x - last
        guard delta != 0 else { return false }
        let heading: CGFloat = delta > 0 ? 1 : -1

        if direction == 0 {
            if abs(delta) >= minimumTravel {
                direction = heading
                extreme = x
            }
            return false
        }
        if heading == direction {
            extreme = x
            return false
        }
        guard abs(delta) >= minimumTravel else { return false }

        direction = heading
        extreme = x
        reversals.append(time)
        reversals.removeAll { time - $0 > window }
        guard reversals.count >= requiredReversals else { return false }
        reset()
        return true
    }
}

/// Which basket a shake should bring up.
enum BasketSlots {
    static let maximum = 4

    /// A slot's persisted list and private-copies folder, shared with
    /// `BasketDelivery` so both agree on where a slot lives.
    static func storeKey(forSlot slot: Int) -> String { "basket.slot\(slot).v1" }
    static func copiesFolderName(forSlot slot: Int) -> String { "BasketCopies\(slot)" }

    static func choose(visible: Set<Int>, filled: Set<Int>, multi: Bool) -> Int {
        guard multi else { return 0 }
        if let empty = visible.sorted().first(where: { !filled.contains($0) }) { return empty }
        if let parked = filled.subtracting(visible).min() { return parked }
        if let free = (0..<maximum).first(where: { !visible.contains($0) }) { return free }
        return visible.max() ?? 0
    }

    /// The stable user-facing name of one logical slot. Slots are one-based in
    /// copy because users never see the persisted zero-based key.
    static func label(forSlot slot: Int) -> String {
        L10n.f("Basket %lld", slot + 1)
    }
}

@MainActor
final class BasketModel: ObservableObject {
    @Published var store: ShelfTrayStore
    @Published var isTucked = false
    @Published var presentationScale: CGFloat = 1
    @Published var presentationOpacity: Double = 1

    var onClose: () -> Void = {}
    var onEmptied: () -> Void = {}
    var onPointer: (Bool) -> Void = { _ in }
    var onReviewInRecipes: ([ShelfTrayStore.Item], BasketSlotTopology, DropRecipeSession.BasketReviewScope, DropRecipe?) -> Task<DropRecipeSession.BasketReviewHandoff, Never> = { _, _, _, _ in
        Task { .changed }
    }
    var recipeStore: DropRecipeStore?
    var onCancelReview: () -> Void = {}

    init(store: ShelfTrayStore) {
        self.store = store
    }
}
