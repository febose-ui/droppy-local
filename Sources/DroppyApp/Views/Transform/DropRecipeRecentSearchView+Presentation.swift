import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeRecentSearchView {
    func groupContext(_ batch: DropRecipeBatchRecord) -> String {
        var text = L10n.f("%lld saved · %lld failed · %lld skipped",
                          batch.succeededCount, batch.failedCount, batch.skippedCount)
        if batch.notAttemptedCount > 0 { text += L10n.f(" · %lld not run", batch.notAttemptedCount) }
        if batch.unconfirmedCount > 0 { text += L10n.f(" · %lld unconfirmed", batch.unconfirmedCount) }
        return text
    }

    func filterTitle(_ filter: DropRecipeRecentSearchFilter) -> String {
        switch filter {
        case .all: return L10n.s("All")
        case .completed: return L10n.s("Completed")
        case .failed: return L10n.s("Failed")
        case .unconfirmed: return L10n.s("Unconfirmed")
        case .pending: return L10n.s("Pending")
        }
    }

    func outcomeTitle(_ outcome: DropRecipeRecentSearchOutcome) -> String {
        switch outcome {
        case .completed: return L10n.s("Completed")
        case .failed: return L10n.s("Failed")
        case .unconfirmed: return L10n.s("Unconfirmed")
        case .pending: return L10n.s("Pending")
        case .skipped: return L10n.s("Skipped")
        case .cancelled: return L10n.s("Cancelled")
        }
    }

    func outcomeSymbol(_ outcome: DropRecipeRecentSearchOutcome) -> String {
        switch outcome {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .unconfirmed: return "questionmark.circle.fill"
        case .pending: return "clock"
        case .skipped: return "minus.circle.fill"
        case .cancelled: return "stop.circle"
        }
    }

    func outcomeTint(_ outcome: DropRecipeRecentSearchOutcome) -> Color {
        switch outcome {
        case .completed: return accentColor
        case .failed: return .red
        case .unconfirmed, .pending, .skipped, .cancelled: return warningColor
        }
    }

}
