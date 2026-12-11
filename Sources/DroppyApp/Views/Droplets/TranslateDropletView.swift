import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// The fields and the macOS-15 session are separate: on macOS 14 the session
/// wrapper below never materialises, so no Translation type is touched, and
/// the button falls back to `service.translate()` which reports the honest
/// "Coming later" reason.
struct TranslateDropletView: View {
    @ObservedObject var service: TranslateService

    var body: some View {
        #if canImport(Translation)
        if #available(macOS 15, *) {
            TranslateSessionFields(service: service)
        } else {
            TranslateFields(service: service) {
                Task { await service.translate() }
            }
        }
        #else
        TranslateFields(service: service) {
            Task { await service.translate() }
        }
        #endif
    }
}

/// Pickers, editor, button and output — shared by both OS paths. The button's
/// action is injected so macOS 15 routes it through a real session.
private struct TranslateFields: View {
    @ObservedObject var service: TranslateService
    let onTranslate: () -> Void

    private var languages: [String] { TranslateDroplet.supportedLanguages }

    private var canTranslate: Bool {
        TranslateDroplet.isValidPair(from: service.sourceLanguage, to: service.targetLanguage)
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Translate"),
            symbol: "character.bubble.fill",
            subtitle: service.isAvailableHere
                ? L10n.s("On-device translation")
                : service.availabilityLabel
        ) {
            VStack(alignment: .leading, spacing: 8) {
                languageRow

                DropletField(minHeight: 56) {
                    TextEditor(text: $service.inputText)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.text)
                        .scrollContentBackground(.hidden)
                        .frame(height: 56)
                        .accessibilityLabel(Text(L10n.s("Text")))
                }

                DropletActionBar {
                    DropletActionButton(
                        title: L10n.s("Translate"),
                        symbol: "character.bubble",
                        role: .primary,
                        isEnabled: canTranslate,
                        action: onTranslate
                    )
                }

                if !service.statusText.isEmpty {
                    DropletStatusLine(
                        text: service.statusText,
                        tone: .warning,
                        symbol: "exclamationmark.circle"
                    )
                } else if !service.outputText.isEmpty {
                    DropletInset {
                        Text(service.outputText)
                            .font(DroppyUI.emphasisFont(.semibold))
                            .foregroundStyle(DroppyUI.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityLabel(Text(L10n.s("Value")))
                    }
                }
            }
        }
    }

    private var languageRow: some View {
        DropletInset(padding: 8) {
            HStack(spacing: 8) {
                Picker(L10n.s("From"), selection: $service.sourceLanguage) {
                    ForEach(languages, id: \.self) { code in
                        Text(TranslateDroplet.displayName(for: code)).tag(code)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(L10n.s("From")))

                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .accessibilityHidden(true)

                Picker(L10n.s("To"), selection: $service.targetLanguage) {
                    ForEach(languages, id: \.self) { code in
                        Text(TranslateDroplet.displayName(for: code)).tag(code)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(L10n.s("To")))
            }
        }
    }
}

#if canImport(Translation)
/// The production path on macOS 15+: `.translationTask` hands a real
/// `TranslationSession` to the service, which can download a supported pair
/// through the system's own UI. A changed pair rebuilds the configuration so
/// the session always matches the pickers.
@available(macOS 15, *)
private struct TranslateSessionFields: View {
    @ObservedObject var service: TranslateService
    @State private var configuration: TranslationSession.Configuration?

    var body: some View {
        TranslateFields(service: service, onTranslate: requestTranslation)
            .translationTask(configuration) { session in
                await service.translate(with: session)
            }
            .onChange(of: service.sourceLanguage) { _, _ in configuration = nil }
            .onChange(of: service.targetLanguage) { _, _ in configuration = nil }
    }

    private func requestTranslation() {
        if configuration == nil {
            configuration = TranslationSession.Configuration(
                source: Locale.Language(identifier: service.sourceLanguage),
                target: Locale.Language(identifier: service.targetLanguage))
        } else {
            configuration?.invalidate()
        }
    }
}
#endif
