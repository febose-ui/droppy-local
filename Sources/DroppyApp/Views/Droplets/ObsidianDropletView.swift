import SwiftUI

/// A small vault reader: pick a folder once, browse its markdown notes and
/// append one line to a chosen note. All IO is confined to that folder.
struct ObsidianDropletView: View {
    @ObservedObject private var service = ObsidianDroplet.shared

    private var headerStatus: DropletStatus {
        service.vaultName == nil
            ? DropletStatus(L10n.s("Off"))
            : DropletStatus(L10n.s("On"), tone: .active)
    }

    private var headerButton: DropletHeaderButton {
        service.vaultName == nil
            ? DropletHeaderButton(L10n.s("Choose folder")) { service.chooseVault() }
            : DropletHeaderButton(L10n.s("Disconnect")) { service.disconnect() }
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Obsidian"),
            symbol: "diamond.fill",
            subtitle: service.vaultName ?? L10n.s("No vault chosen"),
            status: headerStatus,
            headerButton: headerButton
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if service.vaultName == nil {
                    DropletMessage(
                        symbol: "diamond",
                        title: L10n.s("No vault chosen"),
                        detail: L10n.s("Pick a folder of markdown notes. Droppy reads and appends only inside it.")
                    )
                } else {
                    noteList
                    composeRow
                }

                if let message = service.message {
                    DropletStatusLine(
                        text: message,
                        tone: service.messageIsSuccess ? .success : .warning,
                        symbol: service.messageIsSuccess ? "checkmark.circle.fill" : "exclamationmark.circle"
                    )
                }

                DropletFootnote(
                    text: L10n.s("You choose the folder in the dialog; the app never writes outside it and downloads nothing.")
                )
            }
        }
        .onAppear { service.start() }
    }

    @ViewBuilder
    private var noteList: some View {
        if service.notes.isEmpty {
            DropletMessage(
                symbol: "doc.text",
                title: L10n.s("No markdown notes found in this vault.")
            )
        } else {
            DropletInset(padding: 6) {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(service.notes) { note in
                            noteRow(note)
                        }
                    }
                }
                .frame(height: 168)
                .accessibilityLabel(Text(L10n.s("Notes")))
            }
        }
    }

    private func noteRow(_ note: VaultNote) -> some View {
        let selected = service.selectedNote == note.relativePath
        return Button {
            service.selectedNote = note.relativePath
        } label: {
            HStack(spacing: DroppyUI.Space.s) {
                Image(systemName: "doc.text")
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(note.name)
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    Text(note.relativePath)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DroppyUI.mint)
                        .accessibilityHidden(true)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                .white.opacity(selected ? 0.10 : 0.04),
                in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                    .strokeBorder(selected ? DroppyUI.accent.opacity(0.34) : .clear, lineWidth: 0.75)
            }
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Text(note.name))
        .accessibilityValue(Text(note.relativePath))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var composeRow: some View {
        HStack(alignment: .center, spacing: DroppyUI.Space.s) {
            DropletField(minHeight: 34) {
                TextField(
                    "",
                    text: $service.draft,
                    prompt: Text(L10n.s("Line to append")).foregroundStyle(.white.opacity(0.35))
                )
                .textFieldStyle(.plain)
                .font(DroppyUI.bodyFont())
                .frame(height: DroppyUI.scaled(14))
                .foregroundStyle(DroppyUI.text)
                .accessibilityLabel(Text(L10n.s("Line to append")))
            }

            Button {
                guard let note = service.selectedNote else { return }
                do {
                    try service.append(to: note, text: service.draft)
                    service.draft = ""
                } catch {
                    service.message = error.localizedDescription
                    service.messageIsSuccess = false
                }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(canAppend ? .white : DroppyUI.textTertiary)
                    .frame(width: 34, height: 34)
                    .background(
                        canAppend ? DroppyUI.accent.opacity(0.9) : DroppyUI.card,
                        in: Circle()
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .disabled(!canAppend)
            .help(L10n.s("Append line to note"))
            .accessibilityLabel(Text(L10n.s("Append line to note")))
        }
    }

    private var canAppend: Bool {
        !service.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && service.selectedNote != nil
    }
}
