import AppKit
import CoreAudio
import SwiftUI

/// Whether the Music page's output picker is on screen. The island reads this
/// so its own Escape-to-collapse affordance is suspended while the overlay is
/// the topmost cancel target; otherwise one Escape both closes the picker and
/// collapses the island behind it.
@MainActor
final class MusicOutputPickerState: ObservableObject {
    static let shared = MusicOutputPickerState()
    @Published var isOpen = false
}

/// A real output picker that lives inside the island. It lists the system's
/// output devices (AudioOutput.devices), marks the current one and switches the
/// system default through AudioOutput.setDefault. The AirPlay/Sound-settings
/// route is kept as a row at the bottom. No private Core Audio tap is created.
///
/// Enumeration runs off the main thread; results are published on the main
/// actor through `onMain` so a slow Core Audio call never stalls the island.
struct OutputPickerSheet: View {
    let onClose: () -> Void

    @State private var devices: [AudioOutput.Device] = []
    @State private var currentID: AudioDeviceID?
    @State private var loadFailed = false

    var body: some View {
        OutputPickerContent(
            devices: devices,
            currentID: currentID,
            loadFailed: loadFailed,
            onClose: onClose
        )
        .onAppear(perform: load)
    }

    private func load() {
        Task {
            let (all, current) = await AudioOutput.snapshotOffMain()
            let listed = OutputDeviceSupport.filtered(all, currentID: current?.id)
            onMain {
                devices = listed
                currentID = current?.id
                loadFailed = listed.isEmpty
            }
        }
    }
}

/// The output picker's rendered content, separated from the asynchronous Core
/// Audio read so tests and offscreen renders can pin loading, empty and
/// populated states with deterministic devices.
struct OutputPickerContent: View {
    static let soundSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!

    let devices: [AudioOutput.Device]
    let currentID: AudioDeviceID?
    let loadFailed: Bool
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(spacing: 8) {
                Image(systemName: "hifispeaker.fill")
                    .font(DroppyUI.font(12, .medium))
                    .foregroundStyle(DroppyUI.whiteForeground(0.8))
                Text(L10n.s("Audio output"))
                    .font(DroppyUI.display(13))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(DroppyUI.font(9, .bold))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .frame(width: 22, height: 22)
                        .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.18)
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L10n.s("Close"))
            }

            if devices.isEmpty {
                Text(loadFailed ? L10n.s("No output devices found on this Mac.")
                                : L10n.s("Looking for output devices\u{2026}"))
                    .font(DroppyUI.font(10))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            } else {
                ScrollView {
                    VStack(spacing: DroppyUI.Space.xs) {
                        ForEach(devices) { device in
                            outputRow(device)
                        }
                    }
                }
                .frame(height: OutputDeviceSupport.listHeight(forCount: devices.count, scale: DroppyUI.typeScale))
            }

            NotchHairline()

            Button { NSWorkspace.shared.open(Self.soundSettingsURL) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "airplayaudio")
                    Text(L10n.s("Open Sound settings\u{2026}"))
                }
                .font(DroppyUI.font(10, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(L10n.s("Open Sound settings"))
        }
        .padding(DroppyUI.Space.m)
        .frame(width: 280)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(DroppyUI.panel.opacity(0.88))
        }
        .notchSurface(corner: 16)
        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
        // The island is black in either system appearance; draw for dark.
        .environment(\.colorScheme, .dark)
    }

    private func outputRow(_ device: AudioOutput.Device) -> some View {
        let name = OutputDeviceSupport.displayName(device)
        let isCurrent = device.id == currentID
        return Button {
            let id = device.id
            onClose()
            Task { _ = await AudioOutput.setDefaultOffMain(id) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: device.symbol)
                    .font(DroppyUI.font(11, .medium))
                    .frame(width: 16)
                Text(name)
                    .font(DroppyUI.font(11, .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(DroppyUI.font(10, .bold))
                        .foregroundStyle(DroppyUI.success)
                        .accessibilityLabel(L10n.s("Current output"))
                }
            }
            .foregroundStyle(DroppyUI.whiteForeground(isCurrent ? 0.96 : 0.72))
            .padding(.horizontal, 9)
            .frame(height: OutputDeviceSupport.rowHeight(scale: DroppyUI.typeScale))
            .background {
                let rowShape = RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous)
                if isCurrent {
                    Color.clear.liquidGlassPill(in: rowShape, tint: DroppyUI.success, interactive: false, darkVeil: 0.24)
                }
            }
            .modifier(HoverSheen(radius: DroppyUI.rSmall, amount: isCurrent ? 0 : 0.06))
            .contentShape(RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(isCurrent ? L10n.f("%@, current output", name) : name)
    }
}
