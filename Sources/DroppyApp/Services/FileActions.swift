import AppKit
import AVFoundation
import ImageIO
import os
import UniformTypeIdentifiers
import Vision

/// What a Quick Action tile does with the files dropped on it.
enum QuickAction: String, CaseIterable, Identifiable {
    /// Raw value "tray" kept so tiles saved before the Tray was removed still load.
    case clips = "tray", shareLink, airDrop, convert, mail, messages, copy, ocr, reveal, trash, transform

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clips: L10n.s("Add to Clips")
        case .shareLink: L10n.s("Copy local link")
        case .airDrop: L10n.s("AirDrop")
        case .convert: L10n.s("Convert")
        case .mail: L10n.s("Mail")
        case .messages: L10n.s("Messages")
        case .copy: L10n.s("Copy")
        case .ocr: L10n.s("Copy Text (OCR)")
        case .reveal: L10n.s("Show in Finder")
        case .trash: L10n.s("Move to Trash")
        case .transform: L10n.s("Transform…")
        }
    }

    var symbol: String {
        switch self {
        case .clips: "doc.on.clipboard.fill"
        case .shareLink: "link"
        case .airDrop: "dot.radiowaves.left.and.right"
        case .convert: "arrow.triangle.2.circlepath"
        case .mail: "envelope.fill"
        case .messages: "message.fill"
        case .copy: "doc.on.doc.fill"
        case .ocr: "text.viewfinder"
        case .reveal: "folder.fill"
        case .trash: "trash.fill"
        case .transform: "wand.and.stars"
        }
    }

    static let storageKey = "settings.general.quickTiles"
    static let maximumTiles = 5
    static let defaultTiles: [QuickAction] = [.clips, .shareLink, .airDrop, .convert]

    static func parse(_ stored: String?) -> [QuickAction] {
        guard let stored else { return defaultTiles }
        var seen = Set<QuickAction>()
        // A hand-edited or older saved string can repeat a tile. The editor
        // lists tiles by their raw value, so a duplicate would give two rows
        // the same identity. Keep only the first occurrence of each tile.
        return Array(
            stored.split(separator: ",").compactMap { QuickAction(rawValue: String($0)) }
                .filter { seen.insert($0).inserted }
                .prefix(maximumTiles)
        )
    }

    static func serialize(_ tiles: [QuickAction]) -> String {
        tiles.map(\.rawValue).joined(separator: ",")
    }
}

@MainActor
enum FileActions {
    static func perform(_ action: QuickAction, on urls: [URL]) {
        guard !urls.isEmpty else { return }
        switch action {
        case .clips: ClipboardService.shared.addFiles(urls)
        case .shareLink:
            Task {
                let result = await ShareLinks.zipAndCopyLocalLink(urls: urls)
                switch result {
                case .success:
                    LiveActivityCenter.shared.announce(L10n.s("Local link copied"), symbol: "link", tint: "#34D399")
                case .failure(let message):
                    LiveActivityCenter.shared.announce(message, symbol: "exclamationmark.triangle.fill", tint: "#FF9F0A")
                }
            }
        case .airDrop: NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
        case .mail: NSSharingService(named: .composeEmail)?.perform(withItems: urls)
        case .messages: NSSharingService(named: .composeMessage)?.perform(withItems: urls)
        case .copy:
            AppRuntime.clipboard.clearContents()
            AppRuntime.clipboard.writeObjects(urls as [NSURL])
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting(urls)
        case .trash: NSWorkspace.shared.recycle(urls)
        case .convert: Task { await convert(urls) }
        case .ocr: Task { await copyText(from: urls) }
        case .transform: TransformWindowController.shared.show(urls)
        }
    }

    static func convert(_ urls: [URL]) async {
        let settings = FileConverter.Settings.current
        var finished = 0
        for url in urls {
            guard !Task.isCancelled else { return }
            if (try? await FileConverter.convert(url, settings: settings)) != nil { finished += 1 }
        }
        guard !Task.isCancelled else { return }
        LiveActivityCenter.shared.announce(
            finished == 0 ? L10n.s("Couldn’t convert that")
                : finished == 1 ? L10n.s("Converted 1 file")
                : L10n.f("Converted %lld files", finished),
            symbol: finished == 0 ? "exclamationmark.triangle.fill" : "arrow.triangle.2.circlepath",
            tint: finished == 0 ? "#FF9F0A" : "#34D399"
        )
    }

    static func copyText(from urls: [URL]) async {
        var pieces: [String] = []
        for url in urls {
            guard !Task.isCancelled else { return }
            if let text = await TextRecognizer.text(in: url), !text.isEmpty { pieces.append(text) }
        }
        guard !Task.isCancelled else { return }
        guard !pieces.isEmpty else {
            LiveActivityCenter.shared.announce(L10n.s("No text found"), symbol: "text.viewfinder", tint: "#FF9F0A")
            return
        }
        let text = pieces.joined(separator: "\n\n")
        if SettingsKey.bool(SettingsKey.autoOCR, default: false) {
            AppRuntime.clipboard.clearContents()
            AppRuntime.clipboard.setString(text, forType: .string)
            LiveActivityCenter.shared.announce(L10n.s("Text copied"), symbol: "text.viewfinder", tint: "#34D399")
        } else {
            ClipboardService.shared.addItem(ClipboardItem(type: .all, text: text, detail: L10n.s("Text from image")))
            LiveActivityCenter.shared.announce(L10n.s("Text saved to Clips"), symbol: "text.viewfinder", tint: "#34D399")
        }
    }
}

