import AppKit
import Foundation

extension DropRecipeRelaunchProbe {
    @MainActor
    static func seedBasketRoundtrip(root: URL, recipeStore: DropRecipeStore) -> Int32 {
        func writePNG(_ url: URL) throws {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
        }

        let marker = root.appendingPathComponent("basket-roundtrip-seeded")
        let defaults = recipeStore.defaultsDomain
        let key0 = BasketSlots.storeKey(forSlot: 0)
        let key1 = BasketSlots.storeKey(forSlot: 1)
        let key2 = BasketSlots.storeKey(forSlot: 2)
        let roundSrc = root.appendingPathComponent("RoundSources", isDirectory: true)
        let roundDest = root.appendingPathComponent("RoundExport", isDirectory: true)

        guard (try? FileManager.default.createDirectory(at: roundSrc, withIntermediateDirectories: true)) != nil else { return 92 }
        guard (try? FileManager.default.createDirectory(at: roundDest, withIntermediateDirectories: true)) != nil else { return 92 }
        var ready: [URL] = []
        for index in 0..<501 {
            let url = roundSrc.appendingPathComponent(String(format: "round-%03d.png", index))
            guard (try? writePNG(url)) != nil else { return 92 }
            ready.append(url)
        }
        let note = roundSrc.appendingPathComponent("note.txt")
        guard (try? Data("skip".utf8).write(to: note, options: .atomic)) != nil else { return 92 }
        let folder = roundSrc.appendingPathComponent("Folder", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return 92 }
        let pinned = roundSrc.appendingPathComponent("pinned-sibling.png")
        guard (try? writePNG(pinned)) != nil else { return 92 }
        let otherSlotFile = roundSrc.appendingPathComponent("other-slot.png")
        guard (try? writePNG(otherSlotFile)) != nil else { return 92 }
        let targetPin = roundSrc.appendingPathComponent("target-pin.png")
        guard (try? writePNG(targetPin)) != nil else { return 92 }

        // Two presets: the global selection is One, while the Basket
        // flow intentionally binds non-global Two.
        let first = recipeStore.create(name: "One", destinationPath: roundDest.path)
        var second = recipeStore.create(name: "Two", destinationPath: roundDest.path)
        second.suffix = "-two"
        recipeStore.update(second)
        recipeStore.select(first.id)

        let store0 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies0"), key: key0, copiesFolderName: "Copies0")
        store0.addIdentityTrackedDirectFiles(ready + [pinned])
        var rows = store0.items
        let readyPaths = Set(ready.map(\.path))
        for index in rows.indices {
            if readyPaths.contains(rows[index].path) { rows[index].folderID = "round" }
            if rows[index].path == pinned.path { rows[index].pinned = true }
        }
        rows.append(ShelfTrayStore.Item(path: note.path, folderID: "round"))
        rows.append(ShelfTrayStore.Item(path: folder.path, folderID: "round"))
        guard let rowsData = try? JSONEncoder().encode(rows),
              let foldersData = try? JSONEncoder().encode([ShelfTrayStore.Folder(id: "round", name: "Round", path: roundSrc.path)]) else { return 92 }
        defaults.set(rowsData, forKey: key0)
        defaults.set(foldersData, forKey: ShelfTrayStore.foldersKey(forStore: key0))
        let store1 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies1"), key: key1, copiesFolderName: "Copies1")
        store1.addIdentityTrackedDirectFiles([otherSlotFile])
        let store2 = ShelfTrayStore(defaults: defaults, copiesFolder: root.appendingPathComponent("Copies2"), key: key2, copiesFolderName: "Copies2")
        store2.addIdentityTrackedDirectFiles([targetPin])
        if let pin = store2.items.first { store2.togglePin(id: pin.id) }
        defaults.synchronize()
        guard (try? Data("seeded".utf8).write(to: marker, options: .atomic)) != nil else { return 92 }
        return writeBasketRoundtripReport(root: root, phase: "basket-roundtrip-seed", fields: ["phase": "seeded", "ready": ready.count, "slot1Count": store1.items.count])
    }
}
