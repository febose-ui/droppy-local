import SwiftUI

/// A local script that scrolls at a chosen words-per-minute rate. The script
/// is pasted or opened from a plain text file; nothing leaves the Mac.
struct TeleprompterView: View {
    @ObservedObject private var service = TeleprompterDroplet.shared
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Teleprompter")).font(DroppyUI.display(15)).foregroundStyle(DroppyUI.text)
                    Text(service.loadedFileName ?? L10n.s("Paste a script or open a text file"))
                        .font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(L10n.s("Open file")) { service.openTextFile() }
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                    .padding(.horizontal, DroppyUI.Space.m).frame(height: 26)
                    .background(DroppyUI.card, in: Capsule(style: .continuous))
                    .buttonStyle(DroppyPressStyle())
            }

            speedRow

            scriptStage

            HStack(spacing: DroppyUI.Space.s) {
                Button { service.toggle() } label: {
                    Label(
                        service.isPlaying ? L10n.s("Pause") : L10n.s("Play"),
                        systemImage: service.isPlaying ? "pause.fill" : "play.fill"
                    )
                    .font(DroppyUI.bodyFont(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(DroppyPressStyle())
                .frame(height: 30)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))

                Button { service.reset() } label: {
                    Label(L10n.s("Reset"), systemImage: "backward.end.fill")
                        .font(DroppyUI.bodyFont(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DroppyPressStyle())
                .frame(height: 30)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
            }
            .foregroundStyle(DroppyUI.text)

            if let message = service.message {
                Text(message).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.amber)
            }

            composeRow
        }
        .padding(DroppyUI.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            service.settingsChanged()
            service.setUIVisible(true)
        }
        .onDisappear { service.setUIVisible(false) }
    }

    private var speedRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.s("Speed")).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
                Spacer()
                Text(L10n.f("%lld words/min", service.wordsPerMinute))
                    .font(DroppyUI.number(11)).foregroundStyle(DroppyUI.text)
            }
            Slider(
                value: Binding(
                    get: { Double(service.wordsPerMinute) },
                    set: { value in
                        service.wordsPerMinute = TeleprompterMath.clampedWPM(value)
                        service.persistSpeed()
                    }
                ),
                in: Double(TeleprompterMath.minimumWPM)...Double(TeleprompterMath.maximumWPM),
                step: 10
            )
            .tint(DroppyUI.accent)
        }
        .padding(DroppyUI.Space.m)
        .notchSurface()
    }

    private var scriptStage: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                if service.text.isEmpty {
                    Text(L10n.s("Paste or open a script below, then press Play."))
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    Text(service.text)
                        .font(DroppyUI.font(20))
                        .foregroundStyle(DroppyUI.text)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .offset(y: -CGFloat(service.offset) + 12)
                }
            }
            .frame(width: proxy.size.width, alignment: .topLeading)
        }
        .frame(height: 180)
        .clipped()
        .padding(DroppyUI.Space.m)
        .notchSurface()
    }

    private var composeRow: some View {
        HStack(alignment: .bottom, spacing: DroppyUI.Space.s) {
            TextField("", text: $draft, prompt: Text(L10n.s("Paste a script here")).foregroundStyle(DroppyUI.whiteForeground(0.35)), axis: .vertical)
                .textFieldStyle(.plain)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.text)
                .lineLimit(2...4)
                .padding(9)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))

            Button(L10n.s("Load")) {
                service.load(text: draft)
                draft = ""
            }
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(DroppyUI.text)
            .frame(height: 34)
            .padding(.horizontal, DroppyUI.Space.m)
            .background(DroppyUI.card, in: Capsule(style: .continuous))
            .buttonStyle(DroppyPressStyle())
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
