import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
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

    static func executeBasketReview(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {

        func writeReviewReport(_ fields: [String: Any]) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("basket-review-smoke.json"), options: .atomic)) != nil else { return 91 }
            return 0
        }
        let markerURL = root.appendingPathComponent("basket-review-seeded")
        let defaults = recipeStore.defaultsDomain
        let key0 = BasketSlots.storeKey(forSlot: 0)
        let key1 = BasketSlots.storeKey(forSlot: 1)
        let copies0 = root.appendingPathComponent("Copies0", isDirectory: true)
        let copies1 = root.appendingPathComponent("Copies1", isDirectory: true)
        try? FileManager.default.createDirectory(at: copies0, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: copies1, withIntermediateDirectories: true)

        if !FileManager.default.fileExists(atPath: markerURL.path) {
            // Process A: create real inputs and persist two different slots.
            let aDir = root.appendingPathComponent("A", isDirectory: true)
            let bDir = root.appendingPathComponent("B", isDirectory: true)
            let dest = root.appendingPathComponent("Dest", isDirectory: true)
            for dir in [aDir,bDir,dest] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
            let a = aDir.appendingPathComponent("same.png")
            let b = bDir.appendingPathComponent("same.png")
            let sub = root.appendingPathComponent("substituted.png")
            let copy = root.appendingPathComponent("managed.png")
            let other = root.appendingPathComponent("other.png")
            let note = root.appendingPathComponent("note.txt")
            let draftSource = root.appendingPathComponent("later.png")
            for url in [a,b,sub,copy,other,draftSource] { try? Data(url.lastPathComponent.utf8).write(to: url) }
            try? Data("note".utf8).write(to: note)
            if var recipe = recipeStore.recipes.first {
                recipe.destinationPath = dest.path
                recipeStore.update(recipe)
            }
            let store0 = ShelfTrayStore(defaults: defaults, copiesFolder: copies0, key: key0, copiesFolderName: "BasketCopies0")
            store0.addIdentityTrackedDirectFiles([a,b,sub])
            let managed = ShelfTrayStore.Item(path: copy.path, source: root.appendingPathComponent("original.png").path)
            let folder = root.appendingPathComponent("Folder", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let rows = store0.items + [managed, ShelfTrayStore.Item(path: note.path), ShelfTrayStore.Item(path: folder.path)]
            defaults.set(try? JSONEncoder().encode(rows), forKey: key0)
            let store1 = ShelfTrayStore(defaults: defaults, copiesFolder: copies1, key: key1, copiesFolderName: "BasketCopies1")
            store1.addIdentityTrackedDirectFiles([other])
            // True replacement after identity capture: remove, then recreate.
            try? FileManager.default.removeItem(at: sub)
            try? Data("impostor".utf8).write(to: sub)
            defaults.synchronize()
            try? Data("seeded".utf8).write(to: markerURL)
            return writeReviewReport(["phase": "seeded", "slot1Count": store1.items.count])
        }

        // Processes B/C: use the product BasketController route, including
        // its presentation call into the isolated shared runner controller.
        let basketController = BasketController(defaults: defaults, recipeSession: session, recipesController: controller)
        let store0 = basketController.store(forSlot: 0)
        let topology = BasketSlotTopology.current(defaults: defaults)
        var persistedDraft: DropRecipeDraft?
        func seedPersistedDraft() async {
            guard let recipe = recipeStore.selectedRecipe,
                  let destination = recipe.destinationURL else { return }
            let draftSource = root.appendingPathComponent("later.png")
            let inputs = DropRecipeInput.stage([draftSource])
            persistedDraft = try? await historyStore.storage.saveDraft(
                recipe: recipe, destinationIdentity: FileIdentity.current(for: destination),
                inputs: inputs, limit: DropRecipeHistoryStore.maxReportsPerBatch, replacing: nil
            )
        }
        if phase == "basket-review-smoke-d",
           case .saved(let draft) = await historyStore.storage.loadDraft() {
            // The draft was written by process C. Reading it here only records
            // the exact persisted value for comparison after the handoff.
            persistedDraft = draft
        }
        if phase == "basket-review-scoped",
           let item = store0.items.first(where: { $0.path == root.appendingPathComponent("A/same.png").path }) {
            let outcome = await basketController.invokeReviewInRecipesFromBasketAction(
                slot: 0, items: [item], topology: topology, scope: .file(item.id, name: item.name), recipe: recipeStore.selectedRecipe
            ).value
            var fields: [String: Any] = [
                "slot0Count": store0.items.count, "slot1Count": basketController.store(forSlot: 1).items.count,
                "runnerVisible": controller.isVisible, "startedJobs": session.startedJobCount,
                "stagedCount": session.stagedInputs.count, "sameSession": controller.session === session,
                "scopedCount": 1, "outcome": outcome == .busy ? "busy" : "other"
            ]
            if case .staged(let plan) = outcome {
                fields["outcome"] = "staged"; fields["ready"] = plan.readyCount; fields["skipped"] = plan.unsupportedCount
            }
            return writeReviewReport(fields)
        }

        let chosenRecipe = recipeStore.selectedRecipe
        if phase == "basket-review-cancel" {
            let cancelDir = root.appendingPathComponent("CancelInputs", isDirectory: true)
            try? FileManager.default.createDirectory(at: cancelDir, withIntermediateDirectories: true)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            guard let png = rep.representation(using: .png, properties: [:]) else { return 92 }
            var urls: [URL] = []
            urls.reserveCapacity(4_000)
            for index in 0..<4_000 {
                let url = cancelDir.appendingPathComponent(String(format: "cancel-%04d.png", index))
                guard (try? png.write(to: url, options: .atomic)) != nil else { return 92 }
                urls.append(url)
            }
            let originalBytes = urls.compactMap { try? Data(contentsOf: $0) }
            store0.addIdentityTrackedDirectFiles(urls)
            let action = basketController.invokeReviewInRecipesFromBasketAction(
                slot: 0, items: store0.items, topology: topology, recipe: chosenRecipe
            )
            var sawPreparing = false
            for _ in 0..<20_000 {
                if session.isPreparingBasketReview {
                    sawPreparing = true
                    break
                }
                await Task.yield()
            }
            if sawPreparing { session.cancelBasketReview() }
            let outcome = await action.value
            let afterBytes = urls.compactMap { try? Data(contentsOf: $0) }
            var fields: [String: Any] = [
                "phase": "cancel",
                "sawPreparing": sawPreparing,
                "outcome": outcome == .cancelled ? "cancelled" : "other",
                "inputCount": urls.count,
                "basketCount": store0.items.count,
                "stagedCount": session.stagedInputs.count,
                "hasPreview": session.stagedBatch != nil,
                "startedJobs": session.startedJobCount,
                "sourceBytesUnchanged": afterBytes == originalBytes,
                "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == chosenRecipe?.id
            ]
            if outcome != .cancelled {
                if case .staged(let plan) = outcome {
                    fields["outcome"] = "staged"
                    fields["ready"] = plan.readyCount
                }
            }
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("basket-review-cancel.json"), options: .atomic)) != nil else { return 91 }
            return 0
        }
        // Invoke the exact wired Basket-panel action. The topology is
        // intentionally captured first so phase C can invalidate it in
        // the final gap, while production uses whatever the button saw.
        let panelAction: () -> Task<DropRecipeSession.BasketReviewHandoff, Never> = {
            basketController.invokeReviewInRecipesFromBasketAction(slot: 0, items: store0.items, topology: topology, recipe: chosenRecipe)
        }
        let firstAction = panelAction()
        if phase == "basket-review-smoke-c" {
            // The action has started and is loading durable draft/transfer
            // state. Mutate in that gap; final validation must reject the
            // topology captured when the user invoked the Basket action.
            DispatchQueue.main.async {
                defaults.set(false, forKey: SettingsKey.basketMulti)
            }
        }
        if phase == "basket-review-recipe-stale", var edited = chosenRecipe {
            DispatchQueue.main.async {
                edited.quality = max(0.1, edited.quality - 0.1)
                recipeStore.update(edited)
            }
        }
        let outcome = await firstAction.value
        let repeated = await panelAction().value
        if phase == "basket-review-smoke-c" {
            // Persist the remainder only after exercising the topology refusal;
            // the next physical process must reload and preserve it.
            await seedPersistedDraft()
        }
        var fields: [String: Any] = [
            "slot0Count": store0.items.count,
            "slot1Count": basketController.store(forSlot: 1).items.count,
            "runnerVisible": controller.isVisible,
            "startedJobs": session.startedJobCount,
            "stagedCount": session.stagedInputs.count,
            "sameSession": controller.session === session,
            "multiChangedRefused": phase == "basket-review-smoke-c" ? (outcome == .changed) : false,
            "recipeChangedRefused": phase == "basket-review-recipe-stale" ? (outcome == .recipeChanged) : false,
            "draftRefused": phase == "basket-review-smoke-d" ? (outcome == .busy && session.stagedInputs.isEmpty) : false,
            "draftPreserved": persistedDraft.map { session.draftState == .saved($0) } ?? false,
            "repeatBusy": repeated == .busy,
        ]
        switch outcome {
        case .busy: fields["outcome"] = "busy"
        case .empty: fields["outcome"] = "empty"
        case .changed: fields["outcome"] = "changed"
        case .noRecipe: fields["outcome"] = "noRecipe"
        case .recipeChanged: fields["outcome"] = "recipeChanged"
        case .cancelled: fields["outcome"] = "cancelled"
        case .staged: break
        }
        if case .staged(let plan) = outcome {
            fields["outcome"] = "staged"
            fields["ready"] = plan.readyCount
            fields["skipped"] = plan.unsupportedCount
            fields["names"] = plan.items.map(\.sourceName)
            fields["changedIdentity"] = plan.items.filter { if case .unsupported(.changedIdentity) = $0.outcome { true } else { false } }.count
            fields["unsupported"] = plan.items.filter { if case .unsupported(.unsupportedImage) = $0.outcome { true } else { false } }.count
            fields["folder"] = plan.items.filter { if case .unsupported(.folder) = $0.outcome { true } else { false } }.count
            // Offscreen capture of the existing runner after the real invocation.
            let host = NSHostingView(rootView: controller.makeRootView())
            host.frame = NSRect(origin: .zero, size: CGSize(width: 420, height: 520))
            let win = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 420, height: 520), styleMask: .borderless, backing: .buffered, defer: false)
            win.alphaValue = 0; win.ignoresMouseEvents = true; win.contentView = host; win.orderFrontRegardless()
            host.layoutSubtreeIfNeeded(); win.displayIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: root.appendingPathComponent("basket-review-runner.png"), options: .atomic)
                    fields["captureWritten"] = true
                }
            }
            win.contentView = NSView(); win.close()
        }
        return writeReviewReport(fields)

    }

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
