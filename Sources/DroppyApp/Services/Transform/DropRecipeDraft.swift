import Foundation

fileprivate enum DropRecipeMetadataValidation {
    static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count <= 4096 && !path.utf8.contains(0)
            && URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL.path == path
    }

    static func validIdentity(_ identity: String) -> Bool {
        let parts = identity.split(separator: ":", omittingEmptySubsequences: false)
        return identity.utf8.count <= 128 && FileIdentity.isStable(identity)
            && parts.count == 3 && UUID(uuidString: String(parts[1])) != nil
    }

    static func validRecipe(_ recipe: DropRecipe) -> Bool {
        guard let destination = recipe.destinationPath, validPath(destination),
              !recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, recipe.name.utf8.count <= 4096,
              DropRecipe.maxEdgeRange.contains(recipe.maxEdge), DropRecipe.qualityRange.contains(recipe.quality),
              DropRecipe.isSafeSuffix(recipe.suffix) else { return false }
        return true
    }
}

/// A path plus a stable volume/file identity, not a permission grant or a
/// relocatable bookmark. Droppy already runs with ordinary local file access.
struct DropRecipeDraft: Codable, Equatable, Sendable {
    enum Purpose: String, Codable, Equatable, Sendable {
        /// Explicitly saved before any run: a complete reviewed selection,
        /// not a multipart remainder and not evidence linked to a Recent job.
        case stagedSelection
    }

    static let maxFiles = 10_000
    static let maxBytes = 4 * 1024 * 1024

    struct Source: Codable, Equatable, Sendable {
        let id: UUID
        let path: String
        let identity: String

        var input: DropRecipeInput {
            DropRecipeInput(id: id, url: URL(fileURLWithPath: path, isDirectory: false), capturedIdentity: identity)
        }
    }

    let version: Int
    let revision: UUID
    let recipe: DropRecipe?
    let destinationIdentity: String?
    let limit: Int?
    let sources: [Source]
    /// Archive id of the approved multipart job's first batch, carried so a
    /// remainder reopened after restart still proves its part linkage. Nil for
    /// drafts saved before provenance existed — those stay single receipts.
    let jobID: UUID?
    /// Approved position of the part this remainder continues (root implicit
    /// 1, so the next approved part is 2, then 3, …), carried through the same
    /// durable handoff so archived parts keep their true approval order even
    /// when finishedAt ties at second precision. Nil for pre-index drafts.
    let jobPartIndex: Int?
    /// Absent in legacy/multipart drafts. Present only for an explicitly saved
    /// pre-run reviewed selection so Recent job recovery never mistakes it for
    /// an unproven multipart remainder.
    let purpose: Purpose?

    static func make(recipe: DropRecipe, destinationIdentity: String?, inputs: [DropRecipeInput], limit: Int,
                     jobID: UUID? = nil, jobPartIndex: Int? = nil, purpose: Purpose? = nil) throws -> Self {
        guard inputs.count <= maxFiles else { throw DropRecipeDraftError.limit }
        guard let destinationIdentity, let destination = recipe.destinationURL,
              FileIdentity.isStable(destinationIdentity),
              DropRecipeFS.validateDestination(path: destination.path) == nil,
              FileIdentity.matches(destinationIdentity, destination) == true else { throw DropRecipeDraftError.destination }
        let sources = try inputs.map { input -> Source in
            guard let identity = input.capturedIdentity, FileIdentity.isStable(identity) else {
                throw DropRecipeDraftError.identity
            }
            return Source(id: input.id, path: input.url.path, identity: identity)
        }
        let draft = Self(version: 1, revision: UUID(), recipe: recipe, destinationIdentity: destinationIdentity,
                         limit: limit, sources: sources, jobID: jobID, jobPartIndex: jobPartIndex, purpose: purpose)
        guard draft.isValid else { throw DropRecipeDraftError.identity }
        return draft
    }

    /// An empty record is an atomic tombstone. It contains no paths or settings.
    static func empty() -> Self {
        Self(version: 1, revision: UUID(), recipe: nil, destinationIdentity: nil, limit: nil, sources: [],
             jobID: nil, jobPartIndex: nil, purpose: nil)
    }

