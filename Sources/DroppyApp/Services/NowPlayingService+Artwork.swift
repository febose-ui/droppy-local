import AppKit
import Foundation
import SwiftUI

/// Main-track artwork: fetching, downsampling and tinting. The decoded image
/// is the single largest object this service holds — worst case 640 x 640 x 4
/// bytes = ~1.56 MiB once the ImageIO thumbnailer has run, against 8-36 MB
/// for the original-resolution decode it replaces.
extension NowPlayingService {
    nonisolated static let maxArtworkBytes = 16 * 1024 * 1024

    nonisolated static func isAllowedArtworkURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return url.host?.isEmpty == false
    }

    func updateArtwork(_ image: NSImage?) {
        artwork = image
        artworkTint = image.map { Color(nsColor: $0.droppyAverageColor) }
    }

    /// Spotify exposes an artwork URL. Music exposes raw image data, which is written to a temp file.
    func loadArtwork(app: String, key: String) {
        artworkTask?.cancel()
        artworkTask = nil
        if app == "Spotify" {
            execute("tell application \"Spotify\" to return artwork url of current track", reportsErrors: false) { [weak self] urlString in
                guard let self, self.artworkKey == key,
                      let urlString, let url = URL(string: urlString),
                      Self.isAllowedArtworkURL(url) else { return }
                self.artworkTask?.cancel()
                self.artworkTask = Task { @MainActor [weak self] in
                    let request = URLRequest(url: url, timeoutInterval: 10)
                    guard let result = try? await URLSession.shared.data(for: request),
                          !Task.isCancelled,
                          let http = result.1 as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode),
                          result.0.count <= Self.maxArtworkBytes,
                          let image = await ImageDownsampler.load(data: result.0, maxPixels: ImageDownsampler.artworkPixels),
                          !Task.isCancelled,
                          let self,
                          self.artworkKey == key else { return }
                    self.artworkTask = nil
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
                self.artworkTask?.cancel()
                self.artworkTask = Task { @MainActor [weak self] in
                    let image = await ImageDownsampler.load(path: path, maxPixels: ImageDownsampler.artworkPixels)
                    try? FileManager.default.removeItem(atPath: path)
                    guard !Task.isCancelled, let self, self.artworkKey == key else { return }
                    self.artworkTask = nil
                    self.updateArtwork(image)
                }
            }
        }
    }
}
