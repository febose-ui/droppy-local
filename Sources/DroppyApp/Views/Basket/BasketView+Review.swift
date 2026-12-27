import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension BasketContent {
    func startReview(items: [ShelfTrayStore.Item], scope: DropRecipeSession.BasketReviewScope, label: String) {
        guard !reviewInProgress else { return }
        reviewInProgress = true
        guard let chosenRecipe else {
            reviewFeedback = label + ": " + L10n.s("Choose a recipe first.")
            reviewInProgress = false
            return
        }
        reviewFeedback = L10n.f("Preparing %@ with %@…", label, chosenRecipe.name)
        let task = model.onReviewInRecipes(items, BasketSlotTopology.current(defaults: store.defaultsDomain), scope, chosenRecipe)
        Task { @MainActor in
            let outcome = await task.value
            reviewFeedback = label + " · " + chosenRecipe.name + ": " + reviewFeedbackText(outcome)
            if outcome == .recipeChanged { self.chosenRecipe = nil }
            reviewInProgress = false
        }
    }

    var reviewInRecipesControl: some View {
        VStack(alignment: .leading, spacing: 3) {
            Menu {
                let recipes = model.recipeStore?.recipes ?? []
                if recipes.isEmpty {
                    Button(L10n.s("No saved recipes yet")) {}
                        .disabled(true)
                } else {
                    ForEach(recipes) { recipe in
                        Button {
                            chosenRecipe = recipe
                        } label: {
                            HStack {
                                Text(recipe.name)
                                if chosenRecipe?.id == recipe.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .accessibilityHidden(true)
                    Text(chosenRecipe?.name ?? L10n.s("Choose recipe"))
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .accessibilityHidden(true)
                }
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(.white.opacity(0.88))
                .padding(.vertical, 5)
                .padding(.horizontal, 11)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.28))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(LiquidGlassRim.card(), lineWidth: 0.55)
                        }
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.s("Choose recipe"))
            Button {
                startReview(items: store.items, scope: .basket, label: L10n.s("Whole Basket"))
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .accessibilityHidden(true)
                    Text(L10n.s("Review in Drop Recipes"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .liquidGlassPill(
                    in: Capsule(style: .continuous),
                    tint: DroppyUI.mint,
                    interactive: true,
                    darkVeil: 0.22
                )
            }
            .buttonStyle(DroppyPressStyle())
            .modifier(HoverSheen(radius: 99, amount: 0.06))
            .accessibilityLabel(L10n.s("Review in Drop Recipes"))
            .disabled(reviewInProgress)
            if reviewInProgress {
                Button(L10n.s("Cancel review")) {
                    model.onCancelReview()
                    reviewFeedback = L10n.s("Review cancelled.")
                    reviewInProgress = false
                }
                .font(DroppyUI.captionFont(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(DroppyUI.amber)
                .accessibilityLabel(L10n.s("Cancel review"))
            }
            if let reviewFeedback {
                Text(reviewFeedback)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func reviewFeedbackText(_ outcome: DropRecipeSession.BasketReviewHandoff) -> String {
        switch outcome {
        case .staged(let plan):
            var text = L10n.f("%lld staged · %lld skipped", plan.readyCount, plan.unsupportedCount)
            let reasons = Dictionary(grouping: plan.items.compactMap { item -> DropRecipeSkipReason? in
                if case .unsupported(let reason) = item.outcome { return reason }
                return nil
            }, by: { $0 })
            let detail = DropRecipeSkipReason.allCases.compactMap { reason in
                reasons[reason].map { "\(reason.message): \($0.count)" }
            }.joined(separator: " · ")
            if !detail.isEmpty { text += " · " + detail }
            return text
        case .busy: return L10n.s("Drop Recipes already has unfinished work. Review or clear it there first.")
        case .empty: return L10n.s("No files can be reviewed.")
        case .changed: return L10n.s("Basket changed. Review it again.")
        case .noRecipe: return L10n.s("No recipe is selected.")
        case .recipeChanged: return L10n.s("Recipe changed. Choose it again.")
        case .cancelled: return L10n.s("Review cancelled.")
        }
    }

    /// The drop area, its empty/files content and the last drop's receipt.
    /// It shares the window's target state, so the well lights up wherever
    /// the basket will accept the drop.
}
