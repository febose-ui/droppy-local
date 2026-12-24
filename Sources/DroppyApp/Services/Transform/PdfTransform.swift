import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// PDFKit-based merge, split and image re-encoding. Page-range parsing is
/// pure so the sheet can validate input before running anything.
enum PdfTransform {
    /// Parses a 1-based, comma-separated page selection ("1-3,5,7-") into
    /// 0-based page indices. Out-of-range and malformed parts are ignored.
    static func parsePageRanges(_ string: String, pageCount: Int) -> IndexSet {
        var result = IndexSet()
        guard pageCount > 0 else { return result }
        for component in string.split(separator: ",") {
            let trimmed = component.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            if parts.count == 1, let page = Int(parts[0]) {
                insert(page, into: &result, pageCount: pageCount)
            } else if parts.count == 2, let first = Int(parts[0]) {
                let last = parts[1].isEmpty ? pageCount : Int(parts[1])
                guard let last else { continue }
                // Clamped first: "1-999999999" must not loop a billion times.
                let low = max(1, min(first, last))
                let high = min(pageCount, max(first, last))
                guard low <= high else { continue }
                for page in low...high { insert(page, into: &result, pageCount: pageCount) }
            }
        }
        return result
    }

    private static func insert(_ page: Int, into set: inout IndexSet, pageCount: Int) {
        let index = page - 1
        if index >= 0, index < pageCount { set.insert(index) }
    }

    private static func outputURL(named base: String, in parent: URL) -> URL {
        TransformOutputNaming.uniqueFile(stem: base, extension: "pdf", in: parent)
    }

    // MARK: Real work

    @discardableResult
    static func combine(_ urls: [URL], folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await StructuredOffMain.immediate(priority: .userInitiated) {
            let merged = PDFDocument()
            var completed = 0
            progress?(.of(completed, urls.count))
            for url in urls {
                if Task.isCancelled { throw CancellationError() }
                guard let document = PDFDocument(url: url), document.pageCount > 0 else {
                    throw TransformError.unreadableInput(url.lastPathComponent)
                }
                for index in 0..<document.pageCount {
                    if let page = document.page(at: index) { merged.insert(page, at: merged.pageCount) }
                }
                completed += 1
                progress?(.of(completed, urls.count))
            }
            guard merged.pageCount > 0 else { throw TransformError.unreadable }
            let parent = folder ?? urls[0].deletingLastPathComponent()
            let output = outputURL(named: "Merged", in: parent)
            guard merged.write(to: output) else { throw TransformError.exportFailed }
            progress?(.finished)
            return TransformResult.single(output, note: L10n.f("%lld pages", merged.pageCount))
        }
    }

    @discardableResult
    static func split(_ url: URL, ranges: String, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await StructuredOffMain.immediate(priority: .userInitiated) {
            guard let document = PDFDocument(url: url) else { throw TransformError.unreadableInput(url.lastPathComponent) }
            let selection = parsePageRanges(ranges, pageCount: document.pageCount)
            guard !selection.isEmpty else { throw TransformError.invalidRange }
            let base = url.deletingPathExtension().lastPathComponent
            let parent = folder ?? url.deletingLastPathComponent()
            var outputs: [URL] = []
            var completed = 0
            progress?(.of(completed, selection.count))
            for index in selection {
                if Task.isCancelled {
                    outputs.forEach { try? FileManager.default.removeItem(at: $0) }
                    throw CancellationError()
                }
                defer {
                    completed += 1
                    progress?(.of(completed, selection.count))
                }
                guard let page = document.page(at: index) else { continue }
                let single = PDFDocument()
                single.insert(page, at: 0)
                let output = outputURL(named: "\(base)-page\(index + 1)", in: parent)
                guard single.write(to: output) else { continue }
                outputs.append(output)
            }
            guard !outputs.isEmpty else { throw TransformError.exportFailed }
            progress?(.finished)
            return TransformResult(outputs: outputs, note: L10n.f("%lld pages", outputs.count), removedFields: [])
        }
    }

    private static func jpegData(_ image: CGImage, quality: CGFloat) -> Data? {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        return CGImageDestinationFinalize(destination) ? buffer as Data : nil
    }

    /// Rasterises each page to a JPEG-backed page, which is the feasible way
    /// to re-encode embedded images with the public PDFKit API. Text is not
    /// preserved — the sheet says so in its note.
    @discardableResult
    static func compress(_ url: URL, quality: CGFloat = 0.7, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await StructuredOffMain.immediate(priority: .userInitiated) {
            guard let document = PDFDocument(url: url) else { throw TransformError.unreadableInput(url.lastPathComponent) }
            let compact = PDFDocument()
            let scale: CGFloat = 2
            progress?(.of(0, document.pageCount))
            for index in 0..<document.pageCount {
                if Task.isCancelled { throw CancellationError() }
                defer { progress?(.of(index + 1, document.pageCount)) }
                guard let page = document.page(at: index) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                guard bounds.width.isFinite, bounds.height.isFinite,
                      bounds.width > 0, bounds.height > 0 else { continue }
                let size = NSSize(
                    width: max(1, bounds.width * scale),
                    height: max(1, bounds.height * scale)
                )
                let thumbnail = page.thumbnail(of: size, for: .mediaBox)
                guard let cg = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      let jpeg = jpegData(cg, quality: quality),
                      let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                      let encoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
                      // The page keeps the original point size; `size` only
                      // decided the render's pixel density.
                      let newPage = PDFPage(image: NSImage(cgImage: encoded, size: bounds.size)) else { continue }
                compact.insert(newPage, at: compact.pageCount)
            }
            guard compact.pageCount > 0 else { throw TransformError.exportFailed }
            let parent = folder ?? url.deletingLastPathComponent()
            let output = outputURL(named: "\(url.deletingPathExtension().lastPathComponent)-small", in: parent)
            guard compact.write(to: output) else { throw TransformError.exportFailed }
            progress?(.finished)
            return TransformResult.single(output, note: L10n.s("Images re-encoded · text becomes an image"))
        }
    }
}
