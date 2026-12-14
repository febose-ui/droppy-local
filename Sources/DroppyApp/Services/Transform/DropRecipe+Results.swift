import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct DropRecipeRunProgress: Equatable, Sendable {
    let completed: Int
    let total: Int
    let currentFilename: String?

    var transformProgress: TransformProgress {
        TransformProgress.of(completed, total)
    }
}

struct DropRecipeItemReport: Identifiable, Codable, Equatable, Sendable {
    enum Status: Codable, Equatable, Sendable {
        case succeeded(outputURL: URL, width: Int, height: Int)
        case skipped(reason: String)
        case failed(reason: String)
        case cancelled
        /// Persisted only while a batch is actively processing this file; normalized
        /// to `.unconfirmed` if found on disk after an unexpected quit or crash.
        case inProgress
        /// Persisted for files that had not yet begun when a batch was interrupted.
        case notAttempted
        /// A file that was mid-flight when the process stopped (including the
        /// publish-before-receipt boundary). Never claimed as succeeded or failed,
        /// and never implicitly re-run.
        case unconfirmed

        var isSkipped: Bool {
            if case .skipped = self { return true }
            return false
        }

        private enum CodingKeys: String, CodingKey {
            case kind, outputPath, width, height, reason
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try c.decode(String.self, forKey: .kind)
            switch kind {
            case "succeeded":
                let path = try c.decode(String.self, forKey: .outputPath)
                let width = try c.decode(Int.self, forKey: .width)
                let height = try c.decode(Int.self, forKey: .height)
                self = .succeeded(outputURL: URL(fileURLWithPath: path), width: width, height: height)
            case "skipped":
                self = .skipped(reason: try c.decode(String.self, forKey: .reason))
            case "failed":
                self = .failed(reason: try c.decode(String.self, forKey: .reason))
            case "cancelled":
                self = .cancelled
            case "inProgress":
                self = .inProgress
            case "notAttempted":
                self = .notAttempted
            case "unconfirmed":
                self = .unconfirmed
            default:
                throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown status kind \(kind)")
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .succeeded(let url, let width, let height):
                try c.encode("succeeded", forKey: .kind)
                try c.encode(url.standardizedFileURL.path, forKey: .outputPath)
                try c.encode(width, forKey: .width)
                try c.encode(height, forKey: .height)
            case .skipped(let reason):
                try c.encode("skipped", forKey: .kind)
                try c.encode(reason, forKey: .reason)
            case .failed(let reason):
                try c.encode("failed", forKey: .kind)
                try c.encode(reason, forKey: .reason)
            case .cancelled:
                try c.encode("cancelled", forKey: .kind)
            case .inProgress:
                try c.encode("inProgress", forKey: .kind)
            case .notAttempted:
                try c.encode("notAttempted", forKey: .kind)
            case .unconfirmed:
                try c.encode("unconfirmed", forKey: .kind)
            }
        }
    }

    let id: UUID
    let sourceURL: URL
    let sourceName: String
    /// Captured `FileIdentity` of the original input at staging time.
    let sourceIdentity: String?
    /// Captured `FileIdentity` of the written output at placement time.
    let outputIdentity: String?
    let status: Status

    init(
        id: UUID,
        sourceURL: URL,
        sourceName: String,
        sourceIdentity: String? = nil,
        outputIdentity: String? = nil,
        status: Status
    ) {
        self.id = id
        self.sourceURL = sourceURL.standardizedFileURL
        self.sourceName = sourceName
        self.sourceIdentity = sourceIdentity
        self.outputIdentity = outputIdentity
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourcePath, sourceName, sourceIdentity, outputIdentity, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        let path = try c.decode(String.self, forKey: .sourcePath)
        sourceURL = URL(fileURLWithPath: path).standardizedFileURL
        sourceName = try c.decode(String.self, forKey: .sourceName)
        sourceIdentity = try c.decodeIfPresent(String.self, forKey: .sourceIdentity)
        outputIdentity = try c.decodeIfPresent(String.self, forKey: .outputIdentity)
        status = try c.decode(Status.self, forKey: .status)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(sourceURL.standardizedFileURL.path, forKey: .sourcePath)
        try c.encode(sourceName, forKey: .sourceName)
        try c.encodeIfPresent(sourceIdentity, forKey: .sourceIdentity)
        try c.encodeIfPresent(outputIdentity, forKey: .outputIdentity)
        try c.encode(status, forKey: .status)
    }
}

