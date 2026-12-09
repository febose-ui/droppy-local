import SwiftUI

/// A small vault reader: pick a folder once, browse its markdown notes and
/// append one line to a chosen note. All IO is confined to that folder.
struct ObsidianDropletView: View {
    @ObservedObject private var service = ObsidianDroplet.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Obsidian")).font(DroppyUI.display(15)).foregroundStyle(DroppyUI.text)
                    Text(service.vaultName ?? L10n.s("No vault chosen"))
                        .font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(service.vaultName == nil ? L10n.s("Choose folder") : L10n.s("Disconnect")) {
                    if service.vaultName == nil { service.chooseVault() } else { service.disconnect() }
                }
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.text)
                .frame(height: 26)
                .padding(.horizontal, DroppyUI.Space.m)
                .background(DroppyUI.card, in: Capsule(style: .continuous))
                .buttonStyle(DroppyPressStyle())
            }

            if service.vaultName == nil {
                EmptyState(
                    icon: "diamond",
                    title: L10n.s("No vault chosen"),
                    subtitle: L10n.s("Pick a folder of markdown notes. Droppy reads and appends only inside it.")
                )
            } else {
                noteList
                composeRow
            }

            if let message = service.message {
                Text(message)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(service.messageIsSuccess ? DroppyUI.mint : DroppyUI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L10n.s("You choose the folder in the dialog; the app never writes outside it and downloads nothing."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DroppyUI.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { service.start() }
    }

    private var noteList: some View {
        Group {
            if service.notes.isEmpty {
                Text(L10n.s("No markdown notes found in this vault."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
                    .notchSurface()
            } else {
                ScrollView {
                    VStack(spacing: DroppyUI.Space.s) {
                        ForEach(service.notes) { note in
                            Button { service.selectedNote = note.relativePath } label: {
                                HStack(spacing: DroppyUI.Space.s) {
                                    Image(systemName: "doc.text")
                                        .font(DroppyUI.bodyFont())
                                        .foregroundStyle(DroppyUI.textSecondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(note.name)
                                            .font(DroppyUI.bodyFont(.semibold))
                                            .foregroundStyle(DroppyUI.text)
                                        Text(note.relativePath)
                                            .font(DroppyUI.bodyFont())
                                            .foregroundStyle(DroppyUI.textTertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    if service.selectedNote == note.relativePath {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(DroppyUI.bodyFont())
                                            .foregroundStyle(DroppyUI.mint)
                                    }
                                }
                                .padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    .white.opacity(service.selectedNote == note.relativePath ? 0.10 : 0.04),
                                    in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                                )
                            }
                            .buttonStyle(DroppyPressStyle())
                        }
                    }
                    .padding(DroppyUI.Space.sm)
                }
                .frame(height: 152)
                .notchSurface()
            }
        }
    }

    private var composeRow: some View {
        HStack(alignment: .bottom, spacing: DroppyUI.Space.s) {
            TextField("", text: $service.draft, prompt: Text(L10n.s("Line to append")).foregroundStyle(DroppyUI.whiteForeground(0.35)))
                .textFieldStyle(.plain)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.text)
                .padding(9)
                .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))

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
                    .font(DroppyUI.emphasisFont(.semibold))
                    .frame(width: 30, height: 30)
                    .background(service.draft.isEmpty ? .clear : DroppyUI.accent.opacity(0.28), in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .foregroundStyle(DroppyUI.text)
            .accessibilityLabel(L10n.s("Append line to note"))
            .disabled(service.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.selectedNote == nil)
        }
    }
}
