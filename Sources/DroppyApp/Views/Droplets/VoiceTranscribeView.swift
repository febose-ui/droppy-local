import SwiftUI

/// Dictation surface for Voice Transcribe. The record button only runs when
/// the service allows it (`availability == .onDeviceReady`); everywhere else
/// the honest status line says why not. The push-to-talk chord is the same
/// trigger the service registers globally.
struct VoiceTranscribeView: View {
    @ObservedObject var service: VoiceTranscribeService

    var body: some View {
        DropletHostView(title: L10n.s("Voice Transcribe"), symbol: "waveform",
                        subtitle: L10n.s("On-device dictation")) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button { service.toggleRecording() } label: {
                        Image(systemName: service.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 36, height: 32)
                            .background(service.isRecording ? DroppyUI.test.opacity(0.85) : DroppyUI.accent.opacity(0.9),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(service.availability != .onDeviceReady && !service.isRecording)
                    .accessibilityLabel(service.isRecording ? L10n.s("Stop dictation") : L10n.s("Start dictation"))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(service.isRecording ? L10n.s("Listening…") : L10n.s("Tap to dictate"))
                            .font(DroppyUI.font(11, .semibold))
                            .foregroundStyle(DroppyUI.text)
                        Text(L10n.f("Hold %@ anywhere to dictate.", VoiceTranscribeTrigger.talkChord.display))
                            .font(DroppyUI.font(9.5))
                            .foregroundStyle(DroppyUI.textTertiary)
                    }
                    Spacer(minLength: 0)
                }

                ScrollView {
                    Text(service.transcript.isEmpty
                         ? L10n.s("Your words appear here as you speak.")
                         : service.transcript)
                        .font(DroppyUI.font(11.5))
                        .foregroundStyle(service.transcript.isEmpty ? DroppyUI.textTertiary : DroppyUI.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: 88)
                .notchSurface()

                Text(service.statusText)
                    .font(DroppyUI.font(10))
                    .foregroundStyle(service.availability == .onDeviceReady ? DroppyUI.textTertiary : DroppyUI.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { service.settingsChanged() }
    }
}
