import Foundation
import UniformTypeIdentifiers

/// One progress event from a transform run. `fraction` is nil for the
/// "started" event an indivisible operation (a single tool call) sends
/// before work it cannot report inside of.
struct TransformProgress: Sendable, Equatable {
    var fraction: Double?

    static var started: TransformProgress { TransformProgress(fraction: nil) }
    static var finished: TransformProgress { TransformProgress(fraction: 1) }

    /// `completed` of `total` units (files, frames or pages, per the op).
    static func of(_ completed: Int, _ total: Int) -> TransformProgress {
        TransformProgress(fraction: total > 0 ? min(1, Double(completed) / Double(total)) : nil)
    }
}

/// Called from whichever task is doing the work — hop to the main actor
/// before touching view state.
typealias TransformProgressHandler = @Sendable (TransformProgress) -> Void

/// Picks the transform implementation and decides which options make sense
/// for a given drop. All file-type checks are pure and testable.
enum TransformRunner {
    enum FileCategory: Sendable {
        case image, video, pdf, archiveZip, archiveTar, archiveOther, other
    }

    struct Options: Sendable {
        var targetBytes = 2_000_000
        var resizeMode: ImageTransform.ResizeMode = .fit
        var resizeWidth = 1024
        var resizeHeight = 1024
        var rotationDegrees = 90
        var trimStart = 0.0
        /// Effectively "to the end"; clamped to the real duration at run time.
        var trimEnd = 86_400.0
        var gifFrameDuration = 0.1
        var pageRanges = "1"
        var folder: URL?
    }

    static func category(for url: URL) -> FileCategory {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" { return .archiveZip }
        if ext == "tar" || ext == "tgz" || ext == "gz" { return .archiveTar }
        if ext == "7z" || ext == "rar" { return .archiveOther }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .movie) { return .video }
            if type.conforms(to: .pdf) { return .pdf }
        }
        return .other
    }

    static func isApplicable(_ kind: TransformKind, to urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let categories = urls.map(category(for:))
        let only: (FileCategory) -> Bool = { expected in categories.allSatisfy { $0 == expected } }
        switch kind {
        case .zip, .tarArchive: return true
        case .unzip: return urls.count == 1 && only(.archiveZip)
        case .untar: return urls.count == 1 && only(.archiveTar)
        case .extract7zRAR: return urls.count == 1 && only(.archiveOther)
        case .compressImage, .resizeImage, .rotateImage, .removeBackground:
            return urls.count == 1 && only(.image)
        case .makeGIF: return urls.count >= 2 && categories.allSatisfy { $0 == .image }
        case .compressVideo, .trimVideo: return urls.count == 1 && only(.video)
        case .combinePDF: return urls.count >= 2 && categories.allSatisfy { $0 == .pdf }
        case .splitPDF, .compressPDF: return urls.count == 1 && only(.pdf)
        case .stripMetadata:
            return urls.count == 1 && (only(.image) || only(.pdf))
        }
    }

    @discardableResult
    static func run(_ kind: TransformKind, on urls: [URL], options: Options = Options(), progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        guard !urls.isEmpty else { throw TransformError.unreadable }
        switch kind {
        case .zip: return try await ArchiveService.zip(urls, folder: options.folder, progress: progress)
        case .tarArchive: return try await ArchiveService.tar(urls, folder: options.folder, progress: progress)
        case .unzip: return try await ArchiveService.unzip(urls[0], into: options.folder, progress: progress)
        case .untar: return try await ArchiveService.untar(urls[0], into: options.folder, progress: progress)
        case .extract7zRAR: return try await ArchiveService.extract7zRAR(urls[0], into: options.folder, progress: progress)
        case .compressImage: return try await MediaCompress.compressImage(urls[0], to: options.targetBytes, folder: options.folder, progress: progress)
        case .compressVideo: return try await MediaCompress.compressVideo(urls[0], to: options.targetBytes, folder: options.folder, progress: progress)
        case .resizeImage:
            return try await ImageTransform.resize(
                urls[0],
                to: ImageTransform.exactSize(width: options.resizeWidth, height: options.resizeHeight),
                mode: options.resizeMode,
                folder: options.folder,
                progress: progress
            )
        case .rotateImage: return try await ImageTransform.rotate(urls[0], degrees: options.rotationDegrees, folder: options.folder, progress: progress)
        case .trimVideo: return try await VideoTransform.trim(urls[0], from: options.trimStart, to: options.trimEnd, folder: options.folder, progress: progress)
        case .makeGIF: return try await GifMaker.makeGIF(from: urls, frameDuration: options.gifFrameDuration, folder: options.folder, progress: progress)
        case .combinePDF: return try await PdfTransform.combine(urls, folder: options.folder, progress: progress)
        case .splitPDF: return try await PdfTransform.split(urls[0], ranges: options.pageRanges, folder: options.folder, progress: progress)
        case .compressPDF: return try await PdfTransform.compress(urls[0], folder: options.folder, progress: progress)
        case .stripMetadata:
            return category(for: urls[0]) == .pdf
                ? try await MetadataStripper.stripPDF(urls[0], folder: options.folder, progress: progress)
                : try await MetadataStripper.stripImage(urls[0], folder: options.folder, progress: progress)
        case .removeBackground: return try await BackgroundRemover.remove(urls[0], folder: options.folder, progress: progress)
        }
    }
}
