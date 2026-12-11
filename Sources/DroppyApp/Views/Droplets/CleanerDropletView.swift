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

    private var headerStatus: DropletStatus? {
        service.isScanning ? DropletStatus(L10n.s("Working"), tone: .active) : nil
    }

    var body: some View {
        DropletHostView(
            title: L10n.s("Cleaner"),
            symbol: "trash",
            subtitle: L10n.s("This app's own folders and Trash"),
            status: headerStatus,
            headerAction: DropletHeaderAction(
                symbol: "arrow.clockwise",
                label: L10n.s("Rescan folder sizes")
            ) {
                service.scan()
            }
        ) {
            VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
                if service.isScanning && service.targets.isEmpty {
                    DropletMessage(
                        symbol: "internaldrive",
                        title: L10n.s("Measuring folders…"),
                        tone: .busy
                    )
                } else if service.targets.isEmpty {
                    DropletMessage(
                        symbol: "checkmark.circle",
                        title: L10n.s("Empty"),
                        detail: L10n.s("Only folders this app created and your Trash are listed. System files and other apps' data are never touched.")
                    )
                } else {
                    VStack(spacing: DroppyUI.Space.s) {
                        ForEach(service.targets) { target in
                            CleanerRow(target: target) {
                                service.requestDelete([target])
                            }
                        }
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    DropletStatusLine(
                        text: service.message ?? L10n.s("Sizes are measured off the main thread.")
                    )
                    if !service.targets.isEmpty {
                        DropletActionButton(
                            title: L10n.s("Remove all"),
                            symbol: "trash",
                            role: .destructive,
                            expands: false
                        ) {
                            service.requestDelete(service.targets)
                        }
                    }
                }

                if !service.targets.isEmpty {
                    DropletFootnote(
                        text: L10n.s("Only folders this app created and your Trash are listed. System files and other apps' data are never touched.")
                    )
                }
            }
        }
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
        DropletInset(padding: 10) {
            HStack(spacing: DroppyUI.Space.m) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 15))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.label)
                            .font(DroppyUI.font(11.5, .semibold))
                            .foregroundStyle(DroppyUI.text)
                            .lineLimit(1)
                        Text(target.warning)
                            .font(DroppyUI.font(10))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Text(target.formattedSize)
                        .font(DroppyUI.number(11))
                        .foregroundStyle(DroppyUI.textSecondary)
                }
                .accessibilityElement(children: .combine)
                Button(action: onRemove) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(DroppyUI.test)
                        .frame(width: 28, height: 28)
                        .background(DroppyUI.card, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.f("Remove %@", target.label))
                .accessibilityLabel(Text(L10n.f("Remove %@", target.label)))
            }
        }
    }
}
