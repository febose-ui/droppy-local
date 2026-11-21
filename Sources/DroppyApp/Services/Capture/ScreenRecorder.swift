import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

// MARK: - Pure helpers

/// A trim is a straight cut to a time range, never a re-encode-with-transitions
/// effect. Times are seconds from the start of the recording.
public enum RecordingRange {
    case full
    case trimmed(start: TimeInterval, end: TimeInterval)
}

public enum CaptureTime {
    /// Clamps a requested range into `[0, duration]`. Returns nil when the
    /// duration is unknown or the surviving range is too short to be useful.
    public static func clampedRange(start: TimeInterval, end: TimeInterval,
                                    duration: TimeInterval,
                                    minimumLength: TimeInterval = 0.1) -> (start: TimeInterval, end: TimeInterval)? {
        guard duration.isFinite, duration > 0, start.isFinite, end.isFinite else { return nil }
        let lower = max(0, min(start, duration))
        let upper = max(0, min(end, duration))
        guard upper - lower >= minimumLength else { return nil }
        return (lower, upper)
    }

    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

public enum RecordingNaming {
    public static func outputURL(baseName: String = "Droppy Recording", ext: String = "mp4",
                                 in folder: URL? = nil) -> URL {
        CaptureNaming.uniqueDestination(baseName: baseName, ext: ext, in: folder)
    }

    public static func outputURL(baseName: String, ext: String, in folder: URL?,
                                 exists: (URL) -> Bool) -> URL {
        CaptureNaming.uniqueDestination(baseName: baseName, ext: ext, in: folder, exists: exists)
    }
}

public enum RecordingState {
    case idle
    case requesting
    case recording
    case finishing
    case denied(String)
    case done(URL)
    case failed(String)
}

// MARK: - Stream output

/// ScreenCaptureKit delivers buffers on its own queue. Forward them to the
/// main actor through `onMain` instead of assuming isolation off the main
/// thread. The writer itself is only ever touched on the main actor.
private final class RecorderStreamOutput: NSObject, SCStreamOutput {
    weak var owner: ScreenRecorder?

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, let owner else { return }
        onMain {
            guard case .recording = owner.state else { return }
            owner.append(sampleBuffer)
        }
    }
}

// MARK: - Recorder

/// Records a display or a window to MP4 using ScreenCaptureKit sample buffers
/// and AVAssetWriter. Permission is requested only inside `start`, which the UI
/// calls from the owner's Start button — never at launch or on a toggle.
@MainActor
public final class ScreenRecorder: ObservableObject {
    public static let shared = ScreenRecorder()

    @Published public private(set) var state: RecordingState = .idle
    @Published public private(set) var elapsed: TimeInterval = 0
    @Published public private(set) var finalURL: URL?

    /// Stated plainly in the panel: no hidden background capture, and trimming
    /// is a cut rather than a cross-fade. A denied permission stops the action
    /// instead of pretending a recording exists.
    nonisolated public static let capabilityNote = "Screen Recording is requested only when you press Start. Nothing is captured until then. Trimming cuts the clip to the chosen seconds; there is no cross-fade or audio editing in this build."

    private var stream: SCStream?
    private var output: RecorderStreamOutput?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var startedSession = false
    private var startedAt: Date?
    private var tickTask: Task<Void, Never>?
    private var range: RecordingRange = .full
    private var liveURL: URL?

    private init() {}

    // MARK: Start

