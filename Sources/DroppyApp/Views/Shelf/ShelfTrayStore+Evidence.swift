import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

extension ShelfTrayStore {
    /// Bounded off-main comparison of one row's current content against its
    /// parked evidence. No evidence means legacy: not ready, not stale.
    nonisolated static func evaluateParkedEvidenceSync(for item: Item) -> ParkedEvidence {
        guard FileManager.default.fileExists(atPath: item.path) else { return .missing }
        if item.isDirectReference, let fileID = item.fileID,
           FileIdentity.matches(fileID, item.url) != true { return .missing }
        guard let evidence = item.outputSignet else { return .legacy }
        guard let current = DropRecipeOutputSignet.capture(for: item.url) else { return .missing }
        return current == evidence ? .ready : .changed
    }

    nonisolated static func evaluateParkedEvidence(for item: Item) async -> ParkedEvidence {
        await StructuredOffMain.immediate(priority: .userInitiated) {
            evaluateParkedEvidenceSync(for: item)
        }
    }
}
