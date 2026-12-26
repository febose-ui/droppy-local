import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Animated GIF from a set of stills. Frame count and frame dimensions are
/// bounded so a large drop cannot produce a runaway file.
enum GifMaker {
    static let maxFrames = 50
    static let maxDimension: CGFloat = 480

    static func boundedFrameCount(_ count: Int, max: Int = GifMaker.maxFrames) -> Int {
        Swift.max(0, Swift.min(count, max))
    }

    /// GIF delays are centiseconds; clamp to a value players actually honour.
    static func frameDelay(secondsPerFrame: Double) -> Int {
        guard secondsPerFrame.isFinite else { return 10 }
        let clamped = min(655.35, max(0.02, secondsPerFrame))
        return min(65_535, max(2, Int((clamped * 100).rounded())))
    }

    /// Scale a size down so its longest edge is at most `maxDimension`.
    static func scaledSize(for size: CGSize, maxDimension: CGFloat = GifMaker.maxDimension) -> CGSize {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              maxDimension.isFinite, maxDimension > 0 else { return size }
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return size }
        let scale = maxDimension / longest
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    @discardableResult
    static func makeGIF(from urls: [URL], frameDuration: Double, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await StructuredOffMain.immediate(priority: .userInitiated) {
            let delay = frameDelay(secondsPerFrame: frameDuration)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
            ]

            let total = min(urls.count, maxFrames)
            var images: [CGImage] = []
            progress?(.of(0, total))
            for (index, url) in urls.prefix(maxFrames).enumerated() {
                if Task.isCancelled { throw CancellationError() }
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    throw TransformError.unreadableInput(url.lastPathComponent)
                }
                images.append(image)
                progress?(.of(index + 1, total))
            }
            guard !images.isEmpty else { throw TransformError.unreadable }
            if Task.isCancelled { throw CancellationError() }

            let parent = folder ?? urls[0].deletingLastPathComponent()
            let output = TransformOutputNaming.uniqueFile(stem: "Animation", extension: "gif", in: parent)

            guard let destination = CGImageDestinationCreateWithURL(
                output as CFURL, UTType.gif.identifier as CFString, images.count, nil
            ) else { throw TransformError.exportFailed }
            CGImageDestinationSetProperties(
                destination,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
            )
            let frameProperties = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: Double(delay) / 100.0]
            ] as CFDictionary
            for image in images {
                CGImageDestinationAddImage(destination, image, frameProperties)
            }
            guard CGImageDestinationFinalize(destination) else {
                try? FileManager.default.removeItem(at: output)
                throw TransformError.exportFailed
            }
            progress?(.finished)
            return TransformResult.single(output, note: L10n.f("%lld frames · %lldcs", images.count, delay))
        }
    }
}
