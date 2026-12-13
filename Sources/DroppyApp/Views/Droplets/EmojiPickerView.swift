import SwiftUI

struct EmojiPickerView: View {
    @ObservedObject var service: EmojiPickerService
    @State private var query = ""
    @State private var tone: SkinTone?
    @State private var copied: String?

    private var results: [EmojiEntry] { EmojiCatalog.search(query) }

    var body: some View {
        DropletHostView(
            title: L10n.s("Emoji Picker"),
            symbol: "face.smiling.fill",
            subtitle: L10n.s("Local catalog · no downloads")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                DropletField(minHeight: 30) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .accessibilityHidden(true)
                        TextField(L10n.s("Search emoji"), text: $query)
                            .textFieldStyle(.plain)
                            .font(DroppyUI.bodyFont())
                            .frame(height: DroppyUI.scaled(14))
                            .foregroundStyle(DroppyUI.text)
                            .accessibilityLabel(Text(L10n.s("Search emoji")))
                    }
                }

                toneRow

                if results.isEmpty {
                    DropletMessage(
                        symbol: "magnifyingglass",
                        title: L10n.f("No emoji match “%@”.", query)
                    )
                } else {
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 8)
                    ScrollView(.vertical) {
                        LazyVGrid(columns: columns, spacing: 5) {
                            ForEach(results) { entry in
                                Button { copy(entry) } label: {
                                    Text(tone.map { EmojiCatalog.applying($0, to: entry) } ?? entry.emoji)
                                        .font(DroppyUI.font(20))
                                        .frame(maxWidth: .infinity, minHeight: 34)
                                        .background(
                                            .white.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        )
                                }
                                .buttonStyle(DroppyPressStyle())
                                .help(entry.name)
                                .accessibilityLabel(Text(entry.name))
                                .accessibilityHint(Text(L10n.s("Copy")))
                            }
                        }
                    }
                    .frame(height: 168)
                }

                if let copied {
                    DropletStatusLine(
                        text: L10n.f("Copied %@", copied),
                        tone: .success,
                        symbol: "checkmark.circle.fill"
                    )
                }
            }
        }
    }

    private var toneRow: some View {
        HStack(spacing: 5) {
            toneButton(selected: tone == nil, label: L10n.s("Default")) {
                Text(L10n.s("Default")).font(DroppyUI.captionFont(.semibold))
            } action: {
                tone = nil
            }
            ForEach(SkinTone.allCases, id: \.self) { skin in
                toneButton(selected: tone == skin, label: skin.label) {
                    Text(skin.modifier).font(DroppyUI.titleFont())
                } action: {
                    tone = skin
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func toneButton<Label: View>(
        selected: Bool,
        label: String,
        @ViewBuilder content: () -> Label,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            content()
                .foregroundStyle(selected ? DroppyUI.text : DroppyUI.textSecondary)
                .padding(.horizontal, 7)
                .frame(minWidth: 26, minHeight: 26)
                .background(
                    selected ? DroppyUI.accent.opacity(0.20) : Color.white.opacity(0.04),
                    in: Capsule(style: .continuous)
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            selected ? DroppyUI.accent.opacity(0.55) : Color.white.opacity(0.06),
                            lineWidth: 1
                        )
                }
                .contentShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func copy(_ entry: EmojiEntry) {
        let glyph = tone.map { EmojiCatalog.applying($0, to: entry) } ?? entry.emoji
        if service.copy(entry, tone: tone) { copied = glyph }
    }
}
