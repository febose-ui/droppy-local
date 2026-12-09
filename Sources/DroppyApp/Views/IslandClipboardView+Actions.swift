import SwiftUI
import ImageIO
import UniformTypeIdentifiers

extension IslandClipboardView {
    func verifiedGroupURLsForDrag(_ item: ClipboardItem) -> [URL] {
        guard let live = clipboard.items.first(where: { $0.id == item.id }) else { return [] }
        guard let urls = live.verifiedFileURLs(using: clipboard.fileProbe) else {
            availability.markMissingIfCurrent(live)
            return []
        }
        return urls
    }

    func dragProvider(for item: ClipboardItem) -> NSItemProvider {
        // Groups use the native multi-item drag surface, never a one-file fallback.
        if item.fileURLs.count > 1 { return NSItemProvider() }
        switch item.type {
        case .files, .images:
            // Asked live when the drag starts, so cached passive availability
            // never authorizes dragging a file replaced since render.
            guard let live = clipboard.items.first(where: { $0.id == item.id }) else { return NSItemProvider() }
            guard let url = live.verifiedFileURLs(using: clipboard.fileProbe)?.first else {
                availability.markMissingIfCurrent(live)
                return NSItemProvider()
            }
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        case .all, .code:
            return NSItemProvider(object: item.text as NSString)
        }
    }

    // MARK: Actions

    /// Copies the clip and flashes "Copied" on its row. A missing file can't be copied.
    func copy(_ item: ClipboardItem) {
        let live = clipboard.items.first(where: { $0.id == item.id }) ?? item
        guard !clipboard.isMissing(live), clipboard.copyToClipboard(live) else {
            availability.markMissingIfCurrent(live)
            LiveActivityCenter.shared.announce(L10n.s("A file is missing. Check its location in Finder."), symbol: "doc.badge.ellipsis", tint: DroppyUI.amberHex)
            return
        }
        withAnimation(ListMotion.animation(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) { copiedID = item.id }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard copiedID == item.id else { return }
            withAnimation(ListMotion.animation(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) { copiedID = nil }
        }
    }

    /// Runs a file action only if the clip is still in Clips and its files
    /// are still the ones copied, checked now rather than when the menu opened.
    func withVerifiedFiles(_ item: ClipboardItem, _ action: ([URL]) -> Void) {
        switch ClipShare.resolve(item, in: clipboard) {
        case .success(let urls): action(urls)
        case .failure(let reason):
            if reason == .missing, let live = clipboard.items.first(where: { $0.id == item.id }) {
                availability.markMissingIfCurrent(live)
            }
            emitFeedback(reason)
        }
    }

    /// Nearby share menu action: verifies every file live on disk first, hands
    /// off to AirDrop, and surfaces actionable feedback if the OS refuses
    /// without marking a valid clip Missing or claiming transfer success.
    func performNearbyShare(_ item: ClipboardItem) {
        switch ClipShare.shareNearby(item, in: clipboard, perform: { nearbyCapability.share($0) }) {
        case .presented:
            // OS accepted the handoff; do not claim transfer success.
            break
        case .blocked(let reason):
            if reason == .missing, let live = clipboard.items.first(where: { $0.id == item.id }) {
                availability.markMissingIfCurrent(live)
            }
            emitFeedback(reason)
        }
    }

    /// User-initiated Locate Original repair for a missing modern single-file clip.
    @discardableResult
    func performLocateOriginal(_ item: ClipboardItem) -> ClipLocateOriginal.Outcome {
        let outcome = ClipLocateOriginal.run(item: item, in: clipboard,
                                             pick: pickOriginal ?? ClipLocateOriginal.pickFile(for:))
        switch outcome {
        case .cancelled:
            break
        case .repaired(let updated, let fb):
            availability.reconcile(with: clipboard.items)
            _ = availability.scheduleCheckIfNeeded(for: updated)
            emitFeedback(title: fb.title, symbol: fb.symbol, tint: fb.tint)
        case .refused(_, let fb):
            emitFeedback(title: fb.title, symbol: fb.symbol, tint: fb.tint)
        }
        return outcome
    }

    func emitFeedback(_ reason: ClipShare.Blocked) {
        let msg = ClipShare.feedback(for: reason)
        emitFeedback(title: msg.title, symbol: msg.symbol, tint: msg.tint)
    }

    func emitFeedback(title: String, symbol: String, tint: String) {
        if let announceFeedback {
            announceFeedback(title, symbol, tint)
        } else {
            LiveActivityCenter.shared.announce(title, symbol: symbol, tint: tint)
        }
    }

    /// Share…: the system picker for the clip's current, verified files,
    /// anchored to its card; otherwise the usual missing-file message.
    func share(_ item: ClipboardItem) {
        if case .blocked(let reason) = ClipShare.share(item, in: clipboard, anchor: shareAnchors.view(for: item.id)) {
            if reason == .missing, let live = clipboard.items.first(where: { $0.id == item.id }) {
                availability.markMissingIfCurrent(live)
            }
            emitFeedback(reason)
        }
    }

    @ViewBuilder func shareAnchor(_ item: ClipboardItem) -> some View {
        if item.type == .files || item.type == .images {
            ClipShare.Anchor(clipID: item.id, anchors: shareAnchors)
        }
    }

    /// Files dropped anywhere on the page become clips. Other kinds of drop are refused.
    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        clipboard.acceptDrop(providers)
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.prompt = L10n.s("Add to Clips")
        // The island sits above modal panels, so lift the picker over it.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        clipboard.addFiles(panel.urls)
    }

}
