import AppKit
import Foundation
import SwiftUI

/// Main-track artwork: fetching, downsampling and tinting. The decoded image
/// is the single largest object this service holds — worst case 640 x 640 x 4
/// bytes = ~1.56 MiB once the ImageIO thumbnailer has run, against 8-36 MB
/// for the original-resolution decode it replaces.
extension NowPlayingService {
    func updateArtwork(_ image: NSImage?) {
        artwork = image
        artworkTint = image.map { Color(nsColor: $0.droppyAverageColor) }
    }

    /// Spotify exposes an artwork URL. Music exposes raw image data, which is written to a temp file.
    func loadArtwork(app: String, key: String) {
        if app == "Spotify" {
            execute("tell application \"Spotify\" to return artwork url of current track", reportsErrors: false) { [weak self] urlString in
                guard let self, self.artworkKey == key, let urlString, let url = URL(string: urlString) else { return }
                Task { @MainActor in
                    guard let result = try? await URLSession.shared.data(from: url),
                          let image = await ImageDownsampler.load(data: result.0, maxPixels: ImageDownsampler.artworkPixels),
                          self.artworkKey == key else { return }
                    self.updateArtwork(image)
                }
            }
        } else {
            let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("droppy-artwork-\(UUID().uuidString).bin")
            let script = """
            tell application "Music"
                set d to raw data of artwork 1 of current track
                set fh to open for access POSIX file "\(path)" with write permission
                set eof of fh to 0
                write d to fh
                close access fh
                return "ok"
            end tell
            """
            execute(script, reportsErrors: false) { [weak self] result in
                guard let self, result == "ok", self.artworkKey == key else {
                    try? FileManager.default.removeItem(atPath: path)
                    return
                }
                Task { @MainActor in
                    let image = await ImageDownsampler.load(path: path, maxPixels: ImageDownsampler.artworkPixels)
                    try? FileManager.default.removeItem(atPath: path)
                    guard self.artworkKey == key else { return }
                    self.updateArtwork(image)
                }
            }
        }
    }
}
