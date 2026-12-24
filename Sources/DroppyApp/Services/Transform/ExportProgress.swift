import AVFoundation
import Foundation

/// `AVAssetExportSession` exposes no progress callback, so a transform's
/// determinate bar comes from polling `.progress` while `export()` is
/// awaited. The property is a plain Float read that Apple documents as
/// current throughout an export.
extension AVAssetExportSession {
    /// Awaits `export()` and reports sampled fractions while it runs.
    /// `.finished` is sent only when the export actually completed.
    func exportReportingProgress(_ report: TransformProgressHandler?) async {
        guard let report else {
            await export()
            return
        }
        let box = UncheckedSendableBox(self)
        // Local progress poller is bounded by the awaited export and cancelled immediately after it; detachment keeps AVFoundation property reads off the caller actor.
        let poller = Task.detached(priority: .utility) {
            var last = Float(-1)
            while !Task.isCancelled {
                let raw = box.value.progress
                let fraction = raw.isFinite ? min(1, max(0, raw)) : 0
                if fraction != last {
                    last = fraction
                    report(TransformProgress(fraction: Double(fraction)))
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
        await withTaskCancellationHandler {
            await export()
        } onCancel: {
            box.value.cancelExport()
        }
        poller.cancel()
        if status == .completed { report(.finished) }
    }
}

/// Carries the session into the polling task; reading `.progress` on a live
/// session from another task is the documented way to drive progress UI.
