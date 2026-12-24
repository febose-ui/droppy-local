import AppKit
import CoreGraphics
import Foundation

/// What an interactive pick produced. Lets callers separate "the owner
/// pressed esc" from "the capture genuinely failed" — both honest outcomes,
/// and a cancelled pick is never reported as an error.
public enum InteractiveCaptureOutcome {
    case cancelled
    case failed
    /// The captured pixels plus their size in points, so anything presenting
    /// the image can show it at the right density instead of pixel scale.
    case image(CGImage, pointSize: CGSize)
}

/// The single entry point behind every "capture an area / a window" control.
/// It owns the whole flow — request-at-use permission, the marquee or window
/// picker overlay, the `SCScreenshotManager` capture, and handing the result
/// to the markup editor — so buttons stay one-liners and every path actually
/// reaches `captureArea` / `captureWindow`.
@MainActor
public final class CaptureCoordinator {
    public static let shared = CaptureCoordinator()

    private init() {}

    // MARK: Studio / HUD entry points (capture → markup editor)

    /// Permission → region marquee → capture → markup editor. Save in the
    /// editor writes a fresh PNG on the Desktop, never over an existing file.
    public func captureAreaInteractive() async {
        await finishInteractive(await captureRegionImage())
    }

    /// Permission → window picker → capture → markup editor.
    public func captureWindowInteractive() async {
        await finishInteractive(await captureWindowImage())
    }

    // MARK: Image-producing flows (also used by Text Capture OCR)

    /// Permission → marquee → cropped image. A click inside the marquee
    /// selects the whole screen — the whole-display capture stays reachable
    /// without a second control.
    public func captureRegionImage() async -> InteractiveCaptureOutcome {
        guard await CaptureService.shared.requestPermissionAndLoadSources() else { return .failed }
        guard let selection = await pickRegion() else { return .cancelled }
        // Give the overlay a beat to leave the screen before pixels are read;
        // our own windows are excluded from the filter regardless.
        do {
            try await Task.sleep(nanoseconds: 150_000_000)
        } catch {
            return .cancelled
        }
        do {
            let image = try await CaptureService.shared.captureArea(selection.rect,
                                                                  onDisplay: selection.displayID)
            return .image(image, pointSize: selection.rect.size)
        } catch {
            CaptureService.shared.setStatus(L10n.s("The screen could not be captured."))
            return .failed
        }
    }

    /// Permission → picker overlay → window image.
    public func captureWindowImage() async -> InteractiveCaptureOutcome {
        guard await CaptureService.shared.requestPermissionAndLoadSources() else { return .failed }
        let pickable = WindowPickerFilter.pickable(
            CaptureService.shared.catalog.windows,
            excluding: ProcessInfo.processInfo.processIdentifier
        )
        guard !pickable.isEmpty else {
            CaptureService.shared.setStatus(L10n.s("No windows to pick from."))
            return .failed
        }
        guard let window = await pickWindow() else { return .cancelled }
        do {
            try await Task.sleep(nanoseconds: 150_000_000)
        } catch {
            return .cancelled
        }
        do {
            let image = try await CaptureService.shared.captureWindow(window.id)
            return .image(image, pointSize: window.frame.size)
        } catch {
            CaptureService.shared.setStatus(L10n.s("The screen could not be captured."))
            return .failed
        }
    }

    // MARK: Private

    private func finishInteractive(_ outcome: InteractiveCaptureOutcome) async {
        switch outcome {
        case .image(let image, let pointSize):
            present(image, pointSize: pointSize)
        case .cancelled:
            CaptureService.shared.setStatus(L10n.s("Capture cancelled."))
        case .failed:
            break   // `statusMessage` already carries the honest reason
        }
    }

    /// The captured image goes to the markup editor — the same surface the
    /// screenshot HUD uses — so a new capture can be annotated and saved.
    private func present(_ image: CGImage, pointSize: CGSize) {
        let name = "Capture"
        let nsImage = NSImage(cgImage: image, size: pointSize)
        MarkupEditorWindowController.shared.show(image: nsImage, suggestedName: name) { annotated in
            if let url = CaptureService.shared.saveImage(annotated, suggestedName: name) {
                CaptureService.shared.setStatus(L10n.f("Saved %@", url.lastPathComponent))
            } else {
                CaptureService.shared.setStatus(L10n.s("Couldn't save the capture."))
            }
        }
    }

    private func pickRegion() async -> CaptureOverlayController.RegionSelection? {
        await withCheckedContinuation { continuation in
            CaptureOverlayController.shared.pickRegion { selection in
                continuation.resume(returning: selection)
            }
        }
    }

    private func pickWindow() async -> CaptureWindowSource? {
        await withCheckedContinuation { continuation in
            CaptureOverlayController.shared.pickWindow { window in
                continuation.resume(returning: window)
            }
        }
    }
}
