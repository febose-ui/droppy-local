import AppKit
import SwiftUI

extension SnapshotRenderer {
    /// The Share and Transform sheets are presented over the island and had no
    /// snapshot coverage. Both render from fixed items in their own files.
    static func renderSheetScenes(scene: Scene) {
        render(
            ShareSheet(items: ShareSheet.fixtureItems(), onClose: {})
                .preferredColorScheme(snapshotColorScheme()),
            size: SharePanelController.contentSize(),
            to: scene.url.appendingPathComponent("share-sheet.png")
        )

        let fixture = scene.url.deletingLastPathComponent().appendingPathComponent("snapshot-support/transform-sheet-fixture.png")
        try? FileManager.default.createDirectory(at: fixture.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: fixture.path),
           let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0),
           let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: fixture)
        }
        render(
            TransformSheet(urls: [fixture], onClose: {})
                .preferredColorScheme(snapshotColorScheme()),
            size: CGSize(width: 480, height: 560),
            to: scene.url.appendingPathComponent("transform-sheet.png")
        )
    }
}