enum TextRecognizer {
    /// Off the main actor: recognition takes noticeable time on a large image.
    static func text(in url: URL) async -> String? {
        await StructuredOffMain.immediate(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            let request = VNRecognizeTextRequest()
            request.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: image).perform([request])
            return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
    }
}

/// Images between common formats, video to MP4, audio to M4A. Never writes
/// over anything: a taken name gets a number.
enum FileConverter {
    enum Failure: Error { case unsupported, unreadable, exportFailed }

    enum ImageFormat: String, CaseIterable, Codable, Sendable, Equatable {
        case png = "PNG", jpeg = "JPEG", heic = "HEIC", tiff = "TIFF"

        var type: UTType {
            switch self {
            case .png: .png
            case .jpeg: .jpeg
            case .heic: .heic
            case .tiff: .tiff
            }
        }

        var fileExtension: String {
            switch self {
            case .png: "png"
            case .jpeg: "jpg"
            case .heic: "heic"
            case .tiff: "tiff"
            }
        }
    }

    struct Settings: Sendable {
        var format: ImageFormat = .png
        var quality = 0.85
        var folder: URL?

        @MainActor
        static var current: Settings {
            let defaults = UserDefaults.droppy
            var settings = Settings()
            settings.format = ImageFormat(rawValue: defaults.string(forKey: SettingsKey.convertFormat) ?? "") ?? .png
            let rawQuality = SettingsKey.double(SettingsKey.convertQuality, default: 0.85)
            settings.quality = rawQuality.isFinite ? min(max(rawQuality, 0), 1) : 0.85
            if SettingsKey.bool(SettingsKey.smartExport, default: false),
               let path = defaults.string(forKey: SettingsKey.smartExportFolder) {
                settings.folder = URL(fileURLWithPath: path, isDirectory: true)
            }
            return settings
        }
    }

    static func uniqueDestination(for source: URL, extension ext: String, in folder: URL?) -> URL {
        let directory = folder ?? source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        var candidate = directory.appendingPathComponent(base).appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }

    @discardableResult
    static func convert(_ url: URL, settings: Settings) async throws -> URL {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true {
            return try await StructuredOffMain.immediate(priority: .userInitiated) { try convertImage(url, settings: settings) }
        }
        if type?.conforms(to: .movie) == true {
            return try await exportMedia(url, preset: AVAssetExportPresetHighestQuality, type: .mp4, ext: "mp4", settings: settings)
        }
        if type?.conforms(to: .audio) == true {
            return try await exportMedia(url, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a", settings: settings)
        }
        throw Failure.unsupported
    }

    static func convertImage(_ url: URL, settings: Settings) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.unreadable }
        let output = uniqueDestination(for: url, extension: settings.format.fileExtension, in: settings.folder)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, settings.format.type.identifier as CFString, 1, nil) else {
            throw Failure.exportFailed
        }
        let clampedQuality = settings.quality.isFinite ? min(max(settings.quality, 0), 1) : 0.85
        let properties = [kCGImageDestinationLossyCompressionQuality: clampedQuality] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw Failure.exportFailed }
        return output
    }

    private static func exportMedia(_ url: URL, preset: String, type: AVFileType, ext: String, settings: Settings) async throws -> URL {
        let output = uniqueDestination(for: url, extension: ext, in: settings.folder)
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: preset) else { throw Failure.exportFailed }
        session.outputURL = output
        session.outputFileType = type
        await session.export()
        guard session.status == .completed else { throw Failure.exportFailed }
        return output
    }
}

enum DropLoads {
    /// Runs `count` loads, however they finish, and hands back the URLs in the
    /// order they were started. Loads finish in any order, so appending as they
    /// arrive would reshuffle a multi-file drop.
    static func urls(
        count: Int,
        start: (Int, @escaping @Sendable (URL?) -> Void) -> Void,
        completion: @escaping @MainActor ([URL]) -> Void
    ) {
        // DispatchGroup's notify block and `onMain` are sendable, while this
        // completion is only invoked after an explicit main-actor hop.
        let completionBox = UncheckedSendableBox(completion)
        guard count > 0 else {
            onMain { completionBox.value([]) }
            return
        }
        let group = DispatchGroup()
        let slots = OSAllocatedUnfairLock(initialState: [URL?](repeating: nil, count: count))
        for index in 0..<count {
            group.enter()
            start(index) { url in
                slots.withLock { $0[index] = url }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let ordered = slots.withLock { $0.compactMap { $0 } }
            onMain { completionBox.value(ordered) }
        }
    }
}

extension Array where Element == NSItemProvider {
    /// Reads the file URLs out of a drop, all at once, in drop order.
    func loadFileURLs(_ completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let files = filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        DropLoads.urls(count: files.count, start: { index, done in
            _ = files[index].loadObject(ofClass: URL.self) { url, _ in done(url) }
        }, completion: completion)
        return true
    }
}