    static func decode(_ data: Data) -> Self? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = object["sources"] as? [[String: Any]], rows.count <= maxFiles,
              rows.allSatisfy({ Set($0.keys) == ["id", "path", "identity"] }) else { return nil }
        let header: Set<String> = ["version", "revision", "sources"]
        if rows.isEmpty {
            guard Set(object.keys) == header else { return nil }
        } else {
            let required = header.union(["recipe", "destinationIdentity", "limit"])
            let optional: Set<String> = ["jobID", "jobPartIndex", "purpose"]
            guard Set(object.keys).isSuperset(of: required), Set(object.keys).isSubset(of: required.union(optional)),
                  let recipe = object["recipe"] as? [String: Any],
                  Set(recipe.keys) == ["id", "name", "maxEdge", "outputFormat", "quality", "suffix", "destinationPath"] else { return nil }
        }
        guard let draft = try? JSONDecoder().decode(Self.self, from: data), draft.isValid else { return nil }
        return draft
    }

    func removing(_ ids: Set<UUID>) -> Self {
        let remaining = sources.filter { !ids.contains($0.id) }
        guard !remaining.isEmpty else { return .empty() }
        return Self(version: 1, revision: UUID(), recipe: recipe, destinationIdentity: destinationIdentity,
                    limit: limit, sources: remaining, jobID: jobID, jobPartIndex: jobPartIndex, purpose: purpose)
    }

    var isValid: Bool {
        guard version == 1, sources.count <= Self.maxFiles else { return false }
        if sources.isEmpty { return recipe == nil && destinationIdentity == nil && limit == nil && jobID == nil && jobPartIndex == nil && purpose == nil }
        guard let recipe, DropRecipeMetadataValidation.validRecipe(recipe),
              let destinationIdentity, DropRecipeMetadataValidation.validIdentity(destinationIdentity),
              let limit, (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(limit) else { return false }
        guard jobPartIndex == nil || jobID != nil else { return false }
        if purpose == .stagedSelection, jobID != nil || jobPartIndex != nil { return false }
        var ids = Set<UUID>()
        var paths = Set<String>()
        var identities = Set<String>()
        return sources.allSatisfy { source in
            DropRecipeMetadataValidation.validPath(source.path) && DropRecipeMetadataValidation.validIdentity(source.identity)
                && ids.insert(source.id).inserted && paths.insert(source.path).inserted
                && identities.insert(source.identity).inserted
        }
    }
}

/// Durable metadata for a reviewed part that has been removed from the saved
/// remainder but whose recovery journal is not yet authoritative. It is only a
/// handoff record: reopening it must produce a fresh preview and approval.
struct DropRecipePartTransfer: Codable, Equatable, Sendable {
    static let maxFiles = DropRecipeDraft.maxFiles
    static let maxBytes = DropRecipeDraft.maxBytes

    enum State: String, Codable, Sendable {
        case pendingJournal
    }

    struct Source: Codable, Equatable, Sendable {
        let id: UUID
        let path: String
        let identity: String?

        var input: DropRecipeInput {
            DropRecipeInput(id: id, url: URL(fileURLWithPath: path, isDirectory: false), capturedIdentity: identity)
        }
    }

    let version: Int
    let batchID: UUID?
    let state: State?
    let recipe: DropRecipe?
    let destinationIdentity: String?
    let limit: Int?
    let sources: [Source]
    /// Approved multipart job root carried through the pre-journal window so a
    /// reviewed part re-approved after interruption keeps its job linkage.
    let jobID: UUID?
    /// Approved position of this part within the job, carried through the same
    /// window so archived parts keep their true approval order even when
    /// finishedAt ties at second precision. Nil for pre-index transfers.
    let jobPartIndex: Int?

