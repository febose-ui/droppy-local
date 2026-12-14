import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func executeBasketEvidence(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        // Post-parking evidence fixture: real temp files, real
        // addVerifiedOutputs publication, relaunch continuity across two
        // processes sharing only the isolated defaults suite. Report:
        // basket-evidence.json. Passed/failed counts are explicit.
        func writeEvidenceReport(_ fields: [String: Any]) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("basket-evidence.json"), options: .atomic)) != nil else { return 91 }
            return 0
        }
        let defaults = recipeStore.defaultsDomain
        let key0 = BasketSlots.storeKey(forSlot: 0)
        let outA = root.appendingPathComponent("EvOutA", isDirectory: true)
        let outB = root.appendingPathComponent("EvOutB", isDirectory: true)
        let fileA = outA.appendingPathComponent("shared-web.txt")
        let fileB = outB.appendingPathComponent("shared-web.txt")
        let legacyFile = outA.appendingPathComponent("ordinary-drop.txt")

        if phase == "basket-evidence-seed" {
            for dir in [outA, outB] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
            try? Data("alpha-reviewed-content".utf8).write(to: fileA)
            try? Data("beta-reviewed-content".utf8).write(to: fileB)
            try? Data("ordinary".utf8).write(to: legacyFile)
            guard let recipe = recipeStore.recipes.first else { return 92 }
            func reportEntry(_ name: String, output: URL) -> DropRecipeItemReport {
                DropRecipeItemReport(id: UUID(), sourceURL: root.appendingPathComponent(name),
                                     sourceName: name, sourceIdentity: nil,
                                     outputIdentity: FileIdentity.current(for: output),
                                     status: .succeeded(outputURL: output, width: 30, height: 30))
            }
            let batchRecord = DropRecipeBatchRecord(
                recipe: recipe,
                reports: [reportEntry("a.txt", output: fileA), reportEntry("b.txt", output: fileB)],
                wasCancelled: false
            )
            historyStore.apply(.init(revision: 1, batches: [batchRecord], warningKey: nil))
            let selections = DropRecipeRecentSearchView.basketReviewSelections(
                for: batchRecord.id, in: [batchRecord], archiveRevision: historyStore.archiveRevision
            ).map { $0.withCapturedSignet() }
            guard selections.count == 2, selections.allSatisfy({ $0.signet != nil }) else { return 93 }
            let stores = [ShelfTrayStore(defaults: defaults, key: key0,
                                         copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))]
            let result = await BasketDelivery.addVerifiedOutputs(
                selections: selections, historyStore: historyStore, defaults: defaults, stores: stores
            )
            // One ordinary, evidence-free row beside them: the legacy control.
            stores[0].addIdentityTrackedDirectFiles([legacyFile])
            defaults.synchronize()
            return writeEvidenceReport([
                "phase": "seeded", "added": result.addedCount,
                "changedIdentity": result.changedCount, "rowCount": stores[0].items.count,
                "signedRows": stores[0].items.filter { $0.outputSignet != nil }.count,
            ])
        }

        // CHECK: a new process over the same persisted state — relaunch
        // continuity is inherent, not simulated.
        let store = ShelfTrayStore(defaults: defaults, key: key0,
                                   copiesFolderName: BasketSlots.copiesFolderName(forSlot: 0))
        var passed = 0
        var failed = 0
        var failures: [String] = []
        func expect(_ condition: Bool, _ name: String) {
            if condition { passed += 1 } else { failed += 1; failures.append(name) }
        }
        guard let rowA = store.items.first(where: { $0.path == fileA.path }),
              let rowB = store.items.first(where: { $0.path == fileB.path }),
              let legacyRow = store.items.first(where: { $0.path == legacyFile.path }) else {
            return writeEvidenceReport(["phase": "check", "passed": passed, "failed": 1, "failures": ["rows-missing-after-relaunch"]])
        }
        expect(rowA.outputSignet != nil && rowB.outputSignet != nil, "evidence-survives-relaunch")
        expect(legacyRow.outputSignet == nil, "legacy-row-carries-no-evidence")
        expect(rowA.path != rowB.path && rowA.name == rowB.name, "same-basename-distinct-directories")

        // While-open mutation: rewrite row A in place (same filesystem
        // object — verified by identical identity before/after).
        let identityBefore = FileIdentity.current(for: fileA)
        if let handle = try? FileHandle(forWritingTo: fileA) {
            try? handle.truncate(atOffset: 0)
            try? handle.write(contentsOf: Data("edited-while-open".utf8))
            try? handle.close()
        }
        expect(FileIdentity.current(for: fileA) == identityBefore, "edit-is-truly-in-place")

        // Preflight: the changed row is blocked, the untouched same-basename
        // sibling in a different directory is used — honest partial success.
        if case .success = await TrayShare.preflight(rowA, in: store) {
            expect(false, "preflight-blocks-changed-row")
        } else { expect(true, "preflight-blocks-changed-row") }
        if case .success(let urlB) = await TrayShare.preflight(rowB, in: store) {
            expect(urlB.path == fileB.path, "preflight-uses-untouched-sibling")
        } else { expect(false, "preflight-uses-untouched-sibling") }
        expect(store.staleEvidence == [rowA.id], "stale-set-is-exactly-the-changed-row")
        expect(TrayShare.verifiedURL(for: rowA, in: store) == nil, "sync-drag-provider-refuses-after-preflight")
        expect(TrayShare.verifiedURL(for: rowB, in: store) != nil, "sibling-still-usable")

        // Explicit re-review clears ONLY that row; sibling evidence untouched.
        let evidenceBBefore = rowB.outputSignet
        let reReviewed = await store.reReviewParked(id: rowA.id)
        expect(reReviewed, "re-review-succeeds")
        expect(store.staleEvidence.isEmpty, "re-review-clears-only-stale-row")
        expect(store.items.first(where: { $0.id == rowB.id })?.outputSignet == evidenceBBefore, "sibling-evidence-untouched")
        if case .success = await TrayShare.preflight(rowA, in: store) {
            expect(true, "re-reviewed-row-passes-preflight")
        } else { expect(false, "re-reviewed-row-passes-preflight") }

        // Atomic replacement: a NEW filesystem object at the same path is
        // missing/replaced — never silently adopted as the reviewed content.
        try? FileManager.default.removeItem(at: fileB)
        try? Data("impostor-content".utf8).write(to: fileB)
        let statusB = await ShelfTrayStore.evaluateParkedEvidence(for: rowB)
        expect(statusB == .missing, "replaced-file-is-missing-not-changed")
        expect(statusB != .ready, "replacement-never-silently-adopted")
        expect(store.items.first(where: { $0.id == rowB.id })?.isMissing() == true, "missing-path-own-classification")

        // Legacy control: an in-place edit to an evidence-free row is
        // honestly undetected — classified legacy, never condemned.
        if let handle = try? FileHandle(forWritingTo: legacyFile) {
            try? handle.truncate(atOffset: 0)
            try? handle.write(contentsOf: Data("legacy-edited".utf8))
            try? handle.close()
        }
        let legacyStatus = await ShelfTrayStore.evaluateParkedEvidence(for: legacyRow)
        expect(legacyStatus == .legacy, "edited-legacy-row-stays-legacy")
        await store.refreshParkedEvidence()
        expect(!store.staleEvidence.contains(legacyRow.id), "legacy-never-condemned")

        return writeEvidenceReport([
            "phase": "check", "passed": passed, "failed": failed, "failures": failures,
            "staleCount": store.staleEvidence.count,
        ])
    }

}
