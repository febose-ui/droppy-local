import AppKit
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

// MARK: - Messages

/// The honest fallback shown when Screen Recording is not granted. Kept as a
/// plain enum so tests (and nonisolated helpers) can read it without hopping to
/// the main actor. There is no pretend feature behind a dead switch here: when
/// this shows, capture genuinely cannot run until the owner grants permission.
public enum CaptureMessages {
    public static var denied: String {
        L10n.s("Coming later — Screen Recording permission needed. Enable Droppy in System Settings › Privacy & Security › Screen Recording, then try again.")
    }
    public static var note: String {
        L10n.s("Screen Recording is asked for only when you start a capture. Nothing is watched or recorded until then.")
    }
}

// MARK: - Pure models

public enum CapturePermissionState: String, Sendable {
    case unknown
    case authorized
    case denied
}

public enum CaptureFailure: Error {
    case permissionDenied
    case unavailable
    case invalidRect
    case saveFailed
}

/// A display as a value type. Pure selection and validation helpers use these
/// snapshots so they can be tested without a live ScreenCaptureKit session.
public struct CaptureDisplay: Identifiable, Equatable, Sendable {
    public let id: CGDirectDisplayID
    public let width: Int
    public let height: Int
    public let localizedName: String?

    public init(id: CGDirectDisplayID, width: Int, height: Int, localizedName: String? = nil) {
        self.id = id
        self.width = width
        self.height = height
        self.localizedName = localizedName
    }
}

/// A shareable window as a value type. `frame` is in Quartz global points —
/// top-left of the main display is the origin and y grows downward — matching
/// what `SCWindow.frame` reports and what the window picker hit-tests.
public struct CaptureWindowSource: Identifiable, Equatable, Sendable {
    public let id: CGWindowID
    public let title: String
    public let ownerName: String
    public let width: Int
    public let height: Int
    public let frame: CGRect
    public let isOnScreen: Bool
    public let windowLayer: Int
    /// `pid_t` of the owning process; the picker uses it to hide our own panels.
    public let ownerPID: Int32

    public init(id: CGWindowID, title: String, ownerName: String, width: Int, height: Int,
                frame: CGRect = .zero, isOnScreen: Bool = true, windowLayer: Int = 0,
                ownerPID: Int32 = 0) {
        self.id = id
        self.title = title
        self.ownerName = ownerName
        self.width = width
        self.height = height
        self.frame = frame
        self.isOnScreen = isOnScreen
        self.windowLayer = windowLayer
        self.ownerPID = ownerPID
    }

    public var displayTitle: String { title.isEmpty ? ownerName : title }
}

public struct CaptureSourceCatalog: Sendable {
    public var displays: [CaptureDisplay]
    public var windows: [CaptureWindowSource]

    public init(displays: [CaptureDisplay] = [], windows: [CaptureWindowSource] = []) {
        self.displays = displays
        self.windows = windows
    }

    public func display(id: CGDirectDisplayID) -> CaptureDisplay? {
        displays.first { $0.id == id }
    }

    public func window(id: CGWindowID) -> CaptureWindowSource? {
        windows.first { $0.id == id }
    }
}

// MARK: - Pure helpers

public enum CaptureSourceSelection {
    /// The real main display when it is in the catalogue, else the first one.
    public static func display(in catalog: CaptureSourceCatalog, preferring mainID: CGDirectDisplayID?) -> CaptureDisplay? {
        if let mainID, let match = catalog.display(id: mainID) { return match }
        return catalog.displays.first
    }

    /// Case-folded title search, used by the picker's filter field.
    public static func window(in catalog: CaptureSourceCatalog, titled query: String) -> CaptureWindowSource? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return catalog.windows.first }
        return catalog.windows.first {
            $0.displayTitle.lowercased().contains(needle) || $0.ownerName.lowercased().contains(needle)
        }
    }
}

public enum CaptureGeometry {
    /// `CGRect.isFinite` is not public in this SDK, so check the components.
    private static func isFiniteRect(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite
    }

