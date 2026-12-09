import Darwin
import Foundation

extension DropRecipeHistoryStorage {
    func load() -> Snapshot {
        let saved = readArchive()
        guard active == nil else {
            return Snapshot(revision: revision, batches: saved.batches, warningKey: saved.warningKey)
        }
        switch readJournal() {
        case .absent:
            return Snapshot(revision: revision, batches: saved.batches, warningKey: saved.warningKey)
        case .interrupted(let batch, let tornTail):
            // The archive is authoritative if the process stopped after
            // publishing its terminal record but before retiring its journal.
            let batches = saved.batches.contains { $0.id == batch.id }
                ? saved.batches : inserting(batch, into: saved.batches)
            let warning = tornTail ? "The last recovery checkpoint was incomplete. Check the unconfirmed file before trying again." : nil
            return Snapshot(revision: revision, batches: batches, warningKey: saved.warningKey ?? warning)
        case .unreadable:
            return Snapshot(revision: revision, batches: saved.batches, warningKey: Failure.unreadableJournal.key)
        }
    }

    func begin(_ batch: DropRecipeBatchRecord, draft: DropRecipeDraft? = nil,
               transfer: DropRecipePartTransfer? = nil, replacingTransfer: DropRecipePartTransfer? = nil,
               reviewedIDs: Set<UUID> = [], beforeTransferWrite: (@Sendable () -> Void)? = nil,
               afterTransferWrite: (@Sendable () -> Void)? = nil,
               afterDraftAdvance: (@Sendable () -> Void)? = nil) throws {
        guard active == nil else { throw Failure.write }
        guard batch.reports.count <= DropRecipeHistoryStore.maxReportsPerBatch else { throw Failure.storageLimit }
        guard batch.hasValidCoverage, batch.inputCount == batch.totalCount else { throw Failure.write }
        guard draft == nil || transfer != nil, transfer != nil || replacingTransfer == nil else { throw Failure.write }
        if let transfer {
            guard transfer.isValid, transfer.batchID == batch.id, transfer.recipe == batch.recipe,
                  transfer.destinationIdentity == batch.destinationIdentity, transfer.jobID == batch.jobID,
                  transfer.jobPartIndex == batch.jobPartIndex,
                  Set(transfer.sources.map(\.id)) == reviewedIDs else { throw Failure.write }
            if let replacingTransfer {
                guard let transferRecipe = transfer.recipe, let replacingRecipe = replacingTransfer.recipe else {
                    throw DropRecipeDraftError.unresolvedTransfer
                }
                var reviewedRecipe = transferRecipe
                var originalRecipe = replacingRecipe
                reviewedRecipe.destinationPath = nil
                originalRecipe.destinationPath = nil
                guard transfer.batchID == replacingTransfer.batchID,
                      transfer.inputs == replacingTransfer.inputs,
                      transfer.limit == replacingTransfer.limit,
                      transfer.jobID == replacingTransfer.jobID,
                      transfer.jobPartIndex == replacingTransfer.jobPartIndex,
                      reviewedRecipe == originalRecipe else { throw DropRecipeDraftError.unresolvedTransfer }
            }
        }
        var slots: [UUID: Int] = [:]
        for (index, report) in batch.reports.enumerated() where report.status == .notAttempted {
            guard slots.updateValue(index, forKey: report.id) == nil else { throw Failure.write }
        }
        try settleInactiveJournal()
        try prepareTransferForStart(replacing: replacingTransfer)
        // Validate the exact draft generation before writing the transfer.
        // advanceDraft checks it again immediately before consuming it.
        if let draft {
            guard draft.jobID == batch.jobID, draft.jobPartIndex == batch.jobPartIndex else { throw Failure.write }
            guard loadDraft() == .saved(draft) else { throw DropRecipeDraftError.stale }
        }
        let data = try line(JournalHeader(version: 1, batch: batch))
        guard data.count <= Self.journalByteLimit else { throw Failure.storageLimit }
        if let transfer {
            // Persist the exact approved part before consuming the remainder
            // draft or creating the journal. If either later write is absent
            // after a process exit, no output can exist and this transfer may
            // be reviewed again explicitly.
            beforeTransferWrite?()
            try writeTransfer(transfer)
            afterTransferWrite?()
            if let draft {
                try advanceDraft(draft, ids: reviewedIDs, reports: batch.notAttemptedReports)
            } else {
                try removeTransferRowsFromDraft(transfer)
            }
            afterDraftAdvance?()
        } else {
            try advanceDraft(nil, ids: reviewedIDs, reports: batch.notAttemptedReports)
        }
        try writeAtomically(data, to: journalURL)
        var st = stat()
        guard lstat(journalURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { throw Failure.write }
        active = ActiveJournal(id: batch.id, slots: slots, device: st.st_dev, inode: st.st_ino,
                               hasTransfer: transfer != nil)
        revision += 1
        observeIO?(.journalWrite(data.count))
    }

    func checkpoint(batchID: UUID, itemID: UUID, status: DropRecipeItemReport.Status, outputIdentity: String? = nil) throws {
        // Index into the persisted rows, not the original staging list.
        guard let active, active.id == batchID, let index = active.slots[itemID] else { throw Failure.write }
        let data = try line(Checkpoint(index: index, status: status, outputIdentity: outputIdentity))
        let fd = open(journalURL.path, O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.write }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_dev == active.device, st.st_ino == active.inode else { throw Failure.write }
        guard st.st_size <= Self.journalByteLimit - data.count else { throw Failure.storageLimit }
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            observeIO?(.journalWrite(data.count))
        } catch {
            throw Failure.write
        }
    }

