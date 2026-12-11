import AppKit
import Foundation
import ImageIO
import SwiftUI
import Vision

public struct ScreenshotItem: Identifiable, Equatable {
    public let id: UUID
    public let filename: String
    public var url: URL?
    public let timestamp: Date
    public let image: NSImage?
    /// True when `image` is only the bounded HUD thumbnail and the original
    /// remains at `url` for explicit full-resolution actions.
    public let imageIsPreview: Bool
    public var extractedText: String?

    public init(id: UUID = UUID(), filename: String, url: URL? = nil, timestamp: Date = Date(), image: NSImage? = nil,
                imageIsPreview: Bool = false, extractedText: String? = nil) {
        self.id = id
        self.filename = filename
        self.url = url
        self.timestamp = timestamp
        self.image = image
        self.imageIsPreview = imageIsPreview
        self.extractedText = extractedText
    }
}

/// Explicit owner consent for watching the screenshot folder. macOS can
/// prompt for Desktop access the first time this is turned on; launching
/// the app must never create that prompt by itself.
enum ScreenshotMonitorSettings {
    static let watchFolderKey = "settings.screenshots.watchFolder"
}

@MainActor
public final class ScreenshotMonitorService: ObservableObject {
    public typealias ImageDecoder = @Sendable (URL) -> NSImage?
    public typealias RetryWork = @MainActor @Sendable () -> Void
    public typealias RetryScheduler = @Sendable (TimeInterval, @escaping RetryWork) -> Void

    public static let shared = ScreenshotMonitorService()

    @Published public private(set) var latestScreenshot: ScreenshotItem?
    @Published public var isHUDVisible: Bool = false
    @Published public private(set) var isExtractingText: Bool = false
    @Published public private(set) var isFolderWatchingEnabled = false
    @Published public private(set) var isWatchingFolder = false
    /// Short note shown in the HUD after an annotated image is saved.
    @Published public private(set) var annotationNotice: String?

    private let defaults: UserDefaults
    private let folderProvider: () -> URL?
    private let openFolder: @Sendable (String) -> Int32
    private let imageDecoder: ImageDecoder
    private let retryScheduler: RetryScheduler
    private var source: DispatchSourceFileSystemObject?
    private var desktopFolderURL: URL?
    private var lastShownURL: URL?
    private var dismissWorkItem: DispatchWorkItem?
    /// TCC can hold an open while its prompt is up. Track it so repeated
    /// settings application cannot pile up duplicate opens behind one prompt.
    private var folderOpenInFlight = false
    /// A folder can emit several writes for one screenshot. Only the newest
    /// check may announce, so an older decode finishing later is discarded.
    private var screenshotCheckGeneration: UInt64 = 0
    /// OCR of a large screenshot takes a moment. A second screenshot can arrive
    /// while it runs; its text must not land on the newer card.
    private var extractionGeneration: UInt64 = 0
    /// The HUD hides itself after this long unless the pointer is on it.
    static let visibleDuration: TimeInterval = 8
    static let decodeRetryDelays: [TimeInterval] = [0.25, 0.5, 1.0]

    private struct ScanTarget: Sendable {
        let url: URL
        let modified: Date
    }
    /// Set by the island while the pointer rests on the HUD.
    public var isHovered = false {
        didSet { if !isHovered, isHUDVisible { scheduleDismiss() } }
    }

    public init(startMonitoring: Bool = true,
                defaults: UserDefaults = .droppy,
                folderProvider: (() -> URL?)? = nil,
                openFolder: (@Sendable (String) -> Int32)? = nil,
                imageDecoder: ImageDecoder? = nil,
                retryScheduler: RetryScheduler? = nil) {
        self.defaults = defaults
        self.folderProvider = folderProvider ?? { Self.screenshotFolder() }
        self.openFolder = openFolder ?? { open($0, O_EVTONLY) }
        self.imageDecoder = imageDecoder ?? { Self.decodePreviewImage($0) }
        self.retryScheduler = retryScheduler ?? { Self.utilityRetryScheduler(delay: $0, work: $1) }
        if startMonitoring { applySettings() }
    }

    deinit {
        source?.cancel()
    }

    public func triggerHUD(filename: String, url: URL? = nil, image: NSImage? = nil, imageIsPreview: Bool = false) {
        // Invalidate any recognition still running for the previous card. Its
        // completion must not write into this one's HUD or the clipboard.
        extractionGeneration &+= 1
        isExtractingText = false
        annotationNotice = nil
        latestScreenshot = ScreenshotItem(filename: filename, url: url, timestamp: Date(), image: image, imageIsPreview: imageIsPreview)
        withAnimation(IslandMotion.hudAnimation(reduceMotion: IslandMotion.systemReduceMotion)) {
            isHUDVisible = true
        }
        scheduleDismiss()
    }

