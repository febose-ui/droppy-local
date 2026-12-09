import AppKit
import CoreAudio
import SwiftUI

/// A real output picker that lives inside the island. It lists the system's
/// output devices (AudioOutput.devices), marks the current one and switches the
/// system default through AudioOutput.setDefault. The AirPlay/Sound-settings
/// route is kept as a row at the bottom. No private Core Audio tap is created.
///
/// Enumeration runs off the main thread; results are published on the main
/// actor through `onMain` so a slow Core Audio call never stalls the island.
struct OutputPickerSheet: View {
    let onClose: () -> Void
    static let soundSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!

    @State private var devices: [AudioOutput.Device] = []
    @State private var currentID: AudioDeviceID?
    @State private var loadFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.m) {
            HStack(spacing: 8) {
                Image(systemName: "hifispeaker.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DroppyUI.whiteForeground(0.8))
                Text(L10n.s("Audio output"))
                    .font(DroppyUI.display(13))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(DroppyUI.card, in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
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
                .frame(maxHeight: 176)
            }

            Divider().background(DroppyUI.stroke)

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
        .notchSurface()
        // The island is black in either system appearance; draw for dark.
        .environment(\.colorScheme, .dark)
        .onAppear(perform: load)
    }

    private func outputRow(_ device: AudioOutput.Device) -> some View {
        let name = OutputDeviceSupport.displayName(device)
        let isCurrent = device.id == currentID
        return Button {
            let id = device.id
            onClose()
            Task {
                if await AudioOutput.setDefaultOffMain(id) { currentID = id }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: device.symbol)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 16)
                Text(name)
                    .font(DroppyUI.font(11, .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(hex: 0x34D399))
                        .accessibilityLabel(L10n.s("Current output"))
                }
            }
            .foregroundStyle(DroppyUI.whiteForeground(isCurrent ? 0.95 : 0.68))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(.white.opacity(isCurrent ? 0.10 : 0.04),
                        in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(isCurrent ? L10n.f("%@, current output", name) : name)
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
