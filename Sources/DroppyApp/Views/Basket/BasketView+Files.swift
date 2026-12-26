import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension BasketContent {
    var files: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sections) { section in
                    if let folder = section.folder {
                        folderHeader(folder, members: section.items.count)
                    }
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(section.items) { item in
                            TrayFileTile(item: item, tray: store, isSelected: selectedIDs.contains(item.id), onSelect: {
                                toggleSelection(item)
                            }, reviewInRecipes: {
                                startReview(items: [item], scope: .file(item.id, name: item.name), label: item.name)
                            })
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
        }
        .clipShape(well)
    }

    var selectedItems: [ShelfTrayStore.Item] {
        store.items.filter { selectedIDs.contains($0.id) }
    }

    var selectionHasMissing: Bool {
        selectedItems.contains { $0.isMissing() }
    }

    var selectionActions: some View {
        HStack(spacing: 6) {
            Text(L10n.f("%lld selected", selectedItems.count))
                .font(DroppyUI.captionFont(.medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 2)
            trayAction("checkmark.shield", checkingEvidence ? L10n.s("Checking…") : L10n.s("Check selected files")) { checkSelected() }
                .disabled(actionBusy || checkingEvidence || !selectedItems.contains(where: { $0.outputSignet != nil }))
            trayAction("link", L10n.f("Copy local link · %@ · %@ · ⇧⌘S", LocalShareLink.limitsSummary, LocalShareLink.expirySummary)) { perform(.share) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("doc.zipper", L10n.s("Zip · ⇧⌘Z")) { perform(.zip) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("archivebox", L10n.s("Unzip · ⇧⌘U")) { perform(.unzip) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("folder.badge.plus", L10n.s("Pack · ⇧⌘P")) { perform(.pack) }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            Button(L10n.s("Clear")) { selectedIDs.removeAll() }
                .font(DroppyUI.captionFont(.semibold))
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(actionBusy)
        }
        .padding(.horizontal, 4)
    }

    /// The explicit drag-safety path: platform drag cannot await, so the user
    /// can ask for a bounded evidence check of the selected rows first. The
    /// result updates the same stale set the drag provider consults — honest
    /// at check time, never a guarantee about a later drag.
    func checkSelected() {
        let rows = selectedItems.filter { $0.outputSignet != nil }
        guard !rows.isEmpty, !checkingEvidence else { return }
        checkingEvidence = true
        Task { @MainActor in
            defer { checkingEvidence = false }
            var drifted = 0
            for row in rows {
                if Task.isCancelled { return }
                if case .failure = await TrayShare.preflight(row, in: store) { drifted += 1 }
            }
            if drifted == 0 {
                LiveActivityCenter.shared.announce(
                    L10n.f("All %lld checked files match their review", rows.count),
                    symbol: "checkmark.circle.fill", tint: DroppyUI.successHex)
            } else {
                LiveActivityCenter.shared.announce(
                    L10n.f("%lld of %lld files changed since review", drifted, rows.count),
                    symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
            }
        }
    }

    func trayAction(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 20)
                .background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    enum TrayBatchAction { case share, zip, unzip, pack }

    func toggleSelection(_ item: ShelfTrayStore.Item) {
        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
    }

    func perform(_ action: TrayBatchAction) {
        let selected = selectedItems
        guard !selected.isEmpty, !actionBusy, !selected.contains(where: { $0.isMissing() }) else { return }
        actionBusy = true
        Task { @MainActor in
            defer { actionBusy = false }
            // Rows carrying reviewed evidence are preflighted before anything
            // reads their content: drifted rows are excluded and surface as
            // Changed, the unaffected rows still act, and the selection keeps
            // the excluded rows so the user can decide about them. Nothing is
            // silently dropped — the announcement carries exact counts.
            var usable: [ShelfTrayStore.Item] = []
            var excludedIDs: Set<UUID> = []
            for row in selected {
                if row.outputSignet != nil {
                    if case .success = await TrayShare.preflight(row, in: store) {
                        usable.append(row)
                    } else { excludedIDs.insert(row.id) }
                } else {
                    usable.append(row)
                }
            }
            let urls = usable.map(\.url)
            let excluded = excludedIDs.count
            if !urls.isEmpty, excluded > 0 {
                LiveActivityCenter.shared.announce(
                    L10n.f("%lld of %lld files used · %lld changed since review", urls.count, selected.count, excluded),
                    symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
            }
            guard !urls.isEmpty else {
                if excluded > 0 {
                    LiveActivityCenter.shared.announce(
                        L10n.s("Changed files were not used. Review them again first."),
                        symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
                }
                return
            }
            do {
                let outputs: [URL]
                let message: String
                switch action {
                case .share:
                    let result = await ShareLinks.zipAndCopyLocalLink(urls: urls)
                    guard let archive = result.archive else {
                        if case .failure(let failure) = result { throw NSError(domain: "DroppyShare", code: 1, userInfo: [NSLocalizedDescriptionKey: failure]) }
                        throw TransformError.exportFailed
                    }
                    outputs = [archive]
                    message = L10n.s("Local link copied")
                case .zip:
                    outputs = [try await TrayFileActions.zip(urls)]
                    message = L10n.s("Zip made")
                case .unzip:
                    outputs = try await TrayFileActions.unzip(urls)
                    message = L10n.s("Archive unpacked")
                case .pack:
                    outputs = [try TrayFileActions.packIntoFolder(urls)]
                    message = L10n.s("Packed into a folder")
                }
                store.add(outputs)
                // Excluded rows keep their selection: they still need the
                // user's decision. A clean run clears as it always did.
                selectedIDs = excludedIDs
                LiveActivityCenter.shared.announce(message, symbol: "checkmark.circle.fill", tint: DroppyUI.successHex)
            } catch {
                LiveActivityCenter.shared.announce(error.localizedDescription, symbol: "exclamationmark.triangle.fill", tint: DroppyUI.amberHex)
            }
        }
    }

    var sections: [TrayFolderGrouping.Section] {
        TrayFolderGrouping.sections(folders: store.folders, items: store.items)
    }

    /// A folder's group header: name, member count, keep/remove in the menu,
    /// and a drop target that files land inside the group.
    func folderHeader(_ folder: ShelfTrayStore.Folder, members: Int) -> some View {
        let pinned = store.pinnedFolders.contains(folder.path)
        return HStack(spacing: 5) {
            Image(systemName: "folder.fill")
                .font(.system(size: 10))
                .accessibilityHidden(true)
            Text(folder.name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(String(members))
                .font(DroppyUI.captionFont())
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize()
            Spacer()
            if pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(DroppyUI.amber)
            }
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.white.opacity(folderDropTarget == folder.id ? 0.14 : 0.04),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .contextMenu {
            Button(L10n.s("Review folder in Drop Recipes")) {
                let members = store.items(inFolder: folder.id)
                startReview(items: members, scope: .folder(id: folder.id, name: folder.name), label: folder.name)
            }
            Button(L10n.s("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path)])
            }
            Button(pinned ? L10n.s("Stop keeping folder") : L10n.s("Keep folder")) { store.togglePinnedFolder(folder.path) }
            Button(L10n.s("Remove folder"), role: .destructive) { store.removeFolder(folder.id) }
        }
        .onDrop(of: [.fileURL], isTargeted: folderDropBinding(for: folder.id)) { store.accept($0, intoFolder: folder.id) }
        .help(Text(L10n.s("Drop a file here to add it to the folder")))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(folder.name)
        .accessibilityValue(L10n.f(members == 1 ? "%lld file" : "%lld files", members)
                            + (pinned ? " · " + L10n.s("Pin") : ""))
        .accessibilityHint(L10n.s("Drop a file here to add it to the folder"))
    }

    func folderDropBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { folderDropTarget == id },
            set: { folderDropTarget = $0 ? id : nil }
        )
    }
}
