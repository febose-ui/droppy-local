import AppKit
import CryptoKit
import SwiftUI

extension DropRecipesQuickView {
    func persistenceErrorBanner(_ message: String) -> some View {
        DropRecipeWorkflowCard {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 24, height: 24)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(message)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Supporting cards

    func warningBanner(_ warning: String) -> some View {
        DropRecipeWorkflowCard {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DroppyUI.amber)
                    .frame(width: 24, height: 24)
                    .background(DroppyUI.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(warning)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    func recipeSelectorCard(_ recipe: DropRecipe) -> some View {
        DropRecipeWorkflowCard {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .frame(width: 30, height: 30)
                        .background(DroppyUI.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.name)
                            .font(DroppyUI.emphasisFont(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(recipe.name)
                        Text(recipe.shortSummary)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(recipe.shortSummary)
                    }
                    Spacer(minLength: 6)
                    Menu {
                        ForEach(store.recipes) { item in
                            Button {
                                session.selectRecipe(item.id)
                            } label: {
                                if item.id == recipe.id {
                                    Label(item.name, systemImage: "checkmark")
                                } else {
                                    Text(item.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(L10n.s("Choose recipe"))
                                .font(DroppyUI.bodyFont(.medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .foregroundStyle(Color.primary.opacity(0.84))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background {
                            if colorScheme == .dark {
                                Color.clear.liquidGlassPill(in: Capsule(style: .continuous), interactive: true, darkVeil: 0.26)
                            } else {
                                Capsule(style: .continuous)
                                    .fill(DropRecipeWorkflowUI.quietFill)
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(DropRecipeWorkflowUI.cardStroke, lineWidth: 0.75)
                                    }
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(L10n.s("Selected recipe"))
                }
                .padding(10)

                Divider().opacity(0.25)

                HStack(spacing: 7) {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(recipe.destinationURL?.lastPathComponent ?? L10n.s("No destination selected"))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(recipe.destinationURL == nil ? DroppyUI.amber : Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let path = recipe.destinationURL?.deletingLastPathComponent().path, !path.isEmpty {
                            Text(path)
                                .font(DroppyUI.captionFont())
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 4)
                    if recipe.destinationURL == nil {
                        Text(L10n.s("Not selected"))
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(DroppyUI.amber)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .help(recipe.destinationURL?.path ?? L10n.s("Choose a destination before running this recipe."))
            }
        }
    }

    func setupGuidanceCard(recipe: DropRecipe, issues: [DropRecipe.ValidationIssue]) -> some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DroppyUI.amber)
                        .frame(width: 26, height: 26)
                        .background(DroppyUI.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .accessibilityHidden(true)
                    Text(recipe.hasDestinationPath
                         ? L10n.s("Destination needs attention")
                         : L10n.s("Choose a destination folder to get started"))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !recipe.hasDestinationPath {
                    Text(L10n.s("Set an output folder in Settings → Converter once. Then drop or pick screenshots here to preview names and export copies safely."))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(issues, id: \.self) { issue in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(DroppyUI.amber)
                                    .padding(.top, 1)
                                Text(issue.message)
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(DroppyUI.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                Button(action: onOpenSettings) {
                    HStack(spacing: 5) {
                        Text(L10n.s("Open Recipe Editor…"))
                            .font(DroppyUI.bodyFont(.semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(colorScheme == .dark ? .white : Color.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 27)
                    .background {
                        if colorScheme == .dark {
                            Color.clear.liquidGlassPill(in: Capsule(style: .continuous), tint: DroppyUI.amber, interactive: true, darkVeil: 0.22)
                        } else {
                            Capsule(style: .continuous)
                                .fill(DroppyUI.amber.opacity(0.16))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(DroppyUI.amber.opacity(0.42), lineWidth: 0.75)
                                }
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var emptyGuidanceCard: some View {
        DropRecipeWorkflowCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .frame(width: 28, height: 28)
                        .background(DroppyUI.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    Text(L10n.s("Create your first Drop Recipe"))
                        .font(DroppyUI.emphasisFont(.semibold))
                }
                Text(L10n.s("Save your resize limit, output format, suffix, and destination folder in Settings → Converter, then run batches here anytime."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onOpenSettings) {
                    HStack(spacing: 5) {
                        Text(L10n.s("Open Recipe Editor…"))
                            .font(DroppyUI.bodyFont(.semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(colorScheme == .dark ? .white : Color.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 27)
                    .background {
                        if colorScheme == .dark {
                            Color.clear.liquidGlassPill(in: Capsule(style: .continuous), tint: DroppyUI.mint, interactive: true, darkVeil: 0.22)
                        } else {
                            Capsule(style: .continuous)
                                .fill(DroppyUI.mint.opacity(0.18))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(DroppyUI.mint.opacity(0.45), lineWidth: 0.75)
                                }
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}