    /// Intersects a requested drag rect with the source's bounds and rejects
    /// null, empty or sliver rectangles. Coordinates are top-left points.
    public static func validatedRect(_ rect: CGRect, within bounds: CGRect, minimumSide: CGFloat = 8) -> CGRect? {
        guard Self.isFiniteRect(rect), Self.isFiniteRect(bounds),
              !rect.isNull, !bounds.isNull,
              rect.width > 0, rect.height > 0,
              bounds.width > 0, bounds.height > 0 else { return nil }
        let clipped = rect.intersection(bounds)
        guard !clipped.isNull, clipped.width >= minimumSide, clipped.height >= minimumSide else { return nil }
        return clipped
    }

    /// Converts a top-left point rectangle into the pixel rectangle of a
    /// captured CGImage (whose origin is bottom-left).
    public static func pixelRect(for rect: CGRect, bounds: CGRect, imageSize: CGSize) -> CGRect {
        guard Self.isFiniteRect(rect), Self.isFiniteRect(bounds),
              imageSize.width.isFinite, imageSize.height.isFinite,
              bounds.width > 0, bounds.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let sx = imageSize.width / bounds.width
        let sy = imageSize.height / bounds.height
        let x = (rect.minX - bounds.minX) * sx
        let y = imageSize.height - (rect.maxY - bounds.minY) * sy
        let raw = CGRect(x: x, y: y, width: rect.width * sx, height: rect.height * sy)
        return raw.intersection(CGRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height))
    }

    /// `NSScreen.frame` is AppKit-global (bottom-left of the main screen is the
    /// origin, y grows up); `SCWindow.frame` and `SCContentFilter` rects are
    /// Quartz-global (top-left of the main display, y grows down). Convert a
    /// screen's frame into Quartz space so window frames can be hit-tested
    /// and drawn against it.
    public static func quartzRect(forScreenFrame frame: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: mainScreenHeight - frame.maxY,
               width: frame.width, height: frame.height)
    }

    /// Same flip for a single point (e.g. `NSEvent.mouseLocation`).
    public static func quartzPoint(_ point: CGPoint, mainScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: mainScreenHeight - point.y)
    }

    /// Output pixel size for a source expressed in points at a given backing
    /// scale. Feeds `SCStreamConfiguration.width/height`, which want pixels —
    /// without it a Retina display captures a soft half-resolution image.
    public static func pixelSize(forPoints size: CGSize, scale: CGFloat) -> CGSize {
        guard size.width.isFinite, size.height.isFinite else {
            return CGSize(width: 1, height: 1)
        }
        guard size.width > 0, size.height > 0, scale.isFinite, scale > 0 else {
            return CGSize(width: max(1, size.width), height: max(1, size.height))
        }
        let width = (size.width * scale).rounded(.toNearestOrAwayFromZero)
        let height = (size.height * scale).rounded(.toNearestOrAwayFromZero)
        guard width.isFinite, height.isFinite else {
            return CGSize(width: 1, height: 1)
        }
        return CGSize(width: max(1, width), height: max(1, height))
    }
}

/// Which shareable windows the picker may offer, and which one sits under a
/// point. Pure over `CaptureWindowSource` so the rules are testable without
/// `SCShareableContent`. `windows` everywhere keeps ScreenCaptureKit's
/// front-to-back order, so "topmost" is simply the first match.
public enum WindowPickerFilter {
    /// On-screen, normal-layer windows of a useful size that are not ours —
    /// the island, this overlay and every other Droppy panel are excluded so
    /// a capture never picks the app itself.
    public static func pickable(_ windows: [CaptureWindowSource],
                                excluding ownerPID: Int32? = nil,
                                minimumSide: CGFloat = 40) -> [CaptureWindowSource] {
        windows.filter { window in
            window.isOnScreen
                && window.windowLayer == 0
                && window.ownerPID != ownerPID
                && window.frame.width >= minimumSide
                && window.frame.height >= minimumSide
        }
    }

    /// The front-most pickable window under a Quartz-global point. Inclusive
    /// on every edge like the island's `pointerHolds`: `CGRect.contains`
    /// leaves out a window's right and bottom edges, so a click there picked
    /// the window behind.
    public static func topmost(at point: CGPoint, in windows: [CaptureWindowSource]) -> CaptureWindowSource? {
        windows.first { NotchPanel.pointerHolds(point, frame: $0.frame, margin: 0) }
    }

