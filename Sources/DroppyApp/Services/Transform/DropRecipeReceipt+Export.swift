import AppKit
import Foundation

enum DropRecipeReceiptIO {
    static func fileName(batchID: UUID, format: DropRecipeReceiptFormat, job: Bool = false) -> String {
        "\(job ? "droppy-job-receipt" : "droppy-batch-receipt")-\(batchID.uuidString.prefix(8)).\(format.fileExtension)"
    }

    @MainActor
    static func copy(_ content: String, pasteboard: NSPasteboard = .droppyClipboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(content, forType: .string)
    }

    /// Atomic no-clobber write: the bytes land via a same-directory temporary
    /// file, then a hard link publishes them. `linkItem` fails instead of
    /// overwriting when the chosen name is already taken.
    static func write(_ content: String, to url: URL) throws {
        let fileManager = FileManager.default
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: temporary) }
        try Data(content.utf8).write(to: temporary, options: .atomic)
        try fileManager.linkItem(at: temporary, to: url)
    }
}

/// Explicit save boundary shared by the preview sheet and workflow probes.
/// The destination chooser may suspend (a real save panel or an injected
/// fixture), so archive currency is checked once before it and again after it
/// returns, immediately before any byte is written.
@MainActor
enum DropRecipeReceiptExporter {
    enum SaveOutcome: Equatable, Sendable {
        case written(URL)
        case cancelled
        case stale
        case collision
        case failed
    }

    static func save(
        request: DropRecipeReceiptRequest,
        historyStore: DropRecipeHistoryStore,
        liveSnapshot: DropRecipeHistoryVerification.BatchLiveSnapshot?,
        jobLiveSnapshots: [UUID: DropRecipeHistoryVerification.BatchLiveSnapshot]? = nil,
        checkedAt: Date?,
        format: DropRecipeReceiptFormat,
        chooseDestination: () async -> URL?
    ) async -> SaveOutcome {
        guard request.isCurrent(in: historyStore) else { return .stale }
        guard let url = await chooseDestination() else { return .cancelled }
        guard request.isCurrent(in: historyStore) else { return .stale }
        let content: String
        if let members = request.jobBatches {
            content = DropRecipeJobReceipt(
                members: members,
                liveSnapshots: jobLiveSnapshots,
                checkedAt: checkedAt,
                recordSource: request.recordSource
            ).content(format: format)
        } else {
            content = DropRecipeBatchReceipt(
                batch: request.batch,
                liveSnapshot: liveSnapshot,
                checkedAt: checkedAt,
                recordSource: request.recordSource
            ).content(format: format)
        }
        do {
            try DropRecipeReceiptIO.write(content, to: url)
            return .written(url)
        } catch {
            return isCollision(error) ? .collision : .failed
        }
    }

    private static func isCollision(_ error: Error) -> Bool {
        if let cocoa = error as? CocoaError, cocoa.code == .fileWriteFileExists { return true }
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteFileExistsError
    }
}
