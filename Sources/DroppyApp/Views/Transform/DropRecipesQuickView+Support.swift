import AppKit
import CryptoKit
import SwiftUI

extension DropRecipesQuickView {
    func warningBanner(_ warning: String) -> some View {
        DropRecipeWorkflowCard {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DroppyUI.amber)
                Text(warning)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DroppyUI.Space.ml)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func recipeSelectorCard(_ recipe: DropRecipe) -> some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(L10n.s("Recipe"))
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(Color.secondary)
                    Picker(L10n.s("Recipe"), selection: Binding(
                        get: { store.selectedID ?? store.recipes.first?.id },
                        set: { session.selectRecipe($0) }
                    )) {
                        ForEach(store.recipes) { item in
                            Text(item.name).tag(Optional(item.id))
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L10n.s("Selected recipe"))
                    Spacer(minLength: 4)
                }

                // Two facts on one line at the default scale; when Dynamic
                // Type widens them past the card they stack, so neither the
                // output summary nor the destination has to truncate.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        recipeSummaryText(recipe)
                        Spacer(minLength: 4)
                        recipeDestinationText(recipe)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        recipeSummaryText(recipe)
                        recipeDestinationText(recipe)
                    }
                }
            }
            .padding(DroppyUI.Space.ml)
        }
    }

    private func recipeSummaryText(_ recipe: DropRecipe) -> some View {
        Text(recipe.shortSummary)
            .font(DroppyUI.bodyFont())
            .foregroundStyle(Color.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func recipeDestinationText(_ recipe: DropRecipe) -> some View {
        if let dest = recipe.destinationURL {
            Label(dest.lastPathComponent, systemImage: "folder")
                .font(DroppyUI.bodyFont())
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(dest.path)
        } else {
            Text(L10n.s("Not selected"))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.amber)
        }
    }

    func setupGuidanceCard(recipe: DropRecipe, issues: [DropRecipe.ValidationIssue]) -> some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(DroppyUI.amber)
                    Text(recipe.hasDestinationPath
                         ? L10n.s("Destination needs attention")
                         : L10n.s("Choose a destination folder to get started"))
                        .font(DroppyUI.emphasisFont(.semibold))
                }

                if !recipe.hasDestinationPath {
                    Text(L10n.s("Set an output folder in Settings → Converter once. Then drop or pick screenshots here to preview names and export copies safely."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(issues, id: \.self) { issue in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(DroppyUI.bodyFont(.semibold))
                                .foregroundStyle(DroppyUI.amber)
                                .padding(.top, 1)
                            Text(issue.message)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, DroppyUI.Space.sm)
                        .padding(.vertical, DroppyUI.Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DroppyUI.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: DroppyUI.rSmall, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }

                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
            }
            .padding(DroppyUI.Space.ml)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var emptyGuidanceCard: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(DroppyUI.emphasisFont())
                        .foregroundStyle(DroppyUI.mint)
                    Text(L10n.s("Create your first Drop Recipe"))
                        .font(DroppyUI.emphasisFont(.semibold))
                }
                Text(L10n.s("Save your resize limit, output format, suffix, and destination folder in Settings → Converter, then run batches here anytime."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
            }
            .padding(DroppyUI.Space.ml)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
