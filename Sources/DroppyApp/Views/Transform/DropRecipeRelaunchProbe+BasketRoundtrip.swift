import AppKit
import CryptoKit
import SwiftUI

extension DropRecipeRelaunchProbe {
    @MainActor
    static func writeBasketRoundtripReport(root: URL, phase: String, fields: [String: Any]) -> Int32 {
        var report = fields
        report["pid"] = ProcessInfo.processInfo.processIdentifier
        report["active"] = NSApp.isActive
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys),
              (try? data.write(to: root.appendingPathComponent("\(phase).json"), options: .atomic)) != nil else { return 91 }
        return 0
    }

    @MainActor
    static func executeBasketRoundtrip(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        let marker = root.appendingPathComponent("basket-roundtrip-seeded")
        if !FileManager.default.fileExists(atPath: marker.path) {
            guard phase == "basket-roundtrip-seed" else { return 92 }
            return seedBasketRoundtrip(root: root, recipeStore: recipeStore)
        }
        guard phase != "basket-roundtrip-seed" else {
            return writeBasketRoundtripReport(root: root, phase: phase, fields: ["phase": "alreadySeeded"])
        }
        if phase == "basket-roundtrip-first" {
            return await runBasketRoundtripFirst(root: root, recipeStore: recipeStore, historyStore: historyStore,
                                                 session: session, controller: controller)
        }
        return await runBasketRoundtripResume(root: root, droppyStore: droppyStore, recipeStore: recipeStore,
                                              historyStore: historyStore, session: session, controller: controller,
                                              revealed: revealed)
    }
}
