import AppKit
import Foundation
import SwiftUI
import Vision

extension ScreenshotMonitorService {
    func scheduleDismiss() {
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
        extractionTask?.cancel()
        extractionTask = nil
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
        let decoded = await StructuredOffMain.immediate(priority: .userInitiated) {
            Self.decodeFullImage(url)
        }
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
            extractionTask?.cancel()
            extractionTask = Task { [weak self] in
                let text = await StructuredOffMain.immediate(priority: .userInitiated) {
                    Self.fullCGImageForOCR(url).map { Self.recognizeText(in: $0) }
                        ?? "Couldn't read this screenshot"
                }
                guard !Task.isCancelled else { return }
                self?.applyExtractedText(text, to: id, generation: generation)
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
        extractionTask?.cancel()
        extractionTask = Task { [weak self] in
            let fullText = await StructuredOffMain.immediate(priority: .userInitiated) { Self.recognizeText(in: cgImage) }
            guard !Task.isCancelled else { return }
            self?.applyExtractedText(fullText, to: id, generation: generation)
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
}
