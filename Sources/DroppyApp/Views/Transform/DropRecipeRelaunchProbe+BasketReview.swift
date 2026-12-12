import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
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

}
