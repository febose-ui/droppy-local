import Darwin
import Foundation

/// One I/O owner for Recent and the serial runner. The v1 archive is read on
/// demand and rewritten only for history edits and final handoff, not per file.
actor DropRecipeHistoryStorage {
    struct Envelope: Codable {
        let schemaVersion: Int
        let batches: [DropRecipeBatchRecord]
    }

    struct LossyEnvelope: Decodable {
        let schemaVersion: Int
        let batches: [LossyRecord]
    }

    struct LossyRecord: Decodable {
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
    struct JournalHeader: Codable {
        let version: Int
        let batch: DropRecipeBatchRecord
    }

    struct Checkpoint: Codable {
        let index: Int
        let status: DropRecipeItemReport.Status
        let outputIdentity: String?
    }

    struct ActiveJournal {
        let id: UUID
        let slots: [UUID: Int]
        let device: dev_t
        let inode: ino_t
        let hasTransfer: Bool
    }

    struct Archive {
        let batches: [DropRecipeBatchRecord]
        let warningKey: String?
    }

    enum RecoveredJournal {
        case absent
        case interrupted(DropRecipeBatchRecord, tornTail: Bool)
        case unreadable
    }

    enum MetadataRead {
        case absent
        case data(Data)
        case unreadable
    }

    nonisolated let fileURL: URL
    nonisolated let journalURL: URL
    nonisolated let draftURL: URL
    nonisolated let transferURL: URL
    static let archiveByteLimit = 64 * 1024 * 1024
    static let journalByteLimit = 16 * 1024 * 1024
    let observeIO: (@Sendable (IOEvent) -> Void)?
    var archive: Archive?
    var active: ActiveJournal?
    var revision = 0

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

}
