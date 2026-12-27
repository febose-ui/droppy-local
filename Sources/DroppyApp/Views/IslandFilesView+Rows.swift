import AppKit
import SwiftUI

extension IslandFilesView {
    var selectionStrip: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(L10n.f("%lld selected", selectedFiles.count))
                    .font(DroppyUI.captionFont(.semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 3)
                if chosenRecipe == nil, !recipeStore.recipes.isEmpty {
                    Menu {
                        recipeMenuItems
                    } label: {
                        Label(L10n.s("Choose recipe"), systemImage: "wand.and.sparkles")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.Palette.filesPurple)
                            .lineLimit(1)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .liquidGlassPill(in: Capsule(), tint: DroppyUI.Palette.filesPurple, interactive: true, darkVeil: 0.18)
                    .fixedSize()
                }
                Button {
                    startReview(selectedFiles)
                } label: {
                    Text(L10n.s("Review in Drop Recipes"))
                        .font(DroppyUI.captionFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .liquidGlassPill(in: Capsule(), tint: DroppyUI.mint, interactive: true, darkVeil: 0.18)
                        .contentShape(Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .disabled(reviewInProgress)
                .accessibilityHint(L10n.s("Opens a preview before anything runs"))
                Button(L10n.s("Clear")) {
                    withAnimation(ListMotion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
                        selectionOrder.removeAll()
                    }
                    reviewFeedback = nil
                }
                .buttonStyle(DroppyPressStyle())
                .font(DroppyUI.captionFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .fixedSize()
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
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DroppyUI.Palette.floatingChipSurface.opacity(0.76))
        }
        .notchSurface(corner: 12)
        .shadow(color: .black.opacity(0.4), radius: 10, y: 3)
        .padding(.horizontal, 2)
    }

    private func startReview(_ items: [ClipboardItem]) {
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
            reviewFeedback = feedback(for: outcome)
            if case .recipeChanged = outcome { chosenRecipe = nil }
        }
    }

    private func feedback(for outcome: DropRecipeSession.FileTrayReviewHandoff) -> String {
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

    private func toggleSelection(_ item: ClipboardItem) {
        withAnimation(ListMotion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
            if let index = selectionOrder.firstIndex(of: item.id) {
                selectionOrder.remove(at: index)
            } else {
                selectionOrder.append(item.id)
            }
        }
        reviewFeedback = nil
    }

    func fileRow(_ item: ClipboardItem) -> some View {
        let urls = item.fileURLs
        let url = urls.first ?? URL(fileURLWithPath: item.text)
        let batchSelected = selectionOrder.contains(item.id)
        let selected = batchSelected || selectedID == item.id || Self.previewSelectedID == item.id
        let missing = availability.status(for: item) == .missing
        let name = Self.displayName(for: item)
        return HStack(spacing: 8) {
            Button { toggleSelection(item) } label: {
                Image(systemName: batchSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(batchSelected ? Self.tint : DroppyUI.textTertiary)
                    .frame(width: 16, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.f(batchSelected ? "Deselect %@" : "Select %@", name))

            Image(nsImage: ClipFileIcon.icon(forPath: item.text))
                .resizable()
                .frame(width: 22, height: 22)
                .padding(3)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(Color.primary.opacity(missing ? 0.6 : 1))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                HStack(spacing: 5) {
                    Text(item.timeFormatted)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                        .monospacedDigit()
                    if missing {
                        Label(L10n.s("Missing"), systemImage: "exclamationmark.triangle.fill")
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.amber)
                            .labelStyle(.titleAndIcon)
                            .fixedSize()
                            .help(L10n.s("A file is missing. Check its location in Finder."))
                    }
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 4)
            quickLookButton(item, url: url)
            actionMenu(item, url: url, batchSelected: batchSelected)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .notchSurface(tint: selected ? Self.tint : nil, highlighted: selected, corner: 11)
        .modifier(HoverSheen(radius: 11, amount: 0.05))
        .overlay {
            if selected || missing {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? Self.tint.opacity(0.75) : DroppyUI.amber.opacity(0.35),
                                  lineWidth: selected ? 1 : 0.75)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Self.tint)
                    .frame(width: 3)
                    .padding(.vertical, 7)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        }
        .onDrag {
            selectedID = item.id
            return NSItemProvider(object: url as NSURL)
        }
        .contextMenu {
            Button(L10n.f(batchSelected ? "Deselect %@" : "Select %@", name)) { toggleSelection(item) }
            Button(L10n.s("Quick Look")) {
                selectedID = item.id
                FilePreviewWindow.shared.show(url)
            }
            Button(L10n.s("Review in Drop Recipes")) {
                startReview(batchSelected ? selectedFiles : [item])
            }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        }
        .task(id: ClipAvailabilityKey(item)) {
            await availability.checkIfNeeded(for: item)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.rowAccessibilityLabel(for: item, missing: missing))
        .accessibilityHint(missing
            ? L10n.s("A file is missing. Check its location in Finder.")
            : L10n.s("Opens Quick Look. Drag to copy this file."))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: L10n.s("Quick Look")) {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        }
    }

    private func actionMenu(_ item: ClipboardItem, url: URL, batchSelected: Bool) -> some View {
        Menu {
            Button(L10n.s("Quick Look")) {
                selectedID = item.id
                FilePreviewWindow.shared.show(url)
            }
            Button(L10n.s("Share with Droppy…")) { SharePanelController.shared.show(urls: [url]) }
            Button(L10n.s("Review in Drop Recipes")) {
                startReview(batchSelected ? selectedFiles : [item])
            }
            Divider()
            Button(L10n.f(batchSelected ? "Deselect %@" : "Select %@", Self.displayName(for: item))) {
                toggleSelection(item)
            }
            Button(L10n.s("Open floating tray")) { BasketController.active?.presentFromNotch() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(width: 20, height: Self.actionTargetSize)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.f("More options for %@", Self.displayName(for: item)))
        .help(L10n.s("More options for this clip"))
    }

    private func quickLookButton(_ item: ClipboardItem, url: URL) -> some View {
        Button {
            selectedID = item.id
            FilePreviewWindow.shared.show(url)
        } label: {
            Image(systemName: "eye")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.82))
                .frame(width: Self.actionTargetSize, height: Self.actionTargetSize)
                .liquidGlassPill(in: Circle(), interactive: true, darkVeil: 0.18)
                .contentShape(Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(Self.quickLookLabel(for: item))
        .help(L10n.s("Quick Look"))
    }
}
