import SwiftUI

/// A local script that scrolls at a chosen words-per-minute rate. The script
/// is pasted or opened from a plain text file; nothing leaves the Mac.
struct TeleprompterView: View {
    @ObservedObject private var service = TeleprompterDroplet.shared
    @State private var draft = ""

    private var headerStatus: DropletStatus {
        service.isPlaying
            ? DropletStatus(L10n.s("Playing"), tone: .active)
            : DropletStatus(L10n.s("Paused"))
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Teleprompter"),
            symbol: "text.alignleft",
            subtitle: service.loadedFileName ?? L10n.s("Paste a script or open a text file"),
            status: headerStatus
        ) {
            VStack(alignment: .leading, spacing: 10) {
                speedRow
                scriptStage

                DropletActionBar(spacing: 6) {
                    DropletActionButton(
                        title: service.isPlaying ? L10n.s("Pause") : L10n.s("Play"),
                        symbol: service.isPlaying ? "pause.fill" : "play.fill",
                        role: .primary
                    ) {
                        service.toggle()
                    }
                    DropletActionButton(
                        title: L10n.s("Reset"),
                        symbol: "backward.end.fill"
                    ) {
                        service.reset()
                    }
                    DropletActionButton(
                        title: L10n.s("Open file"),
                        symbol: "folder"
                    ) {
                        service.openTextFile()
                    }
                }

                if let message = service.message {
                    DropletStatusLine(
                        text: message,
                        tone: .warning,
                        symbol: "exclamationmark.circle"
                    )
                }

                composeRow
            }
        }
        .onAppear { service.settingsChanged() }
    }

    private var speedRow: some View {
        DropletInset {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.s("Speed"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                    Spacer()
                    Text(L10n.f("%lld words/min", service.wordsPerMinute))
                        .font(DroppyUI.number(11))
                        .foregroundStyle(DroppyUI.text)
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
                .accessibilityLabel(Text(L10n.s("Speed")))
                .accessibilityValue(Text(L10n.f("%lld words/min", service.wordsPerMinute)))
            }
        }
    }

    private var scriptStage: some View {
        DropletInset(padding: 10) {
            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    if service.text.isEmpty {
                        DropletMessage(
                            symbol: "text.alignleft",
                            title: L10n.s("Paste or open a script below, then press Play.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        }
    }

    private var composeRow: some View {
        HStack(alignment: .bottom, spacing: DroppyUI.Space.s) {
            DropletField(minHeight: 44) {
                TextField(
                    "",
                    text: $draft,
                    prompt: Text(L10n.s("Paste a script here")).foregroundStyle(.white.opacity(0.35)),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.text)
                .lineLimit(2...4)
                .accessibilityLabel(Text(L10n.s("Paste a script here")))
            }

            DropletActionButton(
                title: L10n.s("Load"),
                role: .secondary,
                expands: false,
                isEnabled: !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ) {
                service.load(text: draft)
                draft = ""
            }
        }
    }
}
