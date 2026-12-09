import Darwin
import Foundation

extension DropRecipeHistoryStorage {
    func loadDraft() -> DraftState {
        observeIO?(.draftRead)
        switch read(draftURL, limit: DropRecipeDraft.maxBytes) {
        case .absent: return .absent
        case .unreadable: return .unreadable
        case .data(let data):
            guard let draft = DropRecipeDraft.decode(data) else {
                return .unreadable
            }
            return draft.sources.isEmpty ? .absent : .saved(draft)
        }
    }

    func loadTransfer() -> TransferState {
        observeIO?(.transferRead)
        switch read(transferURL, limit: DropRecipePartTransfer.maxBytes) {
        case .absent: return .absent
        case .unreadable: return .unreadable
        case .data(let data):
            guard let transfer = DropRecipePartTransfer.decode(data) else { return .unreadable }
            return transfer.sources.isEmpty ? .absent : .saved(transfer)
        }
    }

    /// Reconciles the pre-journal transfer against the only authorities that
    /// may contain outputs: the active journal, an interrupted journal, and the
    /// completed archive. Ambiguity always fails closed and never restages.
    func inspectTransfer() -> TransferInspection {
        switch loadTransfer() {
        case .absent:
            return .absent
        case .unreadable:
            return .unreadable
        case .saved(let transfer):
            if let active {
                return active.id == transfer.batchID
                    ? .owned(transfer, .activeJournal)
                    : .unverifiable(transfer, .unexpectedActiveJournal)
            }
            switch readJournal() {
            case .interrupted(let batch, _):
                return batch.id == transfer.batchID
                    ? .owned(transfer, .journal)
                    : .unverifiable(transfer, .unexpectedJournal)
            case .unreadable:
                return .unverifiable(transfer, .journalUnreadable)
            case .absent:
                break
            }
            let saved = readArchive()
            if saved.warningKey != nil {
                return .unverifiable(transfer, .archiveUnreadable)
            }
            if saved.batches.contains(where: { $0.id == transfer.batchID }) {
                return .owned(transfer, .archive)
            }
            switch loadDraft() {
            case .unreadable:
                return .unverifiable(transfer, .draftUnreadable)
            case .absent:
                return .reviewable(transfer, overlapsDraft: false)
            case .saved(let draft):
                return .reviewable(transfer, overlapsDraft: overlaps(draft, transfer))
            }
        }
    }

    func discardTransfer(expected: TransferInspection) throws {
        guard active == nil else { throw DropRecipeDraftError.transferOwned }
        let current = inspectTransfer()
        let matches: Bool
        switch (expected, current) {
        case (.reviewable(let expectedTransfer, _), .reviewable(let currentTransfer, _)),
             (.unverifiable(let expectedTransfer, _), .unverifiable(let currentTransfer, _)):
            matches = expectedTransfer == currentTransfer
        case (.unreadable, .unreadable):
            matches = true
        default:
            matches = false
        }
        guard matches else { throw DropRecipeDraftError.stale }
        try writeTransfer(.empty())
    }

    func overlaps(_ draft: DropRecipeDraft, _ transfer: DropRecipePartTransfer) -> Bool {
        let ids = Set(transfer.sources.map(\.id))
        let paths = Set(transfer.sources.map(\.path))
        let identities = Set(transfer.sources.compactMap(\.identity))
        return draft.sources.contains {
            ids.contains($0.id) || paths.contains($0.path) || identities.contains($0.identity)
        }
    }

    func saveDraft(recipe: DropRecipe, destinationIdentity: String?, inputs: [DropRecipeInput], limit: Int,
                   jobID: UUID? = nil, jobPartIndex: Int? = nil, purpose: DropRecipeDraft.Purpose? = nil,
                   replacing previous: DropRecipeDraft?) throws -> DropRecipeDraft {
        guard active == nil, loadDraft() == (previous.map(DraftState.saved) ?? .absent) else {
            throw DropRecipeDraftError.stale
        }
        let proposed = try DropRecipeDraft.make(recipe: recipe, destinationIdentity: destinationIdentity, inputs: inputs,
                                                 limit: limit, jobID: jobID, jobPartIndex: jobPartIndex, purpose: purpose)
        switch inspectTransfer() {
        case .absent:
            break
        case .unreadable:
            throw DropRecipeDraftError.transferUnreadable
        case .unverifiable(_, _):
            throw DropRecipeDraftError.transferUnverifiable
        case .reviewable(let transfer, _), .owned(let transfer, _):
            if overlaps(proposed, transfer) { throw DropRecipeDraftError.overlap }
        }
        try writeDraft(proposed)
        return proposed
    }

