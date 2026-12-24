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
        // Exact tenths — a floating `stride` accumulates error and can drop
        // the 0.1 floor.
        (1...9).reversed().map { Double($0) / 10 }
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

    /// The preset name shown in the result note — a user-facing word, never
    /// the raw `AVAssetExportPreset*` constant.
    static func presetLabel(_ preset: String) -> String {
        switch preset {
        case AVAssetExportPresetLowQuality: L10n.s("Low quality")
        case AVAssetExportPresetMediumQuality: L10n.s("Medium quality")
        default: L10n.s("High quality")
        }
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
    static func compressImage(_ url: URL, to targetBytes: Int, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        try await StructuredOffMain.immediate(priority: .userInitiated) {
            progress?(.started)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = ImageTransform.uprightImage(from: source) else {
                throw TransformError.unreadableInput(url.lastPathComponent)
            }
            let quality = bestQuality(targetBytes: targetBytes) { candidate in
                jpegData(image, quality: candidate)?.count ?? Int.max
            }
            guard let data = jpegData(image, quality: quality) else { throw TransformError.exportFailed }
            let output = TransformOutputNaming.uniqueFile(stem: url.deletingPathExtension().lastPathComponent, extension: "jpg", in: folder ?? url.deletingLastPathComponent())
            try data.write(to: output)
            progress?(.finished)
            return TransformResult.single(output, note: L10n.f("JPEG quality %lld%%", Int(quality * 100)))
        }
    }

    @discardableResult
    static func compressVideo(_ url: URL, to targetBytes: Int, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        let asset = AVURLAsset(url: url)
        let duration = try? await asset.load(.duration).seconds
        let bitrate = targetBitrate(targetBytes: targetBytes, durationSeconds: duration ?? 0)
        let preset = preset(forBitrate: bitrate)
        let output = TransformOutputNaming.uniqueFile(stem: url.deletingPathExtension().lastPathComponent, extension: "mp4", in: folder ?? url.deletingLastPathComponent())
        try Task.checkCancellation()
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw TransformError.exportFailed
        }
        session.outputURL = output
        session.outputFileType = .mp4
        await session.exportReportingProgress(progress)
        if session.status == .cancelled || Task.isCancelled {
            try? FileManager.default.removeItem(at: output)
            throw CancellationError()
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw TransformError.exportFailed
        }
        return TransformResult.single(output, note: L10n.f("%@ · ~%.1f Mbps", presetLabel(preset), Double(bitrate) / 1_000_000))
    }
}