    func finish(_ batch: DropRecipeBatchRecord, afterArchiveCommit: (@Sendable () -> Void)? = nil) -> Mutation {
        mutation {
            guard let active, active.id == batch.id else { throw Failure.write }
            defer { self.active = nil }
            guard batch.reports.count <= DropRecipeHistoryStore.maxReportsPerBatch else { throw Failure.storageLimit }
            guard batch.hasValidCoverage, batch.inputCount == batch.totalCount else { throw Failure.write }
            try saveArchive(inserting(batch, into: readArchive().batches))
            afterArchiveCommit?()
            if active.hasTransfer { try retireTransfer(batchID: batch.id) }
            try retireJournal(expected: active)
        }
    }

    /// Never continue processing with an intent or receipt missing. Leave any
    /// intact prefix available for recovery and don't fabricate a terminal record.
    func abandon(batchID: UUID) -> Snapshot {
        if active?.id == batchID { active = nil }
        revision += 1
        return load()
    }

    func remove(id: UUID) -> Mutation {
        mutation {
            try settleInactiveJournal()
            if case .saved(let transfer) = loadTransfer() {
                if transfer.batchID == id { try retireTransfer(batchID: id) }
            } else if case .unreadable = loadTransfer() {
                throw DropRecipeDraftError.transferUnreadable
            }
            let current = readArchive().batches
            if current.contains(where: { $0.id == id }) {
                try saveArchive(current.filter { $0.id != id })
            }
        }
    }

    func clearAll() -> Mutation {
        mutation {
            try settleInactiveJournal(discardUnreadable: true)
            try retireTransfer()
            try saveArchive([])
        }
    }

    func mutation(_ body: () throws -> Void) -> Mutation {
        let errorKey: String?
        do {
            try body()
            errorKey = nil
        } catch {
            if let draftError = error as? DropRecipeDraftError {
                errorKey = draftError.messageKey
            } else {
                errorKey = (error as? Failure ?? .write).key
            }
        }
        revision += 1
        return Mutation(snapshot: load(), errorKey: errorKey)
    }

    /// On a new run or an edit, put a prior run's recoverable state in the
    /// archive before retiring its journal. In particular, a later Clear or
    /// Remove must not leave a journal that could resurrect the deleted batch.
}
