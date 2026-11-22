import Foundation

/// Files that arrive from outside the app — the `droppy-local://add/tray`
/// URL, Finder's Services menu, opt-in tracked folders and the MCP `tray.*`
/// tools — park in a Basket slot, the app's only visible file surface.
/// Before pass 4 they were written to `shelf.tray.v1`, whose page was
/// removed in the Pass 1 declutter, so the accepted files vanished.
@MainActor
enum BasketDelivery {
    /// The slot a delivery landed in (-1 when nothing was taken) and how
    /// many files were actually parked after deduping.
    typealias Result = (slot: Int, added: Int)

    /// Delivers `files` through `stores` — the running controller's own, so
    /// an open basket updates in place and each slot key keeps one writer.
    /// The slot picked is the one a shake would pick; files already parked
    /// in any slot are skipped on the same identity the stores dedupe on.
    @discardableResult
    static func deliver(_ files: [URL], into stores: [ShelfTrayStore],
                        visible: Set<Int>, filled: Set<Int>,
                        defaults: UserDefaults = .droppy) -> Result {
        guard !stores.isEmpty else { return (-1, 0) }
        let slot = min(BasketSlots.choose(visible: visible, filled: filled,
                                          multi: multi(in: defaults)), stores.count - 1)
        let fresh = files.filter { !parkedPaths(in: stores).contains($0.path) }
        guard !fresh.isEmpty else { return (slot, 0) }
        stores[slot].add(fresh)
        return (slot, fresh.count)
    }

    /// The outside-app entry point. Writes go through `BasketController`'s
    /// stores when it is running on the same domain; without one — before
    /// launch finishes — a fresh store lands them on the persisted choice
    /// for that domain.
    @discardableResult
    static func add(_ files: [URL], defaults: UserDefaults = .droppy) -> Result {
        if let controller = BasketController.active,
           controller.deliveryDomain === defaults {
            return controller.deliver(files)
        }
        let fresh = files.filter { !parkedPaths(in: defaults).contains($0.path) }
        guard !fresh.isEmpty else { return (-1, 0) }
        let slot = deliverySlot(in: defaults)
        ShelfTrayStore(defaults: defaults,
                       key: BasketSlots.storeKey(forSlot: slot),
                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: slot),
                       syncOnLoad: false).add(fresh)
        return (slot, fresh.count)
    }

    /// Files already parked, across every slot, for `tray.list`: persisted
    /// order is per-slot newest first, so the union is re-sorted by `added`.
    static func items(in defaults: UserDefaults) -> [ShelfTrayStore.Item] {
        var items: [ShelfTrayStore.Item] = []
        for slot in 0..<BasketSlots.maximum {
            items.append(contentsOf: persistedItems(slot: slot, in: defaults))
        }
        return items.sorted { $0.added > $1.added }
    }

    /// The slot a delivery lands in with no controller running: the smallest
    /// already-parked slot, so files stay together; slot 0 otherwise.
    static func deliverySlot(in defaults: UserDefaults) -> Int {
        let filled = Set((0..<BasketSlots.maximum).filter { !persistedItems(slot: $0, in: defaults).isEmpty })
        return BasketSlots.choose(visible: [], filled: filled, multi: multi(in: defaults))
    }

    /// Every original path parked in any slot — `source ?? path`, the same
    /// identity the stores dedupe on. Failed-copy placeholders don't block a
    /// retry, matching `knownSources`.
    static func parkedPaths(in stores: [ShelfTrayStore]) -> Set<String> {
        Set(stores.flatMap { $0.items.filter { !$0.copyFailed }.map { $0.source ?? $0.path } })
    }

    static func parkedPaths(in defaults: UserDefaults) -> Set<String> {
        (0..<BasketSlots.maximum).reduce(into: Set<String>()) {
            $0.formUnion(persistedItems(slot: $1, in: defaults)
                .filter { !$0.copyFailed }
                .map { $0.source ?? $0.path })
        }
    }

    static func persistedItems(slot: Int, in defaults: UserDefaults) -> [ShelfTrayStore.Item] {
        guard let data = defaults.data(forKey: BasketSlots.storeKey(forSlot: slot)),
              let items = try? JSONDecoder().decode([ShelfTrayStore.Item].self, from: data) else { return [] }
        return items
    }

    private static func multi(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: SettingsKey.basketMulti) as? Bool ?? true
    }
}
