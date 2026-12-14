import SwiftUI

/// One place to switch the parity droplets on and open them. Every capability
/// here is real local code; nothing downloads a droplet and no permission is
/// requested until the owner switches that droplet on.
struct ParityDropletsPane: View {
    @State private var opened: OpenDroplet?
    @State private var pending: Row?
    @State private var notice: String?

    private struct Row: Identifiable {
        let id: String
        let storeName: String
        let title: String
        let summary: String
        let symbol: String
        let key: String?
        let permission: DropletPermission?
        let available: Bool
        let open: () -> AnyView
    }

    private var rows: [Row] {
        var result: [Row] = []
        for c in DropletRegistry.capabilities {
            result.append(Row(id: c.id, storeName: c.storeName, title: c.title, summary: c.summary,
                              symbol: c.symbol, key: c.settingsKey, permission: c.permissionRequirement,
                              available: c.isAvailableOnThisMac,
                              open: { AnyView(dropletView(for: c.id, title: c.title, symbol: c.symbol)) }))
        }
        for c in DropletsParityB.registryContribution {
            result.append(Row(id: c.id, storeName: c.storeName, title: c.title, summary: c.summary,
                              symbol: c.symbol, key: c.settingsKey, permission: nil,
                              available: c.isAvailableOnThisMac, open: { AnyView(partBView(for: c.view)) }))
        }
        return result
    }

    var body: some View {
        SPage {
            SSection(title: L10n.s("Droplets"), subtitle: L10n.f("%lld local features. Nothing is downloaded.", rows.count)) {
                ForEach(rows) { row in dropletRow(row) }
            }
            if let notice {
                Text(notice)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .padding(.horizontal, 29)
            }
        }
        .sheet(item: $opened) { item in
            item.body
                .padding(DroppyUI.Space.l)
                .frame(width: 460)
                .environment(\.dropletDismiss, { opened = nil })
        }
        .alert(item: $pending) { row in
            Alert(
                title: Text(L10n.f("Allow %@?", row.title)),
                message: Text(row.permission?.explanation ?? L10n.s("This droplet needs no system permission.")),
                primaryButton: .default(Text(L10n.s("Turn on"))) { enable(row) },
                secondaryButton: .cancel()
            )
        }
    }

    @ViewBuilder
    private func dropletRow(_ row: Row) -> some View {
        let enabled = row.key.map { UserDefaults.droppy.bool(forKey: $0) } ?? true
        SCard {
            HStack(spacing: DroppyUI.Space.m) {
                Image(systemName: row.symbol)
                    .font(DroppyUI.titleFont(.semibold))
                    .foregroundStyle(row.available ? DroppyUI.accent : DroppyUI.textTertiary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title).font(DroppyUI.emphasisFont(.semibold)).foregroundStyle(DroppyUI.text)
                    Text(row.summary)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !row.available {
                        Text(L10n.s("Coming later — not available on this Mac"))
                            .font(DroppyUI.captionFont()).foregroundStyle(DroppyUI.amber)
                    }
                }
                Spacer(minLength: 4)
                if row.available {
                    Toggle("", isOn: Binding(
                        get: { enabled },
                        set: { newValue in
                            if newValue, row.permission != nil { pending = row }
                            else { setEnabled(row, newValue) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .accessibilityLabel(Text(row.title))
                    .accessibilityValue(Text(enabled ? L10n.s("On") : L10n.s("Off")))
                    if row.key == nil || enabled {
                        Button(L10n.s("Open")) { opened = OpenDroplet(id: row.id, body: row.open()) }
                            .buttonStyle(DroppyPressStyle())
                            .accessibilityLabel(Text(L10n.f("Open %@", row.title)))
                    }
                }
            }
        }
    }

    private func enable(_ row: Row) {
        setEnabled(row, true)
        switch row.id {
        case "weather": WeatherService.shared.enableWithLocation()
        case "windowSnap": WindowSnapDropletService.requestPermission()
        case "voiceTranscribe": VoiceTranscribeService.requestPermission { _ in }
        case "cameraMirror": CameraMirrorService.requestPermission { _ in }
        default: break
        }
        notice = L10n.f("%@ is on. Use Open to try it.", row.title)
    }

    private func setEnabled(_ row: Row, _ value: Bool) {
        guard let key = row.key else { return }
        UserDefaults.droppy.set(value, forKey: key)
        // Services register by their settings key, not the store row name.
        DropletRegistry.shared.settingsChanged(key)
        DropletsParityB.settingsChanged()
    }

    @ViewBuilder
    private func dropletView(for id: String, title: String, symbol: String) -> some View {
        switch id {
        case "timer": TimerDropletView(service: .shared)
        case "weather": WeatherDropletView(service: .shared)
        case "calculator": CalculatorDropletView(service: .shared)
        case "windowSnap":
            DropletNoticeView(
                title: title,
                symbol: symbol,
                text: L10n.s("Window Snap is a background droplet. Enable it, then drag a window edge or use its shortcuts.")
            )
        case "voiceTranscribe":
            DropletNoticeView(
                title: title,
                symbol: symbol,
                text: L10n.s("Voice Transcribe turns on with your permission, then listens only while you use it.")
            )
        case "actionRing": ActionRingView(service: .shared)
        case "emojiPicker": EmojiPickerView(service: .shared)
        case "translate": TranslateDropletView(service: .shared)
        case "cameraMirror": CameraMirrorView(service: .shared)
        case "breather": BreatherView(service: .shared)
        default:
            DropletNoticeView(
                title: title.isEmpty ? L10n.s("Droplets") : title,
                symbol: symbol.isEmpty ? "drop" : symbol,
                text: L10n.s("No view for this droplet.")
            )
        }
    }

    @ViewBuilder
    private func partBView(for kind: DropletsParityB.Capability.ViewKind) -> some View {
        switch kind {
        case .batteries: BatteriesDropletView()
        case .teleprompter: TeleprompterView()
        case .textCapture: TextCaptureView()
        case .obsidian: ObsidianDropletView()
        case .cleaner: CleanerDropletView()
        }
    }
}

/// The same chrome for droplets that only need to explain themselves in this
/// build (Window Snap, Voice Transcribe, an unknown row).
private struct DropletNoticeView: View {
    let title: String
    let symbol: String
    let text: String

    var body: some View {
        DropletHostView(title: title, symbol: symbol) {
            DropletMessage(symbol: symbol, title: text)
        }
    }
}

private struct OpenDroplet: Identifiable {
    let id: String
    let body: AnyView
}
