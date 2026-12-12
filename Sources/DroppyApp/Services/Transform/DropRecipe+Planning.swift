import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Staged input file with its `FileIdentity` captured at drop/selection time
/// so point-of-use execution never processes a moved or replaced file.
struct DropRecipeInput: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let capturedIdentity: String?
    let copyFailed: Bool

    init(id: UUID = UUID(), url: URL, capturedIdentity: String? = nil, copyFailed: Bool = false) {
        self.id = id
        self.url = url.standardizedFileURL
        self.capturedIdentity = capturedIdentity
        self.copyFailed = copyFailed
    }

    static func stage(_ urls: [URL]) -> [DropRecipeInput] {
        urls.filter(\.isFileURL).map { raw in
            let std = raw.standardizedFileURL
            let identity = DropRecipeFS.isSymbolicLink(path: std.path) ? nil : FileIdentity.current(for: std)
            return DropRecipeInput(url: std, capturedIdentity: identity)
        }
    }
}

enum DropRecipeSkipReason: String, Codable, CaseIterable, Sendable {
    case symbolicLink, missing, moved, replaced, inaccessible, folder, notRegularFile, unsupportedImage, unverifiedIdentity, changedIdentity, duplicate, copyFailed

    var message: String {
        switch self {
        case .symbolicLink: L10n.s("Symbolic links are skipped for safety.")
        case .missing: L10n.s("File no longer exists.")
        case .moved: L10n.s("File moved from its recorded location.")
        case .replaced: L10n.s("A different file now uses this path.")
        case .inaccessible: L10n.s("Droppy can’t access this file.")
        case .folder: L10n.s("Folders aren’t supported by image recipes.")
        case .notRegularFile: L10n.s("Only regular PNG and JPEG files are supported.")
        case .unsupportedImage: L10n.s("Only PNG and JPEG images are supported.")
        case .unverifiedIdentity: L10n.s("File identity couldn’t be verified.")
        case .changedIdentity: L10n.s("Input file moved or changed before running.")
        case .duplicate: L10n.s("This original already appears earlier in the staged list.")
        case .copyFailed: L10n.s("Basket couldn’t copy this file, so it can’t be verified.")
        }
    }
}

struct DropRecipePlanItem: Identifiable, Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case ready(proposedFilename: String, destinationURL: URL, collisionRenamed: Bool)
        case unsupported(reason: DropRecipeSkipReason)
    }

    let id: UUID
    let input: DropRecipeInput
    let sourceName: String
    let outcome: Outcome

    var isReady: Bool {
        if case .ready = outcome { return true }
        return false
    }

    var isCollisionRenamed: Bool {
        if case .ready(_, _, let renamed) = outcome { return renamed }
        return false
    }
}

struct DropRecipePlan: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        let limit: Int
        let remainingReadyCount: Int
    }

    let recipe: DropRecipe
    let destinationIdentity: String?
    let validationIssues: [DropRecipe.ValidationIssue]
    let items: [DropRecipePlanItem]
    let part: Part?

    var readyCount: Int { items.filter(\.isReady).count }
    var collisionCount: Int { items.filter(\.isCollisionRenamed).count }
    var unsupportedCount: Int { items.count - readyCount }
    var readyOverflowCount: Int { max(0, readyCount - DropRecipeHistoryStore.maxReportsPerBatch) }
    var canRun: Bool {
        validationIssues.isEmpty && (1...DropRecipeHistoryStore.maxReportsPerBatch).contains(readyCount)
    }

    var skipsToSummarize: [DropRecipeSkipReason: Int] {
        guard items.count > DropRecipeHistoryStore.maxReportsPerBatch else { return [:] }
        return items.reduce(into: [:]) { counts, item in
            if case .unsupported(let reason) = item.outcome {
                counts[reason, default: 0] += 1
            }
        }
    }
}

enum DropRecipePlanner {
    private static let supportedExtensions: Set<String> = ["png", "jpg", "jpeg"]