    static func make(batchID: UUID, recipe: DropRecipe, destinationIdentity: String?,
                     inputs: [DropRecipeInput], limit: Int, jobID: UUID? = nil,
                     jobPartIndex: Int? = nil) throws -> Self {
        guard (1...maxFiles).contains(inputs.count) else { throw DropRecipeDraftError.limit }
        guard let destinationIdentity, let destination = recipe.destinationURL,
              FileIdentity.isStable(destinationIdentity),
              DropRecipeFS.validateDestination(path: destination.path) == nil,
              FileIdentity.matches(destinationIdentity, destination) == true else { throw DropRecipeDraftError.destination }
        let sources = inputs.map { Source(id: $0.id, path: $0.url.path, identity: $0.capturedIdentity) }
        let transfer = Self(version: 1, batchID: batchID, state: .pendingJournal, recipe: recipe,
                            destinationIdentity: destinationIdentity, limit: limit, sources: sources,
                            jobID: jobID, jobPartIndex: jobPartIndex)
        guard transfer.isValid else { throw DropRecipeDraftError.identity }
        return transfer
    }

    /// An empty record is an atomic tombstone. It contains no paths or settings.
    static func empty() -> Self {
        Self(version: 1, batchID: nil, state: nil, recipe: nil, destinationIdentity: nil, limit: nil, sources: [],
             jobID: nil, jobPartIndex: nil)
    }

    static func decode(_ data: Data) -> Self? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = object["sources"] as? [[String: Any]], rows.count <= maxFiles else { return nil }
        let rowKeys = rows.allSatisfy { Set($0.keys) == ["id", "path", "identity"] || Set($0.keys) == ["id", "path"] }
        guard rowKeys else { return nil }
        let header: Set<String> = ["version", "sources"]
        if rows.isEmpty {
            guard Set(object.keys) == header else { return nil }
        } else {
            let required = header.union(["batchID", "state", "recipe", "destinationIdentity", "limit"])
            let optional: Set<String> = ["jobID", "jobPartIndex", "purpose"]
            guard Set(object.keys).isSuperset(of: required), Set(object.keys).isSubset(of: required.union(optional)),
                  let recipe = object["recipe"] as? [String: Any],
                  Set(recipe.keys) == ["id", "name", "maxEdge", "outputFormat", "quality", "suffix", "destinationPath"] else { return nil }
        }
        guard let transfer = try? JSONDecoder().decode(Self.self, from: data), transfer.isValid else { return nil }
        return transfer
    }

    var inputs: [DropRecipeInput] { sources.map(\.input) }

    var isValid: Bool {
        guard version == 1, sources.count <= Self.maxFiles else { return false }
        if sources.isEmpty {
            return batchID == nil && state == nil && recipe == nil && destinationIdentity == nil && limit == nil
                && jobID == nil && jobPartIndex == nil
        }
        guard batchID != nil, state == .pendingJournal,
              let recipe, DropRecipeMetadataValidation.validRecipe(recipe),
              let destinationIdentity, DropRecipeMetadataValidation.validIdentity(destinationIdentity),
              let limit, (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(limit),
              jobPartIndex == nil || jobID != nil,
              !sources.isEmpty else { return false }
        var ids = Set<UUID>()
        return sources.allSatisfy { source in
            let validIdentity = source.identity.map(DropRecipeMetadataValidation.validIdentity) ?? true
            return DropRecipeMetadataValidation.validPath(source.path) && validIdentity && ids.insert(source.id).inserted
        }
    }
}

enum DropRecipeDraftError: Error {
    case unreadable, write, stale, limit, identity, destination, overlap
    case transferUnreadable, transferUnverifiable, unresolvedTransfer, transferOwned

    var messageKey: String {
        switch self {
        case .unreadable: "The saved draft could not be read. Discard it before saving another."
        case .write: "The draft change could not be confirmed on disk. Check the saved draft before trying again."
        case .stale: "The saved draft changed. Open it again before running."
        case .limit: "A draft can hold up to 10,000 files and 4 MiB of local metadata. Nothing was saved."
        case .identity: "The remaining files do not have distinct, verifiable identities. Nothing was saved."
        case .destination: "The original destination could not be verified. Nothing was saved."
        case .overlap: "Some files are still in the saved draft. Open or discard that draft before running them."
        case .transferUnreadable: "The interrupted part record could not be read. Check Recent and the destination before discarding it."
        case .transferUnverifiable: "Droppy can’t prove whether an interrupted part started. Check Recent and the destination before running another batch."
        case .unresolvedTransfer: "A reviewed part stopped before its recovery journal was written. Review or discard that part before running another batch."
        case .transferOwned: "This part is already recorded in Recent. Use its recovery there instead of running it again."
        }
    }
}
