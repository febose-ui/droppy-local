import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    /// Verifies the archived multipart job, its deliberately scoped results,
    /// explicit Basket evidence boundaries and receipt export behavior for the
    /// roundtrip relaunch probe. Kept separate from process continuation: this
    /// stage is evidence validation, not orchestration.
    @MainActor
    static func verifyBasketRoundtripJobEvidence(
        root: URL,
        roundSrc: URL,
        roundDest: URL,
        defaults: UserDefaults,
        basketController: BasketController,
        session: DropRecipeSession,
        historyStore: DropRecipeHistoryStore,
        finalSummary: DropRecipeSummary,
        finalOutputs: [String]
    ) async -> (fields: [String: Any], slot1CountBeforeScopeAdds: Int) {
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
                snapshots[member.id] = await StructuredOffMain.immediate(priority: .userInitiated) {
                    DropRecipeHistoryVerification.inspectBatch(member)
                }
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

        return (jobFields, slot1CountBeforeScopeAdds)
    }
}