    func discardDraft(expected: DraftState) throws {
        guard active == nil, expected != .absent, loadDraft() == expected else { throw DropRecipeDraftError.stale }
        try writeDraft(.empty())
    }

    func advanceDraft(_ expected: DropRecipeDraft?, ids: Set<UUID>, reports: [DropRecipeItemReport]) throws {
        let current = loadDraft()
        if let expected {
            guard current == .saved(expected) else { throw DropRecipeDraftError.stale }
            guard expected.sources.contains(where: { ids.contains($0.id) }) else { return }
            try writeDraft(expected.removing(ids))
        } else if case .saved(let draft) = current {
            let identities = Set(reports.compactMap(\.sourceIdentity))
            let paths = Set(reports.map(\.sourceURL.path))
            if draft.sources.contains(where: { identities.contains($0.identity) || paths.contains($0.path) }) {
                throw DropRecipeDraftError.overlap
            }
        } else if current == .unreadable {
            throw DropRecipeDraftError.unreadable
        }
    }

    /// Removes the original staged rows when a recovered transfer is approved
    /// again. Rows that were already removed are a no-op; a same path/identity
    /// under a different staged row is ambiguous and blocks the write.
    func removeTransferRowsFromDraft(_ transfer: DropRecipePartTransfer) throws {
        switch loadDraft() {
        case .absent:
            return
        case .unreadable:
            throw DropRecipeDraftError.unreadable
        case .saved(let draft):
            let ids = Set(transfer.sources.map(\.id))
            let paths = Set(transfer.sources.map(\.path))
            let identities = Set(transfer.sources.compactMap(\.identity))
            let conflicts = draft.sources.contains {
                !ids.contains($0.id) && (paths.contains($0.path) || identities.contains($0.identity))
            }
            guard !conflicts else { throw DropRecipeDraftError.overlap }
            guard draft.sources.contains(where: { ids.contains($0.id) }) else { return }
            try writeDraft(draft.removing(ids))
        }
    }

    func prepareTransferForStart(replacing: DropRecipePartTransfer?) throws {
        switch inspectTransfer() {
        case .absent:
            guard replacing == nil else { throw DropRecipeDraftError.stale }
        case .unreadable:
            throw DropRecipeDraftError.transferUnreadable
        case .unverifiable(_, _):
            throw DropRecipeDraftError.transferUnverifiable
        case .reviewable(let existing, _):
            guard let replacing, replacing == existing else { throw DropRecipeDraftError.unresolvedTransfer }
        case .owned(let existing, _):
            if replacing == existing { throw DropRecipeDraftError.transferOwned }
            try retireTransfer(batchID: existing.batchID)
        }
    }

    func retireTransfer(batchID: UUID? = nil) throws {
        switch loadTransfer() {
        case .absent:
            return
        case .unreadable:
            throw DropRecipeDraftError.transferUnreadable
        case .saved(let transfer):
            if let batchID, transfer.batchID != batchID { throw DropRecipeDraftError.transferUnverifiable }
            try writeTransfer(.empty())
        }
    }

    func writeTransfer(_ transfer: DropRecipePartTransfer) throws {
        guard let data = try? makeEncoder().encode(transfer) else { throw DropRecipeDraftError.write }
        guard data.count <= DropRecipePartTransfer.maxBytes else { throw DropRecipeDraftError.limit }
        do {
            try writeAtomically(data, to: transferURL)
        } catch {
            throw DropRecipeDraftError.write
        }
        observeIO?(.transferWrite(data.count))
    }

    func writeDraft(_ draft: DropRecipeDraft) throws {
        guard let data = try? makeEncoder().encode(draft) else { throw DropRecipeDraftError.write }
        guard data.count <= DropRecipeDraft.maxBytes else { throw DropRecipeDraftError.limit }
        do {
            try writeAtomically(data, to: draftURL)
        } catch {
            throw DropRecipeDraftError.write
        }
        observeIO?(.draftWrite(data.count))
    }

}
