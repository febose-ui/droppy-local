import SwiftUI

extension IslandFilesView {
    // MARK: - Header, recipe menu, and scope strip

    var trayButton: some View {
        Button {
            BasketController.active?.presentFromNotch()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(DroppyUI.captionFont(.semibold))
                Text(L10n.s("Tray"))
                    .font(DroppyUI.captionFont(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Self.tint)
            .padding(.horizontal, DroppyUI.Space.sm)
            .frame(minWidth: Self.trayTargetWidth, minHeight: Self.actionTargetSize)
            .background(Self.tint.opacity(0.13), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Self.tint.opacity(0.28), lineWidth: 0.7)
            }
            .clipShape(Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Open floating tray"))
        .accessibilityHint(L10n.s("Opens the separate floating tray"))
        .help(L10n.s("Open floating tray"))
    }

    @ViewBuilder func trailingHeader(hasFiles: Bool) -> some View {
        HStack(spacing: 6) {
            if hasFiles { recipeMenu }
            trayButton
        }
    }

    var recipeMenu: some View {
        let accent = DroppyUI.Palette.filesPurple
        let hasRecipe = chosenRecipe != nil
        return Menu {
            recipeMenuItems
        } label: {
            Image(systemName: "wand.and.sparkles")
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(accent)
                .frame(width: Self.actionTargetSize, height: Self.actionTargetSize)
                .background(hasRecipe ? accent.opacity(0.18) : Color.white.opacity(0.065), in: Circle())
                .overlay {
                    Circle().strokeBorder(hasRecipe ? accent.opacity(0.45) : Color.white.opacity(0.1), lineWidth: 0.7)
                }
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.s("Choose recipe"))
        .accessibilityLabel(L10n.s("Choose recipe"))
        .accessibilityValue(chosenRecipe?.name ?? "")
    }

    @ViewBuilder var recipeMenuItems: some View {
        if recipeStore.recipes.isEmpty {
            Button(L10n.s("No saved recipes yet")) {}
                .disabled(true)
        } else {
            ForEach(recipeStore.recipes) { recipe in
                Button {
                    chosenRecipe = recipe
                    reviewFeedback = nil
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(recipe.name)
                            if chosenRecipe?.id == recipe.id { Image(systemName: "checkmark") }
                        }
                        Text(recipe.destinationURL?.path ?? L10n.s("No destination folder"))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    var scopeStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                scopeLabel("calendar", L10n.s("Today only"))
                Spacer(minLength: 6)
                scopeLabel("doc.on.clipboard", L10n.s("Drop here for Clips"))
                scopeLabel("tray.and.arrow.down", L10n.s("Tray is separate"))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    scopeLabel("calendar", L10n.s("Today only"))
                    Spacer(minLength: 6)
                    scopeLabel("doc.on.clipboard", L10n.s("Drop here for Clips"))
                }
                scopeLabel("tray.and.arrow.down", L10n.s("Tray is separate"))
            }
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.typeScale > 1 ? 3 : 0)
        .frame(minHeight: 22 * DroppyUI.typeScale)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func scopeLabel(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(DroppyUI.captionFont(.semibold))
            Text(text)
                .font(DroppyUI.captionFont(.medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(DroppyUI.textTertiary)
    }
}
