import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func executeBasketAdd(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        func writeBasketReport(_ fields: [String: Any]) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("basket-add-smoke.json"), options: .atomic)) != nil else { return 91 }
            return 0
        }

        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        let loadedOnMenuOpen = historyStore.isLoaded
        await historyStore.ensureLoaded()

        func lookup(_ sourceName: String) -> (DropRecipeBatchRecord, DropRecipeItemReport)? {
            for batch in historyStore.batches {
                if let report = batch.reports.first(where: { $0.sourceName == sourceName }) {
                    return (batch, report)
                }
            }
            return nil
        }

        let runCountURL = root.appendingPathComponent("basket-run-count")
        let runIndex = (try? String(contentsOf: runCountURL)).flatMap(Int.init) ?? 0

        // Seed two differently populated slots once: the pinned duplicate
        // lives in Basket 1 and an unrelated direct reference in Basket 2.
        // The verified outputs must therefore make a deliberate choice of
        // Basket 3 rather than following the persisted automatic slot.
        guard let pinned = lookup("pinned.png"),
              case .succeeded(let pinnedURL, _, _) = pinned.1.status else { return 81 }
        let seedMarker = root.appendingPathComponent("basket-seeded")
        let defaults = recipeStore.defaultsDomain
        let seedStore = ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: 0),
                                       copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))
        let occupiedStore = ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: 1),
                                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: 1))
        if !FileManager.default.fileExists(atPath: seedMarker.path) {
            seedStore.addIdentityTrackedDirectFiles([pinnedURL])
            if let item = seedStore.items.first(where: { $0.path == pinnedURL.path }) {
                seedStore.togglePin(id: item.id)
            }
            occupiedStore.addIdentityTrackedDirectFiles([root.appendingPathComponent("elsewhere.png")])
            defaults.synchronize()
            do { try Data("seeded".utf8).write(to: seedMarker, options: .atomic) } catch { return 82 }
        }

        var names = ["shared-b.png", "pinned.png", "shared-a.png", "substituted.png", "missing.png", "unconfirmed.png"]
        if runIndex == 2 { names.append("late.png") }
        var selections: [DropRecipeRecentOutputSelection] = []
        for name in names {
            guard let found = lookup(name) else { return 83 }
            selections.append(DropRecipeRecentOutputSelection(
                batch: found.0, report: found.1, archiveRevision: historyStore.archiveRevision
            ))
        }

        final class FSBox: @unchecked Sendable {
            private let lock = NSLock(); private var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
            func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
        }
        let fsBox = FSBox()
        DropRecipeFS.setAccessProbe { _ in fsBox.inc() }
        let typeResults = DropRecipeRecentSearch.search(batches: historyStore.batches, query: "shared")
        DropRecipeFS.setAccessProbe(nil)

        let preexisting = (0..<BasketSlots.maximum).flatMap { BasketDelivery.persistedItems(slot: $0, in: defaults) }
        let topology = BasketSlotTopology.current(defaults: defaults)
        let result = await BasketDelivery.addVerifiedOutputs(
            selections: selections, historyStore: historyStore,
            destination: .slot(2, topology: topology), defaults: defaults,
            precheckDelayNanoseconds: runIndex == 0 ? 20_000_000 : 0,
            beforePublication: {
                if runIndex == 2 { defaults.set(false, forKey: SettingsKey.basketMulti) }
            }
        )
        defaults.synchronize()
        let perSlot = (0..<BasketSlots.maximum).map { BasketDelivery.persistedItems(slot: $0, in: defaults) }
        let persisted = perSlot.flatMap(\.self)
        let outputPaths = persisted.map(\.path).filter { $0.contains("-web.png") }
        let pinnedRows = persisted.filter { $0.path == pinnedURL.path }
        try? String(runIndex + 1).write(to: runCountURL, atomically: true, encoding: .utf8)

        return writeBasketReport([
            "menuFSChecks": menuFSChecks,
            "historyLoadedOnMenuOpen": loadedOnMenuOpen,
            "searchTypeFSChecks": fsBox.value(),
            "searchMatches": typeResults.totalMatchCount,
            "preexistingCount": preexisting.count,
            "requested": result.requestedCount,
            "added": result.addedCount,
            "alreadyPresent": result.alreadyPresentCount,
            "missing": result.missingCount,
            "changed": result.changedCount,
            "accounted": result.accountedCount,
            "precheckVerified": result.precheckVerifiedCount,
            "slot": result.slot,
            "explicitSlot": result.explicitDestinationSlot ?? -1,
            "requiresReselection": result.destinationRequiresReselection,
            "duplicateSlots": result.duplicateLocations.map(\.slot),
            "runIndex": runIndex,
            "addedPaths": result.addedPaths,
            "slot0Paths": perSlot[0].map(\.path),
            "slot1Paths": perSlot[1].map(\.path),
            "slot2Paths": perSlot[2].map(\.path),
            "slot3Paths": perSlot[3].map(\.path),
            "persistedCount": persisted.count,
            "persistedPaths": persisted.map(\.path),
            "outputPaths": outputPaths,
            "uniquePersistedPathCount": Set(persisted.map(\.path)).count,
            "pinnedRowCount": pinnedRows.count,
            "pinnedPreserved": pinnedRows.first?.pinned == true,
            "directReferences": persisted.allSatisfy(\.isDirectReference),
            "startedJobs": session.startedJobCount,
        ])
    }

}
