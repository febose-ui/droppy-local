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
    public static let denied = "Coming later — Screen Recording permission needed. Enable Droppy in System Settings › Privacy & Security › Screen Recording, then try again."
    public static let note = "Screen Recording is asked for only when you start a capture. Nothing is watched or recorded until then."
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

public struct CaptureWindowSource: Identifiable, Equatable, Sendable {
    public let id: CGWindowID
    public let title: String
    public let ownerName: String
    public let width: Int
    public let height: Int

    public init(id: CGWindowID, title: String, ownerName: String, width: Int, height: Int) {
        self.id = id
        self.title = title
        self.ownerName = ownerName
        self.width = width
        self.height = height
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
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        let sx = imageSize.width / bounds.width
        let sy = imageSize.height / bounds.height
        let x = (rect.minX - bounds.minX) * sx
        let y = imageSize.height - (rect.maxY - bounds.minY) * sy
        let raw = CGRect(x: x, y: y, width: rect.width * sx, height: rect.height * sy)
        return raw.intersection(CGRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height))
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
        catalog = sources.catalog
        nativeContent = sources.native
        return true
    }

    /// Resets the visible denial without asking again. Used when the owner
    /// returns from System Settings and wants a fresh start.
    public func clearStatus() {
        statusMessage = nil
    }

    /// The native content is an immutable snapshot handed back by ScreenCaptureKit
    /// and only read again on this main-actor service.
    private struct LoadedSources: @unchecked Sendable {
        let catalog: CaptureSourceCatalog
        let native: SCShareableContent
    }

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
                        height: Int($0.frame.height)
                    )
                }
                continuation.resume(returning: LoadedSources(
                    catalog: CaptureSourceCatalog(displays: displays, windows: windows),
                    native: content
                ))
            }
        }
    }

    /// Captures a validated rectangle of a display. `SCScreenshotManager` is
    /// used for a one-shot image; no long-lived stream is created for a still.
    public func captureArea(_ rect: CGRect, onDisplay displayID: CGDirectDisplayID) async throws -> CGImage {
        guard permission == .authorized,
              let nativeContent,
              let display = nativeContent.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureFailure.permissionDenied
        }
        let bounds = CGRect(x: 0, y: 0, width: display.width, height: display.height)
        guard let valid = CaptureGeometry.validatedRect(rect, within: bounds) else {
            throw CaptureFailure.invalidRect
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = valid
        configuration.width = max(1, Int(valid.width))
        configuration.height = max(1, Int(valid.height))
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
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(window.frame.width))
        configuration.height = max(1, Int(window.frame.height))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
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