    private func scheduleDismiss() {
        dismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.isHovered, !self.isExtractingText else {
                    self?.scheduleDismiss()
                    return
                }
                self.dismiss()
            }
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleDuration, execute: item)
    }

    public func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        withAnimation(IslandMotion.hudDismissalAnimation(reduceMotion: IslandMotion.systemReduceMotion)) {
            isHUDVisible = false
        }
    }

    public func copyToPasteboard() {
        guard let item = latestScreenshot else { return }
        guard item.imageIsPreview, item.url != nil else {
            writeCopyToPasteboard(item, image: item.image, dismissIfCurrent: true)
            return
        }
        // The card only retains its thumbnail. Resolve the original off the
        // main actor now that the user explicitly asked for the screenshot;
        // do not decode multi-megabyte pixels merely because the HUD appeared.
        Task { [weak self] in
            guard let self else { return }
            let image = await fullResolutionImage(for: item)
            writeCopyToPasteboard(item, image: image, dismissIfCurrent: true)
        }
    }

    private func writeCopyToPasteboard(_ item: ScreenshotItem, image: NSImage?, dismissIfCurrent: Bool) {
        let pb = AppRuntime.clipboard
        pb.clearContents()
        if let url = item.url, let image {
            pb.writeObjects([url as NSURL, image])
        } else if let image {
            pb.writeObjects([image])
        } else {
            pb.setString(item.filename, forType: .string)
        }
        if dismissIfCurrent, latestScreenshot?.id == item.id { dismiss() }
    }

    /// The original image for an explicit user action. The HUD thumbnail is
    /// the fallback if the file has vanished since the preview was decoded.
    @MainActor
    public func fullResolutionImage(for item: ScreenshotItem) async -> NSImage? {
        guard item.imageIsPreview, let url = item.url else { return item.image }
        let decoded = await Task.detached(priority: .userInitiated) {
            Self.decodeFullImage(url)
        }.value
        return decoded ?? item.image
    }


    public func pinScreenshot() {
        guard let item = latestScreenshot else { return }
        ClipboardService.shared.addItem(ClipboardItem(
            type: .images,
            text: item.url?.path ?? item.filename,
            detail: "Pinned Screenshot",
            isPinned: true
        ))
        dismiss()
    }

    /// Saves an annotated image to a brand-new path. The naming helper never
    /// returns a path that exists, so the original screenshot and earlier
    /// annotated copies are never overwritten.
    @discardableResult
    public func saveAnnotatedCopy(_ image: NSImage) -> URL? {
        CaptureService.shared.saveImage(image, suggestedName: latestScreenshot?.filename ?? "Screenshot")
    }

    /// Replaces the HUD card with the annotated image and its fresh URL.
    public func acceptAnnotation(_ image: NSImage, url: URL?) {
        annotationNotice = url.map { "Saved \($0.lastPathComponent)" } ?? "Saved a copy"
        latestScreenshot = ScreenshotItem(
            filename: url?.lastPathComponent ?? latestScreenshot?.filename ?? "Screenshot.png",
            url: url ?? latestScreenshot?.url,
            timestamp: Date(),
            image: image
        )
        if !isHUDVisible { isHUDVisible = true }
        scheduleDismiss()
    }

    /// Applies a recognition result only to the screenshot it came from. When
    /// another screenshot replaces the card mid-recognition, `item` no longer
    /// has `id` and nothing is shown or copied.
    nonisolated static func appliedText(_ recognized: String, to item: ScreenshotItem?, from id: UUID) -> ScreenshotItem? {
        guard let item, item.id == id else { return nil }
        var updated = item
        updated.extractedText = recognized.isEmpty ? "No readable text detected" : recognized
        return updated
    }

    public func extractText() {
        guard let item = latestScreenshot else { return }
        let id = item.id
        extractionGeneration &+= 1
        let generation = extractionGeneration

        if item.imageIsPreview, let url = item.url {
            isExtractingText = true
            Task.detached(priority: .userInitiated) { [weak self] in
                let text = Self.fullCGImageForOCR(url).map { Self.recognizeText(in: $0) }
                    ?? "Couldn't read this screenshot"
                await self?.applyExtractedText(text, to: id, generation: generation)
            }
            return
        }

        guard let image = item.image,
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let cgImage = bitmap.cgImage else {
            latestScreenshot?.extractedText = "Couldn't read this screenshot"
            return
        }

        isExtractingText = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let fullText = Self.recognizeText(in: cgImage)
            await self?.applyExtractedText(fullText, to: id, generation: generation)
        }
    }


    /// Publishes a recognition result on the main actor only while it still
    /// belongs to the card on screen. Keeping this off the detached closure
    /// avoids capturing a rebinding `self` in concurrently-executing code.
    @MainActor
    private func applyExtractedText(_ text: String, to id: UUID, generation: UInt64) {
        guard extractionGeneration == generation else { return }
        isExtractingText = false
        guard let updated = Self.appliedText(text, to: latestScreenshot, from: id),
              let copied = updated.extractedText else { return }
        latestScreenshot = updated
        AppRuntime.clipboard.clearContents()
        AppRuntime.clipboard.setString(copied, forType: .string)
    }

    /// Where macOS saves screenshots: the user's choice in the Screenshot
    /// app's Options (`com.apple.screencapture location`), else the Desktop.
    private static func screenshotFolder() -> URL? {
        if AppRuntime.isIsolated { return AppRuntime.home.appendingPathComponent("Desktop") }
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
           !custom.isEmpty {
            let url = URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return url
            }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }

    nonisolated static func shouldWatchFolder(defaults: UserDefaults) -> Bool {
        defaults.object(forKey: ScreenshotMonitorSettings.watchFolderKey) as? Bool ?? false
    }

    /// Applies the explicit setting. Launch only watches the folder when the
    /// owner has already turned the feature on; a fresh or reset install does
    /// not touch Desktop at all.
    public func applySettings() {
        let enabled = Self.shouldWatchFolder(defaults: defaults)
        isFolderWatchingEnabled = enabled
        if enabled {
            startMonitoring()
        } else {
            stopMonitoring()
        }
    }

    /// The tile and Settings row both use this single entry point, so turning
    /// the feature on is always an explicit user action.
    public func setFolderWatching(_ enabled: Bool) {
        defaults.set(enabled, forKey: ScreenshotMonitorSettings.watchFolderKey)
        applySettings()
    }

    private func startMonitoring() {
        guard source == nil, !folderOpenInFlight, let folderURL = folderProvider() else { return }
        desktopFolderURL = folderURL
        folderOpenInFlight = true
        let opener = openFolder

        // open() on a protected folder can block until the owner answers the
        // access prompt. That prompt is now reachable only after the explicit
        // opt-in above, and the blocking call itself stays off the main thread.
        Task.detached(priority: .utility) { [weak self] in
            let fd = opener(folderURL.path)
            guard let self else {
                if fd >= 0 { close(fd) }
                return
            }
            await self.finishFolderOpen(fileDescriptor: fd)
        }
    }

    private func finishFolderOpen(fileDescriptor fd: Int32) {
        folderOpenInFlight = false
        guard fd >= 0, isFolderWatchingEnabled, source == nil else {
            if fd >= 0 { close(fd) }
            return
        }
        watch(fileDescriptor: fd)
    }

    private func stopMonitoring() {
        screenshotCheckGeneration &+= 1
        source?.cancel()
        source = nil
        desktopFolderURL = nil
        isWatchingFolder = false
    }

    private func watch(fileDescriptor fd: Int32) {
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        s.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.checkForNewScreenshots()
            }
        }
        s.setCancelHandler {
            close(fd)
        }
        s.resume()
        source = s
        isWatchingFolder = true
    }

    nonisolated static func fileTail(_ url: URL, byteCount: UInt64 = 1024) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let offset = size > byteCount ? size - byteCount : 0
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.readToEnd() else { return nil }
        return data
    }

    nonisolated static func imageContainerIsComplete(type: CFString, tail: Data) -> Bool {
        switch type as String {
        case "public.png":
            let end: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]
            return tail.suffix(end.count).elementsEqual(end)
        case "public.jpeg":
            return tail.range(of: Data([0xff, 0xd9]), options: .backwards) != nil
        case "com.compuserve.gif":
            return tail.last == 0x3b
        case "com.adobe.pdf":
            return tail.range(of: Data([0x25, 0x25, 0x45, 0x4f, 0x46]), options: .backwards) != nil
        default:
            return true
        }
    }

    nonisolated static func decodePreviewImage(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source),
              let tail = fileTail(url),
              imageContainerIsComplete(type: type, tail: tail) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
        ]
        guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              preview.width > 0,
              preview.height > 0 else { return nil }
        return NSImage(cgImage: preview, size: NSSize(width: preview.width, height: preview.height))
    }

    /// Full-resolution image data for Copy, OCR and Annotate. Callers keep this
    /// off the main actor; it must never run merely to show the HUD card.
    nonisolated static func decodeFullImage(_ url: URL) -> NSImage? {
        guard let original = NSImage(contentsOf: url),
              original.isValid,
              original.size.width > 0,
              original.size.height > 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width > 0,
              image.height > 0,
              let context = CGContext(data: nil,
                                      width: image.width,
                                      height: image.height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // ImageIO and NSImage both defer compressed pixel decoding. Drawing in
        // this detached caller's bitmap context is what keeps that multi-
        // megabyte decode off the main actor before Copy or Annotate continues.
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let rendered = context.makeImage() else { return nil }
        return NSImage(cgImage: rendered, size: original.size)
    }

    nonisolated static func fullCGImageForOCR(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    nonisolated static func recognizeText(in cgImage: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    nonisolated static func utilityRetryScheduler(delay: TimeInterval, work: @escaping RetryWork) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            Task { @MainActor in
                work()
            }
        }
    }

    nonisolated static func screenshotEntries(in folder: URL) -> [(URL, Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { url in
            guard Self.isScreenshotName(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let date = values.contentModificationDate else { return nil }
            return (url, date)
        }
    }

    /// Enumeration, metadata and image decoding are disk work. A large
    /// screenshot can take well over 100 ms to decode, so none of it runs on
    /// the main run loop; only the final HUD update hops back.
    func checkForNewScreenshots() {
        guard let desktop = desktopFolderURL else { return }
        let generation = screenshotCheckGeneration &+ 1
        screenshotCheckGeneration = generation
        startDecodeAttempt(in: desktop, generation: generation, expected: nil, completedRetries: 0)
    }

    private func startDecodeAttempt(in folder: URL,
                                    generation: UInt64,
                                    expected: ScanTarget?,
                                    completedRetries: Int) {
        let decoder = imageDecoder
        Task.detached(priority: .utility) { [weak self, decoder] in
            let entries = Self.screenshotEntries(in: folder)
            let target: ScanTarget
            if let expected {
                guard entries.contains(where: { $0.0 == expected.url }),
                      !entries.contains(where: { $0.0 != expected.url && $0.1 > expected.modified }) else { return }
                target = expected
            } else {
                guard let newest = Self.newest(entries) else { return }
                target = ScanTarget(url: newest.0, modified: newest.1)
            }
            let image = decoder(target.url)
            await self?.finishDecodeAttempt(
                target: target,
                image: image,
                generation: generation,
                completedRetries: completedRetries
            )
        }
    }

    private func finishDecodeAttempt(target: ScanTarget,
                                     image: NSImage?,
                                     generation: UInt64,
                                     completedRetries: Int) {
        guard screenshotCheckGeneration == generation else { return }
        // Any write to the folder fires this; only announce each screenshot once.
        guard lastShownURL != target.url else { return }
        guard let image else {
            scheduleDecodeRetry(for: target, generation: generation, completedRetries: completedRetries)
            return
        }
        lastShownURL = target.url
        triggerHUD(filename: target.url.lastPathComponent, url: target.url, image: image, imageIsPreview: true)
    }

    private func scheduleDecodeRetry(for target: ScanTarget, generation: UInt64, completedRetries: Int) {
        guard screenshotCheckGeneration == generation,
              isWatchingFolder,
              completedRetries < Self.decodeRetryDelays.count else { return }
        let delay = Self.decodeRetryDelays[completedRetries]
        retryScheduler(delay) { [weak self] in
            self?.runDecodeRetry(target, generation: generation, completedRetries: completedRetries + 1)
        }
    }

    private func runDecodeRetry(_ target: ScanTarget, generation: UInt64, completedRetries: Int) {
        guard screenshotCheckGeneration == generation,
              isWatchingFolder,
              let desktop = desktopFolderURL else { return }
        startDecodeAttempt(in: desktop, generation: generation, expected: target, completedRetries: completedRetries)
    }

    nonisolated static func isScreenshotName(_ name: String) -> Bool {
        name.hasPrefix("Screenshot") || name.hasPrefix("Screen Shot")
    }

    /// The newest screenshot written in the last five seconds, or nil.
    nonisolated static func newest(_ entries: [(URL, Date)], now: Date = Date()) -> (URL, Date)? {
        entries.filter { Self.isScreenshotName($0.0.lastPathComponent) && now.timeIntervalSince($0.1) < 5 }
            .max { $0.1 < $1.1 }
    }
}