    /// Builds a deterministic dry-run preview without modifying any files.
    static func plan(
        recipe: DropRecipe,
        inputs: [DropRecipeInput],
        expectedDestinationIdentity: String? = nil,
        partLimit: Int? = nil,
        verifyInputs: Bool = false,
        classifyInputStates: Bool = false
    ) -> DropRecipePlan {
        var issues = recipe.validationIssues()
        let destDir = recipe.destinationURL
        let identity = expectedDestinationIdentity ?? (issues.isEmpty ? destDir.flatMap(FileIdentity.current) : nil)
        if issues.isEmpty, let expectedDestinationIdentity, let destDir,
           FileIdentity.matches(expectedDestinationIdentity, destDir) != true {
            issues.append(.destinationIdentityUnverified)
        }
        if issues.isEmpty, partLimit != nil, identity.map(FileIdentity.isStable) != true {
            issues.append(.destinationIdentityUnverified)
        }
        let ext = recipe.outputFormat.fileExtension
        var reservedLower = Set<String>()
        var nextNumberByStemLower: [String: Int] = [:]
        var seenIdentities = Set<String>()
        var selected = 0
        var deferred = 0

        let planned: [DropRecipePlanItem] = inputs.compactMap { input in
            guard !Task.isCancelled else { return nil }
            let name = input.url.lastPathComponent
            if let reason = unsupportedReason(for: input, verifyIdentity: partLimit != nil || verifyInputs, classifyInputStates: classifyInputStates) {
                return DropRecipePlanItem(id: input.id, input: input, sourceName: name, outcome: .unsupported(reason: reason))
            }
            if (partLimit != nil || verifyInputs), let identity = input.capturedIdentity, !seenIdentities.insert(identity).inserted {
                return DropRecipePlanItem(id: input.id, input: input, sourceName: name, outcome: .unsupported(reason: .duplicate))
            }
            if let partLimit, selected >= partLimit {
                deferred += 1
                return nil
            }
            selected += 1
            let stem = outputStem(for: input.url, suffix: recipe.suffix)
            let allocation = allocateFilename(
                stem: stem,
                ext: ext,
                in: destDir,
                reservedLower: &reservedLower,
                nextNumberByStemLower: &nextNumberByStemLower
            )
            let targetURL = (destDir ?? input.url.deletingLastPathComponent()).appendingPathComponent(allocation.filename)
            return DropRecipePlanItem(
                id: input.id,
                input: input,
                sourceName: name,
                outcome: .ready(proposedFilename: allocation.filename, destinationURL: targetURL, collisionRenamed: allocation.renamed)
            )
        }

        return DropRecipePlan(recipe: recipe, destinationIdentity: identity, validationIssues: issues, items: planned,
                              part: partLimit.map { .init(limit: min($0, max(1, selected + deferred)), remainingReadyCount: deferred) })
    }

    static func outputStem(for url: URL, suffix: String) -> String {
        let base = url.deletingPathExtension().lastPathComponent
        let cleanBase = base.isEmpty ? "image" : base
        return cleanBase + suffix
    }

    /// Deterministic recipe output name for one collision number. The stem
    /// is shortened only when the full component would exceed the filesystem's
    /// 255-byte limit, accounting for the exact collision suffix in use.
    static func filename(stem: String, ext: String, number: Int) -> String {
        let collision = number <= 1 ? "" : "-\(number)"
        return TransformOutputNaming.component(stem: stem, collision: collision, extension: ext)
    }

    static func allocateFilename(
        stem: String,
        ext: String,
        in directory: URL?,
        reservedLower: inout Set<String>
    ) -> (filename: String, renamed: Bool) {
        var nextByStem: [String: Int] = [:]
        return allocateFilename(stem: stem, ext: ext, in: directory, reservedLower: &reservedLower, nextNumberByStemLower: &nextByStem)
    }

    static func allocateFilename(
        stem: String,
        ext: String,
        in directory: URL?,
        reservedLower: inout Set<String>,
        nextNumberByStemLower: inout [String: Int]
    ) -> (filename: String, renamed: Bool) {
        let stemKey = "\(stem.lowercased()).\(ext.lowercased())"
        var number = max(1, nextNumberByStemLower[stemKey] ?? 1)
        while true {
            let candidate = filename(stem: stem, ext: ext, number: number)
            let lower = candidate.lowercased()
            if !reservedLower.contains(lower),
               directory.map({ DropRecipeFS.entryExists(path: $0.appendingPathComponent(candidate).path) }) != true {
                reservedLower.insert(lower)
                nextNumberByStemLower[stemKey] = number + 1
                return (candidate, number > 1)
            }
            number += 1
        }
    }

    static func unsupportedReason(
        for input: DropRecipeInput,
        verifyIdentity: Bool = false,
        classifyInputStates: Bool = false
    ) -> DropRecipeSkipReason? {
        if input.copyFailed { return .copyFailed }
        let path = input.url.path
        if DropRecipeFS.isSymbolicLink(path: path) { return .symbolicLink }
        var st = stat()
        guard lstat(path, &st) == 0 else {
            if classifyInputStates, movedOriginalPath(for: input) != nil { return .moved }
            return .missing
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFDIR { return .folder }
        if kind != S_IFREG { return .notRegularFile }
        let ext = input.url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { return .unsupportedImage }
        guard let identity = input.capturedIdentity else { return .unverifiedIdentity }
        if classifyInputStates, access(path, R_OK) != 0 { return .inaccessible }
        if verifyIdentity, !FileIdentity.isStable(identity) { return .unverifiedIdentity }
        if verifyIdentity {
            switch FileIdentity.matches(identity, input.url) {
            case .some(true): return nil
            case .some(false): return classifyInputStates ? .replaced : .changedIdentity
            case .none: return classifyInputStates ? .inaccessible : .changedIdentity
            }
        }
        return nil
    }

    /// Detects that the exact captured file still exists elsewhere without following it.
    private static func movedOriginalPath(for input: DropRecipeInput) -> String? {
        guard let recorded = input.capturedIdentity,
              let found = FileIdentity.currentPath(for: recorded, onVolumeOf: input.url.path) else { return nil }
        let candidate = URL(fileURLWithPath: found).standardizedFileURL
        guard candidate.resolvingSymlinksInPath().path != input.url.resolvingSymlinksInPath().path,
              !DropRecipeFS.isSymbolicLink(path: candidate.path),
              FileIdentity.matches(recorded, candidate) == true else { return nil }
        var st = stat()
        guard lstat(candidate.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return candidate.path
    }
}

// MARK: - Execution engine
