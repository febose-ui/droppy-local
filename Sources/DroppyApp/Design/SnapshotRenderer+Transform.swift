import SwiftUI

extension SnapshotRenderer {
    /// The everyday runner's first-run validation state. Uses isolated
    /// preferences and a temporary history file; no real recipes, outputs or
    /// user folders are read.
    static func renderTransformScenes(scene: Scene) {
        let domain = scene.url.deletingLastPathComponent().appendingPathComponent("snapshot-support/DropRecipesSnapshotPreview").path
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }

        let recipes = DropRecipeStore(defaults: defaults)
        let missingFolder = scene.url.appendingPathComponent("missing-drop-recipe-destination", isDirectory: true).path
        _ = recipes.create(name: "Web Screenshots", destinationPath: missingFolder)
        let history = DropRecipeHistoryStore(fileURL: scene.url.appendingPathComponent("drop-recipes-history-fixture.json"))
        let session = DropRecipeSession(store: recipes, historyStore: history, revealOutputs: { _ in })
        renderThemePair(
            DropRecipesQuickView(store: recipes, session: session, historyStore: history, onOpenSettings: {}),
            size: CGSize(width: 420, height: 520),
            baseName: "drop-recipes-run-validation",
            in: scene.url
        )
    }
}
