import AppKit
import ImageIO
import SwiftUI

/// The card's artwork, decoded off the main thread at the size the card draws
/// it. `NSImage(contentsOfFile:)` in the card body decoded whole screenshots
/// (tens of megabytes per card) during rendering; ImageIO's thumbnailer never
/// decodes the full bitmap, and the source's true pixel size is read without
/// decoding at all so the footer still describes the original.
enum ClipArtwork {
    /// A grid card is about 140pt wide; this covers 3x with headroom.
    /// Decoding larger thumbnails defeats the bounded cache: a handful of
    /// 1280px cards already exceeds the memory budget, so ordinary scrolling
    /// evicts and decodes the same files again.
    static let cardPixels = 448

    struct Art {
        let image: NSImage?
        let pixelSize: (width: Int, height: Int)?
    }

    static func loadSync(path: String) -> Art {
        guard !path.isEmpty else { return Art(image: nil, pixelSize: nil) }
        let loaded = ImageDownsampler.imageAndPixelSize(atPath: path, maxPixels: cardPixels)
        return Art(image: loaded.image, pixelSize: loaded.pixelSize)
    }

    static func load(path: String) async -> Art {
        guard !path.isEmpty else { return Art(image: nil, pixelSize: nil) }
        return await StructuredOffMain.immediate(priority: .utility) {
            loadSync(path: path)
        }
    }

    /// ImageIO properties only; no pixel decode. Runs off the main thread.
    static func pixelSize(atPath path: String) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }
}

/// Owns one card's artwork state so the decode never runs in a SwiftUI body.
/// A path change (a different clip at the same grid slot) restarts the load;
/// a cancelled load (the card scrolled away or moved) publishes nothing.
struct ClipCardArt<Content: View>: View {
    let path: String
    @State var art: ClipArtwork.Art
    let content: (ClipArtwork.Art) -> Content

    init(path: String, content: @escaping (ClipArtwork.Art) -> Content) {
        self.path = path
        self.content = content
        _art = State(initialValue: Self.seededArt(path: path))
    }

    static func seededArt(path: String) -> ClipArtwork.Art {
        ClipArtworkMemo.art(for: path) ?? ClipArtwork.Art(image: nil, pixelSize: nil)
    }

    var body: some View {
        content(art)
            .task(id: path) {
                let loaded = await ClipThumbnailStore.shared.load(path: path)
                guard !Task.isCancelled else { return }
                ClipArtworkMemo.remember(loaded, for: path)
                art = loaded
            }
    }
}
