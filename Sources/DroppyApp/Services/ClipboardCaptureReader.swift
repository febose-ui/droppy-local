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
        /// Sanitized RTF for a rich copy; the plain `text` stays the fallback.
        let rtfData: Data?
        /// Identities of the copied files (`ClipboardItem.fileIDs`).
        let fileIDs: [String]?
        init(type: ClipboardItemType, text: String, detail: String, filePaths: [String]? = nil, rtfData: Data? = nil,
             fileIDs: [String]? = nil) {
            self.type = type; self.text = text; self.detail = detail
            self.filePaths = filePaths; self.rtfData = rtfData; self.fileIDs = fileIDs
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
                // Which files these are, read now while the copy is fresh, so
                // a different file later left at a path is never offered.
                let ids = ClipboardItem.identities(of: group ?? [first.path])
                return Capture(type: group == nil && isImage ? .images : .files, text: first.path,
                               detail: group.map { "\($0.count) files" } ?? "Copied file",
                               filePaths: group, fileIDs: ids)
            }
            // Read all representations before the change-count check below: a
            // new clipboard owner must not be recorded as an older observation.
            // Rich text is optional; plain text keeps its long-standing path.
            let rich = RichTextClipboard.capture(from: board)
            let pastedString = board.string(forType: .string)
            guard board.changeCount == expectedCount else { return nil }
            if let string = pastedString, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
                let type: ClipboardItemType = text.contains("func ") || text.contains("import ") || text.contains("class ") ? .code : .all
                return Capture(type: type, text: text, detail: "Copied text", rtfData: rich?.rtfData)
            }
            if let rich, !rich.plainText.isEmpty {
                let type: ClipboardItemType = rich.plainText.contains("func ") || rich.plainText.contains("import ") || rich.plainText.contains("class ") ? .code : .all
                return Capture(type: type, text: rich.plainText, detail: "Copied text", rtfData: rich.rtfData)
            }
            // Read bytes consistently before decoding.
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

/// Pure helpers for rich clipboard payloads. Conversion happens off the UI
/// actor (inside the capture reader); only bounded `Data` and `String` values
/// cross back to the service, so no AppKit object escapes the worker.
enum RichTextClipboard {
    /// Raw pasteboard bytes we are willing to parse at all.
    static let maximumSourceBytes = 2 * 1024 * 1024
    /// Characters kept in a rich payload, so a huge document can't pin memory.
    static let maximumCharacters = 50_000
    /// Stored RTF bytes. Base64 adds ~33%, so the saved string stays bounded.
    static let maximumRTFBytes = 128 * 1024

    enum Source: Sendable {
        case rtf, rtfd, html
    }

    struct RichCapture: Sendable {
        let plainText: String
        let rtfData: Data?
    }

    /// Reads the first rich representation on a pasteboard. Never called on the
    /// main actor; the board and its data stay with the capture worker.
    static func capture(from board: NSPasteboard) -> RichCapture? {
        let types = board.types ?? []
        let source: Source
        let data: Data?
        if types.contains(.rtf) {
            source = .rtf; data = board.data(forType: .rtf)
        } else if types.contains(.rtfd) {
            source = .rtfd; data = board.data(forType: .rtfd)
        } else if types.contains(.html) {
            source = .html; data = board.data(forType: .html)
        } else {
            return nil
        }
        guard let data, !data.isEmpty, data.count <= maximumSourceBytes else { return nil }
        return capture(data: data, source: source)
    }

