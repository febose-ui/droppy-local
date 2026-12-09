import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Droplet settings

struct AudioControlPane: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SHero(route: .audioControl, subtitle: L10n.s("System output and app volumes"), help: L10n.s("Switch where sound plays. Per-app sliders are not in this build."))
            SSection(title: L10n.s("System output")) {
                SCard {
                    AudioControlDetail()
                }
            }
        }
    }
}

struct ConverterPane: View {
    @EnvironmentObject private var model: SettingsModel
    @AppStorage(SettingsKey.convertFormat, store: .droppy) private var format = FileConverter.ImageFormat.png.rawValue
    @State private var isTargeted = false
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
                    .strokeBorder(.white.opacity(isTargeted ? 0.6 : 0.22), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                    .frame(height: 120)
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.left.arrow.right").font(DroppyUI.font(20))
                            Text(L10n.s("Drop files here")).font(DroppyUI.emphasisFont(.semibold))
                            Text(L10n.s("The originals are left alone.")).font(DroppyUI.bodyFont()).foregroundStyle(SettingsMetrics.secondary)
                        }
                    }
                    .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                        providers.loadFileURLs(convert)
                    }
                    .padding(.bottom, DroppyUI.Space.ml)
                SLooseButton(title: L10n.s("Choose files…"), action: choose)
            }
        }
    }

    private func convert(_ urls: [URL]) {
        Task {
            let settings = FileConverter.Settings.current
            var finished = 0
            for url in urls where (try? await FileConverter.convert(url, settings: settings)) != nil { finished += 1 }
            model.show(finished == urls.count
                       ? (finished == 1 ? L10n.s("Converted 1 file") : L10n.f("Converted %lld files", finished))
                       : L10n.f("Converted %lld of %lld", finished, urls.count))
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.prompt = L10n.s("Convert")
        panel.begin { response in
            if response == .OK { convert(panel.urls) }
        }
    }
}