    /// Arrow-key cycling: wraps through the pickable list in z-order. With no
    /// current id it starts at the front-most window.
    public static func next(_ windows: [CaptureWindowSource], after id: CGWindowID?) -> CaptureWindowSource? {
        guard !windows.isEmpty else { return nil }
        guard let id, let index = windows.firstIndex(where: { $0.id == id }) else {
            return windows.first
        }
        return windows[(index + 1) % windows.count]
    }
}

public enum CaptureNaming {
    /// Mirrors FileActions' "never overwrite" rule. The `exists` closure keeps
    /// the naming policy testable without touching the desktop.
    public static func uniqueDestination(baseName: String, ext: String, in folder: URL? = nil) -> URL {
        uniqueDestination(baseName: baseName, ext: ext, in: folder,
                          exists: { FileManager.default.fileExists(atPath: $0.path) })
    }

    public static func uniqueDestination(baseName: String, ext: String, in folder: URL?, exists: (URL) -> Bool) -> URL {
        let directory = folder
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Capture" : trimmed
        var candidate = directory.appendingPathComponent(base).appendingPathExtension(ext)
        var number = 2
        while exists(candidate) {
            candidate = directory.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }
}

// MARK: - Service

/// ScreenCaptureKit access. The permission gate lives here and is called only
/// from a user action (pressing Start or Capture); construction of this service
/// never asks for Screen Recording and never starts a stream.
@MainActor
public final class CaptureService: ObservableObject {
    public static let shared = CaptureService()

    @Published public private(set) var permission: CapturePermissionState = .unknown
    @Published public private(set) var catalog = CaptureSourceCatalog()
    @Published public private(set) var statusMessage: String?

    /// The native content is kept so capture filters can be built from the
    /// exact objects macOS returned. The published catalogue is the value-type
    /// mirror used by pickers and tests.
    private(set) var nativeContent: SCShareableContent?

    private init() {}

    /// The only path that contacts ScreenCaptureKit for permission. macOS shows
    /// its prompt on the first call; a denial is reported honestly and can be
    /// retried later from the same button.
    @discardableResult
    public func requestPermissionAndLoadSources() async -> Bool {
        statusMessage = nil
        guard let sources = await Self.loadSources() else {
            permission = .denied
            statusMessage = CaptureMessages.denied
            return false
        }
        permission = .authorized
        catalog = sources.value.catalog
        nativeContent = sources.value.native
        return true
    }

    /// Resets the visible denial without asking again. Used when the owner
    /// returns from System Settings and wants a fresh start.
    public func clearStatus() {
        statusMessage = nil
    }

    /// Posts a status line the capture UI can show — e.g. the capture flow
    /// reporting where a shot was saved or that a pick was cancelled.
    public func setStatus(_ message: String?) {
        statusMessage = message
    }

    /// The native content is an immutable snapshot handed back by ScreenCaptureKit
    /// and only read again on this main-actor service.
    private struct LoadedSourcesPayload {
        let catalog: CaptureSourceCatalog
        let native: SCShareableContent
    }
    private typealias LoadedSources = UncheckedSendableBox<LoadedSourcesPayload>

    nonisolated private static func loadSources() async -> LoadedSources? {
        await withCheckedContinuation { (continuation: CheckedContinuation<LoadedSources?, Never>) in
            SCShareableContent.getWithCompletionHandler { content, _ in
                guard let content else {
                    continuation.resume(returning: nil)
                    return
                }
                let displays = content.displays.map {
                    CaptureDisplay(id: $0.displayID, width: $0.width, height: $0.height)
                }
                let windows = content.windows.map {
                    CaptureWindowSource(
                        id: $0.windowID,
                        title: $0.title ?? "",
                        ownerName: $0.owningApplication?.applicationName ?? "",
                        width: Int($0.frame.width),
                        height: Int($0.frame.height),
                        frame: $0.frame,
                        isOnScreen: $0.isOnScreen,
                        windowLayer: $0.windowLayer,
                        ownerPID: $0.owningApplication?.processID ?? 0
                    )
                }
                continuation.resume(returning: LoadedSources(LoadedSourcesPayload(
                    catalog: CaptureSourceCatalog(displays: displays, windows: windows),
                    native: content
                )))
            }
        }
    }

