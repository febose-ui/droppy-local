import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension BasketContent {
    var dropWell: some View {
        ZStack {
            if store.items.isEmpty || isDropTargeted {
                well.fill(isDropTargeted ? DroppyUI.accent.opacity(0.14) : Color.white.opacity(0.03))
                well.stroke(
                    isDropTargeted ? DroppyUI.accent.opacity(0.85) : .white.opacity(0.22),
                    style: StrokeStyle(lineWidth: 1.25, dash: isDropTargeted ? [] : [6, 5])
                )
            } else {
                well.fill(Color.black.opacity(0.24))
                well.strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
            }
            if store.items.isEmpty { emptyState } else { files }
            if let dropResult {
                dropFeedbackChip(dropResult)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .clipShape(well)
        .contentShape(well)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isDropTargeted)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: dropResult)
        .contextMenu {
            // Reveal only files that still pass the same live checks the drag
            // sources use, so a moved or replaced row is never opened in Finder
            // as though it were the original.
            let urls = store.massDragURLs()
            if !urls.isEmpty {
                Button(L10n.s("Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.s("Basket"))
        .accessibilityValue(countText)
        .accessibilityHint(L10n.s("Drop files here"))
    }

    var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "basket.fill")
                .font(.system(size: 21))
                .scaleEffect(isDropTargeted && !reduceMotion ? 1.08 : 1)
                .accessibilityHidden(true)
            Text(L10n.s("Drop files here"))
                .font(DroppyUI.emphasisFont(.semibold))
            if instantAppearEnabled {
                Label(L10n.s("Instant appear"), systemImage: "bolt.fill")
                    .font(DroppyUI.captionFont(.medium))
                    .opacity(isDropTargeted ? 0.95 : 0.6)
            }
        }
        .foregroundStyle(.white.opacity(isDropTargeted ? 0.92 : 0.45))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isDropTargeted)
        // The well already announces the drop area and its count; this is
        // purely its visual.
        .accessibilityHidden(true)
    }

    func dropFeedbackChip(_ result: BasketDropResult) -> some View {
        let tint = result.isRepeatOnly ? DroppyUI.amber : DroppyUI.mint
        return HStack(spacing: 4) {
            Image(systemName: result.isRepeatOnly ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .accessibilityHidden(true)
            Text(result.summary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .font(DroppyUI.captionFont(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.black.opacity(0.78), in: Capsule())
        .overlay { Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(result.summary)
    }

    /// The Basket's own drop path, matching `ShelfTrayStore.accept` (provider
    /// filter, validation events, one-store write, haptic) but able to say
    /// afterwards what changed. The store remains the only writer and applies
    /// its own de-duplication and protected-copy rules.
    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        ValidationRecorder.event("drop-accepted", fields: [
            "store": BasketSlots.storeKey(forSlot: model.slot),
            "providers": String(files.count),
        ])
        return files.loadFileURLs { urls in
            guard !urls.isEmpty else { return }
            for _ in urls { ValidationRecorder.event("drop-loaded") }
            // Count against the pre-add snapshot and within the drop itself,
            // so repeats are reported honestly and a path repeated in one
            // drag never reads as two additions.
            var seen = Set(store.items.filter { !$0.copyFailed }.map { $0.source ?? $0.path })
            var added = 0
            for url in urls where seen.insert(url.path).inserted { added += 1 }
            store.add(urls)
            DroppyHaptics.drop()
            let result = BasketDropResult(added: added, duplicates: urls.count - added)
            dropResult = result
            AccessibilityNotification.Announcement(result.summary).post()
        }
    }

}