    public func start(displayID: CGDirectDisplayID, range: RecordingRange = .full) async {
        guard await CaptureService.shared.requestPermissionAndLoadSources() else {
            state = .denied(CaptureMessages.denied)
            return
        }
        guard let native = CaptureService.shared.nativeContent,
              let display = native.displays.first(where: { $0.displayID == displayID }) else {
            state = .failed("That display is no longer available.")
            return
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        await startStream(filter: filter, width: display.width, height: display.height, range: range)
    }

    public func start(windowID: CGWindowID, range: RecordingRange = .full) async {
        guard await CaptureService.shared.requestPermissionAndLoadSources() else {
            state = .denied(CaptureMessages.denied)
            return
        }
        guard let native = CaptureService.shared.nativeContent,
              let window = native.windows.first(where: { $0.windowID == windowID }) else {
            state = .failed("That window is no longer available.")
            return
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        await startStream(filter: filter, width: Int(window.frame.width), height: Int(window.frame.height), range: range)
    }

    private func startStream(filter: SCContentFilter, width: Int, height: Int, range: RecordingRange) async {
        guard width > 0, height > 0 else {
            state = .failed("The selected source has no usable size.")
            return
        }
        let url = RecordingNaming.outputURL()
        guard let writer = try? AVAssetWriter(url: url, fileType: .mp4) else {
            state = .failed("Couldn't prepare a recording file.")
            return
        }
        let compression: [String: Any] = [AVVideoAverageBitRateKey: 8_000_000]
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            state = .failed("The video encoder isn't available.")
            return
        }
        writer.add(input)

        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)

        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        let output = RecorderStreamOutput()
        output.owner = self
        do {
            try stream.addStreamOutput(output, type: .screen,
                                       sampleHandlerQueue: DispatchQueue(label: "droppy.capture.video"))
            try await stream.startCapture()
        } catch {
            state = .failed("Couldn't start recording: \(error.localizedDescription)")
            return
        }

        self.stream = stream
        self.output = output
        self.writer = writer
        self.videoInput = input
        self.liveURL = url
        self.range = range
        self.startedSession = false
        self.startedAt = Date()
        self.elapsed = 0
        self.state = .recording
        startTicking()
    }

    fileprivate func append(_ buffer: CMSampleBuffer) {
        guard case .recording = state, let writer, let input = videoInput,
              input.isReadyForMoreMediaData else { return }
        if writer.status == .failed {
            state = .failed(writer.error?.localizedDescription ?? "The encoder stopped.")
            return
        }
        if writer.status == .unknown {
            let stamp = CMSampleBufferGetPresentationTimeStamp(buffer)
            guard stamp.isValid, stamp.seconds >= 0 else { return }
            writer.startWriting()
            writer.startSession(atSourceTime: stamp)
            startedSession = true
        }
        guard writer.status == .writing, startedSession else { return }
        input.append(buffer)
    }

    // MARK: Stop and export

    public func stop() async {
        guard case .recording = state else { return }
        state = .finishing
        stopTicking()
        let duration = elapsed
        try? await stream?.stopCapture()
        stream = nil
        output = nil
        await finishWriter()

        guard let liveURL, FileManager.default.fileExists(atPath: liveURL.path) else {
            state = .failed("No frames were captured. Try again.")
            return
        }
        let final: URL
        switch range {
        case .full:
            final = liveURL
        case .trimmed(let start, let end):
            guard let clamped = CaptureTime.clampedRange(start: start, end: end, duration: duration) else {
                state = .failed("That trim range falls outside this recording.")
                return
            }
            let trimmed = RecordingNaming.outputURL(baseName: "Droppy Recording (trimmed)")
            guard await trim(source: liveURL, to: clamped, destination: trimmed) else {
                state = .failed("Couldn't trim the recording.")
                return
            }
            final = trimmed
        }
        finalURL = final
        state = .done(final)
    }

    /// Resets to idle so the next Start has a clean status and timer.
    public func reset() {
        stopTicking()
        finalURL = nil
        elapsed = 0
        state = .idle
    }

    private func finishWriter() async {
        guard let writer else { return }
        if writer.status == .writing {
            videoInput?.markAsFinished()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                writer.finishWriting { continuation.resume() }
            }
        }
        self.writer = nil
        self.videoInput = nil
        self.startedSession = false
    }

    private func trim(source: URL, to range: (start: TimeInterval, end: TimeInterval),
                      destination: URL) async -> Bool {
        let asset = AVURLAsset(url: source)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return false
        }
        export.outputURL = destination
        export.outputFileType = .mp4
        export.timeRange = CMTimeRange(
            start: CMTime(seconds: range.start, preferredTimescale: 600),
            duration: CMTime(seconds: range.end - range.start, preferredTimescale: 600)
        )
        await export.export()
        return export.status == .completed
    }

    // MARK: Timer

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, case .recording = self.state, let startedAt = self.startedAt else { return }
                self.elapsed = Date().timeIntervalSince(startedAt)
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
        startedAt = nil
    }
}
