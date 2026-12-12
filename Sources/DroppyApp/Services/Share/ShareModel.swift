import Foundation

// MARK: - Settings keys
//
// Raw constants live here rather than in SettingsModel.swift so this area owns
// the whole feature. Nothing here writes to the official Droppy domain.

enum ShareSettingsKey {
    /// Optional absolute folder for generated archives. Empty/unset means the
    /// zip lands beside the first selected item.
    static let outputFolder = "settings.share.outputFolder"
}

/// The few preferences this feature reads. Kept injectable so tests use a
/// throwaway `TestDefaults` domain instead of the app's real defaults.
struct ShareSettings: Sendable {
    var outputFolder: URL?

    init(outputFolder: URL? = nil) { self.outputFolder = outputFolder }

    @MainActor
    static var live: ShareSettings { read(from: .droppy) }

    @MainActor
    static func read(from defaults: UserDefaults) -> ShareSettings {
        guard let path = defaults.string(forKey: ShareSettingsKey.outputFolder), !path.isEmpty else {
            return ShareSettings()
        }
        return ShareSettings(outputFolder: URL(fileURLWithPath: path, isDirectory: true))
    }
}

// MARK: - Limits

/// Hard bounds so a drop of thousands of files can't stall the app or fill a
/// disk. Both are checked before any archiving starts.
enum ShareLimits {
    static let maximumItems = 20
    static let maximumTotalBytes: Int64 = 2 * 1024 * 1024 * 1024 // 2 GB

    static func withinItemCount(_ count: Int) -> Bool { count > 0 && count <= maximumItems }
    static func withinTotalSize(_ bytes: Int64) -> Bool { bytes >= 0 && bytes <= maximumTotalBytes }
}

// MARK: - Destinations

enum ShareDestination {
    /// Mirrors `FileConverter.uniqueDestination`: a taken name gets " 2", " 3"
    /// and so on, so an archive never overwrites an existing file. The check is
    /// injected to keep this helper pure and testable.
    static func uniqueDestination(
        for baseName: String,
        extension ext: String,
        in folder: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let base = baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Droppy Share" : baseName
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var number = 2
        while fileExists(candidate) {
            candidate = folder.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }
}

// MARK: - Sizes

enum ShareSize {
    /// Sums the sizes the measurer reports. A nil/negative size is counted as
    /// zero but flagged, so the sheet never claims a precise total it lacks.
    static func totalBytes(for urls: [URL], measurer: (URL) -> Int64?) -> (bytes: Int64, hasUnknown: Bool) {
        var bytes: Int64 = 0
        var unknown = false
        for url in urls {
            guard let size = measurer(url), size >= 0 else { unknown = true; continue }
            bytes += size
        }
        return (bytes, unknown)
    }

    /// FileManager-backed measurer: regular files by logical size, directories
    /// by recursive file size. Hidden files are skipped for the recursive walk.
    static func fileSystemSize(of url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        if values?.isDirectory == true {
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
            )
            var total: Int64 = 0
            while let item = enumerator?.nextObject() as? URL {
                let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                total += Int64(size)
            }
            return total
        }
        guard let size = values?.fileSize else { return nil }
        return Int64(size)
    }

    static func formatted(_ bytes: Int64, hasUnknown: Bool = false) -> String {
        let base = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return hasUnknown ? base + "+" : base
    }
}

// MARK: - Validation

enum ShareRejection: Sendable, Equatable {
    case missing(String)
    case remote(String)
    case unreadable(String)
    case tooManyItems(Int)
    case tooLarge(Int64)
    case emptySelection

    var description: String {
        switch self {
        case .missing(let name): "\(name) is missing."
        case .remote(let name): "\(name) is not on this Mac."
        case .unreadable(let name): "\(name) can’t be read."
        case .tooManyItems(let count): "Pick at most \(ShareLimits.maximumItems) items (got \(count))."
        case .tooLarge(let bytes): "That’s \(ShareSize.formatted(bytes)) — the limit is \(ShareSize.formatted(ShareLimits.maximumTotalBytes))."
        case .emptySelection: "Nothing selected."
        }
    }
}

struct ShareValidationResult: Sendable, Equatable {
    let accepted: [URL]
    let rejections: [ShareRejection]
    let totalBytes: Int64
    let sizeIsUnknown: Bool

    var isValid: Bool { !accepted.isEmpty && rejections.isEmpty }
}

/// The small set of filesystem questions validation asks. Injected so tests
/// can describe missing/remote/unreadable/oversized inputs without real files.
struct ShareProbe: Sendable {
    var exists: @Sendable (URL) -> Bool
    var isReadable: @Sendable (URL) -> Bool
    var size: @Sendable (URL) -> Int64?

    static let fileManager = ShareProbe(
        exists: { FileManager.default.fileExists(atPath: $0.path) },
        isReadable: { FileManager.default.isReadableFile(atPath: $0.path) },
        size: { url in ShareSize.fileSystemSize(of: url) }
    )
}

enum ShareValidation {
    static func validate(_ urls: [URL], probe: ShareProbe = .fileManager) -> ShareValidationResult {
        guard !urls.isEmpty else {
            return ShareValidationResult(accepted: [], rejections: [.emptySelection], totalBytes: 0, sizeIsUnknown: false)
        }

        var accepted: [URL] = []
        var rejections: [ShareRejection] = []
        for url in urls {
            // Anything without a file scheme (or with a host) lives elsewhere,
            // so it can't be zipped here.
            guard url.isFileURL, (url.host ?? "").isEmpty else {
                rejections.append(.remote(url.lastPathComponent))
                continue
            }
            guard probe.exists(url) else {
                rejections.append(.missing(url.lastPathComponent))
                continue
            }
            guard probe.isReadable(url) else {
                rejections.append(.unreadable(url.lastPathComponent))
                continue
            }
            accepted.append(url)
        }

        let measured = ShareSize.totalBytes(for: accepted, measurer: probe.size)
        if !ShareLimits.withinItemCount(accepted.count) {
            rejections.append(.tooManyItems(accepted.count))
        }
        if !ShareLimits.withinTotalSize(measured.bytes) {
            rejections.append(.tooLarge(measured.bytes))
        }
        return ShareValidationResult(
            accepted: accepted, rejections: rejections,
            totalBytes: measured.bytes, sizeIsUnknown: measured.hasUnknown
        )
    }
}

// MARK: - Hosted link (explicitly not implemented locally)

/// One source of truth for the honest hosted row. No placeholder URL is ever
/// produced: without an account and a server there is no link to show.
enum HostedShare {
    static let label = "Hosted link — Coming later"
    static let reason = "Coming later — hosted sharing needs an account and a server, which this local build does not create"
}

struct ShareUploadResult: Sendable, Equatable {
    let link: URL?
    let message: String

    var hasLink: Bool { link != nil }

    static func unavailable() -> ShareUploadResult {
        ShareUploadResult(link: nil, message: HostedShare.reason)
    }
}

/// The hook a hosted build could implement. This local build only supplies the
/// unconfigured implementation below; no conformer talks to a network.
protocol ShareUploading: Sendable {
    func upload(archive: URL, completion: @escaping @MainActor @Sendable (ShareUploadResult) -> Void)
}

/// Deliberately unconfigured: completes once, with no link and the honest
/// explanation. `onMain` keeps the callback safe from any calling thread.
struct UnconfiguredShareUploader: ShareUploading {
    func upload(archive: URL, completion: @escaping @MainActor @Sendable (ShareUploadResult) -> Void) {
        onMain { completion(.unavailable()) }
    }
}
