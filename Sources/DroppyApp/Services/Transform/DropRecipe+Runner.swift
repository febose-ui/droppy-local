import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum DropRecipeRunner {
    struct JournalHooks: Sendable {
        let batchID: UUID
        let storage: DropRecipeHistoryStorage
        let onHistoryChange: (@MainActor @Sendable (DropRecipeHistoryStorage.Mutation, Bool) -> Void)?
        let afterPublishBeforeReceipt: (@Sendable (DropRecipePlanItem, URL) async -> Void)?
        let afterArchiveCommit: (@Sendable () -> Void)?
        let draft: DropRecipeDraft?
        let transfer: DropRecipePartTransfer?
        let replacingTransfer: DropRecipePartTransfer?
        /// Approved multipart job root this run continues; persisted on the
        /// journaled and archived batch records so later parts stay linked.
        let jobID: UUID?
        /// Approved position within that job, persisted alongside `jobID` so
        /// same-second continuations keep their true approval order.
        let jobPartIndex: Int?
        let beforeTransferWrite: (@Sendable () -> Void)?
        let afterTransferWrite: (@Sendable () -> Void)?
        let afterDraftAdvance: (@Sendable () -> Void)?
        let afterJournalBegin: (@Sendable () -> Void)?
    }

    /// Runs a validated dry-run plan serially on a single bounded background
    /// task, revalidating each input's identity and destination safety at point
    /// of use, writing via hidden temp + atomic POSIX `link(2)` so nothing is
    /// ever overwritten and partial files are always cleaned up.
    ///
    /// When `journal` is provided, writes atomic journal checkpoints before
    /// starting each file (`.inProgress`) and immediately after each file
    /// completes (durable outcome receipt including `outputIdentity`).
    /// Stopping between files preserves durable receipts + `.notAttempted`;
    /// stopping after publish before receipt leaves the item `.inProgress` on
    /// disk so relaunch reports it conservatively as `.unconfirmed`.
    static func execute(
        plan: DropRecipePlan,
        journal: JournalHooks? = nil,
        progress: (@Sendable (DropRecipeRunProgress) -> Void)? = nil,
        beforeEachItem: (@Sendable (DropRecipePlanItem) async -> Void)? = nil
    ) async -> DropRecipeSummary {
        let batchID = journal?.batchID ?? UUID()
        let recipe = plan.recipe
        let destDir = recipe.destinationURL
        let total = plan.items.count
        let skipsToSummarize = journal == nil ? [:] : plan.skipsToSummarize
        var reports = plan.items.map { item in
            if case .unsupported(let reason) = item.outcome { return report(for: item, status: .skipped(reason: reason.message)) }
            return report(for: item, status: .notAttempted)
        }
        var wasCancelled = false
        func summary() -> DropRecipeSummary {
            DropRecipeSummary(id: batchID, recipeName: recipe.name, recipeSnapshot: recipe,
                              destinationURL: destDir, destinationIdentity: plan.destinationIdentity,
                              reports: reports, wasCancelled: wasCancelled, unapprovedReadyCount: plan.part?.remainingReadyCount,
                              jobID: journal?.jobID, jobPartIndex: journal?.jobPartIndex)
        }

        do {
            if let journal {
                let initial = DropRecipeBatchRecord(
                    id: batchID, recipe: recipe, reports: reports, wasCancelled: false, completionState: .inProgress,
                    destinationIdentity: plan.destinationIdentity, inputCount: total,
                    unapprovedReadyCount: plan.part?.remainingReadyCount, jobID: journal.jobID,
                    jobPartIndex: journal.jobPartIndex
                )
                try await journal.storage.begin(initial.summarizingSkips(skipsToSummarize), draft: journal.draft,
                                                transfer: journal.transfer, replacingTransfer: journal.replacingTransfer,
                                                reviewedIDs: Set(plan.items.map(\.id)),
                                                beforeTransferWrite: journal.beforeTransferWrite,
                                                afterTransferWrite: journal.afterTransferWrite,
                                                afterDraftAdvance: journal.afterDraftAdvance)
                journal.afterJournalBegin?()
            }
            let issues = recipe.validationIssues()
            if let destDir, issues.isEmpty {
                for (index, item) in plan.items.enumerated() {
                    if !Task.isCancelled {
                        progress?(DropRecipeRunProgress(completed: index, total: total, currentFilename: item.sourceName))
                        await beforeEachItem?(item)
                    }
                    if Task.isCancelled {
                        if item.isReady {
                            wasCancelled = true
                            reports[index] = report(for: item, status: .cancelled)
                        }
                        continue
                    }
                    if item.isReady {
                        try await journal?.storage.checkpoint(batchID: batchID, itemID: item.id, status: .inProgress)
                        let result = processOne(item: item, recipe: recipe, destDir: destDir,
                                                destinationIdentity: plan.destinationIdentity,
                                                requireReviewedName: plan.part != nil)
                        if case .succeeded(let publishedURL, _, _) = result.status {
                            await journal?.afterPublishBeforeReceipt?(item, publishedURL)
                        }
                        if case .cancelled = result.status { wasCancelled = true }
                        do {
                            try await journal?.storage.checkpoint(batchID: batchID, itemID: item.id, status: result.status,
                                                                  outputIdentity: result.outputIdentity)
                            reports[index] = result
                        } catch {
                            // Keep published bytes, but don't claim success without a receipt.
                            reports[index] = report(for: item, status: .unconfirmed)
                            throw error
                        }
                    }
                    progress?(DropRecipeRunProgress(completed: index + 1, total: total, currentFilename: item.sourceName))
                }
            } else {
                let reason = issues.first?.message ?? L10n.s("Recipe configuration is not valid.")
                for (index, item) in plan.items.enumerated() where item.isReady {
                    reports[index] = report(for: item, status: .failed(reason: reason))
                }
            }
        } catch {
            if let journal {
                let snapshot = await journal.storage.abandon(batchID: batchID)
                let errorKey = (error as? DropRecipeDraftError)?.messageKey
                    ?? (error as? DropRecipeHistoryStorage.Failure ?? .write).key
                await journal.onHistoryChange?(.init(snapshot: snapshot, errorKey: errorKey), true)
            }
            return summary()
        }

        let final = summary()
        if let journal, let batch = DropRecipeBatchRecord(summary: final) {
            let outcome = await journal.storage.finish(batch.summarizingSkips(skipsToSummarize),
                                                       afterArchiveCommit: journal.afterArchiveCommit)
            await journal.onHistoryChange?(outcome, false)
        }
        return final
    }

    private static func report(for item: DropRecipePlanItem, status: DropRecipeItemReport.Status) -> DropRecipeItemReport {
        DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName,
                             sourceIdentity: item.input.capturedIdentity, status: status)
    }

    private static func processOne(item: DropRecipePlanItem, recipe: DropRecipe, destDir: URL,
                                   destinationIdentity: String?, requireReviewedName: Bool) -> DropRecipeItemReport {
        let sourceIdentity = item.input.capturedIdentity
        if Task.isCancelled {
            return DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .cancelled)
        }

        // Revalidate destination right before writing.
        if let destIssue = DropRecipeFS.validateDestination(path: destDir.path) {
            return DropRecipeItemReport(id: item.id, sourceURL: item.input.url, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .failed(reason: destIssue.message))
        }
        if let destinationIdentity, FileIdentity.matches(destinationIdentity, destDir) != true {
            return report(for: item, status: .failed(reason: DropRecipe.ValidationIssue.destinationIdentityUnverified.message))
        }

        // Revalidate input symlink & captured FileIdentity at point of use.
        let sourceURL = item.input.url
        if DropRecipeFS.isSymbolicLink(path: sourceURL.path) {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: L10n.s("Symbolic links are skipped for safety.")))
        }
        guard let expectedID = sourceIdentity,
              FileIdentity.matches(expectedID, sourceURL) == true else {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: L10n.s("Input file moved or changed before running.")))
        }

        let ext = recipe.outputFormat.fileExtension
        let tempURL = destDir.appendingPathComponent(".droppy-recipe-tmp-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let size: (width: Int, height: Int)
        do {
            size = try ImageTransform.renderResized(
                from: sourceURL,
                to: tempURL,
                maxEdge: recipe.maxEdge,
                format: recipe.outputFormat,
                quality: recipe.quality
            )
        } catch let error as TransformError {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: error.localizedDescription))
        } catch {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity,
                                        status: .failed(reason: L10n.s("The image couldn’t be converted.")))
        }

        if Task.isCancelled {
            return DropRecipeItemReport(id: item.id, sourceURL: sourceURL, sourceName: item.sourceName, sourceIdentity: sourceIdentity, status: .cancelled)
        }
        if let destinationIdentity, FileIdentity.matches(destinationIdentity, destDir) != true {
            return report(for: item, status: .failed(reason: DropRecipe.ValidationIssue.destinationIdentityUnverified.message))
        }

        guard !DropRecipeFS.isSymbolicLink(path: sourceURL.path), FileIdentity.matches(expectedID, sourceURL) == true else {
            return report(for: item, status: .failed(reason: L10n.s("Input file moved or changed before running.")))
        }

        let reviewedURL: URL?
        if requireReviewedName, case .ready(_, let url, _) = item.outcome {
            reviewedURL = url
        } else {
            reviewedURL = nil
        }
        // An approved part must not silently publish under a different name.
        let stem = DropRecipePlanner.outputStem(for: sourceURL, suffix: recipe.suffix)
        let outputIdentity = FileIdentity.current(for: tempURL)
        if requireReviewedName, outputIdentity.map(FileIdentity.isStable) != true {
            return report(for: item, status: .failed(reason: DropRecipeSkipReason.unverifiedIdentity.message))
        }
        guard let finalURL = placeAtomically(tempURL: tempURL, in: destDir, stem: stem, ext: ext, reviewedURL: reviewedURL) else {
            let reason = reviewedURL.map { DropRecipeFS.entryExists(path: $0.path) } == true
                ? L10n.s("The reviewed output name is now occupied. Preview Retry Failed to check new names.")
                : L10n.s("Couldn’t write output to the destination folder.")
            return report(for: item, status: .failed(reason: reason))
        }

        return DropRecipeItemReport(
            id: item.id,
            sourceURL: sourceURL,
            sourceName: item.sourceName,
            sourceIdentity: sourceIdentity,
            outputIdentity: outputIdentity,
            status: .succeeded(outputURL: finalURL, width: size.width, height: size.height)
        )
    }

    private static func placeAtomically(tempURL: URL, in destDir: URL, stem: String, ext: String, reviewedURL: URL?) -> URL? {
        for number in 1...(reviewedURL == nil ? 10_000 : 1) {
            let filename = DropRecipePlanner.filename(stem: stem, ext: ext, number: number)
            let candidate = reviewedURL ?? destDir.appendingPathComponent(filename)
            if link(tempURL.path, candidate.path) == 0 {
                return candidate
            }
            let code = errno
            if code == EEXIST {
                continue
            }
            if code == ENOTSUP || code == EXDEV {
                if !DropRecipeFS.entryExists(path: candidate.path) {
                    do {
                        try FileManager.default.moveItem(at: tempURL, to: candidate)
                        return candidate
                    } catch {
                        return nil
                    }
                }
                continue
            }
            return nil
        }
        return nil
    }
}
