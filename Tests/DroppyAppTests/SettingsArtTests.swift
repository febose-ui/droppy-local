import AppKit
import XCTest
@testable import DroppyApp

/// The generated Settings artwork is part of the app's visual identity. Its
/// renderer may be parallelised or spatially indexed for speed, but the pixels
/// must stay bit-for-bit identical.
@MainActor
final class SettingsArtTests: XCTestCase {
    private func fingerprint(_ image: NSImage) -> String {
        guard let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
              let bytes = rep.bitmapData else { return "missing" }
        var hash: UInt64 = 0xcbf29ce484222325
        for y in 0..<rep.pixelsHigh {
            let row = bytes.advanced(by: y * rep.bytesPerRow)
            for x in 0..<(rep.pixelsWide * 4) {
                hash ^= UInt64(row[x])
                hash &*= 0x100000001b3
            }
        }
        let raw = String(hash, radix: 16)
        return String(repeating: "0", count: max(0, 16 - raw.count)) + raw
    }

    func testGeneratedCloudArtPixelsStayBitExact() {
        let expectations: [((Int, Int, Int), String)] = [
            ((704, 190, 14), "9ed2ebef39bd786f"),  // Live Activities banner
            ((684, 188, 12), "f5b156f322ab82d5"),  // Clipboard banner
            ((73, 50, 11), "9fa56ee3f4cbdb9e"),    // compact visibility thumbnail
            ((104, 50, 13), "d0267961e5287bc6"),   // regular visibility thumbnail
        ]
        for ((width, height, seed), expected) in expectations {
            XCTAssertEqual(fingerprint(CloudArt.image(width: width, height: height, seed: seed)), expected,
                           "cloud art \(width)×\(height) seed \(seed) changed pixels")
        }
    }
}