struct DropRecipeSummary: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let recipeID: UUID?
    let recipeName: String
    /// Immutable recipe snapshot executed for this batch.
    let recipeSnapshot: DropRecipe?
    let destinationURL: URL?
    let destinationIdentity: String?
    let reports: [DropRecipeItemReport]
    let wasCancelled: Bool
    let finishedAt: Date
    let unapprovedReadyCount: Int?
    /// Archive id of the first batch of the approved multipart job this run
    /// continues, carried from the durable part handoff. Nil for standalone
    /// runs and first parts.
    let jobID: UUID?
    /// Approved position within the job carried from the durable part handoff
    /// (root implicitly 1, continuations 2, 3, …); nil for roots and for
    /// continuations approved before the index existed.
    let jobPartIndex: Int?

    init(
        id: UUID = UUID(),
        recipeID: UUID? = nil,
        recipeName: String,
        recipeSnapshot: DropRecipe? = nil,
        destinationURL: URL?,
        destinationIdentity: String? = nil,
        reports: [DropRecipeItemReport],
        wasCancelled: Bool,
        finishedAt: Date = Date(),
        unapprovedReadyCount: Int? = nil,
        jobID: UUID? = nil,
        jobPartIndex: Int? = nil
    ) {
        self.id = id
        self.recipeID = recipeID ?? recipeSnapshot?.id
        self.recipeName = recipeName
        self.recipeSnapshot = recipeSnapshot
        self.destinationURL = destinationURL
        self.destinationIdentity = destinationIdentity
        self.reports = reports
        self.wasCancelled = wasCancelled
        self.finishedAt = finishedAt
        self.unapprovedReadyCount = unapprovedReadyCount
        self.jobID = jobID
        self.jobPartIndex = jobPartIndex
    }

    var succeededURLs: [URL] {
        reports.compactMap {
            if case .succeeded(let url, _, _) = $0.status { return url }
            return nil
        }
    }
    var succeededCount: Int { succeededURLs.count }
    var skippedCount: Int {
        reports.filter { if case .skipped = $0.status { return true }; return false }.count
    }
    var failedCount: Int {
        reports.filter { if case .failed = $0.status { return true }; return false }.count
    }
    var cancelledCount: Int {
        reports.filter { if case .cancelled = $0.status { return true }; return false }.count
    }
    var notAttemptedCount: Int {
        reports.filter { $0.status == .notAttempted }.count
    }
    var unconfirmedCount: Int {
        reports.filter { $0.status == .unconfirmed }.count
    }
}

enum DropRecipeResultKind: Equatable, Sendable {
    case success, partial, cancelled, blocked, interrupted

    init(summary: DropRecipeSummary) {
        if summary.notAttemptedCount > 0 || summary.unconfirmedCount > 0 {
            self = .interrupted
        } else if summary.wasCancelled || summary.cancelledCount > 0 {
            self = .cancelled
        } else if summary.succeededCount == 0 {
            self = .blocked
        } else if summary.failedCount + summary.skippedCount + summary.cancelledCount > 0 {
            self = .partial
        } else {
            self = .success
        }
    }

    var title: String {
        switch self {
        case .success: L10n.s("Recipe succeeded")
        case .partial: L10n.s("Recipe partially completed")
        case .cancelled: L10n.s("Recipe cancelled")
        case .blocked: L10n.s("Recipe blocked")
        case .interrupted: L10n.s("Batch stopped")
        }
    }
}
