import AppKit
import SwiftUI

extension SnapshotRenderer {
    /// The Basket is a separate floating window with no snapshot coverage. It
    /// renders from fixed files in its own preferences domain at the panel's
    /// real size, plus the tucked state.
    static func renderBasketScene(scene: Scene) {
        let domain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.SnapshotBasket").path ?? "DroppyApp.SnapshotBasket"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyBasketSnapshot-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func fixture(_ name: String) -> String {
            let file = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: Data())
            }
            return file.path
        }

        let store = ShelfTrayStore(
            defaults: defaults,
            copiesFolder: folder.appendingPathComponent("Copies", isDirectory: true),
            key: "basket.slot0.v1"
        )
        let now = SnapshotRenderer.fixtureNow
        store.items = [
            ShelfTrayStore.Item(path: fixture("brief.pdf"), added: now.addingTimeInterval(-240)),
            ShelfTrayStore.Item(path: fixture("roteiro-estudo.txt"), added: now.addingTimeInterval(-120)),
            ShelfTrayStore.Item(path: fixture("orçamento-dezembro.xlsx"), added: now.addingTimeInterval(-30)),
        ]
        let model = BasketModel(store: store)
        render(
            BasketView(model: model),
            size: BasketPanel.fullSize,
            to: scene.url.appendingPathComponent("basket-files.png")
        )
        model.isTucked = true
        render(
            BasketView(model: model),
            size: NSSize(width: 56, height: 56),
            to: scene.url.appendingPathComponent("basket-tucked.png")
        )
    }
}
