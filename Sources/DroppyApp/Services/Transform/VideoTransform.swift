import AVFoundation
import CoreMedia
import Foundation

/// Video trimming. Time clamping is pure so the sheet can preview a valid
/// selection without touching an asset.
enum VideoTransform {
    /// Shortest slice we allow, in seconds.
    static let minimumLength = 0.2

    /// Clamps a start/end pair into a valid, in-bounds range. `duration` may
    /// be nil while a video is still loading, in which case only the lower
    /// bound and the minimum length are enforced.
    static func clampedRange(start: Double, end: Double, duration: Double?) -> (start: Double, end: Double) {
        let lower = max(0, start.isFinite ? start : 0)
        var upper = end.isFinite ? end : lower + minimumLength
        let knownDuration = duration.map { $0.isFinite && $0 > 0 ? $0 : nil } ?? nil

        if let total = knownDuration {
            upper = min(upper, total)
            if upper - lower < minimumLength {
                if total <= minimumLength { return (0, total) }
                let adjustedLower = max(0, min(lower, total - minimumLength))
                return (adjustedLower, adjustedLower + minimumLength)
            }
            return (lower, upper)
        }

        if upper - lower < minimumLength { upper = lower + minimumLength }
        return (lower, upper)
    }

    @discardableResult
    static func trim(_ url: URL, from start: Double, to end: Double, folder: URL?, progress: TransformProgressHandler? = nil) async throws -> TransformResult {
        let asset = AVURLAsset(url: url)
        let duration = try? await asset.load(.duration).seconds
        let range = clampedRange(start: start, end: end, duration: duration)
        let timeRange = CMTimeRange(
            start: CMTime(seconds: range.start, preferredTimescale: 600),
            duration: CMTime(seconds: range.end - range.start, preferredTimescale: 600)
        )
        let output = TransformOutputNaming.uniqueFile(stem: url.deletingPathExtension().lastPathComponent, extension: "mp4", in: folder ?? url.deletingLastPathComponent())
        try Task.checkCancellation()
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw TransformError.exportFailed
        }
        session.outputURL = output
        session.outputFileType = .mp4
        session.timeRange = timeRange
        await session.exportReportingProgress(progress)
        if session.status == .cancelled || Task.isCancelled {
            try? FileManager.default.removeItem(at: output)
            throw CancellationError()
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw TransformError.exportFailed
        }
        return TransformResult.single(
            output,
            note: L10n.f("%.1f s–%.1f s", range.start, range.end)
        )
    }
}
