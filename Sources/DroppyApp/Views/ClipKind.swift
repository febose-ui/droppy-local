import SwiftUI
import UniformTypeIdentifiers

/// What a clip is, as its card names it. Links and colours are plain text to
/// the history, so they are told apart here from what the text looks like.
enum ClipKind: Equatable {
    case text, code, link, image, file
    case color(hex: String)

    static func of(_ item: ClipboardItem) -> ClipKind {
        switch item.type {
        case .images: return .image
        case .files: return .file
        case .code: return .code
        case .all:
            let needsTrim = item.text.first?.isWhitespace == true || item.text.last?.isWhitespace == true
                || item.text.first?.isNewline == true || item.text.last?.isNewline == true
            let text = needsTrim ? item.text.trimmingCharacters(in: .whitespacesAndNewlines) : item.text
            if let hex = normalizedHex(text) { return .color(hex: hex) }
            if isLink(text) { return .link }
            return .text
        }
    }

    var label: String {
        switch self {
        case .text: "Text"
        case .code: "Code"
        case .link: "Link"
        case .image: "Image"
        case .file: "File"
        case .color: "Color"
        }
    }

    /// `#abc` and `#AABBCC` both come back as `#AABBCC`; anything else is nil.
    static func normalizedHex(_ text: String) -> String? {
        guard text.hasPrefix("#") else { return nil }
        let digits = text.dropFirst()
        guard digits.count == 3 || digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        let full = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
        return "#" + full.uppercased()
    }

    /// One web address and nothing else.
    static func isLink(_ text: String) -> Bool {
        // Fast-path: valid http/https links must start with ASCII 'h' or 'H'.
        guard let first = text.utf8.first, first == UInt8(ascii: "h") || first == UInt8(ascii: "H") else { return false }
        guard text.range(of: "http://", options: [.caseInsensitive, .anchored]) != nil
                || text.range(of: "https://", options: [.caseInsensitive, .anchored]) != nil else { return false }
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host?.isEmpty == false
    }

    var swatch: NSColor? {
        if case .color(let hex) = self { return NSColor(hex: hex) }
        return nil
    }

    /// Dark text on a light colour, white on a dark one.
    var swatchInk: Color {
        guard let c = swatch?.usingColorSpace(.sRGB) else { return .white }
        let brightness = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
        return brightness > 0.6 ? .black.opacity(0.85) : .white
    }

    /// The fact at the foot of a text, code, link or colour card.
    func footnote(for text: String) -> String {
        switch self {
        case .color:
            guard let c = swatch?.usingColorSpace(.sRGB) else { return "" }
            func part(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
            return "RGB \(part(c.redComponent)), \(part(c.greenComponent)), \(part(c.blueComponent))"
        case .link:
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .code:
            let lines = text.split(whereSeparator: \.isNewline).count
            return lines == 1 ? "1 line" : "\(lines) lines"
        default:
            return text.count == 1 ? "1 character" : "\(text.count) characters"
        }
    }

    /// Pure file-kind label using a pre-verified `isDirectory` flag; never
    /// touches the filesystem on the calling thread.
    static func fileKind(forPath path: String, isDirectory: Bool) -> String {
        if isDirectory { return "Folder" }
        let ext = (path as NSString).pathExtension
        return ext.isEmpty ? "File" : ext.uppercased()
    }

    static func fileKind(_ path: String) -> String {
        var isDirectory: ObjCBool = false
        let dir = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        return fileKind(forPath: path, isDirectory: dir)
    }

    /// "Just now", "2 min. ago", "3 hr. ago", then days.
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min. ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) hr. ago" }
        let days = Int(seconds / 86400)
        return days == 1 ? "Yesterday" : "\(days) days ago"
    }
}
