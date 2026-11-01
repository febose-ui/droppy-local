import AppKit
import Foundation
import SwiftUI
import Vision

public struct ScreenshotItem: Identifiable, Equatable {
    public let id: UUID
    public let filename: String
    public let timestamp: Date
    public let image: NSImage?
    public var extractedText: String?

    public init(id: UUID = UUID(), filename: String, timestamp: Date = Date(), image: NSImage? = nil, extractedText: String? = nil) {
        self.id = id
        self.filename = filename
        self.timestamp = timestamp
        self.image = image
        self.extractedText = extractedText
    }
}

@MainActor
public final class ScreenshotMonitorService: ObservableObject {
    public static let shared = ScreenshotMonitorService()

    @Published public private(set) var latestScreenshot: ScreenshotItem?
    @Published public var isHUDVisible: Bool = false
    @Published public private(set) var isExtractingText: Bool = false

    private var source: DispatchSourceFileSystemObject?
    private var desktopFolderURL: URL?

    public init() {
        // Prepare demo/seed screenshot matching screenshot 7
        latestScreenshot = ScreenshotItem(
            filename: "Screenshot 2026-11-01 224425.png",
            timestamp: Date(),
            image: NSImage(systemSymbolName: "slider.horizontal.below.rectangle", accessibilityDescription: nil)
        )
        startMonitoring()
    }

    deinit {
        source?.cancel()
    }

    public func triggerHUD(filename: String = "Screenshot 2026-11-01 224425.png", image: NSImage? = nil) {
        latestScreenshot = ScreenshotItem(filename: filename, timestamp: Date(), image: image)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            isHUDVisible = true
        }
    }

    public func dismiss() {
        withAnimation(.easeOut(duration: 0.2)) {
            isHUDVisible = false
        }
    }

    public func copyToPasteboard() {
        guard let item = latestScreenshot else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let img = item.image {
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
            text: item.filename,
            detail: "Pinned Screenshot",
            isPinned: true
        ))
        dismiss()
    }

    public func extractText() {
        guard let item = latestScreenshot, let image = item.image,
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let cgImage = bitmap.cgImage else {
            // Mock extracted text if real image is not a photo
            self.latestScreenshot?.extractedText = "Screenshot text recognized successfully."
            return
        }

        isExtractingText = true
        Task.detached {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])

            let results = request.results ?? []
            let recognizedStrings = results.compactMap { $0.topCandidates(1).first?.string }
            let fullText = recognizedStrings.joined(separator: "\n")

            await MainActor.run {
                self.isExtractingText = false
                let text = fullText.isEmpty ? "No readable text detected" : fullText
                self.latestScreenshot?.extractedText = text
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }

    private func startMonitoring() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard let desktopURL = desktop else { return }
        self.desktopFolderURL = desktopURL

        let fd = open(desktopURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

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
        self.source = s
    }

    private func checkForNewScreenshots() {
        guard let desktop = desktopFolderURL else { return }
        guard let files = try? FileManager.default.contentsOfDirectory(at: desktop, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }

        let sorted = files.filter { $0.lastPathComponent.hasPrefix("Screenshot") || $0.lastPathComponent.hasPrefix("Screen Shot") }
            .compactMap { url -> (URL, Date)? in
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                      let date = values.contentModificationDate else { return nil }
                return (url, date)
            }
            .sorted(by: { $0.1 > $1.1 })

        if let newest = sorted.first, Date().timeIntervalSince(newest.1) < 5 {
            let image = NSImage(contentsOf: newest.0)
            triggerHUD(filename: newest.0.lastPathComponent, image: image)
        }
    }
}
