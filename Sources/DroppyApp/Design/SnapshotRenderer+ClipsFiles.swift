import AppKit
import SwiftUI

extension SnapshotRenderer {
    static func renderClipAndFileScenes(scene: Scene) {
        let store = scene.store
        let island = scene.island
        let screenModel = scene.screenModel
        let url = scene.url

        // Clips render from fixed entries in their own preferences domain, so the PNGs never show real copies.
        let clipsDomain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotClips").path ?? "DroppyApp.SnapshotClips"
        let clipsDefaults = UserDefaults(suiteName: clipsDomain)!
        clipsDefaults.removePersistentDomain(forName: clipsDomain)
        defer { clipsDefaults.removePersistentDomain(forName: clipsDomain) }
        // Standalone cards inherit the dark scheme from ShelfPanel in the app.
        let clipsPageSize = CGSize(width: 460, height: IslandPageMetrics.totalHeight + 36)
        render(
            IslandClipboardView(clipboard: ClipboardService(startMonitoring: false, defaults: clipsDefaults), island: IslandState())
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: clipsPageSize, colorScheme: .dark,
            to: url.appendingPathComponent("clips-empty.png")
        )
        let clips = ClipboardService(startMonitoring: false, defaults: clipsDefaults)
        addClipFixtures(to: clips)
        render(
            IslandClipboardView(clipboard: clips, island: IslandState())
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: clipsPageSize, colorScheme: .dark,
            to: url.appendingPathComponent("clips-page.png")
        )
        // Encrypted-history recovery is an error surface, not the ordinary
        // empty state: retry and Clipboard Settings must remain visible.
        let lockedClips = ClipboardService(startMonitoring: false, defaults: clipsDefaults)
        lockedClips.historyUnavailable = true
        render(
            IslandClipboardView(clipboard: lockedClips, island: IslandState())
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: clipsPageSize, colorScheme: .dark,
            to: url.appendingPathComponent("clips-history-error.png")
        )

        // The classic list layout, from the same fixtures, so both Clips
        // layouts are in the review matrix.
        render(
            IslandClipboardView(clipboard: clips, island: IslandState(), layoutOverride: "Classic")
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: clipsPageSize, colorScheme: .dark,
            to: url.appendingPathComponent("clips-list.png")
        )
        // The type-filter row, which wraps at accessibility type.
        render(
            IslandClipboardView(clipboard: clips, island: IslandState(), showFiltersOverride: true)
                .padding(18)
                .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
            size: clipsPageSize, colorScheme: .dark,
            to: url.appendingPathComponent("clips-filters.png")
        )

        // Today's Files in the real island shell, still at the compact panel
        // width. Its history is a separate fixture service: empty and populated
        // renders are deterministic and never touch the owner's copies.
        let filesDomain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotFiles").path ?? "DroppyApp.SnapshotFiles"
        let filesDefaults = UserDefaults(suiteName: filesDomain)!
        filesDefaults.removePersistentDomain(forName: filesDomain)
        defer { filesDefaults.removePersistentDomain(forName: filesDomain) }
        let emptyFiles = ClipboardService(startMonitoring: false, defaults: filesDefaults)
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: emptyFiles),
            size: notchSize(),
            to: url.appendingPathComponent("notch-files.png")
        )
        let lockedFiles = ClipboardService(startMonitoring: false, defaults: filesDefaults)
        lockedFiles.historyUnavailable = true
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: lockedFiles),
            size: notchSize(),
            to: url.appendingPathComponent("notch-files-history-error.png")
        )
        let populatedFiles = ClipboardService(startMonitoring: false, defaults: filesDefaults)
        let filesFixtureFolder = addFilesFixtures(to: populatedFiles)
        defer { try? FileManager.default.removeItem(at: filesFixtureFolder) }
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: populatedFiles),
            size: notchSize(),
            to: url.appendingPathComponent("notch-files-populated.png")
        )
        IslandFilesView.previewSelectedID = IslandFilesView.todaysFiles(from: populatedFiles.items, now: SnapshotRenderer.fixtureNow).first?.id
        render(
            NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: populatedFiles),
            size: notchSize(),
            to: url.appendingPathComponent("notch-files-selected.png")
        )
        IslandFilesView.previewSelectedID = nil
        // A real selection (not just the preview highlight) so the batch
        // action strip is in the review matrix at both type scales.
        let recipesDomain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotFilesRecipes").path ?? "DroppyApp.SnapshotFilesRecipes"
        let recipeDefaults = UserDefaults(suiteName: recipesDomain)!
        recipeDefaults.removePersistentDomain(forName: recipesDomain)
        defer { recipeDefaults.removePersistentDomain(forName: recipesDomain) }
        let selectionRecipes = DropRecipeStore(defaults: recipeDefaults)
        _ = selectionRecipes.create(name: "Web Screenshots",
                                    destinationPath: scene.url.appendingPathComponent("files-selection-destination", isDirectory: true).path)
        if let firstID = IslandFilesView.todaysFiles(from: populatedFiles.items, now: SnapshotRenderer.fixtureNow).first?.id {
            render(
                IslandFilesView(clipboard: populatedFiles, island: IslandState(),
                                recipeStore: selectionRecipes, initialSelectionOrder: [firstID])
                    .padding(18)
                    .background(IslandBackground(finish: store.finish, cornerRadius: 24)),
                size: clipsPageSize, colorScheme: .dark,
                to: url.appendingPathComponent("files-selection-actions.png")
            )
        }
        if AppRuntime.isIsolated {
            let language = UserDefaults.droppy.string(forKey: SettingsKey.language)
            L10n.applyOverride("pt-PT")
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: emptyFiles),
                size: notchSize(),
                to: url.appendingPathComponent("notch-files-empty-pt.png")
            )
            render(
                NotchHUDView(store: store, island: island, screenModel: screenModel, onExpand: { _ in }, initialTab: .files, filesClipboard: populatedFiles),
                size: notchSize(),
                to: url.appendingPathComponent("notch-files-populated-pt.png")
            )
            L10n.applyOverride(language)
        }
    }
}
