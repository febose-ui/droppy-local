import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Droplet settings

struct AudioControlPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SHero(route: .audioControl, subtitle: "Per-app volume sliders", help: "Set a separate volume for each app.")
            SComingLaterNotice(notice: ComingLater.audioControl)
                .padding(.bottom, 24)
            Group {
                SSection(title: "Behavior") {
                    SCard {
                        SToggleRow("Remember volumes", key: "audio.remember", on: true, help: "Restore each app’s level.")
                        SToggleRow("Show paused apps", key: "audio.paused", on: true, help: "List apps that aren’t playing right now.")
                        SToggleRow("Include system sounds", key: "audio.system", on: true, help: "Add a slider for alerts.")
                    }
                }
                SSection(title: "Volume") {
                    SCard {
                        SMenuRow(title: "Volume curve", help: "How slider movement maps to loudness.", key: "audio.curve", options: ["Natural", "Linear"], selected: "Natural", symbols: ["Natural": "waveform.path", "Linear": "line.diagonal"])
                    }
                    .padding(.bottom, 13)
                    SLooseButton(title: "Reset all volumes")
                }
            }
            // No reader exists for any audio.* key and no process tap is created.
            .disabled(true)
            .opacity(0.6)
        }
    }
}

struct ConverterPane: View {
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.convertFormat, store: .droppy) private var format = FileConverter.ImageFormat.png.rawValue
    @State private var isTargeted = false

    var body: some View {
        SPage {
            SHero(route: .converter, subtitle: "Convert files on your Mac")
            SSection(title: "Format") {
                SCard {
                    SMenuRow(title: "Images become", help: "Video becomes MP4 and audio becomes M4A.", key: SettingsKey.convertFormat, options: FileConverter.ImageFormat.allCases.map(\.rawValue), selected: FileConverter.ImageFormat.png.rawValue)
                    if format == FileConverter.ImageFormat.jpeg.rawValue || format == FileConverter.ImageFormat.heic.rawValue {
                        SSliderRow("Quality", key: SettingsKey.convertQuality, range: 0.1...1, initial: 0.85, snap: 0.05, help: "Lower makes smaller files.") { value in
                            "\(Int((value * 100).rounded()))%"
                        }
                    }
                }
            }
            SSection(title: "Convert", trailingSpace: 0) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(isTargeted ? 0.6 : 0.22), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                    .frame(height: 120)
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.left.arrow.right").font(.system(size: 20))
                            Text("Drop files here").font(.system(size: 13, weight: .semibold))
                            Text("The originals are left alone.").font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
                        }
                    }
                    .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                        providers.loadFileURLs(convert)
                    }
                    .padding(.bottom, 12)
                SLooseButton(title: "Choose files…", action: choose)
            }
        }
    }

    private func convert(_ urls: [URL]) {
        Task {
            let settings = FileConverter.Settings.current
            var finished = 0
            for url in urls where (try? await FileConverter.convert(url, settings: settings)) != nil { finished += 1 }
            model.show(finished == urls.count ? "Converted \(finished) file\(finished == 1 ? "" : "s")" : "Converted \(finished) of \(urls.count)")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.prompt = "Convert"
        panel.begin { response in
            if response == .OK { convert(panel.urls) }
        }
    }
}
