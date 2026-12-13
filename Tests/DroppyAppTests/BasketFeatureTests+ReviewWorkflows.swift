import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// F1 — Basket mass drag-out and per-slot clear-after-drop.
/// Pure store logic only; the physical drag session is owner-exercised.
@MainActor
extension BasketFeatureTests {
    func testReviewInDropRecipesStagesExactSlotVerifiesIdentityAndNeverRunsOrWrites() async throws {
        let (root, copies) = try makeFolders()
        let dest = root.appendingPathComponent("Dest", isDirectory: true)
        let aDir = root.appendingPathComponent("A", isDirectory: true)
        let bDir = root.appendingPathComponent("B", isDirectory: true)
        for dir in [dest, aDir, bDir] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let a = aDir.appendingPathComponent("same.png")
        let b = bDir.appendingPathComponent("same.png")
        let copyFile = root.appendingPathComponent("copy.png")
        let substituted = root.appendingPathComponent("substituted.png")
        let note = root.appendingPathComponent("note.txt")
        let folder = root.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in [a,b,copyFile,substituted] { try Data("png-\(url.lastPathComponent)".utf8).write(to: url) }
        try Data("note".utf8).write(to: note)
        let before = try [a,b,copyFile,note].map { try Data(contentsOf: $0) }

        let defaults = TestDefaults.make().defaults
        let key = BasketSlots.storeKey(forSlot: 0)
        let basket = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: key, copiesFolderName: "BasketCopies0")
        basket.addIdentityTrackedDirectFiles([a,b])
        basket.addIdentityTrackedDirectFiles([substituted])
        // A legitimate managed copy: Basket owns path; source is only provenance.
        let managed = ShelfTrayStore.Item(path: copyFile.path, source: root.appendingPathComponent("original.png").path)
        var rows = basket.items + [managed, ShelfTrayStore.Item(path: note.path), ShelfTrayStore.Item(path: folder.path)]
        rows.sort { $0.added > $1.added }
        defaults.set(try JSONEncoder().encode(rows), forKey: key)
        let reloaded = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: key, copiesFolderName: "BasketCopies0")
        // Replace the direct file after Basket recorded its identity.
        try FileManager.default.removeItem(at: substituted)
        try Data("impostor".utf8).write(to: substituted)

        let recipes = DropRecipeStore(defaults: defaults)
        let reviewRecipe = recipes.create(name: "Review", destinationPath: dest.path)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let session = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let snapshot = reloaded.items
        let topology = BasketSlotTopology.current(defaults: defaults)
        let outcome = await session.reviewBasketItems(store: reloaded, expectedItems: snapshot, topology: topology, recipe: reviewRecipe)
        guard case .staged(let plan) = outcome else { return XCTFail("expected staged review, got \(outcome)") }
        XCTAssertEqual(plan.readyCount, 3)
        XCTAssertEqual(plan.unsupportedCount, 3)
        XCTAssertEqual(plan.items.filter { if case .unsupported(.changedIdentity) = $0.outcome { true } else { false } }.count, 1)
        XCTAssertEqual(plan.items.filter { if case .unsupported(.unsupportedImage) = $0.outcome { true } else { false } }.count, 1)
        XCTAssertEqual(plan.items.filter { if case .unsupported(.folder) = $0.outcome { true } else { false } }.count, 1)
        XCTAssertEqual(session.stagedInputs.count, 6)
        XCTAssertEqual(session.startedJobCount, 0)
        captureReviewWorkflowIfRequested(session: session, recipes: recipes, history: history)
        let duplicateOutcome = await session.reviewBasketItems(store: reloaded, expectedItems: snapshot, topology: topology, recipe: reviewRecipe)
        XCTAssertEqual(duplicateOutcome, .busy,
                       "duplicate invocation preserves the existing preview rather than overwriting it")

        // Relaunch through real persisted Basket rows. No file or recipe state is rewritten.
        let relaunchedBasket = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: key, copiesFolderName: "BasketCopies0")
        let freshSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let relaunch = await freshSession.reviewBasketItems(store: relaunchedBasket, expectedItems: relaunchedBasket.items, topology: topology, recipe: reviewRecipe)
        guard case .staged(let relaunchedPlan) = relaunch else { return XCTFail("persisted Basket did not stage") }
        XCTAssertEqual(relaunchedPlan.readyCount, 3)
        XCTAssertEqual(freshSession.startedJobCount, 0)
        XCTAssertEqual(try [a,b,copyFile,note].map { try Data(contentsOf: $0) }, before)

        // A different item snapshot or topology fails closed.
        let staleSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let staleItemsOutcome = await staleSession.reviewBasketItems(store: relaunchedBasket, expectedItems: Array(relaunchedBasket.items.dropFirst()), topology: topology, recipe: reviewRecipe)
        XCTAssertEqual(staleItemsOutcome, .changed)
        var otherTopology = topology
        otherTopology = BasketSlotTopology(basketEnabled: topology.basketEnabled, multi: !topology.multi, maximum: topology.maximum)
        let staleTopologyOutcome = await staleSession.reviewBasketItems(store: relaunchedBasket, expectedItems: relaunchedBasket.items, topology: otherTopology, recipe: reviewRecipe)
        XCTAssertEqual(staleTopologyOutcome, .changed)
    }

    func testScopedBasketReviewUsesExactFileAndFolderWithoutCopyFailedDisappearing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("A/same.png"), b = root.appendingPathComponent("B/same.png")
        let pinned = root.appendingPathComponent("pinned.png"), failed = root.appendingPathComponent("failed.png")
        try FileManager.default.createDirectory(at: a.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
        for u in [a,b,pinned,failed] { try Data(u.lastPathComponent.utf8).write(to: u) }
        let dest = root.appendingPathComponent("Dest", isDirectory: true); try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults, key = BasketSlots.storeKey(forSlot: 0)
        let basket = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies"), key: key, copiesFolderName: "Copies")
        basket.addIdentityTrackedDirectFiles([a,b,pinned])
        var rows = basket.items
        for i in rows.indices {
            if rows[i].path == a.path || rows[i].path == b.path { rows[i].folderID = "group" }
            if rows[i].path == pinned.path { rows[i].pinned = true }
        }
        rows.append(ShelfTrayStore.Item(path: failed.path, copyFailed: true, folderID: "group"))
        rows.sort { $0.added > $1.added }
        defaults.set(try JSONEncoder().encode(rows), forKey: key)
        defaults.set(try JSONEncoder().encode([ShelfTrayStore.Folder(id: "group", name: "Group", path: root.path)]), forKey: ShelfTrayStore.foldersKey(forStore: key))
        let store = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies"), key: key, copiesFolderName: "Copies")
        let recipes = DropRecipeStore(defaults: defaults); let scopedRecipe = recipes.create(name: "Scoped", destinationPath: dest.path)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let topology = BasketSlotTopology.current(defaults: defaults)
        let fileItem = try XCTUnwrap(store.items.first { $0.path == a.path })
        let fileSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let fileOutcome = await fileSession.reviewBasketItems(store: store, expectedItems: [fileItem], topology: topology, scope: .file(fileItem.id, name: fileItem.name), recipe: scopedRecipe)
        guard case .staged(let filePlan) = fileOutcome else { return XCTFail("file scope did not stage: \(fileOutcome)") }
        XCTAssertEqual(filePlan.readyCount, 1); XCTAssertEqual(fileSession.stagedInputs.count, 1)
        XCTAssertFalse(fileSession.stagedInputs.contains { $0.url == pinned })

        let members = store.items(inFolder: "group")
        let folderSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let folderOutcome = await folderSession.reviewBasketItems(store: store, expectedItems: members, topology: topology, scope: .folder(id: "group", name: "Group"), recipe: scopedRecipe)
        guard case .staged(let folderPlan) = folderOutcome else { return XCTFail("folder scope did not stage: \(folderOutcome)") }
        XCTAssertEqual(folderPlan.readyCount, 2)
        XCTAssertEqual(folderPlan.unsupportedCount, 1)
        XCTAssertEqual(folderPlan.items.filter { if case .unsupported(.copyFailed) = $0.outcome { true } else { false } }.count, 1)
        XCTAssertEqual(folderSession.stagedInputs.count, 3, "exact folder members only; the pinned loose sibling stays out")
        XCTAssertFalse(folderSession.stagedInputs.contains { $0.url == pinned })
        XCTAssertEqual(folderSession.startedJobCount, 0)

        let changingSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let changing = Task { @MainActor in
            await changingSession.reviewBasketItems(store: store, expectedItems: members, topology: topology, scope: .folder(id: "group", name: "Group"), recipe: scopedRecipe)
        }
        DispatchQueue.main.async {
            if let member = store.items(inFolder: "group").first { store.remove(member) }
        }
        let changedOutcome = await changing.value
        XCTAssertEqual(changedOutcome, .changed, "folder membership changed during the asynchronous handoff")
        XCTAssertEqual(changingSession.startedJobCount, 0)
    }

    func testBasketReviewBindsChosenRecipeAndRejectsEditDuringGap() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input.png"), dest = root.appendingPathComponent("Dest", isDirectory: true)
        try Data("input".utf8).write(to: input); try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let defaults = TestDefaults.make().defaults, key = BasketSlots.storeKey(forSlot: 0)
        let basket = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies"), key: key, copiesFolderName: "Copies")
        basket.addIdentityTrackedDirectFiles([input])
        let recipes = DropRecipeStore(defaults: defaults)
        let first = recipes.create(name: "One", destinationPath: dest.path)
        var second = recipes.create(name: "Two", destinationPath: dest.path)
        second.suffix = "-two"; recipes.update(second); second = recipes.recipes.first { $0.id == second.id }!
        recipes.select(first.id)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let topology = BasketSlotTopology.current(defaults: defaults)
        let items = basket.items
        let session = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let outcome = await session.reviewBasketItems(store: basket, expectedItems: items, topology: topology, recipe: second)
        guard case .staged(let plan) = outcome else { return XCTFail("chosen recipe did not stage: \(outcome)") }
        XCTAssertTrue(plan.items.contains { if case .ready(let name, _, _) = $0.outcome { name.contains("-two") } else { false } })
        XCTAssertEqual(recipes.selectedRecipe?.id, first.id, "Basket choice must not change the global recipe selection")
        XCTAssertEqual(session.startedJobCount, 0)
        captureReviewWorkflowIfRequested(session: session, recipes: recipes, history: history)

        let staleSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let stale = Task { @MainActor in
            await staleSession.reviewBasketItems(store: basket, expectedItems: items, topology: topology, recipe: second)
        }
        DispatchQueue.main.async {
            var edited = second; edited.quality = 0.5; recipes.update(edited)
        }
        let staleOutcome = await stale.value
        XCTAssertEqual(staleOutcome, .recipeChanged)
        XCTAssertNil(staleSession.stagedBatch)
        XCTAssertEqual(staleSession.startedJobCount, 0)
    }

    func testBasketReviewPlanningMainActorResponsiveness() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let dest = root.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        var urls: [URL] = []
        for index in 0..<2000 {
            let url = root.appendingPathComponent(String(format: "input-%03d.png", index))
            try Data("input\(index)".utf8).write(to: url)
            urls.append(url)
        }
        let defaults = TestDefaults.make().defaults, key = BasketSlots.storeKey(forSlot: 0)
        let basket = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies"), key: key, copiesFolderName: "Copies")
        basket.addIdentityTrackedDirectFiles(urls)
        let recipes = DropRecipeStore(defaults: defaults)
        let recipe = recipes.create(name: "Responsive", destinationPath: dest.path)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let session = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        var beats: [Date] = []
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                beats.append(Date())
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        let started = Date()
        let outcome = await session.reviewBasketItems(store: basket, expectedItems: basket.items, topology: BasketSlotTopology.current(defaults: defaults), recipe: recipe)
        let elapsed = Date().timeIntervalSince(started)
        heartbeat.cancel()
        _ = await heartbeat.value
        guard case .staged(let largePlan) = outcome else { return XCTFail("large Basket did not stage: \(outcome)") }
        XCTAssertEqual(largePlan.items.count, 2000, "large explicit review must not truncate silently")
        XCTAssertEqual(largePlan.readyCount, 2000)
        XCTAssertEqual(largePlan.items.first?.sourceName, "input-000.png")
        XCTAssertEqual(largePlan.items.last?.sourceName, "input-1999.png")
        var longest = 0.0
        for pair in zip(beats, beats.dropFirst()) { longest = max(longest, pair.1.timeIntervalSince(pair.0)) }
        print("BASKET_REVIEW_RESPONSIVENESS files=2000 elapsed_ms=\(elapsed * 1000) heartbeat_max_gap_ms=\(longest * 1000) beats=\(beats.count)")
        XCTAssertGreaterThan(beats.count, 5, "main-loop heartbeat must continue while explicit Basket planning runs")
        XCTAssertLessThan(longest, PerfBudget.loadScaledMilliseconds(50) / 1_000, "planning must not starve the shared session MainActor")
    }

    func testBasketReviewCancellationAndPlanningScopeChangeFailClosed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let dest = root.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let urls = try (0..<300).map { index -> URL in
            let url = root.appendingPathComponent("cancel\(index).png")
            try Data("x".utf8).write(to: url)
            return url
        }
        let defaults = TestDefaults.make().defaults, key = BasketSlots.storeKey(forSlot: 0)
        let basket = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies"), key: key, copiesFolderName: "Copies")
        basket.addIdentityTrackedDirectFiles(urls)
        let recipes = DropRecipeStore(defaults: defaults)
        let recipe = recipes.create(name: "Cancel", destinationPath: dest.path)
        let history = DropRecipeHistoryStore(fileURL: root.appendingPathComponent("history.json"))
        let topology = BasketSlotTopology.current(defaults: defaults)

        let cancelSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let cancelTask = Task { @MainActor in
            await cancelSession.reviewBasketItems(store: basket, expectedItems: basket.items, topology: topology, recipe: recipe)
        }
        while !cancelSession.isPreparingBasketReview { await Task.yield() }
        cancelSession.cancelBasketReview()
        let cancelOutcome = await cancelTask.value
        XCTAssertEqual(cancelOutcome, .cancelled)
        XCTAssertNil(cancelSession.stagedBatch)
        XCTAssertEqual(cancelSession.startedJobCount, 0)

        let changeSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let snapshot = basket.items
        let changeTask = Task { @MainActor in
            await changeSession.reviewBasketItems(store: basket, expectedItems: snapshot, topology: topology, recipe: recipe)
        }
        while !changeSession.isPreparingBasketReview { await Task.yield() }
        if let first = basket.items.first { basket.remove(first) }
        let changeOutcome = await changeTask.value
        XCTAssertEqual(changeOutcome, .changed)
        XCTAssertNil(changeSession.stagedBatch)
        XCTAssertEqual(changeSession.startedJobCount, 0)

        // Durable work created while planning is in flight is reloaded and
        // preserved at the publication boundary instead of being overwritten.
        let durableSession = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        let durableTask = Task { @MainActor in
            await durableSession.reviewBasketItems(store: basket, expectedItems: basket.items, topology: topology, recipe: recipe)
        }
        while !durableSession.isPreparingBasketReview { await Task.yield() }
        let later = root.appendingPathComponent("later.png")
        try Data("later".utf8).write(to: later)
        let draftInputs = DropRecipeInput.stage([later])
        let draft = try await history.storage.saveDraft(
            recipe: recipe, destinationIdentity: FileIdentity.current(for: dest),
            inputs: draftInputs, limit: DropRecipeHistoryStore.maxReportsPerBatch, replacing: nil
        )
        let durableOutcome = await durableTask.value
        XCTAssertEqual(durableOutcome, .busy)
        XCTAssertNil(durableSession.stagedBatch)
        XCTAssertEqual(durableSession.draftState, .saved(draft))
        XCTAssertEqual(durableSession.startedJobCount, 0)
    }

    func testPhysicalProcessBasketButtonRouteOpensSharedRunnerAndRefusesChangedTopology() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw XCTSkip("probe executable unavailable") }
        func run(_ phase: String) throws -> [String: Any] {
            let proc = Process(); proc.executableURL = executable
            proc.arguments = ["--drop-recipe-verify", phase, root.path]
            let home = root.appendingPathComponent("CFHome", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            var env = ProcessInfo.processInfo.environment; env["CFFIXED_USER_HOME"] = home.path; proc.environment = env
            try proc.run(); proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 0)
            let data = try Data(contentsOf: root.appendingPathComponent("basket-review-smoke.json"))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let seed = try run("basket-review-smoke")
        XCTAssertEqual(seed["phase"] as? String, "seeded")
        XCTAssertEqual(seed["slot1Count"] as? Int, 1)
        let firstPID = try XCTUnwrap(seed["pid"] as? Int)
        let a = root.appendingPathComponent("A/same.png")
        let b = root.appendingPathComponent("B/same.png")
        let managed = root.appendingPathComponent("managed.png")
        let hashes = try [a,b,managed].map { try Data(contentsOf: $0) }

        let second = try run("basket-review-smoke")
        XCTAssertNotEqual(second["pid"] as? Int, firstPID)
        XCTAssertEqual(second["active"] as? Bool, false)
        XCTAssertEqual(second["outcome"] as? String, "staged")
        XCTAssertEqual(second["ready"] as? Int, 3)
        XCTAssertEqual(second["skipped"] as? Int, 3)
        XCTAssertEqual(second["changedIdentity"] as? Int, 1)
        XCTAssertEqual(second["unsupported"] as? Int, 1)
        XCTAssertEqual(second["folder"] as? Int, 1)
        XCTAssertEqual(second["slot1Count"] as? Int, 1, "the occupied other slot remains outside scope")
        XCTAssertEqual(second["runnerVisible"] as? Bool, true)
        XCTAssertEqual(second["sameSession"] as? Bool, true)
        XCTAssertEqual(second["repeatBusy"] as? Bool, true)
        XCTAssertEqual(second["startedJobs"] as? Int, 0)
        XCTAssertEqual(second["captureWritten"] as? Bool, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("basket-review-runner.png").path))
        if let dir = ProcessInfo.processInfo.environment["DROPPY_BASKET_REVIEW_SHOT_DIR"] {
            let out = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: root.appendingPathComponent("basket-review-runner.png"), to: out.appendingPathComponent("basket-review-runner-process.png"))
        }
        XCTAssertEqual(try [a,b,managed].map { try Data(contentsOf: $0) }, hashes)

        let scoped = try run("basket-review-scoped")
        XCTAssertNotEqual(scoped["pid"] as? Int, second["pid"] as? Int)
        XCTAssertEqual(scoped["outcome"] as? String, "staged")
        XCTAssertEqual(scoped["ready"] as? Int, 1)
        XCTAssertEqual(scoped["skipped"] as? Int, 0)
        XCTAssertEqual(scoped["stagedCount"] as? Int, 1)
        XCTAssertEqual(scoped["slot1Count"] as? Int, 1)
        XCTAssertEqual(scoped["startedJobs"] as? Int, 0)

        let staleRecipe = try run("basket-review-recipe-stale")
        XCTAssertNotEqual(staleRecipe["pid"] as? Int, scoped["pid"] as? Int)
        XCTAssertEqual(staleRecipe["outcome"] as? String, "recipeChanged")
        XCTAssertEqual(staleRecipe["recipeChangedRefused"] as? Bool, true)
        XCTAssertEqual(staleRecipe["stagedCount"] as? Int, 0)
        XCTAssertEqual(staleRecipe["startedJobs"] as? Int, 0)

        let third = try run("basket-review-smoke-c")
        XCTAssertNotEqual(third["pid"] as? Int, second["pid"] as? Int)
        XCTAssertEqual(third["outcome"] as? String, "changed")
        XCTAssertEqual(third["multiChangedRefused"] as? Bool, true)
        XCTAssertEqual(third["startedJobs"] as? Int, 0)
        XCTAssertEqual(third["slot1Count"] as? Int, 1)
        XCTAssertEqual(try [a,b,managed].map { try Data(contentsOf: $0) }, hashes)

        // A fourth physical process creates a real persisted remainder draft,
        // then invokes the same route. The handoff refuses instead of hiding
        // or overwriting that durable review path, and the draft survives.
        let draftSource = root.appendingPathComponent("later.png")
        let draftBytes = try Data(contentsOf: draftSource)
        let fourth = try run("basket-review-smoke-d")
        XCTAssertNotEqual(fourth["pid"] as? Int, third["pid"] as? Int)
        XCTAssertEqual(fourth["active"] as? Bool, false)
        XCTAssertEqual(fourth["outcome"] as? String, "busy")
        XCTAssertEqual(fourth["draftRefused"] as? Bool, true)
        XCTAssertEqual(fourth["draftPreserved"] as? Bool, true)
        XCTAssertEqual(fourth["stagedCount"] as? Int, 0)
        XCTAssertEqual(fourth["startedJobs"] as? Int, 0)
        XCTAssertEqual(try Data(contentsOf: draftSource), draftBytes)
        XCTAssertEqual(try [a,b,managed].map { try Data(contentsOf: $0) }, hashes)
    }

    func testPhysicalProcessBasketReviewCancellationDiscardsPreview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw XCTSkip("probe executable unavailable") }
        func run(_ phase: String, report: String) throws -> [String: Any] {
            let proc = Process(); proc.executableURL = executable
            proc.arguments = ["--drop-recipe-verify", phase, root.path]
            let home = root.appendingPathComponent("CFHome", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            var env = ProcessInfo.processInfo.environment; env["CFFIXED_USER_HOME"] = home.path; proc.environment = env
            try proc.run(); proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 0)
            let data = try Data(contentsOf: root.appendingPathComponent(report))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let seed = try run("basket-review-smoke", report: "basket-review-smoke.json")
        XCTAssertEqual(seed["phase"] as? String, "seeded")
        let cancel = try run("basket-review-cancel", report: "basket-review-cancel.json")
        XCTAssertEqual(cancel["phase"] as? String, "cancel")
        XCTAssertEqual(cancel["active"] as? Bool, false)
        XCTAssertEqual(cancel["sawPreparing"] as? Bool, true)
        XCTAssertEqual(cancel["outcome"] as? String, "cancelled")
        XCTAssertEqual(cancel["inputCount"] as? Int, 4_000)
        XCTAssertGreaterThan(cancel["basketCount"] as? Int ?? 0, 4_000)
        XCTAssertEqual(cancel["stagedCount"] as? Int, 0)
        XCTAssertEqual(cancel["hasPreview"] as? Bool, false)
        XCTAssertEqual(cancel["startedJobs"] as? Int, 0)
        XCTAssertEqual(cancel["sourceBytesUnchanged"] as? Bool, true)
        XCTAssertEqual(cancel["globalSelectionUnchanged"] as? Bool, true)
    }

    func testPhysicalBasketRecipeRoundTrip501ResumeAndExportBack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("DroppyApp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw XCTSkip("probe executable unavailable") }
        func run(_ phase: String) throws -> [String: Any] {
            let proc = Process(); proc.executableURL = executable
            proc.arguments = ["--drop-recipe-verify", phase, root.path]
            let home = root.appendingPathComponent("CFHome", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            var env = ProcessInfo.processInfo.environment; env["CFFIXED_USER_HOME"] = home.path; proc.environment = env
            try proc.run(); proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 0)
            let data = try Data(contentsOf: root.appendingPathComponent("\(phase).json"))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            if let dir = ProcessInfo.processInfo.environment["DROPPY_ROUNDTRIP_EVIDENCE_DIR"] {
                let out = URL(fileURLWithPath: dir, isDirectory: true)
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                try? data.write(to: out.appendingPathComponent("\(phase).json"), options: .atomic)
            }
            return object
        }
        let seed = try run("basket-roundtrip-seed")
        XCTAssertEqual(seed["phase"] as? String, "seeded")
        XCTAssertEqual(seed["ready"] as? Int, 501)
        let seedPID = try XCTUnwrap(seed["pid"] as? Int)
        let src = root.appendingPathComponent("RoundSources", isDirectory: true)
        let export = root.appendingPathComponent("RoundExport", isDirectory: true)
        let sourceURLs = (0..<501).map { src.appendingPathComponent(String(format: "round-%03d.png", $0)) }
        let sourceHashes = try sourceURLs.map { try Data(contentsOf: $0) }
        let protected = ["pinned-sibling.png", "other-slot.png", "target-pin.png"].map { src.appendingPathComponent($0) }
        let protectedHashes = try protected.map { try Data(contentsOf: $0) }

        let first = try run("basket-roundtrip-first")
        XCTAssertNotEqual(first["pid"] as? Int, seedPID)
        let firstPID = try XCTUnwrap(first["pid"] as? Int)
        XCTAssertEqual(first["active"] as? Bool, false)
        XCTAssertEqual(first["initialReady"] as? Int, 501)
        XCTAssertEqual(first["initialSkipped"] as? Int, 2)
        XCTAssertEqual(first["firstReady"] as? Int, 500)
        XCTAssertEqual(first["firstSkipped"] as? Int, 2)
        XCTAssertEqual(first["completed"] as? Int, 500)
        XCTAssertEqual(first["pendingAfterFirst"] as? Int, 1)
        XCTAssertEqual(first["draftSaved"] as? Int, 1)
        XCTAssertEqual(first["outputsAfterFirstCount"] as? Int, 500)
        XCTAssertEqual(first["firstOutput"] as? String, "round-000-two.jpg")
        XCTAssertEqual(first["lastFirstPartOutput"] as? String, "round-499-two.jpg")
        XCTAssertEqual(first["noSecondPartAutoStart"] as? Bool, true)
        XCTAssertEqual(first["globalSelectionUnchanged"] as? Bool, true)
        XCTAssertEqual(first["slot1Count"] as? Int, 1)
        XCTAssertEqual(first["slot2Count"] as? Int, 1)
        // Job provenance after part 1: root archived with no jobID, the saved
        // remainder draft carries the root id, and no combined receipt exists.
        XCTAssertEqual(first["part1Archived"] as? Bool, true)
        XCTAssertEqual(first["part1JobIDNil"] as? Bool, true)
        XCTAssertEqual(first["draftJobIDIsPart1"] as? Bool, true)
        XCTAssertEqual(first["firstJobMemberCount"] as? Int, 0)
        XCTAssertEqual(first["firstReceiptUnapprovedReady"] as? Int, 1)
        XCTAssertEqual(first["firstReceiptCompleted"] as? Int, 500)
        XCTAssertEqual(first["firstReceiptInputs"] as? Int, 502)
        XCTAssertEqual(first["firstReceiptShowsUnapproved"] as? Bool, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: export.appendingPathComponent("round-500-two.jpg").path))
        let firstOut = export.appendingPathComponent("round-000-two.jpg")
        XCTAssertEqual(try Data(contentsOf: firstOut).prefix(2), Data([0xFF, 0xD8]), "first export is a real JPEG")
        XCTAssertEqual(NSImage(contentsOf: firstOut)?.size, NSSize(width: 16, height: 16))
        XCTAssertEqual(try sourceURLs.map { try Data(contentsOf: $0) }, sourceHashes)
        XCTAssertEqual(try protected.map { try Data(contentsOf: $0) }, protectedHashes)

        let resume = try run("basket-roundtrip-resume")
        XCTAssertNotEqual(resume["pid"] as? Int, firstPID)
        XCTAssertEqual(resume["active"] as? Bool, false)
        XCTAssertEqual(resume["draftPending"] as? Int, 1)
        XCTAssertEqual(resume["finalReady"] as? Int, 1)
        XCTAssertEqual(resume["outputsBeforeConfirm"] as? Int, 500)
        XCTAssertEqual(resume["startedBeforeConfirm"] as? Int, 0)
        XCTAssertEqual(resume["unapprovedStartRefused"] as? Bool, true)

        // Lone-root "Review saved remainder" handoff: at relaunch part 1 is a
        // lone Recent root — zero continuation records, so no job-results
        // scope exists yet — and the durable draft's persisted jobID == root
        // id is the only evidence. The card path stages the same explicit
        // preview: one file, no output, no start until approval below.
        XCTAssertEqual(resume["loneRootFound"] as? Bool, true)
        XCTAssertEqual(resume["loneNoJobMembers"] as? Bool, true,
                       "zero continuation records at handoff time — the gap this closes")
        XCTAssertEqual(resume["loneHandoffRecords"] as? Int, 1)
        XCTAssertEqual(resume["loneIsDraft"] as? Bool, true)
        XCTAssertEqual(resume["loneCanOpen"] as? Bool, true)
        XCTAssertEqual(resume["loneStagedDraft"] as? Bool, true,
                       "handoff stages the saved-draft preview origin")
        XCTAssertEqual(resume["loneStagedCount"] as? Int, 1,
                       "the saved remainder is exactly the one remaining file")
        XCTAssertEqual(resume["loneStartedJobs"] as? Int, 0)
        XCTAssertEqual(resume["loneArchiveUnchanged"] as? Bool, true)
        XCTAssertEqual(resume["loneOutputsUnchanged"] as? Bool, true)
        XCTAssertEqual(resume["loneDraftStillSaved"] as? Bool, true)
        XCTAssertEqual(resume["loneForeignEmpty"] as? Bool, true)
        XCTAssertEqual(resume["loneForeignReason"] as? String, "otherJob")
        XCTAssertEqual(resume["finalCompleted"] as? Int, 1)
        XCTAssertEqual(resume["finalOutputCount"] as? Int, 501)
        XCTAssertEqual(resume["menuFSChecks"] as? Int, 0)
        XCTAssertEqual(resume["addAdded"] as? Int, 1)
        XCTAssertEqual(resume["addAlreadyPresent"] as? Int, 0)
        XCTAssertEqual(resume["addChanged"] as? Int, 0)
        XCTAssertEqual(resume["addSlot"] as? Int, 2)
        XCTAssertEqual(resume["slot1Count"] as? Int, 1)
        XCTAssertEqual(resume["slot2Count"] as? Int, 2)
        XCTAssertEqual(resume["slot2PinnedCount"] as? Int, 1)
        XCTAssertEqual(resume["globalSelectionUnchanged"] as? Bool, true)
        let finalOut = export.appendingPathComponent("round-500-two.jpg")
        XCTAssertEqual(try Data(contentsOf: finalOut).prefix(2), Data([0xFF, 0xD8]), "final export is a real JPEG")
        XCTAssertEqual(NSImage(contentsOf: finalOut)?.size, NSSize(width: 16, height: 16))
        let slot2Paths = try XCTUnwrap(resume["slot2Paths"] as? [String])
        XCTAssertEqual(Set(slot2Paths).count, 2)
        XCTAssertTrue(slot2Paths.contains(finalOut.path))
        XCTAssertTrue(slot2Paths.contains(src.appendingPathComponent("target-pin.png").path))
        XCTAssertEqual(try sourceURLs.map { try Data(contentsOf: $0) }, sourceHashes)
        XCTAssertEqual(try protected.map { try Data(contentsOf: $0) }, protectedHashes)

        // Combined job receipt across the two proven parts of one approved
        // multipart job: complete, 501 actual outputs, unrelated same-recipe
        // batch excluded, byte-identical preview/export, guarded save paths.
        XCTAssertEqual(resume["jobPartCount"] as? Int, 2)
        XCTAssertEqual(resume["jobStatus"] as? String, "complete")
        XCTAssertEqual(resume["jobInputs"] as? Int, 503)
        XCTAssertEqual(resume["jobCompleted"] as? Int, 501)
        XCTAssertEqual(resume["jobFailed"] as? Int, 0)
        XCTAssertEqual(resume["jobUnapprovedReady"] as? Int, 0)
        XCTAssertEqual(resume["jobRecordedReports"] as? Int, 501)
        XCTAssertEqual(resume["part2JobIDIsRoot"] as? Bool, true)
        XCTAssertEqual(resume["part1JobIDNil"] as? Bool, true)
        XCTAssertEqual(resume["part2JobPartIndex"] as? Int, 2,
                       "the approved second part's position persists through the durable handoff")
        XCTAssertEqual(resume["remainderDraftPartIndex"] as? Int, 3,
                       "the saved remainder draft carries the next approved position")
        XCTAssertEqual(resume["jobCoverageProven"] as? Bool, true,
                       "contiguous indexed coverage from the root proves the whole approved job")
        XCTAssertEqual(resume["jobMissingParts"] as? String, "none")
        XCTAssertEqual(resume["receiptFSChecksDuringRender"] as? Int, 0)
        XCTAssertEqual(resume["checkedScope"] as? String, "explicit_user_check")
        XCTAssertEqual(resume["unrelatedArchiveWriteOK"] as? Bool, true)
        XCTAssertEqual(resume["reloadedArchiveCount"] as? Int, 3)
        XCTAssertEqual(resume["reloadedJobMemberCount"] as? Int, 2)
        XCTAssertEqual(resume["unrelatedExcluded"] as? Bool, true)
        XCTAssertEqual(resume["jobTextHas501"] as? Bool, true)
        XCTAssertEqual(resume["jobTextHasMarkers"] as? Bool, true)
        XCTAssertEqual(resume["destUnchangedByReceipt"] as? Bool, true)

        // Job-results scope after relaunch: the proven jobID linkage opens a
        // scoped Recent view over exactly the two archived parts. The
        // unrelated same-name batch is excluded, browse/search stay
        // snapshot-only, explicit per-part selections are verified at the
        // Basket boundary, and archive/file tampering fails closed.
        XCTAssertEqual(resume["scopeOpened"] as? Bool, true)
        XCTAssertEqual(resume["scopeMemberCount"] as? Int, 2)
        XCTAssertEqual(resume["scopeRootIsJobRoot"] as? Bool, true)
        XCTAssertEqual(resume["scopeUnrelatedExcluded"] as? Bool, true)
        XCTAssertEqual(resume["scopeBrowseTotal"] as? Int, 501)
        XCTAssertEqual(resume["scopeGlobalBrowseTotal"] as? Int, 502)
        XCTAssertEqual(resume["scopeSameNameScoped"] as? Int, 1,
                       "same-name unrelated row must not match inside the job scope")
        XCTAssertEqual(resume["scopeSameNameGlobal"] as? Int, 2)
        XCTAssertEqual(resume["scopeUnrelatedScoped"] as? Int, 0)
        XCTAssertEqual(resume["scopeUnrelatedGlobal"] as? Int, 1)
        XCTAssertEqual(resume["scopeFSChecks"] as? Int, 0)
        XCTAssertEqual(resume["scopeForeignRefused"] as? Bool, true)
        XCTAssertEqual(resume["scopeRootRemovedInvalidates"] as? Bool, true)
        XCTAssertEqual(resume["scopeSelections"] as? Int, 2)
        XCTAssertEqual(resume["scopeAddRequested"] as? Int, 2)
        XCTAssertEqual(resume["scopeAddAdded"] as? Int, 1,
                       "part-1 output lands in the chosen slot; part-2 output dedupes against slot 2")
        XCTAssertEqual(resume["scopeAddAlreadyPresent"] as? Int, 1)
        XCTAssertEqual(resume["scopeAddMissing"] as? Int, 0)
        XCTAssertEqual(resume["scopeAddChanged"] as? Int, 0)
        XCTAssertEqual(resume["scopeAddSlot"] as? Int, 1)
        XCTAssertEqual(resume["scopeDedupAdded"] as? Int, 0)
        XCTAssertEqual(resume["scopeDedupAlreadyPresent"] as? Int, 2)
        XCTAssertEqual(resume["scopeChangedAdded"] as? Int, 0)
        XCTAssertEqual(resume["scopeChangedChanged"] as? Int, 1,
                       "a tampered output file is refused, never added")
        XCTAssertEqual(resume["scopeStaleAdded"] as? Int, 0)
        XCTAssertEqual(resume["scopeStaleChanged"] as? Int, 2,
                       "cleared archive invalidates pinned selections: changed, no fallback")
        XCTAssertEqual(resume["scopeInPlaceAdded"] as? Int, 0,
                       "an in-place edit after review must never be parked on the stale evidence")
        XCTAssertEqual(resume["scopeInPlaceChanged"] as? Int, 1)
        XCTAssertEqual(resume["scopeInPlaceReAdded"] as? Int, 1,
                       "a fresh review of the edited content parks it deliberately")
        XCTAssertEqual(resume["scopeInPlaceReAlreadyPresent"] as? Int, 0)
        XCTAssertEqual(resume["scopeInvalidAfterClear"] as? Bool, true)
        XCTAssertEqual(resume["scopeSlot1Count"] as? Int, 3,
                       "round-001, the deduped round-500, and the deliberately re-reviewed edited round-003")
        XCTAssertEqual(resume["scopeSlot1HasRound001"] as? Bool, true)
        XCTAssertEqual(resume["scopeSlot2PinnedPreserved"] as? Bool, true)

        // Scoped "Review saved remainder" handoff on the proven two-part job:
        // a durable draft carrying the persisted root id resolves as exactly
        // this job's saved remainder through a fresh (relaunch-equivalent)
        // session, stages the same saved-draft preview the ordinary path
        // would — and still produces no output until a separate explicit
        // confirm. The unrelated same-name batch's id never resolves it.
        XCTAssertEqual(resume["remainderRecordCount"] as? Int, 1,
                       "exactly one proven remainder record for this job")
        XCTAssertEqual(resume["remainderIsDraft"] as? Bool, true,
                       "the proven record is the injected saved draft itself")
        XCTAssertEqual(resume["remainderPending"] as? Int, 1)
        XCTAssertEqual(resume["remainderCanOpen"] as? Bool, true)
        XCTAssertEqual(resume["remainderStagedDraft"] as? Bool, true,
                       "handoff stages the saved-draft preview origin")
        XCTAssertEqual(resume["remainderStartedJobs"] as? Int, 0,
                       "staging the remainder never starts a job")
        XCTAssertEqual(resume["remainderArchiveUnchanged"] as? Bool, true)
        XCTAssertEqual(resume["remainderDraftStillSaved"] as? Bool, true,
                       "draft stays durable until explicit approval consumes it")
        XCTAssertEqual(resume["remainderForeignEmpty"] as? Bool, true,
                       "the unrelated batch's id never resolves this remainder")
        XCTAssertEqual(resume["remainderForeignReason"] as? String, "otherJob")
        XCTAssertEqual(resume["remainderAfterClearSameJob"] as? Bool, true,
                       "cleared archive kills the scope but the draft stays bound to its job — no fallback")
        let saveOutcomes = try XCTUnwrap(resume["saveOutcomes"] as? [String])
        XCTAssertTrue(saveOutcomes.contains("text_written_match"), "saved text must equal preview bytes: \(saveOutcomes)")
        XCTAssertTrue(saveOutcomes.contains("csv_written_match"), "saved CSV must equal preview bytes: \(saveOutcomes)")
        XCTAssertTrue(saveOutcomes.contains("collision"))
        XCTAssertTrue(saveOutcomes.contains("collision_preserved"))
        XCTAssertTrue(saveOutcomes.contains("cancelled"))
        XCTAssertTrue(saveOutcomes.contains("stale"))
        XCTAssertTrue(saveOutcomes.contains("stale_clean"))
        XCTAssertFalse(saveOutcomes.contains { $0.contains("mismatch") || $0.contains("overwritten") || $0.contains("stale_wrote") })
        // The saved job receipt is a real file at the explicitly chosen path.
        let savedJob = root.appendingPathComponent("job-receipt.txt")
        let savedJobText = try String(contentsOf: savedJob, encoding: .utf8)
        XCTAssertTrue(savedJobText.contains("droppy_job_receipt=1"))
        XCTAssertTrue(savedJobText.contains("job_status=complete"))
        XCTAssertTrue(savedJobText.contains("completed=501"))
        XCTAssertFalse(savedJobText.contains(root.path), "receipt never exposes absolute paths")
    }

    func testRelinkKeepsMissingRowWhileAnotherBasketHoldsChosenFile() throws {
        let (root, copies) = try makeFolders()
        let defaults = TestDefaults.make().defaults
        let key = BasketSlots.storeKey(forSlot: 0)
        let missing = ShelfTrayStore.Item(path: root.appendingPathComponent("old.txt").path, pinned: true)
        defaults.set(try JSONEncoder().encode([missing]), forKey: key)
        let first = ShelfTrayStore(defaults: defaults, copiesFolder: copies, key: key, copiesFolderName: "BasketCopies0")
        let other = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("OtherCopies"),
                                   key: BasketSlots.storeKey(forSlot: 1), copiesFolderName: "BasketCopies1")
        let chosen = root.appendingPathComponent("chosen.txt")
        try Data("file".utf8).write(to: chosen)
        other.add([chosen])

        XCTAssertEqual(first.relink(id: missing.id, to: chosen), .alreadyInTray)
        XCTAssertEqual(first.items, [missing])
        XCTAssertEqual(try JSONDecoder().decode([ShelfTrayStore.Item].self, from: XCTUnwrap(defaults.data(forKey: key))), [missing])

        other.remove(try XCTUnwrap(other.items.first))
        XCTAssertEqual(first.relink(id: missing.id, to: chosen), .linked)
        XCTAssertEqual(first.items.map(\.id), [missing.id])
        XCTAssertEqual(first.items.map(\.path), [chosen.path])
    }
}
