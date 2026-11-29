import AppKit
import Foundation
import SwiftUI
import Vision

public struct ScreenshotItem: Identifiable, Equatable {
    public let id: UUID
    public let filename: String
    public var url: URL?
    public let timestamp: Date
    public let image: NSImage?
    public var extractedText: String?

    public init(id: UUID = UUID(), filename: String, url: URL? = nil, timestamp: Date = Date(), image: NSImage? = nil, extractedText: String? = nil) {
        self.id = id
        self.filename = filename
        self.url = url
        self.timestamp = timestamp
        self.image = image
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
    /// Set by the island while the pointer rests on the HUD.
    public var isHovered = false {
        didSet { if !isHovered, isHUDVisible { scheduleDismiss() } }
    }

    public init(startMonitoring: Bool = true,
                defaults: UserDefaults = .droppy,
                folderProvider: (() -> URL?)? = nil,
                openFolder: (@Sendable (String) -> Int32)? = nil) {
        self.defaults = defaults
        self.folderProvider = folderProvider ?? { Self.screenshotFolder() }
        self.openFolder = openFolder ?? { open($0, O_EVTONLY) }
        if startMonitoring { applySettings() }
    }

    deinit {
        source?.cancel()
    }

    public func triggerHUD(filename: String, url: URL? = nil, image: NSImage? = nil) {
        // Invalidate any recognition still running for the previous card. Its
        // completion must not write into this one's HUD or the clipboard.
        extractionGeneration &+= 1
        isExtractingText = false
        annotationNotice = nil
        latestScreenshot = ScreenshotItem(filename: filename, url: url, timestamp: Date(), image: image)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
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
        withAnimation(.easeOut(duration: 0.2)) {
            isHUDVisible = false
        }
    }

    public func copyToPasteboard() {
        guard let item = latestScreenshot else { return }
        let pb = AppRuntime.clipboard
        pb.clearContents()
        if let url = item.url, let img = item.image {
            pb.writeObjects([url as NSURL, img])
        } else if let img = item.image {
            pb.writeObjects([img])
        } else {
            pb.setString(item.filename, forType: .string)
        }
        dismiss()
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
        guard let item = latestScreenshot, let image = item.image,
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let cgImage = bitmap.cgImage else {
            latestScreenshot?.extractedText = "Couldn't read this screenshot"
            return
        }

        let id = item.id
        extractionGeneration &+= 1
        let generation = extractionGeneration
        isExtractingText = true
        Task.detached { [weak self] in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])

            let results = request.results ?? []
            let recognizedStrings = results.compactMap { $0.topCandidates(1).first?.string }
            let fullText = recognizedStrings.joined(separator: "\n")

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

    /// Enumeration, metadata and image decoding are disk work. A large
    /// screenshot can take well over 100 ms to decode, so none of it runs on
    /// the main run loop; only the final HUD update hops back.
    private func checkForNewScreenshots() {
        guard let desktop = desktopFolderURL else { return }
        let generation = screenshotCheckGeneration &+ 1
        screenshotCheckGeneration = generation
        Task.detached(priority: .utility) { [self] in
            let files = (try? FileManager.default.contentsOfDirectory(
                at: desktop, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            let entries: [(URL, Date)] = files.compactMap { url in
                guard Self.isScreenshotName(url.lastPathComponent),
                      let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                      let date = values.contentModificationDate else { return nil }
                return (url, date)
            }
            guard let newest = Self.newest(entries) else { return }
            let image = NSImage(contentsOf: newest.0)
            await MainActor.run {
                guard self.screenshotCheckGeneration == generation else { return }
                // Any write to the folder fires this; only announce each screenshot once.
                guard self.lastShownURL != newest.0 else { return }
                self.lastShownURL = newest.0
                self.triggerHUD(filename: newest.0.lastPathComponent, url: newest.0, image: image)
            }
        }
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
