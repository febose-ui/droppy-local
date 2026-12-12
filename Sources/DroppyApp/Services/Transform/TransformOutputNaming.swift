import Darwin
import Foundation

/// Filesystem-safe output names for transforms. macOS path components are
/// limited to 255 UTF-8 bytes and `URL.appendingPathComponent` canonicalises
/// accented text into its decomposed form, so byte counting must happen after
/// canonical decomposition — not on the user-visible character count.
enum TransformOutputNaming {
    static let maximumComponentUTF8Bytes = 255

    /// Truncates without emitting invalid UTF-8. Grapheme boundaries are
    /// preferred, but a very long cluster can never make the result empty:
    /// falling back to ASCII is safer than producing an unwritable name.
    static func truncatedStem(_ stem: String, maxUTF8Bytes: Int) -> String {
        let normalized = (stem as NSString).decomposedStringWithCanonicalMapping
        let limit = max(1, maxUTF8Bytes)
        var result = ""
        var used = 0
        for character in normalized {
            let bytes = String(character).utf8.count
            guard used + bytes <= limit else { break }
            result.append(character)
            used += bytes
        }
        if result.isEmpty {
            result = "file"
            used = result.utf8.count
            if used > limit {
                result = String(result.prefix(1))
            }
        }
        return result
    }

    /// Builds one bounded component from a stem plus its fixed suffix,
    /// collision suffix and extension. Ordinary names are byte-for-byte the
    /// same as before; only names that would be unwritable are shortened.
    static func component(stem: String, suffix: String = "", collision: String = "", extension ext: String) -> String {
        // ImageIO and PDFKit may write through their own temporary sibling
        // before moving it into place. Reserve the six bytes their temporary
        // renaming pattern needs; relying on the bare 255-byte limit still
        // produces unwritable names at 250 bytes and above.
        let frameworkTemporaryReserve = 6
        let fixedBytes = suffix.utf8.count + collision.utf8.count + ext.utf8.count + 1 + frameworkTemporaryReserve
        let stemAllowance = max(1, maximumComponentUTF8Bytes - fixedBytes)
        return truncatedStem(stem, maxUTF8Bytes: stemAllowance) + suffix + collision + "." + ext
    }

    private static func entryExists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    /// A fresh output path in the app's established `Name 2.ext` collision
    /// style. Existence uses `lstat`, so even a dangling symlink reserves its
    /// name and is never overwritten.
    static func uniqueFile(stem: String, suffix: String = "", extension ext: String, in folder: URL) -> URL {
        for number in 1...10_000 {
            let collision = number == 1 ? "" : " \(number)"
            let filename = component(stem: stem, suffix: suffix, collision: collision, extension: ext)
            let candidate = folder.appendingPathComponent(filename)
            if !entryExists(candidate) { return candidate }
        }
        // Practically unreachable, but never overwrite if numbering is exhausted.
        let fallback = component(stem: stem, suffix: suffix, collision: " \(UUID().uuidString)", extension: ext)
        return folder.appendingPathComponent(fallback)
    }
}
