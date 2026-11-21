import AppKit
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image and video size reduction. The search and bitrate maths are pure so
/// they can be tested with fake sizes and no real media.
enum MediaCompress {
    /// Highest first: the first quality that fits is the best one.
    static func qualitySteps() -> [Double] {
        stride(from: 0.9, through: 0.1, by: -0.1).map { ($0 * 10).rounded() / 10 }
    }

    /// Picks the highest quality whose encoded size fits `targetBytes`.
    /// Falls back to the lowest tried quality when nothing fits.
    static func bestQuality(
        targetBytes: Int,
        qualities: [Double] = MediaCompress.qualitySteps(),
        sizeForQuality: (Double) -> Int
    ) -> Double {
        guard let lowest = qualities.last else { return 0.1 }
        for quality in qualities where sizeForQuality(quality) <= targetBytes {
            return quality
        }
        return lowest
    }

    /// Bits per second for a target file size. Capped to sane export limits.
    static func targetBitrate(targetBytes: Int, durationSeconds: Double) -> Int {
        guard durationSeconds.isFinite, durationSeconds > 0 else { return 100_000 }
        let raw = Double(max(0, targetBytes)) * 8 / durationSeconds
        return Int(min(20_000_000, max(100_000, raw)))
    }

    /// AVAssetExportSession has no arbitrary bitrate knob, so map the computed
    /// bitrate to its nearest quality preset.
    static func preset(forBitrate bitsPerSecond: Int) -> String {
        if bitsPerSecond < 800_000 { return AVAssetExportPresetLowQuality }
        if bitsPerSecond < 2_500_000 { return AVAssetExportPresetMediumQuality }
        return AVAssetExportPresetHighestQuality
    }

    // MARK: Real work

    private static func jpegData(_ image: CGImage, quality: Double) -> Data? {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer as Data
    }

    @discardableResult
    static func compressImage(_ url: URL, to targetBytes: Int, folder: URL?) async throws -> TransformResult {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw TransformError.unreadable
            }
            let quality = bestQuality(targetBytes: targetBytes) { candidate in
                jpegData(image, quality: candidate)?.count ?? Int.max
            }
            guard let data = jpegData(image, quality: quality) else { throw TransformError.exportFailed }
            let output = FileConverter.uniqueDestination(for: url, extension: "jpg", in: folder)
            try data.write(to: output)
            return TransformResult.single(output, note: "JPEG quality \(Int(quality * 100))%")
        }.value
    }

    @discardableResult
    static func compressVideo(_ url: URL, to targetBytes: Int, folder: URL?) async throws -> TransformResult {
        let asset = AVURLAsset(url: url)
        let duration = try? await asset.load(.duration).seconds
        let bitrate = targetBitrate(targetBytes: targetBytes, durationSeconds: duration ?? 0)
        let preset = preset(forBitrate: bitrate)
        let output = FileConverter.uniqueDestination(for: url, extension: "mp4", in: folder)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw TransformError.exportFailed
        }
        session.outputURL = output
        session.outputFileType = .mp4
        await session.export()
        guard session.status == .completed else { throw TransformError.exportFailed }
        return TransformResult.single(output, note: "\(preset) · ~\(bitrate / 1_000_000) Mbps")
    }
}
