import SwiftUI

extension IslandFilesView {
    // MARK: - Batch selection and review handoff

    private func selectionCountText(_ count: Int) -> some View {
        Text(L10n.f("%lld selected", count))
            .font(DroppyUI.captionFont(.semibold))
            .foregroundStyle(DroppyUI.textSecondary)
    }

    var chooseRecipeMenu: some View {
        Menu {
            recipeMenuItems
        } label: {
            Label(L10n.s("Choose recipe"), systemImage: "wand.and.sparkles")
                .font(DroppyUI.captionFont(.semibold))
                .foregroundStyle(DroppyUI.Palette.filesPurple)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func reviewSelectionButton(_ chosenSelection: [ClipboardItem]) -> some View {
        Button {
            startReview(chosenSelection)
        } label: {
            Text(L10n.s("Review in Drop Recipes"))
                .font(DroppyUI.captionFont(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(reviewInProgress)
        .accessibilityHint(L10n.s("Opens a preview before anything runs"))
    }

    private var clearSelectionButton: some View {
        Button(L10n.s("Clear")) {
            selectionOrder.removeAll()
            reviewFeedback = nil
        }
        .buttonStyle(DroppyPressStyle())
        .font(DroppyUI.captionFont())
    }

    func selectionStrip(chosenSelection: [ClipboardItem]) -> some View {
        VStack(spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    selectionCountText(chosenSelection.count)
                    Spacer(minLength: 3)
                    if chosenRecipe == nil, !recipeStore.recipes.isEmpty {
                        chooseRecipeMenu
                    }
                    reviewSelectionButton(chosenSelection)
                    clearSelectionButton
                }
                // Large type can make the four-action row wider than the
                // island. Keep the count and its escape hatch together, then
                // give the recipe actions their own row instead of clipping
                // Clear at the trailing edge.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        selectionCountText(chosenSelection.count)
                        Spacer(minLength: 3)
                        clearSelectionButton
                    }
                    HStack(spacing: 8) {
                        if chosenRecipe == nil, !recipeStore.recipes.isEmpty {
                            chooseRecipeMenu
                        }
                        Spacer(minLength: 4)
                        reviewSelectionButton(chosenSelection)
                    }
                }
            }
            if let recipe = chosenRecipe {
                Text(L10n.f("Recipe: %@ · %@", recipe.name, recipe.destinationURL?.path ?? L10n.s("No destination folder")))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let reviewFeedback {
                Text(reviewFeedback)
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.Space.xs)
        .background(Color(white: 0.115), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, DroppyUI.Space.xxs)
    }

    func startReview(_ items: [ClipboardItem]) {
        guard !reviewInProgress, !items.isEmpty else { return }
        guard let recipe = chosenRecipe else {
            reviewFeedback = L10n.s("Choose a recipe first.")
            return
        }
        reviewInProgress = true
        reviewFeedback = L10n.f("Preparing %@ with %@…", items.count == 1 ? items[0].previewText : L10n.f("%lld files", items.count), recipe.name)
        let work = onReviewInRecipes(clipboard, items, recipe)
        Task { @MainActor in
            let outcome = await work.value
            reviewInProgress = false
            reviewFeedback = Self.reviewFeedbackText(for: outcome)
            if case .recipeChanged = outcome { chosenRecipe = nil }
        }
    }

    static func reviewFeedbackText(for outcome: DropRecipeSession.FileTrayReviewHandoff) -> String {
        switch outcome {
        case .staged(let plan):
            if plan.canRun {
                return L10n.f("Preview ready: %lld ready · %lld skipped", plan.readyCount, plan.unsupportedCount)
            }
            return L10n.f("Preview blocked: %lld ready · %lld skipped", plan.readyCount, plan.unsupportedCount)
        case .busy: return L10n.s("Drop Recipes already has unfinished work. Review or clear it there first.")
        case .empty: return L10n.s("Nothing selected for review.")
        case .changed: return L10n.s("Files changed before the preview could be prepared.")
        case .noRecipe: return L10n.s("No recipe is selected.")
        case .recipeChanged: return L10n.s("The chosen recipe changed. Choose it again.")
        case .cancelled: return L10n.s("Review cancelled.")
        }
    }

    func toggleSelection(_ item: ClipboardItem) {
        if let index = selectionOrder.firstIndex(of: item.id) {
            selectionOrder.remove(at: index)
        } else {
            selectionOrder.append(item.id)
        }
        reviewFeedback = nil
    }
}
