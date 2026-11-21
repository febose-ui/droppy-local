import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Removes identifying metadata from images and PDFs, and reports exactly
/// which fields were present. Image pixels are copied without a lossy re-encode
/// (the destination is PNG), so this never changes what the file looks like.
enum MetadataStripper {
    enum Target: String, Sendable { case image, pdf }

    /// ImageIO top-level dictionaries that can carry camera/location data.
    static let imageMetadataKeys: [String] = [
        kCGImagePropertyExifDictionary as String,
        kCGImagePropertyTIFFDictionary as String,
        kCGImagePropertyGPSDictionary as String,
        kCGImagePropertyExifAuxDictionary as String,
        kCGImagePropertyIPTCDictionary as String
    ]

    static let pdfMetadataKeys: [String] = [
        "Title", "Author", "Subject", "Keywords", "Creator", "Producer", "CreationDate", "ModDate"
    ]

    /// Human-readable names for the keys we look for.
    static func label(for key: String) -> String {
        // These ImageIO constants are CFStrings; bridge them in an expression
        // (a `switch` pattern cannot bridge) before matching the String key.
        let names: [String: String] = [
            (kCGImagePropertyExifDictionary as String): "EXIF",
            (kCGImagePropertyTIFFDictionary as String): "TIFF",
            (kCGImagePropertyGPSDictionary as String): "GPS",
            (kCGImagePropertyExifAuxDictionary as String): "EXIF auxiliary",
            (kCGImagePropertyIPTCDictionary as String): "IPTC",
        ]
        return names[key] ?? key
    }

    /// Pure: which known fields appear in `present`, in a stable order.
    static func removedFields(present: Set<String>, target: Target) -> [String] {
        let known = target == .image ? imageMetadataKeys : pdfMetadataKeys
        return known.filter { present.contains($0) }.map { label(for: $0) }
    }

    private static func uniqueOutput(for url: URL, ext: String, suffix: String, folder: URL?) -> URL {
        let parent = folder ?? url.deletingLastPathComponent()
        let base = "\(url.deletingPathExtension().lastPathComponent) \(suffix)"
        var candidate = parent.appendingPathComponent(base).appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }

    @discardableResult
    static func stripImage(_ url: URL, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await Task.detached(priority: .userInitiated) {
            progress?(.started)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
                throw TransformError.unreadable
            }
            let present = Set(raw.keys)
            let removed = removedFields(present: present, target: .image)
            var kept = raw
            for key in imageMetadataKeys where present.contains(key) { kept.removeValue(forKey: key) }

            let output = uniqueOutput(for: url, ext: "png", suffix: "clean", folder: folder)
            guard let destination = CGImageDestinationCreateWithURL(
                output as CFURL, UTType.png.identifier as CFString, 1, nil
            ) else { throw TransformError.exportFailed }
            CGImageDestinationAddImage(destination, image, kept as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw TransformError.exportFailed }
            progress?(.finished)
            return TransformResult.single(
                output,
                note: removed.isEmpty ? L10n.s("No metadata found") : L10n.f("Removed %@", removed.joined(separator: ", ")),
                removedFields: removed
            )
        }.value
    }

    @discardableResult
    static func stripPDF(_ url: URL, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await Task.detached(priority: .userInitiated) {
            progress?(.started)
            guard let document = PDFDocument(url: url) else { throw TransformError.unreadable }
            var attributes = document.documentAttributes ?? [:]
            let present = Set(attributes.keys.compactMap { $0 as? String })
            let removed = removedFields(present: present, target: .pdf)
            for key in pdfMetadataKeys where present.contains(key) {
                attributes.removeValue(forKey: key)
            }
            document.documentAttributes = attributes
            let output = uniqueOutput(for: url, ext: "pdf", suffix: "clean", folder: folder)
            guard document.write(to: output) else { throw TransformError.exportFailed }
            progress?(.finished)
            return TransformResult.single(
                output,
                note: removed.isEmpty ? L10n.s("No metadata found") : L10n.f("Removed %@", removed.joined(separator: ", ")),
                removedFields: removed
            )
        }.value
    }
}
