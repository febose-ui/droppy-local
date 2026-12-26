import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Resize and rotate still images with CoreGraphics, written back through
/// ImageIO so pixels are never sent through a lossy path.
enum ImageTransform {
    enum ResizeMode: String, CaseIterable, Sendable {
        case fit, fill, exact

        var title: String {
            switch self {
            case .fit: L10n.s("Fit")
            case .fill: L10n.s("Fill")
            case .exact: L10n.s("Exact")
            }
        }
    }

    // MARK: Pure geometry

    static func normalizedDegrees(_ degrees: Int) -> Int {
        ((degrees % 360) + 360) % 360
    }

    /// Size that fits inside `bounds` while keeping the aspect ratio.
    static func fitSize(image: CGSize, into bounds: CGSize) -> CGSize {
        guard image.width.isFinite, image.height.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / image.width, bounds.height / image.height)
        return CGSize(width: image.width * scale, height: image.height * scale)
    }

    /// Size bounded by `maxEdge` on its longer side while keeping aspect ratio,
    /// never upscaling an image that already fits within `maxEdge`.
    static func fitSizeWithoutUpscaling(image: CGSize, maxEdge: Int) -> CGSize {
        guard image.width.isFinite, image.height.isFinite, image.width > 0, image.height > 0 else { return image }
        let limit = CGFloat(max(1, maxEdge))
        if max(image.width, image.height) <= limit {
            return image
        }
        let fitted = fitSize(image: image, into: CGSize(width: limit, height: limit))
        return CGSize(width: max(1, fitted.width.rounded()), height: max(1, fitted.height.rounded()))
    }

    /// Size that covers `target` while keeping the aspect ratio (may overflow).
    static func fillSize(image: CGSize, into target: CGSize) -> CGSize {
        guard image.width.isFinite, image.height.isFinite,
              target.width.isFinite, target.height.isFinite,
              image.width > 0, image.height > 0, target.width > 0, target.height > 0 else { return target }
        let scale = max(target.width / image.width, target.height / image.height)
        return CGSize(width: image.width * scale, height: image.height * scale)
    }

    static func exactSize(width: Int, height: Int) -> CGSize {
        CGSize(width: max(1, width), height: max(1, height))
    }

    /// Output dimensions for a rotation: 90/270 swap the axes.
    static func rotatedSize(_ size: CGSize, degrees: Int) -> CGSize {
        normalizedDegrees(degrees) == 90 || normalizedDegrees(degrees) == 270
            ? CGSize(width: size.height, height: size.width)
            : size
    }

    // MARK: Real work

    /// The first image with its EXIF orientation applied to the pixels. A
    /// plain decode ignores the tag, and none of the outputs carry it, so a
    /// portrait phone photo would come out sideways.
    static func uprightImage(from source: CGImageSource) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let orientation = properties[kCGImagePropertyOrientation as String] as? Int, orientation != 1,
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int else {
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func load(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = uprightImage(from: source) else {
            throw TransformError.unreadableInput(url.lastPathComponent)
        }
        return image
    }

    private static func writePNG(_ image: CGImage, from url: URL, folder: URL?, suffix: String) throws -> URL {
        let parent = folder ?? url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let output = TransformOutputNaming.uniqueFile(stem: stem, suffix: " \(suffix)", extension: "png", in: parent)
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else { throw TransformError.exportFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: output)
            throw TransformError.exportFailed
        }
        return output
    }

    private static func context(size: CGSize) -> CGContext? {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              size.width <= Double(Int32.max), size.height <= Double(Int32.max) else {
            return nil
        }
        return CGContext(
            data: nil,
            width: max(1, Int(size.width.rounded())),
            height: max(1, Int(size.height.rounded())),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// Decodes an image upright (honoring EXIF orientation), resizes down to
    /// `maxEdge` without upscaling, and encodes into `destinationURL` using
    /// `format` and `quality`. Caller owns atomic placement / temp cleanup.
    static func renderResized(
        from sourceURL: URL,
        to destinationURL: URL,
        maxEdge: Int,
        format: FileConverter.ImageFormat,
        quality: Double
    ) throws -> (width: Int, height: Int) {
        let image = try load(sourceURL)
        let original = CGSize(width: image.width, height: image.height)
        let target = fitSizeWithoutUpscaling(image: original, maxEdge: maxEdge)
        guard target.width.isFinite, target.height.isFinite,
              target.width > 0, target.height > 0,
              target.width <= CGFloat(Int32.max), target.height <= CGFloat(Int32.max) else {
            throw TransformError.exportFailed
        }
        let rendered: CGImage
        let targetW = max(1, Int(target.width.rounded()))
        let targetH = max(1, Int(target.height.rounded()))
        if targetW == image.width && targetH == image.height {
            rendered = image
        } else {
            guard let ctx = context(size: CGSize(width: targetW, height: targetH)) else {
                throw TransformError.exportFailed
            }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            guard let scaled = ctx.makeImage() else { throw TransformError.exportFailed }
            rendered = scaled
        }
        guard let dest = CGImageDestinationCreateWithURL(
            destinationURL as CFURL, format.type.identifier as CFString, 1, nil
        ) else {
            throw TransformError.exportFailed
        }
        var props: [CFString: Any] = [:]
        if format == .jpeg || format == .heic {
            props[kCGImageDestinationLossyCompressionQuality] = min(1, max(0.1, quality))
        }
        CGImageDestinationAddImage(dest, rendered, props.isEmpty ? nil : props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw TransformError.exportFailed
        }
        return (rendered.width, rendered.height)
    }

    @discardableResult
    static func resize(_ url: URL, to target: CGSize, mode: ResizeMode, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await StructuredOffMain.immediate(priority: .userInitiated) {
            progress?(.started)
            let image = try load(url)
            let original = CGSize(width: image.width, height: image.height)
            let outputSize: CGSize
            let drawRect: CGRect
            switch mode {
            case .fit:
                outputSize = fitSize(image: original, into: target)
                drawRect = CGRect(origin: .zero, size: outputSize)
            case .fill:
                outputSize = target
                let covered = fillSize(image: original, into: target)
                drawRect = CGRect(
                    x: (target.width - covered.width) / 2,
                    y: (target.height - covered.height) / 2,
                    width: covered.width,
                    height: covered.height
                )
            case .exact:
                outputSize = target
                drawRect = CGRect(origin: .zero, size: target)
            }
            guard let ctx = context(size: outputSize) else { throw TransformError.exportFailed }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: drawRect)
            guard let rendered = ctx.makeImage() else { throw TransformError.exportFailed }
            let output = try writePNG(rendered, from: url, folder: folder, suffix: "resized")
            progress?(.finished)
            return TransformResult.single(output, note: L10n.f("%lld×%lld · %@", rendered.width, rendered.height, mode.title))
        }
    }

    @discardableResult
    static func rotate(_ url: URL, degrees: Int, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await StructuredOffMain.immediate(priority: .userInitiated) {
            progress?(.started)
            let image = try load(url)
            let angle = normalizedDegrees(degrees)
            let original = CGSize(width: image.width, height: image.height)
            let outputSize = rotatedSize(original, degrees: angle)
            guard let ctx = context(size: outputSize) else { throw TransformError.exportFailed }
            ctx.interpolationQuality = .high
            if angle != 0 {
                ctx.translateBy(x: outputSize.width / 2, y: outputSize.height / 2)
                ctx.rotate(by: CGFloat(angle) * .pi / 180)
                ctx.draw(
                    image,
                    in: CGRect(x: -original.width / 2, y: -original.height / 2,
                               width: original.width, height: original.height)
                )
            } else {
                ctx.draw(image, in: CGRect(origin: .zero, size: original))
            }
            guard let rendered = ctx.makeImage() else { throw TransformError.exportFailed }
            let output = try writePNG(rendered, from: url, folder: folder, suffix: "rotated \(angle)°")
            progress?(.finished)
            return TransformResult.single(output, note: L10n.f("Rotated %lld°", angle))
        }
    }
}
