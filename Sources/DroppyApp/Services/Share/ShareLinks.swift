import AppKit
import Foundation

/// Honest, user-facing stages of a zip-and-copy. The view binds its status
/// line straight to these; nothing here claims a link or a completed upload.
enum ShareProgress: Sendable, Equatable {
    case validating
    case zipping
    case copying
    case finished(URL)
    case failed(String)
}

enum ShareResult: Sendable, Equatable {
    case success(URL)
    case failure(String)

    var archive: URL? {
        if case .success(let url) = self { return url }
        return nil
    }
}

/// The local half of cloud share links: make one zip, put it on the clipboard,
/// and hand it to the system share sheet. The hosted half is represented by
/// `ShareUploading` and is unconfigured in this build.
@MainActor
enum ShareLinks {
    /// Validates, archives, and normally copies the archive to the app's clipboard.
    /// `copyArchive` is false only when the caller immediately replaces that
    /// flavor with a richer pasteboard item, avoiding two clipboard writes.
    /// Progress is delivered on the main actor; errors are returned, never
    /// hidden behind a fake success.
    @MainActor
    static func zipAndCopy(
        urls: [URL],
        settings: ShareSettings? = nil,
        copyArchive: Bool = true,
        probe: ShareProbe = .fileManager,
        progress: (@MainActor (ShareProgress) -> Void)? = nil
    ) async -> ShareResult {
        let settings = settings ?? .live
        progress?(.validating)
        let validation = await StructuredOffMain.immediate(priority: .userInitiated) {
            ShareValidation.validate(urls, probe: probe)
        }
        guard validation.isValid else {
            let message = validation.rejections.map(\.description).joined(separator: " ")
            progress?(.failed(message))
            return .failure(message)
        }

        progress?(.zipping)
        let folder = settings.outputFolder
            ?? validation.accepted.first?.deletingLastPathComponent()
            ?? FileManager.default.temporaryDirectory
        let base = validation.accepted.first?.deletingPathExtension().lastPathComponent ?? "Droppy Share"
        let destination = ShareDestination.uniqueDestination(for: base, extension: "zip", in: folder)

        do {
            try await LocalZipArchiver.createArchive(for: validation.accepted, at: destination)
            progress?(.copying)
            if copyArchive { putOnClipboard(destination) }
            progress?(.finished(destination))
            return .success(destination)
        } catch {
            let detail = error.localizedDescription
            let message = "Couldn’t make the zip: \(detail)"
            progress?(.failed(message))
            return .failure(message)
        }
    }

    /// Zips the selection and copies a local-only `file://` link as text.
    /// This is intentionally not represented as a hosted or LAN link: it opens
    /// only on this Mac, does not expire, and never touches a server.
    @MainActor
    static func zipAndCopyLocalLink(
        urls: [URL],
        settings: ShareSettings? = nil,
        progress: (@MainActor (ShareProgress) -> Void)? = nil
    ) async -> ShareResult {
        let result = await zipAndCopy(urls: urls, settings: settings, copyArchive: false, progress: progress)
        guard let archive = result.archive else { return result }
        putLocalLinkOnClipboard(archive, board: AppRuntime.clipboard)
        return result
    }

    /// Runs the configured uploader and returns whatever it honestly reports.
    /// The default uploader always returns no link and the "Coming later"
    /// reason; this method never invents a URL.
    static func requestHostedLink(
        archive: URL,
        uploader: any ShareUploading = UnconfiguredShareUploader()
    ) async -> ShareUploadResult {
        await withCheckedContinuation { continuation in
            uploader.upload(archive: archive) { result in
                continuation.resume(returning: result)
            }
        }
    }

    /// Copies both pasteboard flavors a local link needs: file-aware targets
    /// receive the archive itself, while text targets receive the honest
    /// `file://` URL. Neither flavor implies a hosted link.
    static func putLocalLinkOnClipboard(_ archive: URL, board: NSPasteboard) {
        board.clearContents()
        board.writeObjects([archive as NSURL])
        board.setString(LocalShareLink.urlString(for: archive), forType: .string)
    }

    /// The archive goes onto the app's pasteboard as a file URL. Using
    /// `AppRuntime.clipboard` keeps review runs off the real user clipboard.
    static func putOnClipboard(_ archive: URL) {
        let board = AppRuntime.clipboard
        board.clearContents()
        board.writeObjects([archive as NSURL])
    }
}
