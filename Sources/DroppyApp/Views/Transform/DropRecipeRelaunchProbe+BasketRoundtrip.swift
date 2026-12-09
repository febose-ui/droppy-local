import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    static func executeBasketRoundtrip(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {

        func writeRoundReport(_ fields: [String: Any]) -> Int32 {
            var report = fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["active"] = NSApp.isActive
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
                  (try? data.write(to: root.appendingPathComponent("\(phase).json"), options: .atomic)) != nil else { return 91 }
            return 0
        }
        func writePNG(_ url: URL) throws {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
        }
        let marker = root.appendingPathComponent("basket-roundtrip-seeded")
        let defaults = recipeStore.defaultsDomain
        let key0 = BasketSlots.storeKey(forSlot: 0)
        let key1 = BasketSlots.storeKey(forSlot: 1)
        let key2 = BasketSlots.storeKey(forSlot: 2)
        let roundSrc = root.appendingPathComponent("RoundSources", isDirectory: true)
        let roundDest = root.appendingPathComponent("RoundExport", isDirectory: true)

        if !FileManager.default.fileExists(atPath: marker.path) {
            guard phase == "basket-roundtrip-seed" else { return 92 }
            guard (try? FileManager.default.createDirectory(at: roundSrc, withIntermediateDirectories: true)) != nil else { return 92 }
            guard (try? FileManager.default.createDirectory(at: roundDest, withIntermediateDirectories: true)) != nil else { return 92 }
            var ready: [URL] = []
            for index in 0..<501 {
                let url = roundSrc.appendingPathComponent(String(format: "round-%03d.png", index))
                guard (try? writePNG(url)) != nil else { return 92 }
                ready.append(url)
            }
            let note = roundSrc.appendingPathComponent("note.txt")
            guard (try? Data("skip".utf8).write(to: note, options: .atomic)) != nil else { return 92 }
            let folder = roundSrc.appendingPathComponent("Folder", isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return 92 }
            let pinned = roundSrc.appendingPathComponent("pinned-sibling.png")
            guard (try? writePNG(pinned)) != nil else { return 92 }
            let otherSlotFile = roundSrc.appendingPathComponent("other-slot.png")
            guard (try? writePNG(otherSlotFile)) != nil else { return 92 }
            let targetPin = roundSrc.appendingPathComponent("target-pin.png")
            guard (try? writePNG(targetPin)) != nil else { return 92 }

            // Two presets: the global selection is One, while the Basket
            // flow intentionally binds non-global Two.
            let first = recipeStore.create(name: "One", destinationPath: roundDest.path)
            var second = recipeStore.create(name: "Two", destinationPath: roundDest.path)
            second.suffix = "-two"
            recipeStore.update(second)
            recipeStore.select(first.id)

            let store0 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies0"), key: key0, copiesFolderName: "Copies0")
            store0.addIdentityTrackedDirectFiles(ready + [pinned])
            var rows = store0.items
            let readyPaths = Set(ready.map(\.path))
            for index in rows.indices {
                if readyPaths.contains(rows[index].path) { rows[index].folderID = "round" }
                if rows[index].path == pinned.path { rows[index].pinned = true }
            }
            rows.append(ShelfTrayStore.Item(path: note.path, folderID: "round"))
            rows.append(ShelfTrayStore.Item(path: folder.path, folderID: "round"))
            guard let rowsData = try? JSONEncoder().encode(rows),
                  let foldersData = try? JSONEncoder().encode([ShelfTrayStore.Folder(id: "round", name: "Round", path: roundSrc.path)]) else { return 92 }
            defaults.set(rowsData, forKey: key0)
            defaults.set(foldersData, forKey: ShelfTrayStore.foldersKey(forStore: key0))
            let store1 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies1"), key: key1, copiesFolderName: "Copies1")
            store1.addIdentityTrackedDirectFiles([otherSlotFile])
            let store2 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies2"), key: key2, copiesFolderName: "Copies2")
            store2.addIdentityTrackedDirectFiles([targetPin])
            if let pin = store2.items.first { store2.togglePin(id: pin.id) }
            defaults.synchronize()
            guard (try? Data("seeded".utf8).write(to: marker, options: .atomic)) != nil else { return 92 }
            return writeRoundReport(["phase": "seeded", "ready": ready.count, "slot1Count": store1.items.count])
        }

        guard phase != "basket-roundtrip-seed" else {
            return writeRoundReport(["phase": "alreadySeeded"])
        }
        let basketController = BasketController(defaults: defaults, recipeSession: session, recipesController: controller)
        let store0 = basketController.store(forSlot: 0)
        let topology = BasketSlotTopology.current(defaults: defaults)
        let globalID = recipeStore.selectedRecipe?.id
        guard let chosen = recipeStore.recipes.first(where: { $0.name == "Two" }) else { return 93 }

        if phase == "basket-roundtrip-first" {
            let members = store0.items(inFolder: "round")
            let outcome = await basketController.invokeReviewInRecipesFromBasketAction(
                slot: 0, items: members, topology: topology,
                scope: .folder(id: "round", name: "Round"), recipe: chosen
            ).value
            guard case .staged(let initialPlan) = outcome else { return 94 }
            guard let full = session.stagedBatch else { return 95 }
            await session.previewPart(limit: DropRecipeHistoryStore.maxReportsPerBatch, reviewing: full.id)?.value
            guard let preview = session.stagedBatch, let run = session.startRun(reviewing: preview.id) else { return 96 }
            await run.value
            guard let summary = session.phase.finishedSummary else { return 97 }
            let outputsAfterFirst = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
            await session.saveRemainingDraft(after: summary.id)
            guard case .saved(let draft) = session.draftState else { return 98 }
            // Job-receipt provenance: part 1 archives as the job root
            // (jobID nil), the saved remainder draft carries that root id,
            // and no combined receipt exists until a continuation lands.
            await historyStore.ensureLoaded()
            let archivedPart1 = historyStore.batches.first { $0.id == summary.id }
            let firstReceipt = archivedPart1.map {
                DropRecipeBatchReceipt(batch: $0, recordSource: "archive")
            }
            let firstJobMembers = archivedPart1.flatMap {
                DropRecipeJobReceipt.members(for: $0, in: historyStore.batches)
            }
            return writeRoundReport([
                "initialReady": initialPlan.readyCount, "initialSkipped": initialPlan.unsupportedCount,
                "firstReady": preview.plan.readyCount, "firstSkipped": preview.plan.unsupportedCount,
                "completed": summary.succeededCount, "pendingAfterFirst": session.pendingPartCount,
                "draftSaved": draft.sources.count, "outputsAfterFirstCount": outputsAfterFirst.count,
                "firstOutput": outputsAfterFirst.first as Any, "lastFirstPartOutput": outputsAfterFirst.last as Any,
                "startedJobs": session.startedJobCount, "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == globalID,
                "slot1Count": basketController.store(forSlot: 1).items.count,
                "slot2Count": basketController.store(forSlot: 2).items.count,
                "noSecondPartAutoStart": session.startedJobCount == 1 && outputsAfterFirst.count == DropRecipeHistoryStore.maxReportsPerBatch,
                "part1Archived": archivedPart1 != nil,
                "part1JobIDNil": archivedPart1?.jobID == nil,
                "draftJobIDIsPart1": draft.jobID == summary.id,
                "firstJobMemberCount": firstJobMembers?.count ?? 0,
                "firstReceiptUnapprovedReady": firstReceipt?.counts.unapprovedReady ?? -1,
                "firstReceiptCompleted": firstReceipt?.counts.completed ?? -1,
                "firstReceiptInputs": firstReceipt.map { $0.counts.inputCount ?? -1 } ?? -1,
                "firstReceiptShowsUnapproved": firstReceipt?.content(format: .text).contains("unapproved_ready=1") == true
            ])
        }

        // Process C: relaunch, inspect/open the durable remainder, and require
        // the explicit preview ID before the final one-file part can run.
        let menuFSChecks = measureMenuBarOpenFSChecks(droppyStore: droppyStore, recipeStore: recipeStore, session: session)
        await session.ensureDraftLoaded()
        guard case .saved(let draft) = session.draftState else { return 99 }

        // Lone-root remainder handoff: part 1 sits in Recent with zero
        // continuation records — members(for:) proves no job yet — and the
        // saved draft's persisted jobID == root id is the only evidence.
        // The card path must stage the same explicit preview: one file,
        // no output, no start until the separate approval below.
        await historyStore.ensureLoaded()
        var loneRootFound = false
        var loneNoJobMembers = false
        var loneHandoffRecords = -1
        var loneIsDraft = false
        var loneCanOpen = false
        var loneStagedDraft = false
        var loneStagedCount = -1
        var loneStartedJobs = -1
        var loneArchiveUnchanged = false
        var loneOutputsUnchanged = false
        var loneDraftStillSaved = false
        var loneForeignEmpty = false
        var loneForeignReason = "skipped"
        if let loneRootID = draft.jobID,
           let loneRootBatch = historyStore.batches.first(where: { $0.id == loneRootID }) {
            loneRootFound = true
            loneNoJobMembers = DropRecipeJobReceipt.members(for: loneRootBatch, in: historyStore.batches) == nil
            if let loneHandoff = session.recentRemainderHandoff(for: loneRootBatch, in: historyStore.batches) {
                loneHandoffRecords = loneHandoff.records.count
                if case .draft(let proven) = loneHandoff.records.first {
                    loneIsDraft = true
                    loneCanOpen = session.canOpenDraft
                    let archiveBefore = historyStore.batches.count
                    let outputsBefore = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted())?.count ?? -1
                    await session.openDraft(proven)
                    loneStagedDraft = session.stagedBatch?.origin.draft == draft
                    loneStagedCount = session.stagedBatch?.inputs.count ?? -1
                    loneStartedJobs = session.startedJobCount
                    loneArchiveUnchanged = historyStore.batches.count == archiveBefore
                    loneDraftStillSaved = session.draftState == .saved(draft)
                    let outputsAfter = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted())?.count ?? -1
                    loneOutputsUnchanged = outputsBefore >= 0 && outputsAfter == outputsBefore
                }
                let foreignHandoff = session.jobRemainderHandoff(rootID: UUID())
                loneForeignEmpty = foreignHandoff.records.isEmpty
                switch foreignHandoff.unavailable {
                case .checking?: loneForeignReason = "checking"
                case .none?: loneForeignReason = "none"
                case .unproven?: loneForeignReason = "unproven"
                case .otherJob?: loneForeignReason = "otherJob"
                case nil: loneForeignReason = "nil"
                }
            }
        }
        await session.openDraft(draft)
        guard let finalPreview = session.stagedBatch else { return 100 }
        let outputsBeforeConfirm = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
        let startedBeforeConfirm = session.startedJobCount
        let unapprovedStart = session.startRun() == nil
        guard let confirm = session.startRun(reviewing: finalPreview.id) else { return 101 }
        await confirm.value
        guard let finalSummary = session.phase.finishedSummary else { return 102 }
        let finalOutputs = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []

        // Find the final verified export in Recent and add only that output
        // to explicit Basket 3 through the existing verified-output path.
        await historyStore.ensureLoaded()
        var selection: DropRecipeRecentOutputSelection?
        for batch in historyStore.batches {
            if let report = batch.reports.first(where: { $0.sourceName == "round-500.png" }),
               case .succeeded = report.status {
                selection = DropRecipeRecentOutputSelection(batch: batch, report: report, archiveRevision: historyStore.archiveRevision)
            }
        }
        guard let selection else { return 103 }
        let addTopology = BasketSlotTopology.current(defaults: defaults)
        let addResult = await BasketDelivery.addVerifiedOutputs(
            selections: [selection], historyStore: historyStore,
            destination: .slot(2, topology: addTopology), defaults: defaults
        )
        let slot2Rows = BasketDelivery.persistedItems(slot: 2, in: defaults)

        // Combined job receipt: the archived parts prove one user-approved
        // multipart job through persisted jobID linkage only. An unrelated
        // batch carrying the same recipe snapshot is merged into the archive
        // file and reloaded through the real decode path to prove it can
        // never join the job.
        var jobFields: [String: Any] = [:]
        var slot1CountBeforeScopeAdds = -1
        if let rootID = finalSummary.jobID,
           let rootBatch = historyStore.batches.first(where: { $0.id == rootID }),
           let partBatch = historyStore.batches.first(where: { $0.id == finalSummary.id }),
           partBatch.jobID == rootID, rootBatch.jobID == nil,
           let jobMembers = DropRecipeJobReceipt.members(for: partBatch, in: historyStore.batches) {
            let job = DropRecipeJobReceipt(members: jobMembers, recordSource: "archive")
            let jobText = job.content(format: .text)
            _ = job.content(format: .csv)
            let renderProbeBox = FSProbeCounter()
            DropRecipeFS.setAccessProbe { _ in renderProbeBox.increment() }
            _ = DropRecipeJobReceipt(members: jobMembers).content(format: .text)
            _ = DropRecipeJobReceipt(members: jobMembers).content(format: .csv)
            DropRecipeFS.setAccessProbe(nil)
            let renderProbe = renderProbeBox.value

            // Explicit check is the only file scan and covers every part.
            var snapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot] = [:]
            for member in jobMembers {
                snapshots[member.id] = await Task.detached(priority: .userInitiated) {
                    DropRecipeHistoryVerification.inspectBatch(member)
                }.value
            }
            let checkedJob = DropRecipeJobReceipt(members: jobMembers, liveSnapshots: snapshots,
                                                  checkedAt: Date(), recordSource: "archive")
            let checkedText = checkedJob.content(format: .text)

            // Unrelated same-recipe batch: identical recipe snapshot, no
            // jobID, and a source name identical to a real part-1 file so
            // scoped search must prove it can never join the job.
            // Written into the archive file, then reloaded fresh.
            let unrelatedReport = DropRecipeItemReport(
                id: UUID(),
                sourceURL: roundSrc.appendingPathComponent("unrelated.png"),
                sourceName: "round-000.png",
                sourceIdentity: nil, outputIdentity: nil,
                status: .succeeded(outputURL: roundDest.appendingPathComponent("unrelated-two.jpg"),
                                   width: 16, height: 16)
            )
            let unrelated = DropRecipeBatchRecord(
                id: UUID(), finishedAt: Date(), recipe: rootBatch.recipe,
                reports: [unrelatedReport], wasCancelled: false, completionState: .completed,
                destinationIdentity: rootBatch.destinationIdentity, inputCount: 1, jobID: nil
            )
            var merged = historyStore.batches + [unrelated]
            merged.sort { $0.finishedAt > $1.finishedAt }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let archiveWriteOK = (try? encoder.encode(DropRecipeHistoryStorage.Envelope(
                schemaVersion: DropRecipeHistoryStore.currentSchemaVersion, batches: merged
            )).write(to: historyStore.fileURL, options: .atomic)) != nil
            let receiptStore = DropRecipeHistoryStore(fileURL: historyStore.fileURL)
            await receiptStore.ensureLoaded()
            let reloadedCount = receiptStore.batches.count
            let reloadedMembers = DropRecipeJobReceipt.members(for: partBatch, in: receiptStore.batches)
            let reloadedJob = reloadedMembers.map {
                DropRecipeJobReceipt(members: $0, recordSource: "archive")
            }
            let request = reloadedMembers.map {
                DropRecipeReceiptRequest.job(root: $0[0], members: Array($0.dropFirst()),
                                             revision: receiptStore.archiveRevision)
            }
            let expectedJobText = reloadedJob?.content(format: .text)
            let expectedJobCSV = reloadedJob?.content(format: .csv)

            // Job-results scope: the same proven jobID linkage opens a
            // deliberate scoped view over exactly the archived parts.
            // Membership, browse and search stay snapshot-only; the
            // unrelated same-name batch can never join. Selections are
            // explicit picks — one verified output per distinct part —
            // and every file is re-verified at the Basket boundary.
            var openedScope: DropRecipeJobResultsScope?
            var scopeSelections: [DropRecipeRecentOutputSelection] = []
            var scopeBrowseTotal = -1
            var scopeGlobalBrowseTotal = -1
            var scopeSameNameScoped = -1
            var scopeSameNameGlobal = -1
            var scopeUnrelatedScoped = -1
            var scopeUnrelatedGlobal = -1
            var scopeFSChecks = -1
            var scopeForeignRefused = false
            var scopeRootRemovedInvalidates = false
            var scopeAddReport: BasketVerifiedOutputAdditionReport?
            var scopeDedupReport: BasketVerifiedOutputAdditionReport?
            var scopeChangedReport: BasketVerifiedOutputAdditionReport?
            var scopeInPlaceEditedReport: BasketVerifiedOutputAdditionReport?
            var scopeInPlaceReReviewedReport: BasketVerifiedOutputAdditionReport?
            // Slot 1 stays untouched by the main flow; only the explicit
            // scoped selection below may add to it.
            slot1CountBeforeScopeAdds = basketController.store(forSlot: 1).items.count
            if let scope = DropRecipeJobResultsScope.open(for: partBatch, in: receiptStore.batches) {
                openedScope = scope
                scopeForeignRefused = DropRecipeJobResultsScope.open(for: unrelated, in: receiptStore.batches) == nil
                let withoutRoot = receiptStore.batches.filter { $0.id != rootID }
                scopeRootRemovedInvalidates = scope.resolve(in: withoutRoot) == nil
                let fsProbeBox = FSProbeCounter()
                DropRecipeFS.setAccessProbe { _ in fsProbeBox.increment() }
                let scopeSnapshot = DropRecipeRecentSearchSnapshot(batches: scope.members)
                let globalSnapshot = DropRecipeRecentSearchSnapshot(batches: receiptStore.batches)
                scopeBrowseTotal = scopeSnapshot.browse().totalMatchCount
                scopeGlobalBrowseTotal = globalSnapshot.browse().totalMatchCount
                scopeSameNameScoped = scopeSnapshot.search(query: "round-000").totalMatchCount
                scopeSameNameGlobal = globalSnapshot.search(query: "round-000").totalMatchCount
                scopeUnrelatedScoped = scopeSnapshot.search(query: "unrelated").totalMatchCount
                scopeUnrelatedGlobal = globalSnapshot.search(query: "unrelated").totalMatchCount
                DropRecipeFS.setAccessProbe(nil)
                scopeFSChecks = fsProbeBox.value

                func pick(_ member: DropRecipeBatchRecord, named sourceName: String,
                          revision: Int) -> DropRecipeRecentOutputSelection? {
                    guard let report = member.reports.first(where: { $0.sourceName == sourceName }),
                          case .succeeded = report.status else { return nil }
                    return DropRecipeRecentOutputSelection(batch: member, report: report,
                                                            archiveRevision: revision)
                }
                let revision = receiptStore.archiveRevision
                if let firstPick = pick(scope.members[0], named: "round-001.png", revision: revision),
                   let secondPick = pick(scope.members[1], named: "round-500.png", revision: revision) {
                    scopeSelections = [firstPick, secondPick]
                    let scopeTopology = BasketSlotTopology.current(defaults: defaults)
                    scopeAddReport = await BasketDelivery.addVerifiedOutputs(
                        selections: scopeSelections, historyStore: receiptStore,
                        destination: .slot(1, topology: scopeTopology), defaults: defaults)
                    scopeDedupReport = await BasketDelivery.addVerifiedOutputs(
                        selections: scopeSelections, historyStore: receiptStore,
                        destination: .slot(1, topology: scopeTopology), defaults: defaults)
                    // A tampered output file must be refused at the boundary.
                    if let changedPick = pick(scope.members[0], named: "round-002.png", revision: revision),
                       case .succeeded(let changedURL, _, _) = changedPick.report.status {
                        try? Data("tampered".utf8).write(to: changedURL, options: .atomic)
                        scopeChangedReport = await BasketDelivery.addVerifiedOutputs(
                            selections: [changedPick], historyStore: receiptStore,
                            destination: .slot(1, topology: scopeTopology), defaults: defaults)
                    }
                    // An ordinary editor rewriting in place keeps volume and
                    // file number, so stable identity alone cannot refuse it.
                    // The review signet must; a fresh review of the edited
                    // content then parks exactly once without duplicating.
                    var inPlaceCandidate: DropRecipeRecentOutputSelection?
                    for member in scope.members {
                        for report in member.reports
                        where report.sourceName != "round-001.png" && report.sourceName != "round-002.png"
                             && report.sourceName != "round-500.png" && report.sourceName.hasPrefix("round-") {
                            if case .succeeded = report.status {
                                inPlaceCandidate = DropRecipeRecentOutputSelection(batch: member, report: report,
                                                                                   archiveRevision: revision)
                                break
                            }
                        }
                        if inPlaceCandidate != nil { break }
                    }
                    if let inPlaceBase = inPlaceCandidate,
                       case .succeeded(let editURL, _, _) = inPlaceBase.report.status {
                        let reviewed = inPlaceBase.withCapturedSignet()
                        if let handle = try? FileHandle(forWritingTo: editURL) {
                            try? handle.truncate(atOffset: 0)
                            try? handle.write(contentsOf: Data("edited-in-place".utf8))
                            try? handle.close()
                        }
                        scopeInPlaceEditedReport = await BasketDelivery.addVerifiedOutputs(
                            selections: [reviewed], historyStore: receiptStore,
                            destination: .slot(1, topology: scopeTopology), defaults: defaults)
                        let reReviewed = inPlaceBase.withCapturedSignet()
                        scopeInPlaceReReviewedReport = await BasketDelivery.addVerifiedOutputs(
                            selections: [reReviewed], historyStore: receiptStore,
                            destination: .slot(1, topology: scopeTopology), defaults: defaults)
                    }
                }
            }

            // Scoped "Review saved remainder" handoff: with the two-part
            // job proven in the archive, a durable draft carrying the
            // persisted root id resolves as this job's saved remainder —
            // read through a fresh session exactly like a relaunch — and
            // staging it still produces no output until a separate
            // explicit confirm. Foreign roots never resolve it.
            var remainderRecordCount = -1
            var remainderIsDraft = false
            var remainderPending = -1
            var remainderForeignEmpty = false
            var remainderForeignReason = "skipped"
            var remainderCanOpen = false
            var remainderStagedDraft = false
            var remainderStartedJobs = -1
            var remainderArchiveUnchanged = false
            var remainderDraftStillSaved = false
            var remainderSession: DropRecipeSession?
            var remainderAfterClearSameJob = false
            var remainderDraftIndex = -1
            if openedScope != nil,
               case .absent = session.draftState,
               let remainderDraft = try? await historyStore.storage.saveDraft(
                   recipe: rootBatch.recipe,
                   destinationIdentity: FileIdentity.current(for: roundDest),
                   inputs: DropRecipeInput.stage([roundSrc.appendingPathComponent("pinned-sibling.png")]),
                   limit: 1, jobID: rootID, jobPartIndex: 3, replacing: nil) {
                remainderDraftIndex = remainderDraft.jobPartIndex ?? -1
                let relaunch = DropRecipeSession(store: session.store, historyStore: historyStore,
                                                 revealOutputs: { _ in })
                remainderSession = relaunch
                await relaunch.ensureDraftLoaded()
                let handoff = relaunch.jobRemainderHandoff(rootID: rootID)
                remainderRecordCount = handoff.records.count
                if case .draft(let proven) = handoff.records.first {
                    remainderIsDraft = proven == remainderDraft
                    remainderPending = proven.sources.count
                    remainderCanOpen = relaunch.canOpenDraft
                    let archiveBeforeHandoff = historyStore.batches.count
                    await relaunch.openDraft(proven)
                    remainderStagedDraft = relaunch.stagedBatch?.origin.draft == remainderDraft
                    remainderStartedJobs = relaunch.startedJobCount
                    remainderArchiveUnchanged = historyStore.batches.count == archiveBeforeHandoff
                    remainderDraftStillSaved = relaunch.draftState == .saved(remainderDraft)
                }
                let foreign = relaunch.jobRemainderHandoff(rootID: unrelated.id)
                remainderForeignEmpty = foreign.records.isEmpty
                switch foreign.unavailable {
                case .checking?: remainderForeignReason = "checking"
                case .none?: remainderForeignReason = "none"
                case .unproven?: remainderForeignReason = "unproven"
                case .otherJob?: remainderForeignReason = "otherJob"
                case nil: remainderForeignReason = "nil"
                }
            }

            var saveOutcomes: [String] = []
            if let request, let expectedJobText {
                let savedText = root.appendingPathComponent("job-receipt.txt")
                let written = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: receiptStore, liveSnapshot: nil,
                    jobLiveSnapshots: nil, checkedAt: nil, format: .text) { savedText }
                if case .written = written {
                    let bytes = try? String(contentsOf: savedText, encoding: .utf8)
                    saveOutcomes.append(bytes == expectedJobText ? "text_written_match" : "text_written_mismatch")
                } else { saveOutcomes.append("text_\(written)") }
                let savedCSV = root.appendingPathComponent("job-receipt.csv")
                let writtenCSV = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: receiptStore, liveSnapshot: nil,
                    jobLiveSnapshots: nil, checkedAt: nil, format: .csv) { savedCSV }
                if case .written = writtenCSV {
                    let bytes = try? String(contentsOf: savedCSV, encoding: .utf8)
                    saveOutcomes.append(bytes == expectedJobCSV ? "csv_written_match" : "csv_written_mismatch")
                } else { saveOutcomes.append("csv_\(writtenCSV)") }
                let taken = root.appendingPathComponent("job-taken.txt")
                try? "ORIGINAL".write(to: taken, atomically: true, encoding: .utf8)
                let collision = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: receiptStore, liveSnapshot: nil,
                    jobLiveSnapshots: nil, checkedAt: nil, format: .text) { taken }
                saveOutcomes.append(collision == .collision ? "collision" : "collision_\(collision)")
                let preserved = (try? String(contentsOf: taken, encoding: .utf8)) == "ORIGINAL"
                saveOutcomes.append(preserved ? "collision_preserved" : "collision_overwritten")
                let cancelled = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: receiptStore, liveSnapshot: nil,
                    jobLiveSnapshots: nil, checkedAt: nil, format: .text) { nil }
                saveOutcomes.append(cancelled == .cancelled ? "cancelled" : "cancelled_\(cancelled)")
                let staleURL = root.appendingPathComponent("job-stale.txt")
                let stale = await DropRecipeReceiptExporter.save(
                    request: request, historyStore: receiptStore, liveSnapshot: nil,
                    jobLiveSnapshots: nil, checkedAt: nil, format: .text) {
                        await receiptStore.clearAll()
                        return staleURL
                    }
                saveOutcomes.append(stale == .stale ? "stale" : "stale_\(stale)")
                saveOutcomes.append(FileManager.default.fileExists(atPath: staleURL.path) ? "stale_wrote" : "stale_clean")
            }

            // The stale-save probe cleared the fixture archive above. The
            // same pinned scope selections must now fail closed at the
            // Basket boundary — changed, never added, no fallback — and
            // the opened scope itself must invalidate rather than drift.
            var scopeStaleReport: BasketVerifiedOutputAdditionReport?
            var scopeInvalidAfterClear = false
            if !scopeSelections.isEmpty {
                scopeStaleReport = await BasketDelivery.addVerifiedOutputs(
                    selections: scopeSelections, historyStore: receiptStore,
                    destination: .slot(1, topology: BasketSlotTopology.current(defaults: defaults)),
                    defaults: defaults)
                scopeInvalidAfterClear = openedScope?.resolve(in: receiptStore.batches) == nil
            }
            // The cleared archive invalidates the opened scope, but the
            // durable draft remains bound to its proven job — it never
            // drifts to another job and the dead scope hides it anyway.
            if let remainderSession {
                remainderAfterClearSameJob = remainderSession.jobRemainderHandoff(rootID: rootID).records.count == 1
            }
            let scopeSlot1Rows = BasketDelivery.persistedItems(slot: 1, in: defaults)
            let scopeSlot2Rows = BasketDelivery.persistedItems(slot: 2, in: defaults)
            let destAfterReceipt = (try? FileManager.default.contentsOfDirectory(atPath: roundDest.path).sorted()) ?? []
            jobFields = [
                "reloadedJobStatus": reloadedJob?.status ?? "none",
                "reloadedJobUnapproved": reloadedJob?.counts.unapprovedReady ?? -1,
                "reloadedPartStates": reloadedMembers?.map { $0.completionState.rawValue }.joined(separator: ",") ?? "",
                "jobRootID": rootID.uuidString,
                "jobPartCount": job.partCount,
                "jobStatus": job.status,
                "jobInputs": job.counts.inputCount ?? -1,
                "jobCompleted": job.counts.completed,
                "jobFailed": job.counts.failed,
                "jobUnapprovedReady": job.counts.unapprovedReady ?? -1,
                "jobCoverageProven": job.coverageProven,
                "jobMissingParts": job.missingPartIndices.map {
                    $0.isEmpty ? "none" : $0.map(String.init).joined(separator: ",")
                } ?? "unknown",
                "jobRecordedReports": job.counts.recordedReports,
                "part2JobIDIsRoot": partBatch.jobID == rootID,
                "part1JobIDNil": rootBatch.jobID == nil,
                "part2JobPartIndex": partBatch.jobPartIndex ?? -1,
                "remainderDraftPartIndex": remainderDraftIndex,
                "receiptFSChecksDuringRender": renderProbe,
                "checkedScope": checkedText.contains("verification_scope=explicit_user_check") ? "explicit_user_check" : "none",
                "unrelatedArchiveWriteOK": archiveWriteOK,
                "reloadedArchiveCount": reloadedCount,
                "reloadedJobMemberCount": reloadedMembers?.count ?? 0,
                "unrelatedExcluded": reloadedMembers?.count == 2,
                "scopeOpened": openedScope != nil,
                "scopeMemberCount": openedScope?.members.count ?? 0,
                "scopeRootIsJobRoot": openedScope?.rootID == rootID,
                "scopeUnrelatedExcluded": openedScope.map { !$0.members.contains { $0.id == unrelated.id } } ?? false,
                "scopeBrowseTotal": scopeBrowseTotal,
                "scopeGlobalBrowseTotal": scopeGlobalBrowseTotal,
                "scopeSameNameScoped": scopeSameNameScoped,
                "scopeSameNameGlobal": scopeSameNameGlobal,
                "scopeUnrelatedScoped": scopeUnrelatedScoped,
                "scopeUnrelatedGlobal": scopeUnrelatedGlobal,
                "scopeFSChecks": scopeFSChecks,
                "scopeForeignRefused": scopeForeignRefused,
                "scopeRootRemovedInvalidates": scopeRootRemovedInvalidates,
                "scopeSelections": scopeSelections.count,
                "scopeAddRequested": scopeAddReport?.requestedCount ?? -1,
                "scopeAddAdded": scopeAddReport?.addedCount ?? -1,
                "scopeAddAlreadyPresent": scopeAddReport?.alreadyPresentCount ?? -1,
                "scopeAddMissing": scopeAddReport?.missingCount ?? -1,
                "scopeAddChanged": scopeAddReport?.changedCount ?? -1,
                "scopeAddSlot": scopeAddReport?.slot ?? -2,
                "scopeDedupAdded": scopeDedupReport?.addedCount ?? -1,
                "scopeDedupAlreadyPresent": scopeDedupReport?.alreadyPresentCount ?? -1,
                "scopeChangedAdded": scopeChangedReport?.addedCount ?? -1,
                "scopeChangedChanged": scopeChangedReport?.changedCount ?? -1,
                "scopeStaleAdded": scopeStaleReport?.addedCount ?? -1,
                "scopeStaleChanged": scopeStaleReport?.changedCount ?? -1,
                "scopeInPlaceAdded": scopeInPlaceEditedReport?.addedCount ?? -1,
                "scopeInPlaceChanged": scopeInPlaceEditedReport?.changedCount ?? -1,
                "scopeInPlaceReAdded": scopeInPlaceReReviewedReport?.addedCount ?? -1,
                "scopeInPlaceReAlreadyPresent": scopeInPlaceReReviewedReport?.alreadyPresentCount ?? -1,
                "scopeInvalidAfterClear": scopeInvalidAfterClear,
                "remainderRecordCount": remainderRecordCount,
                "remainderIsDraft": remainderIsDraft,
                "remainderPending": remainderPending,
                "remainderForeignEmpty": remainderForeignEmpty,
                "remainderForeignReason": remainderForeignReason,
                "remainderCanOpen": remainderCanOpen,
                "remainderStagedDraft": remainderStagedDraft,
                "remainderStartedJobs": remainderStartedJobs,
                "remainderArchiveUnchanged": remainderArchiveUnchanged,
                "remainderDraftStillSaved": remainderDraftStillSaved,
                "remainderAfterClearSameJob": remainderAfterClearSameJob,
                "scopeSlot1Count": scopeSlot1Rows.count,
                "scopeSlot1HasRound001": scopeSlot1Rows.contains { $0.path.hasSuffix("round-001-two.jpg") },
                "scopeSlot2PinnedPreserved": scopeSlot2Rows.contains { $0.pinned },
                "jobTextHas501": jobText.contains("completed=501"),
                "jobTextHasMarkers": jobText.contains("droppy_job_receipt=1") && jobText.contains("job_status=complete"),
                "saveOutcomes": saveOutcomes,
                "destUnchangedByReceipt": destAfterReceipt == finalOutputs
            ]
        } else {
            jobFields = ["jobEvidence": "unresolved"]
        }
        var report: [String: Any] = [
            "draftPending": draft.sources.count, "finalReady": finalPreview.plan.readyCount,
            "outputsBeforeConfirm": outputsBeforeConfirm.count, "startedBeforeConfirm": startedBeforeConfirm,
            "unapprovedStartRefused": unapprovedStart,
            "loneRootFound": loneRootFound, "loneNoJobMembers": loneNoJobMembers,
            "loneHandoffRecords": loneHandoffRecords, "loneIsDraft": loneIsDraft,
            "loneCanOpen": loneCanOpen, "loneStagedDraft": loneStagedDraft,
            "loneStagedCount": loneStagedCount, "loneStartedJobs": loneStartedJobs,
            "loneArchiveUnchanged": loneArchiveUnchanged, "loneOutputsUnchanged": loneOutputsUnchanged,
            "loneDraftStillSaved": loneDraftStillSaved,
            "loneForeignEmpty": loneForeignEmpty, "loneForeignReason": loneForeignReason,
            "finalCompleted": finalSummary.succeededCount, "finalOutputCount": finalOutputs.count,
            "menuFSChecks": menuFSChecks, "startedJobs": session.startedJobCount,
            "addAdded": addResult.addedCount, "addAlreadyPresent": addResult.alreadyPresentCount,
            "addChanged": addResult.changedCount, "addSlot": addResult.slot,
            "slot2Count": slot2Rows.count, "slot2PinnedCount": slot2Rows.filter(\.pinned).count,
            "slot2Paths": slot2Rows.map(\.path), "slot1Count": slot1CountBeforeScopeAdds,
            "globalSelectionUnchanged": recipeStore.selectedRecipe?.id == globalID
        ]
        report.merge(jobFields) { _, new in new }
        return writeRoundReport(report)

    }
}
