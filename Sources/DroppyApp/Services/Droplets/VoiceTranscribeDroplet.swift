import AVFoundation
import Foundation
import Speech

// MARK: - Pure availability copy

enum SpeechAvailability: String, CaseIterable, Sendable {
    case onDeviceReady
    case needsPermission
    case denied
    case restricted
    case unavailable
}

/// Honest labels, kept pure so the store can show a reason without asking for
/// a real permission or constructing a recognizer.
enum VoiceTranscribe {
    static func label(_ availability: SpeechAvailability) -> String {
        switch availability {
        case .onDeviceReady: L10n.s("On-device dictation is ready.")
        case .needsPermission: L10n.s("Turn on Speech Recognition when you enable this droplet.")
        case .denied: L10n.s("Speech Recognition is off for Droppy. Turn it on in System Settings.")
        case .restricted: L10n.s("Speech Recognition is restricted on this Mac.")
        case .unavailable: L10n.s("On-device dictation isn't available on this Mac. Audio is never sent to Apple by this droplet.")
        }
    }
}

// MARK: - Running service

@MainActor
final class VoiceTranscribeService: NSObject, ObservableObject, DropletStartable {
    static let shared = VoiceTranscribeService()

    @Published private(set) var transcript = ""
    @Published private(set) var isRecording = false
    @Published private(set) var availability: SpeechAvailability = .needsPermission

    let defaults: UserDefaults
    private var recognizer: SFSpeechRecognizer?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        super.init()
    }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.voiceTranscribe) }
    var statusText: String { VoiceTranscribe.label(availability) }

    func start() {
        refreshAvailability()
        VoiceTranscribeTrigger.shared.refresh()
    }

    func stop() {
        stopRecording()
        VoiceTranscribeTrigger.shared.stop()
    }

    func settingsChanged() {
        refreshAvailability()
        if !isEnabled { stopRecording() }
        VoiceTranscribeTrigger.shared.refresh()
    }

    private func refreshAvailability() {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        self.recognizer = recognizer
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            availability = .unavailable
            return
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: availability = .onDeviceReady
        case .notDetermined: availability = .needsPermission
        case .denied: availability = .denied
        case .restricted: availability = .restricted
        @unknown default: availability = .unavailable
        }
    }

    /// Call only from the owner's enable action.
    static func requestPermission(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { granted in
            onMain { completion(granted == .authorized) }
        }
    }

    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    func startRecording() {
        guard isEnabled, availability == .onDeviceReady, let recognizer else { return }
        stopRecording()
        transcript = ""

        let recognizerRequest = SFSpeechAudioBufferRecognitionRequest()
        recognizerRequest.requiresOnDeviceRecognition = true
        recognizerRequest.shouldReportPartialResults = true
        request = recognizerRequest

        let audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            stopRecording()
            availability = .unavailable
            return
        }
        engine = audioEngine
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            recognizerRequest.append(buffer)
        }
        do {
            try audioEngine.start()
            isRecording = true
            task = recognizer.recognitionTask(with: recognizerRequest) { [weak self] result, error in
                onMain {
                    guard let self else { return }
                    if let result { self.transcript = result.bestTranscription.formattedString }
                    if error != nil || result?.isFinal == true { self.stopRecording() }
                }
            }
        } catch {
            stopRecording()
            availability = .unavailable
        }
    }

    func stopRecording() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        isRecording = false
    }
}
