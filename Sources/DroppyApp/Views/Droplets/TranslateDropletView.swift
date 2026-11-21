import SwiftUI

struct TranslateDropletView: View {
    @ObservedObject var service: TranslateService

    private var languages: [String] { TranslateDroplet.supportedLanguages }

    var body: some View {
        DropletHostView(title: "Translate", symbol: "character.bubble.fill",
                        subtitle: service.isAvailableHere ? "On-device translation" : "On-device translation") {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Picker("From", selection: $service.sourceLanguage) {
                        ForEach(languages, id: \.self) { Text(TranslateDroplet.displayName(for: $0)).tag($0) }
                    }
                    .labelsHidden()
                    Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(DroppyUI.textTertiary)
                    Picker("To", selection: $service.targetLanguage) {
                        ForEach(languages, id: \.self) { Text(TranslateDroplet.displayName(for: $0)).tag($0) }
                    }
                    .labelsHidden()
                }

                TextEditor(text: $service.inputText)
                    .font(DroppyUI.font(11))
                    .foregroundStyle(DroppyUI.text)
                    .frame(height: 56)
                    .padding(6)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack {
                    Button { Task { await service.translate() } } label: {
                        Text("Translate").font(DroppyUI.font(11, .semibold))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .disabled(!TranslateDroplet.isValidPair(from: service.sourceLanguage, to: service.targetLanguage))
                    Spacer(minLength: 0)
                }

                if !service.statusText.isEmpty {
                    Text(service.statusText)
                        .font(DroppyUI.font(10))
                        .foregroundStyle(DroppyUI.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if !service.outputText.isEmpty {
                    Text(service.outputText)
                        .font(DroppyUI.font(12, .semibold))
                        .foregroundStyle(DroppyUI.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
