import AppKit
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// The pasteboard object, promised data reads, bitmap decoding, hashes and
/// cache writes all stay on this actor. Only Sendable values cross to the UI.
actor ClipboardCaptureReader {
    struct Capture: Sendable {
        let type: ClipboardItemType
        let text: String
        let detail: String
        let filePaths: [String]?
        init(type: ClipboardItemType, text: String, detail: String, filePaths: [String]? = nil) {
            self.type = type; self.text = text; self.detail = detail; self.filePaths = filePaths
        }
    }
    private var minimumGeneration: UInt64 = 0

    func sweep(folder: URL, inUse: Set<String>, generation: UInt64) {
        guard generation >= minimumGeneration else { return }
        minimumGeneration = generation
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where !inUse.contains(entry.path) { try? FileManager.default.removeItem(at: entry) }
    }

    func read(name: String, expectedCount: Int, skipping typesToSkip: Set<String>, folder: URL, generation: UInt64) -> Capture? {
        guard generation >= minimumGeneration else { return nil }
        minimumGeneration = generation
        return autoreleasepool {
            let board = NSPasteboard(name: .init(name))
            guard board.changeCount == expectedCount else { return nil }
            let types = board.types ?? []
            guard !types.contains(where: { typesToSkip.contains($0.rawValue) }) else { return nil }
            if types.contains(.fileURL),
               let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
               let first = urls.first {
                let isImage = (try? first.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .image) ?? false
                guard board.changeCount == expectedCount else { return nil }
                // A repeated path in one copy is recorded once; one left is a single file.
                let group = ClipboardItem.groupPaths(urls.map(\.path))
                return Capture(type: group == nil && isImage ? .images : .files, text: first.path,
                               detail: group.map { "\($0.count) files" } ?? "Copied file",
                               filePaths: group)
            }
            if let string = board.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard board.changeCount == expectedCount else { return nil }
                let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
                let type: ClipboardItemType = text.contains("func ") || text.contains("import ") || text.contains("class ") ? .code : .all
                return Capture(type: type, text: text, detail: "Copied text")
            }
            // Read bytes consistently before decoding: a new clipboard owner must
            // not be recorded as if it supplied an earlier observed change.
            let rawPNG = board.data(forType: .png)
            let rawTIFF = rawPNG == nil ? board.data(forType: .tiff) : nil
            guard board.changeCount == expectedCount else { return nil }
            let png: Data?
            if let rawPNG { png = rawPNG }
            else if let rawTIFF, let bitmap = NSBitmapImageRep(data: rawTIFF) {
                png = bitmap.representation(using: .png, properties: [:])
            } else { png = nil }
            guard let png else { return nil }
            let hash = SHA256.hash(data: png).prefix(12).map { String(format: "%02x", $0) }.joined()
            let file = folder.appendingPathComponent(hash).appendingPathExtension("png")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: file.path) { try png.write(to: file, options: .atomic) }
                return Capture(type: .images, text: file.path, detail: ClipboardService.copiedImageDetail)
            } catch { return nil }
        }
    }
}
