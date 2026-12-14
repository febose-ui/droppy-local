import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Droplet settings

struct AudioControlPane: View {
    var body: some View {
        SPage {
            SHero(route: .audioControl, subtitle: L10n.s("System output and app volumes"), help: L10n.s("Switch where sound plays. Per-app sliders are not in this build."))
            SSection(title: L10n.s("Audio output")) {
                SCard {
                    // The detail view owns the device rows and its own honest
                    // "Coming later" note; the padding keeps it off the card's
                    // rounded edge.
                    AudioControlDetail()
                        .padding(12)
                }
            }
        }
    }
}

struct ConverterPane: View {
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.convertFormat, store: .droppy) private var format = FileConverter.ImageFormat.png.rawValue
    @State private var isTargeted = false
    @State private var isConverting = false
    @ObservedObject private var recipeStore: DropRecipeStore
    @ObservedObject private var recipeSession: DropRecipeSession

    let initialSearchOpen: Bool
    let initialSearchQuery: String
    let initialSelectedOutputs: [DropRecipeRecentOutputSelection]
    let initialBasketFeedback: BasketVerifiedOutputAdditionReport?

    init(recipeStore: DropRecipeStore? = nil, recipeSession: DropRecipeSession? = nil,
         initialSearchOpen: Bool = false, initialSearchQuery: String = "",
         initialSelectedOutputs: [DropRecipeRecentOutputSelection] = [],
         initialBasketFeedback: BasketVerifiedOutputAdditionReport? = nil) {
        self.recipeStore = recipeStore ?? .shared
        self.recipeSession = recipeSession ?? .shared
        self.initialSearchOpen = initialSearchOpen
        self.initialSearchQuery = initialSearchQuery
        self.initialSelectedOutputs = initialSelectedOutputs
        self.initialBasketFeedback = initialBasketFeedback
    }

    var body: some View {
        SPage {
            SHero(route: .converter, subtitle: L10n.s("Convert files on your Mac"))
            SSection(title: L10n.s("Recent batches")) {
                DropRecipeRecentSearchView(session: recipeSession, compact: false,
                                           initiallyOpen: initialSearchOpen, initialQuery: initialSearchQuery,
                                           initialSelectedOutputs: initialSelectedOutputs,
                                           initialBasketFeedback: initialBasketFeedback)
            }
            DropRecipesSection(store: recipeStore, session: recipeSession)
            SSection(title: L10n.s("Quick convert")) {
                SCard {
                    SMenuRow(title: L10n.s("Images become"), help: L10n.s("Video becomes MP4 and audio becomes M4A."), key: SettingsKey.convertFormat, options: FileConverter.ImageFormat.allCases.map(\.rawValue), selected: FileConverter.ImageFormat.png.rawValue)
                    if format == FileConverter.ImageFormat.jpeg.rawValue || format == FileConverter.ImageFormat.heic.rawValue {
                        SSliderRow(L10n.s("Quality"), key: SettingsKey.convertQuality, range: 0.1...1, initial: 0.85, snap: 0.05, help: L10n.s("Lower makes smaller files.")) { value in
                            "\(Int((value * 100).rounded()))%"
                        }
                    }
                }
            }
            SSection(title: L10n.s("Convert"), trailingSpace: 0) {
                RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)
                    .strokeBorder(.white.opacity(isTargeted && !isConverting ? 0.6 : 0.22),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                    .frame(height: 120)
                    .overlay {
                        if isConverting {
                            VStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(L10n.s("Working on your files…"))
                                    .font(DroppyUI.emphasisFont(.semibold))
                                Text(L10n.s("The originals are left alone."))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(SettingsMetrics.secondary)
                            }
                        } else {
                            VStack(spacing: 6) {
                                Image(systemName: "arrow.left.arrow.right").font(DroppyUI.systemFont(.s20))
                                Text(L10n.s("Drop files here")).font(DroppyUI.systemFont(.s13, weight: .semibold))
                                Text(L10n.s("The originals are left alone.")).font(DroppyUI.systemFont(.s11)).foregroundStyle(SettingsMetrics.secondary)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                        return providers.loadFileURLs(convert)
                    }
                    .opacity(isConverting ? 0.75 : 1)
                    .accessibilityElement(children: .combine)
                    .padding(.bottom, 12)
                SLooseButton(title: L10n.s("Choose files…"), action: choose)
                    .disabled(isConverting)
                    .opacity(isConverting ? 0.5 : 1)
            }
        }
    }

    private func convert(_ urls: [URL]) {
        guard !isConverting, !urls.isEmpty else { return }
        isConverting = true
        Task { @MainActor in
            defer { isConverting = false }
            let settings = FileConverter.Settings.current
            var finished = 0
            for url in urls where (try? await FileConverter.convert(url, settings: settings)) != nil { finished += 1 }
            model.show(finished == urls.count
                       ? (finished == 1 ? L10n.s("Converted 1 file") : L10n.f("Converted %lld files", finished))
                       : L10n.f("Converted %lld of %lld", finished, urls.count))
        }
    }

    private func choose() {
        guard !isConverting else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.prompt = L10n.s("Convert")
        panel.begin { response in
            if response == .OK { convert(panel.urls) }
        }
    }
}