    /// Pure conversion, used by capture and by the tests directly.
    static func capture(data: Data, source: Source) -> RichCapture? {
        guard !data.isEmpty, data.count <= maximumSourceBytes else { return nil }
        let attributed: NSAttributedString?
        switch source {
        case .rtf:
            attributed = try? NSAttributedString(data: data, options: [
                .documentType: NSAttributedString.DocumentType.rtf,
            ], documentAttributes: nil)
        case .rtfd:
            attributed = (try? NSAttributedString(data: data, options: [
                .documentType: NSAttributedString.DocumentType.rtfd,
            ], documentAttributes: nil)) ?? (try? NSAttributedString(data: data, options: [
                .documentType: NSAttributedString.DocumentType.rtf,
            ], documentAttributes: nil))
        case .html:
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
            attributed = sanitizedAttributedString(fromHTML: html)
        }
        guard let attributed else { return nil }
        let clean = sanitized(attributed)
        let text = clean.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return RichCapture(plainText: text, rtfData: boundedRTFData(from: clean))
    }

    private static let htmlScriptTagRegex = try! NSRegularExpression(pattern: #"(?is)<script\b[^>]*>.*?</script>|<script\b[^>]*/?>"#)
    private static let htmlRemoteImgRegex = try! NSRegularExpression(pattern: #"(?is)<img\b[^>]*\bsrc\s*=\s*['"]?https?://[^>]*>"#)

    /// Drops scripts and remote image tags before Foundation parses the HTML,
    /// then removes any remaining attachments or unsafe links.
    static func sanitizedAttributedString(fromHTML html: String) -> NSAttributedString? {
        var cleaned = strip(htmlScriptTagRegex, in: html)
        cleaned = strip(htmlRemoteImgRegex, in: cleaned)
        guard let data = cleaned.data(using: .utf8) else { return nil }
        return try? NSAttributedString(data: data, options: [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue,
        ], documentAttributes: nil)
    }

    private static func strip(_ regex: NSRegularExpression, in string: String) -> String {
        regex.stringByReplacingMatches(in: string, options: [],
            range: NSRange(location: 0, length: (string as NSString).length), withTemplate: "")
    }

    /// Removes anything that could pull remote content when the clip is pasted
    /// and bounds the length. Attachments (especially images) are dropped.
    static func sanitized(_ source: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: source)
        let whole = NSRange(location: 0, length: result.length)
        var attachments: [NSRange] = []
        result.enumerateAttribute(.attachment, in: whole, options: []) { value, range, _ in
            if value != nil { attachments.append(range) }
        }
        for range in attachments.reversed() { result.replaceCharacters(in: range, with: "") }

        let remaining = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.link, in: remaining, options: []) { value, range, _ in
            var unsafe = false
            if let url = value as? URL {
                unsafe = url.scheme?.lowercased() == "javascript" || isRemoteImage(url)
            } else if let string = value as? String {
                unsafe = string.lowercased().hasPrefix("javascript:")
            }
            if unsafe { result.removeAttribute(.link, range: range) }
        }
        if result.length > maximumCharacters {
            result.replaceCharacters(in: NSRange(location: maximumCharacters, length: result.length - maximumCharacters), with: "")
        }
        return result
    }

    private static func isRemoteImage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "svg"].contains(ext)
    }

    /// RTF for a sanitized string, or nil when even a shortened copy would pass
    /// the cap: the plain text still records the clip in that case.
    static func boundedRTFData(from attributed: NSAttributedString) -> Data? {
        func encoded(_ value: NSAttributedString) -> Data? {
            try? value.data(from: NSRange(location: 0, length: value.length),
                            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        }
        guard let full = encoded(attributed), !full.isEmpty else { return nil }
        if full.count <= maximumRTFBytes { return full }
        var length = attributed.length / 2
        while length > 0 {
            let part = attributed.attributedSubstring(from: NSRange(location: 0, length: length))
            if let data = encoded(part), data.count <= maximumRTFBytes { return data }
            length /= 2
        }
        return nil
    }

    /// Restores a saved payload for pasting. Returns nil for an absent or
    /// unreadable blob, which leaves the plain-text fallback in charge.
    static func attributedString(fromRTFBase64 base64: String?) -> NSAttributedString? {
        guard let base64, let data = Data(base64Encoded: base64) else { return nil }
        return try? NSAttributedString(data: data, options: [
            .documentType: NSAttributedString.DocumentType.rtf,
        ], documentAttributes: nil)
    }
}
