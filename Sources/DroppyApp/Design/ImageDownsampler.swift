import AppKit
import ImageIO

/// Decodes an image straight to the size it is shown at. Album art arrives at
/// its original resolution (often 1400–3000px, 8–36 MB decoded); ImageIO's
/// thumbnailer never decodes the full bitmap.
enum ImageDownsampler {
    /// Largest artwork drawn anywhere (the Large floating player) at 2x.
    static let artworkPixels = 640
    /// Playing Next rows.
    static let queuePixels = 96

    static func image(from data: Data, maxPixels: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return thumbnail(from: source, maxPixels: maxPixels)
    }

    static func image(atPath path: String, maxPixels: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return thumbnail(from: source, maxPixels: maxPixels)
    }

    /// Reads the original pixel dimensions and decodes a display-sized
    /// thumbnail from a single `CGImageSource` so image cards pay one file open
    /// and header parse instead of two.
    static func imageAndPixelSize(atPath path: String, maxPixels: Int) -> (image: NSImage?, pixelSize: (width: Int, height: Int)?) {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return (nil, nil)
        }
        let pixelSize: (width: Int, height: Int)? = {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
            return (width, height)
        }()
        return (thumbnail(from: source, maxPixels: maxPixels), pixelSize)
    }

    private static func thumbnail(from source: CGImageSource, maxPixels: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    /// Off the main thread.
    static func load(path: String, maxPixels: Int) async -> NSImage? {
        await StructuredOffMain.immediate(priority: .utility) { image(atPath: path, maxPixels: maxPixels) }
    }

    static func load(data: Data, maxPixels: Int) async -> NSImage? {
        await StructuredOffMain.immediate(priority: .utility) { image(from: data, maxPixels: maxPixels) }
    }
}
