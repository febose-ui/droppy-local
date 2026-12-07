import Darwin
import Foundation

/// One I/O owner for Recent and the serial runner. The v1 archive is read on
/// demand and rewritten only for history edits and final handoff, not per file.
actor DropRecipeHistoryStorage {
    struct Envelope: Codable {
        let schemaVersion: Int
        let batches: [DropRecipeBatchRecord]
    }

    private struct LossyEnvelope: Decodable {
        let schemaVersion: Int
        let batches: [LossyRecord]
    }

    private struct LossyRecord: Decodable {
        let value: DropRecipeBatchRecord?
        init(from decoder: Decoder) throws { value = try? DropRecipeBatchRecord(from: decoder) }
    }

    struct Snapshot: Sendable {
        let revision: Int
        let batches: [DropRecipeBatchRecord]
        let warningKey: String?
    }

    struct Mutation: Sendable {
        let snapshot: Snapshot
        let errorKey: String?
    }

    struct Failure: Error {
        let key: String

        static let write = Self(key: "Batch history couldn’t be saved to disk.")
        static let encode = Self(key: "Batch history couldn’t be encoded for saving.")
        static let symbolicLink = Self(key: "Batch history couldn’t be saved because the history file is a symbolic link.")
        static let unreadableJournal = Self(key: "An earlier recovery journal couldn’t be read. Check its outputs before clearing Recent.")
        static let retirement = Self(key: "The recovery journal couldn’t be retired. Check Recent before trying again.")
        static let storageLimit = Self(key: "Batch history couldn’t be saved because it exceeded the storage limit.")
    }

    enum IOEvent: Sendable {
        case archiveRead(Int)
        case archiveWrite(Int)
        case journalWrite(Int)
        case draftRead
        case draftWrite(Int)
        case transferRead
        case transferWrite(Int)
    }

    /// The header captures the approved input set once. After it, each line
    /// records just the intent or receipt for one position in that set.
    private struct JournalHeader: Codable {
        let version: Int
        let batch: DropRecipeBatchRecord
    }

    private struct Checkpoint: Codable {
        let index: Int
        let status: DropRecipeItemReport.Status
        let outputIdentity: String?
    }

    private struct ActiveJournal {
        let id: UUID
        let slots: [UUID: Int]
        let device: dev_t
        let inode: ino_t
        let hasTransfer: Bool
    }

    private struct Archive {
        let batches: [DropRecipeBatchRecord]
        let warningKey: String?
    }

    private enum RecoveredJournal {
        case absent
        case interrupted(DropRecipeBatchRecord, tornTail: Bool)
        case unreadable
    }

    private enum MetadataRead {
        case absent
        case data(Data)
        case unreadable
    }

    nonisolated let fileURL: URL
    nonisolated let journalURL: URL
    nonisolated let draftURL: URL
    nonisolated let transferURL: URL
    private static let archiveByteLimit = 64 * 1024 * 1024
    private static let journalByteLimit = 16 * 1024 * 1024
    private let observeIO: (@Sendable (IOEvent) -> Void)?
    private var archive: Archive?
    private var active: ActiveJournal?
    private var revision = 0

    init(fileURL: URL, observeIO: (@Sendable (IOEvent) -> Void)? = nil) {
        self.fileURL = fileURL.standardizedFileURL
        self.journalURL = self.fileURL.appendingPathExtension("active")
        self.draftURL = self.fileURL.deletingLastPathComponent().appendingPathComponent("remaining-draft.v1.json")
        self.transferURL = self.fileURL.deletingLastPathComponent().appendingPathComponent("approved-transfer.v1.json")
        self.observeIO = observeIO
    }

    enum DraftState: Equatable, Sendable {
        case absent
        case saved(DropRecipeDraft)
        case unreadable
    }

    enum TransferOwner: Equatable, Sendable {
        case activeJournal
        case journal
        case archive
    }

    enum TransferUnverifiableReason: Equatable, Sendable {
        case journalUnreadable
        case archiveUnreadable
        case draftUnreadable
        case unexpectedJournal
        case unexpectedActiveJournal
    }

    enum TransferInspection: Equatable, Sendable {
        case absent
        case reviewable(DropRecipePartTransfer, overlapsDraft: Bool)
        case owned(DropRecipePartTransfer, TransferOwner)
        case unreadable
        case unverifiable(DropRecipePartTransfer, TransferUnverifiableReason)
    }

    enum TransferState: Equatable, Sendable {
        case absent
        case saved(DropRecipePartTransfer)
        case unreadable
    }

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

    private func overlaps(_ draft: DropRecipeDraft, _ transfer: DropRecipePartTransfer) -> Bool {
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

    private func advanceDraft(_ expected: DropRecipeDraft?, ids: Set<UUID>, reports: [DropRecipeItemReport]) throws {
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
    private func removeTransferRowsFromDraft(_ transfer: DropRecipePartTransfer) throws {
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

    private func prepareTransferForStart(replacing: DropRecipePartTransfer?) throws {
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

    private func retireTransfer(batchID: UUID? = nil) throws {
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

    private func writeTransfer(_ transfer: DropRecipePartTransfer) throws {
        guard let data = try? makeEncoder().encode(transfer) else { throw DropRecipeDraftError.write }
        guard data.count <= DropRecipePartTransfer.maxBytes else { throw DropRecipeDraftError.limit }
        do {
            try writeAtomically(data, to: transferURL)
        } catch {
            throw DropRecipeDraftError.write
        }
        observeIO?(.transferWrite(data.count))
    }

    private func writeDraft(_ draft: DropRecipeDraft) throws {
        guard let data = try? makeEncoder().encode(draft) else { throw DropRecipeDraftError.write }
        guard data.count <= DropRecipeDraft.maxBytes else { throw DropRecipeDraftError.limit }
        do {
            try writeAtomically(data, to: draftURL)
        } catch {
            throw DropRecipeDraftError.write
        }
        observeIO?(.draftWrite(data.count))
    }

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

    private func mutation(_ body: () throws -> Void) -> Mutation {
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
    private func settleInactiveJournal(discardUnreadable: Bool = false) throws {
        guard active == nil else { return }
        switch readJournal() {
        case .absent:
            return
        case .interrupted(let batch, _):
            let saved = readArchive()
            if !saved.batches.contains(where: { $0.id == batch.id }) {
                try saveArchive(inserting(batch, into: saved.batches))
            }
        case .unreadable:
            guard discardUnreadable else { throw Failure.unreadableJournal }
        }
        try retireJournal()
    }

    private func retireJournal(expected: ActiveJournal? = nil) throws {
        var st = stat()
        guard lstat(journalURL.deletingLastPathComponent().path, &st) == 0 else {
            if errno == ENOENT { return }
            throw Failure.retirement
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { throw Failure.retirement }
        if lstat(journalURL.path, &st) != 0 {
            if errno == ENOENT { return }
            throw Failure.retirement
        }
        guard (st.st_mode & S_IFMT) == S_IFREG,
              expected.map({ $0.device == st.st_dev && $0.inode == st.st_ino }) != false,
              unlink(journalURL.path) == 0 else { throw Failure.retirement }
        try syncDirectory(journalURL.deletingLastPathComponent(), failure: Failure.retirement)
    }

    private func readJournal() -> RecoveredJournal {
        switch read(journalURL, limit: Self.journalByteLimit) {
        case .absent:
            return .absent
        case .unreadable:
            return .unreadable
        case .data(let data):
            let lines = data.split(separator: 10, omittingEmptySubsequences: false)
            let decoder = makeDecoder()
            guard lines.count >= 2, lines.count <= 2 * DropRecipeHistoryStore.maxReportsPerBatch + 2,
                  let header = try? decoder.decode(JournalHeader.self, from: Data(lines[0])),
                  header.version == 1, header.batch.completionState == .inProgress,
                  isValid(header.batch), header.batch.inputCount != nil else {
                return .unreadable
            }
            var reports = header.batch.reports
            guard reports.allSatisfy({ report in
                switch report.status {
                case .notAttempted, .skipped: return report.outputIdentity == nil
                default: return false
                }
            }) else { return .unreadable }

            let ready = reports.indices.filter { reports[$0].status == .notAttempted }
            var next = 0
            var pending = false
            for raw in lines.dropFirst().dropLast() {
                guard let entry = try? decoder.decode(Checkpoint.self, from: Data(raw)),
                      next < ready.count, entry.index == ready[next] else { return .unreadable }
                let previous = reports[entry.index]
                if entry.status == .inProgress {
                    guard !pending, entry.outputIdentity == nil else { return .unreadable }
                    pending = true
                } else {
                    guard pending else { return .unreadable }
                    switch entry.status {
                    case .succeeded:
                        break
                    case .failed, .cancelled:
                        guard entry.outputIdentity == nil else { return .unreadable }
                    default:
                        return .unreadable
                    }
                    pending = false
                    next += 1
                }
                reports[entry.index] = DropRecipeItemReport(
                    id: previous.id, sourceURL: previous.sourceURL, sourceName: previous.sourceName,
                    sourceIdentity: previous.sourceIdentity, outputIdentity: entry.outputIdentity, status: entry.status
                )
            }
            let tornTail = lines.last?.isEmpty == false
            // The last line may be a torn intent or receipt; the next file
            // cannot be proven untouched. All later files are still unattempted.
            if tornTail, !pending, next < ready.count {
                let index = ready[next]
                let previous = reports[index]
                reports[index] = DropRecipeItemReport(id: previous.id, sourceURL: previous.sourceURL,
                    sourceName: previous.sourceName, sourceIdentity: previous.sourceIdentity, status: .unconfirmed)
            }
            return .interrupted(DropRecipeBatchRecord(
                id: header.batch.id, finishedAt: header.batch.finishedAt, recipe: header.batch.recipe,
                reports: reports, wasCancelled: false, completionState: .inProgress,
                destinationIdentity: header.batch.destinationIdentity, inputCount: header.batch.inputCount,
                summarizedSkips: header.batch.summarizedSkips, unapprovedReadyCount: header.batch.unapprovedReadyCount,
                jobID: header.batch.jobID, jobPartIndex: header.batch.jobPartIndex
            ).normalizedForRelaunch(), tornTail: tornTail)
        }
    }

    private func readArchive() -> Archive {
        if let archive { return archive }
        let result: Archive
        switch read(fileURL, limit: Self.archiveByteLimit) {
        case .absent:
            result = Archive(batches: [], warningKey: nil)
        case .unreadable:
            result = Archive(batches: [], warningKey: "Recent batch history couldn’t be read.")
        case .data(let data):
            observeIO?(.archiveRead(data.count))
            if let decoded = try? makeDecoder().decode(LossyEnvelope.self, from: data),
               decoded.schemaVersion == DropRecipeHistoryStore.currentSchemaVersion {
                let valid = decoded.batches.compactMap(\.value).filter(isValid)
                var ids = Set<UUID>()
                let bounded = valid.sorted { $0.finishedAt > $1.finishedAt }
                    .filter { ids.insert($0.id).inserted }
                    .prefix(DropRecipeHistoryStore.maxBatches)
                    .map { $0.normalizedForRelaunch() }
                result = Archive(
                    batches: bounded,
                    warningKey: valid.count != decoded.batches.count ? "Some malformed batch history entries were skipped." : nil
                )
            } else {
                result = Archive(batches: [], warningKey: "Recent batch history couldn’t be read. New batches will start fresh.")
            }
        }
        archive = result
        return result
    }

    private func saveArchive(_ batches: [DropRecipeBatchRecord]) throws {
        let envelope = Envelope(schemaVersion: DropRecipeHistoryStore.currentSchemaVersion, batches: batches)
        guard let data = try? makeEncoder().encode(envelope) else { throw Failure.encode }
        guard data.count <= Self.archiveByteLimit else { throw Failure.storageLimit }
        try writeAtomically(data, to: fileURL)
        archive = Archive(batches: batches, warningKey: nil)
        observeIO?(.archiveWrite(data.count))
    }

    private func inserting(_ batch: DropRecipeBatchRecord, into batches: [DropRecipeBatchRecord]) -> [DropRecipeBatchRecord] {
        Array(([batch] + batches.filter { $0.id != batch.id }).prefix(DropRecipeHistoryStore.maxBatches))
    }

    private func isValid(_ record: DropRecipeBatchRecord) -> Bool {
        !record.recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && DropRecipe.maxEdgeRange.contains(record.recipe.maxEdge)
            && DropRecipe.qualityRange.contains(record.recipe.quality)
            && DropRecipe.isSafeSuffix(record.recipe.suffix)
            && record.reports.count <= DropRecipeHistoryStore.maxReportsPerBatch
            && record.hasValidCoverage
            && record.jobID != record.id
    }

    private func read(_ url: URL, limit: Int) -> MetadataRead {
        var st = stat()
        let parent = url.deletingLastPathComponent()
        guard lstat(parent.path, &st) == 0 else { return errno == ENOENT ? .absent : .unreadable }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return .unreadable }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return errno == ENOENT ? .absent : .unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0, st.st_size <= limit else { return .unreadable }
        let size = Int(st.st_size)
        guard let data = try? handle.read(upToCount: size + 1), data.count == size else { return .unreadable }
        return .data(data)
    }

    private func writeAtomically(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        var st = stat()
        if lstat(dir.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                throw Failure(key: "Batch history couldn’t be saved because its folder is a symbolic link.")
            }
            guard (st.st_mode & S_IFMT) == S_IFDIR, access(dir.path, W_OK | X_OK) == 0 else { throw Failure.write }
        } else {
            guard errno == ENOENT else { throw Failure.write }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        if lstat(url.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK { throw Failure.symbolicLink }
            guard (st.st_mode & S_IFMT) == S_IFREG else { throw Failure.write }
        } else if errno != ENOENT {
            throw Failure.write
        }
        let temp = dir.appendingPathComponent(".drop-recipe-history-\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.write }
        defer { _ = unlink(temp.path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(temp.path, url.path) == 0 else { throw Failure.write }
        try syncDirectory(dir, failure: Failure.write)
    }

    private func syncDirectory(_ dir: URL, failure: Failure) throws {
        let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw failure }
        defer { _ = close(fd) }
        guard fsync(fd) == 0 else { throw failure }
    }

    private func line<T: Encodable>(_ value: T) throws -> Data {
        guard var data = try? makeEncoder().encode(value) else { throw Failure.encode }
        data.append(10)
        return data
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
