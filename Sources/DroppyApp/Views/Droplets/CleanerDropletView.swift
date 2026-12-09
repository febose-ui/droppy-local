import SwiftUI

/// Sizes of this app's own folders, with deletion only after an explicit
/// confirmation that names every item. No system path is ever a candidate.
struct CleanerDropletView: View {
    @ObservedObject private var service = CleanerDroplet.shared

    private var confirmation: Binding<Bool> {
        Binding(
            get: { !service.pendingDeletion.isEmpty },
            set: { if !$0 { service.cancelDelete() } }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Cleaner")).font(DroppyUI.display(15)).foregroundStyle(DroppyUI.text)
                    Text(L10n.s("This app's own folders and Trash"))
                        .font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
                }
                Spacer(minLength: 8)
                Button { service.scan() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(DroppyUI.bodyFont(.semibold))
                        .frame(width: 26, height: 26)
                        .background(DroppyUI.card, in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Rescan folder sizes"))
            }

            if service.isScanning && service.targets.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(L10n.s("Measuring folders…")).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                VStack(spacing: DroppyUI.Space.s) {
                    ForEach(service.targets) { target in
                        CleanerRow(target: target) {
                            service.requestDelete([target])
                        }
                    }
                }
            }

            HStack {
                Text(service.message ?? L10n.s("Sizes are measured off the main thread."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if !service.targets.isEmpty {
                    Button { service.requestDelete(service.targets) } label: {
                        Text(L10n.s("Remove all")).font(DroppyUI.bodyFont(.semibold))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .foregroundStyle(DroppyUI.danger)
                }
            }

            Text(L10n.s("Only folders this app created and your Trash are listed. System files and other apps' data are never touched."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DroppyUI.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { service.scan() }
        .alert(L10n.s("Remove these items?"), isPresented: confirmation) {
            Button(L10n.s("Remove"), role: .destructive) { service.confirmDelete() }
            Button(L10n.s("Cancel"), role: .cancel) { service.cancelDelete() }
        } message: {
            Text(service.pendingDeletion.map { "\($0.label) — \($0.formattedSize)" }.joined(separator: "\n"))
        }
    }
}

private struct CleanerRow: View {
    let target: CleanerTarget
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: DroppyUI.Space.m) {
            Image(systemName: "internaldrive")
                .font(DroppyUI.titleFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(target.label).font(DroppyUI.bodyFont(.semibold)).foregroundStyle(DroppyUI.text)
                Text(target.warning).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textTertiary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(target.formattedSize)
                .font(DroppyUI.number(11))
                .foregroundStyle(DroppyUI.textSecondary)
            Button(action: onRemove) {
                Image(systemName: "trash")
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.danger)
                    .frame(width: 24, height: 24)
                    .background(DroppyUI.card, in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(L10n.f("Remove %@", target.label))
        }
        .padding(DroppyUI.Space.m)
        .notchSurface()
    }
}