    /// Captures a validated rectangle of a display. `SCScreenshotManager` is
    /// used for a one-shot image; no long-lived stream is created for a still.
    /// `rect` is in display-local top-left points — exactly what the marquee
    /// overlay produces. Our own windows (island, studio, the marquee itself)
    /// are excluded so they never photobomb a region or OCR capture.
    public func captureArea(_ rect: CGRect, onDisplay displayID: CGDirectDisplayID) async throws -> CGImage {
        guard permission == .authorized,
              let nativeContent,
              let display = nativeContent.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureFailure.permissionDenied
        }
        // `display.width/height` are native pixels; `rect` arrives in
        // display-local points, so validation runs against `frame.size` —
        // the same point space `sourceRect` expects.
        let bounds = CGRect(origin: .zero, size: display.frame.size)
        guard let valid = CaptureGeometry.validatedRect(rect, within: bounds) else {
            throw CaptureFailure.invalidRect
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows())
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = valid
        let pixels = CaptureGeometry.pixelSize(forPoints: valid.size,
                                               scale: Self.backingScale(forDisplayID: displayID))
        guard pixels.width.isFinite, pixels.height.isFinite,
              pixels.width < Double(Int.max / 2), pixels.height < Double(Int.max / 2) else {
            throw CaptureFailure.invalidRect
        }
        configuration.width = Int(pixels.width)
        configuration.height = Int(pixels.height)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// Captures a single window independent of what is behind it.
    public func captureWindow(_ windowID: CGWindowID) async throws -> CGImage {
        guard permission == .authorized,
              let nativeContent,
              let window = nativeContent.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureFailure.permissionDenied
        }
        let frameSize = window.frame.size
        guard frameSize.width.isFinite, frameSize.height.isFinite,
              frameSize.width > 0, frameSize.height > 0 else {
            throw CaptureFailure.invalidRect
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let pixels = CaptureGeometry.pixelSize(forPoints: frameSize,
                                               scale: Self.backingScale(forWindowFrame: window.frame))
        guard pixels.width.isFinite, pixels.height.isFinite,
              pixels.width < Double(Int.max / 2), pixels.height < Double(Int.max / 2) else {
            throw CaptureFailure.invalidRect
        }
        configuration.width = Int(pixels.width)
        configuration.height = Int(pixels.height)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// Every shareable window owned by this process. Excluded from display
    /// captures so the marquee overlay, the island and the studio window are
    /// never part of the image.
    private func ownWindows() -> [SCWindow] {
        guard let nativeContent else { return [] }
        let own = ProcessInfo.processInfo.processIdentifier
        return nativeContent.windows.filter { $0.owningApplication?.processID == own }
    }

    /// The backing scale of the `NSScreen` backing this display, so output
    /// pixels match what the hardware actually renders (2× on Retina).
    @MainActor private static func backingScale(forDisplayID displayID: CGDirectDisplayID) -> CGFloat {
        for screen in NSScreen.screens {
            if (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID {
                return screen.backingScaleFactor
            }
        }
        return 1
    }

    /// The best scale among the screens a Quartz-space window frame touches.
    @MainActor private static func backingScale(forWindowFrame frame: CGRect) -> CGFloat {
        guard let main = NSScreen.screens.first else { return 1 }
        var scale: CGFloat = 1
        for screen in NSScreen.screens {
            let quartz = CaptureGeometry.quartzRect(forScreenFrame: screen.frame,
                                                  mainScreenHeight: main.frame.height)
            if quartz.intersects(frame) { scale = max(scale, screen.backingScaleFactor) }
        }
        return scale
    }

    /// Writes a PNG to a brand-new path, so an annotated screenshot never
    /// overwrites the original or a previous save.
    @discardableResult
    public func saveImage(_ image: NSImage, suggestedName: String, folder: URL? = nil) -> URL? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let url = CaptureNaming.uniqueDestination(baseName: suggestedName, ext: "png", in: folder)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, cg, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return url
    }
}
