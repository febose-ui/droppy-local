import SwiftUI

struct EmojiPickerView: View {
    @ObservedObject var service: EmojiPickerService
    @State private var query = ""
    @State private var tone: SkinTone?
    @State private var copied: String?

    private var results: [EmojiEntry] { EmojiCatalog.search(query) }

    var body: some View {
        DropletHostView(title: L10n.s("Emoji Picker"), symbol: "face.smiling.fill", subtitle: L10n.s("Local catalog · no downloads")) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                    TextField(L10n.s("Search emoji"), text: $query)
                        .textFieldStyle(.plain)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.text)
                }
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack(spacing: 5) {
                    Button { tone = nil } label: {
                        Text(L10n.s("Default")).font(DroppyUI.captionFont(.semibold))
                    }
                    ForEach(SkinTone.allCases, id: \.self) { skin in
                        Button { tone = skin } label: {
                            Text(skin.modifier)
                                .font(DroppyUI.titleFont())
                                .opacity(tone == skin ? 1 : 0.65)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .buttonStyle(DroppyPressStyle())

                if results.isEmpty {
                    Text(L10n.f("No emoji match “%@”.", query))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 8)
                    ScrollView(.vertical) {
                        LazyVGrid(columns: columns, spacing: 5) {
                            ForEach(results) { entry in
                                Button { copy(entry) } label: {
                                    Text(tone.map { EmojiCatalog.applying($0, to: entry) } ?? entry.emoji)
                                        .font(DroppyUI.font(20))
                                        .frame(maxWidth: .infinity, minHeight: 32)
                                        .background(Color.white.opacity(0.05),
                                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(DroppyPressStyle())
                                .help(entry.name)
                            }
                        }
                    }
                    .frame(height: 120)
                }

                if let copied {
                    Text(L10n.f("Copied %@", copied))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.mint)
                }
            }
        }
    }

    private func copy(_ entry: EmojiEntry) {
        let glyph = tone.map { EmojiCatalog.applying($0, to: entry) } ?? entry.emoji
        if service.copy(entry, tone: tone) { copied = glyph }
    }
}
