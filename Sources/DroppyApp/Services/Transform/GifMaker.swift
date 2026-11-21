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
        return min(65_535, max(2, Int((secondsPerFrame * 100).rounded())))
    }

    /// Scale a size down so its longest edge is at most `maxDimension`.
    static func scaledSize(for size: CGSize, maxDimension: CGFloat = GifMaker.maxDimension) -> CGSize {
        let longest = max(size.width, size.height)
        guard longest > maxDimension, maxDimension > 0 else { return size }
        let scale = maxDimension / longest
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    @discardableResult
    static func makeGIF(from urls: [URL], frameDuration: Double, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await Task.detached(priority: .userInitiated) {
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
                if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                   let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    images.append(image)
                }
                progress?(.of(index + 1, total))
            }
            guard !images.isEmpty else { throw TransformError.unreadable }

            let parent = folder ?? urls[0].deletingLastPathComponent()
            let base = "Animation"
            var output = parent.appendingPathComponent(base).appendingPathExtension("gif")
            var number = 2
            while FileManager.default.fileExists(atPath: output.path) {
                output = parent.appendingPathComponent("\(base) \(number)").appendingPathExtension("gif")
                number += 1
            }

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
            guard CGImageDestinationFinalize(destination) else { throw TransformError.exportFailed }
            progress?(.finished)
            return TransformResult.single(output, note: L10n.f("%lld frames · %lldcs", images.count, delay))
        }.value
    }
}
