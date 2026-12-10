import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// File identity and existence reads used by Clips availability checks.
/// Production reads disk through `FileIdentity` and `FileManager`; tests
/// inject a deterministic slow or controllable double without touching a real
/// remote share.
struct ClipFileProbe: Sendable {
    var matchesIdentity: @Sendable (String, URL) -> Bool?
    var fileExists: @Sendable (String) -> Bool
    var isDirectory: @Sendable (String) -> Bool

    init(
        matchesIdentity: @escaping @Sendable (String, URL) -> Bool?,
        fileExists: @escaping @Sendable (String) -> Bool,
        isDirectory: @escaping @Sendable (String) -> Bool = { ClipFileProbe.liveIsDirectory($0) }
    ) {
        self.matchesIdentity = matchesIdentity
        self.fileExists = fileExists
        self.isDirectory = isDirectory
    }

    static func liveIsDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    static let live = ClipFileProbe(
        matchesIdentity: { FileIdentity.matches($0, $1) },
        fileExists: { FileManager.default.fileExists(atPath: $0) },
        isDirectory: { liveIsDirectory($0) }
    )
}

public enum ClipboardItemType: String, Codable, CaseIterable, Sendable {
    case all
    case images
    case files
    case code
}

public struct ClipboardItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let type: ClipboardItemType
    public let text: String
    public let detail: String?
    public let date: Date
    public var isStarred: Bool
    public var isPinned: Bool
    public var previewBase64: String?
    /// Sanitized RTF for a rich copy. `text` remains the plain-text fallback,
    /// so entries saved before this field existed still load and paste.
    public var richRTFBase64: String?
    /// The app it was copied in, when that's known.
    public var sourceBundleID: String?
    /// A label of the user's, from the row's context menu.
    public var tag: String?
    /// All URLs in a Finder copy, unique and in order. Absent in older saved
    /// entries and single files; `text` is then the only path.
    public let filePaths: [String]?
    public var fileURLs: [URL] {
        guard type == .files || type == .images else { return [] }
        return (filePaths ?? [text]).map { URL(fileURLWithPath: $0) }
    }
    /// Allocation-free equivalent of `!fileURLs.isEmpty` for list filters.
    public var hasFileReference: Bool {
        guard type == .files || type == .images else { return false }
        return filePaths?.isEmpty == false || !text.isEmpty
    }
    /// Which file each `fileURLs` entry was when it was copied or added
    /// (`FileIdentity`), in the same order. Set only when every one could be
    /// read. Absent on older entries, copied-image data, screenshots and
    /// imports, which keep the plain does-the-path-exist check; a file
    /// already at a historical path is never taken as proof of identity.
    public let fileIDs: [String]?

    /// The clip's files, only while every path still holds the file that
    /// was copied; nil otherwise, and for clips that aren't files. With
    /// recorded identities a moved, deleted or replaced member fails the
    /// whole clip, so a group is never half-offered or offered with a
    /// stand-in. An identity that can't be read counts as a failure.
    public var verifiedFileURLs: [URL]? {
        verifiedFileURLs(using: .live)
    }

    nonisolated func verifiedFileURLs(using probe: ClipFileProbe) -> [URL]? {
        let urls = fileURLs
        guard !urls.isEmpty else { return nil }
        guard let fileIDs else {
            return urls.allSatisfy { probe.fileExists($0.path) } ? urls : nil
        }
        guard fileIDs.count == urls.count else { return nil }
        for (url, id) in zip(urls, fileIDs) where probe.matchesIdentity(id, url) != true { return nil }
        return urls
    }

    /// Identities for `paths`, or nil unless every one could be read.
    nonisolated static func identities(of paths: [String]) -> [String]? {
        let ids = paths.compactMap { FileIdentity.current(for: URL(fileURLWithPath: $0)) }
        return ids.isEmpty || ids.count != paths.count ? nil : ids
    }

    func hasSameContent(as other: ClipboardItem) -> Bool {
        type == other.type && text == other.text && filePaths == other.filePaths
    }

    /// Unique paths in their original order, or nil unless there are at least
    /// two. A single file is never a group, so it stores nil like older entries.
    nonisolated static func groupPaths(_ paths: [String]?) -> [String]? {
        guard let paths else { return nil }
        var seen = Set<String>()
        let unique = paths.filter { seen.insert($0).inserted }
        return unique.count > 1 ? unique : nil
    }

    /// Files and images keep their path in `text`; show just the name.
    public var previewText: String {
        switch type {
        case .files, .images:
            if fileURLs.count > 1 { return "\(fileURLs.count) files" }
            return detail == ClipboardService.copiedImageDetail ? "Image" : (text as NSString).lastPathComponent
        default: return text
        }
    }

    /// Plain text is stored as `.all`, which is also the "everything" filter.
    public var typeLabel: String {
        switch type {
        case .all: "Text"
        case .images: "Image"
        case .files: "File"
        case .code: "Code"
        }
    }
    public var timeFormatted: String {
        date.formatted(date: .omitted, time: .shortened)
    }

    public init(
        id: UUID = UUID(),
        type: ClipboardItemType,
        text: String,
        detail: String? = nil,
        date: Date = Date(),
        isStarred: Bool = false,
        isPinned: Bool = false,
        previewBase64: String? = nil,
        richRTFBase64: String? = nil,
        sourceBundleID: String? = nil,
        tag: String? = nil,
        filePaths: [String]? = nil,
        fileIDs: [String]? = nil
    ) {
        self.id = id
        self.type = type
        self.text = text
        self.detail = detail
        self.date = date
        self.isStarred = isStarred
        self.isPinned = isPinned
        self.previewBase64 = previewBase64
        self.richRTFBase64 = richRTFBase64
        self.sourceBundleID = sourceBundleID
        self.tag = tag
        self.filePaths = Self.groupPaths(filePaths)
        self.fileIDs = fileIDs
    }
}
