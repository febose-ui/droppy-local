import Carbon.HIToolbox
import Foundation

/// Push-to-talk for Voice Transcribe: hold ⌃⌥T, speak, let go and the
/// recording stops. `startRecording()` still refuses unless the droplet is on
/// and Speech is authorized, so this trigger can live anywhere — it only runs
/// when the service says yes.
@MainActor
final class VoiceTranscribeTrigger {
    static let shared = VoiceTranscribeTrigger()

    /// Push-to-talk chord. ⌃⌥T keeps it clear of per-app ⌘T ("new tab").
    static let talkChord = KeyCombo(keyCode: kVK_ANSI_T, modifiers: controlKey | optionKey)

    private var token: UInt32?
    private(set) var isArmed = false

    func refresh() {
        let wanted = VoiceTranscribeService.shared.isEnabled && DropletTriggerGate.registrationAllowed
        guard wanted != isArmed else { return }
        if wanted {
            isArmed = true
            token = DropletHotKeyCenter.shared.register(
                keyCode: Self.talkChord.keyCode,
                modifiers: Self.talkChord.modifiers,
                onPress: { VoiceTranscribeService.shared.startRecording() },
                onRelease: { VoiceTranscribeService.shared.stopRecording() })
            if token == nil { isArmed = false }
        } else {
            stop()
        }
    }

    func stop() {
        isArmed = false
        if let token { DropletHotKeyCenter.shared.unregister(token) }
        token = nil
    }
}
