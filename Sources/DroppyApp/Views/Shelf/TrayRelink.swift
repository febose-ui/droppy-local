import AppKit

/// What one Locate File attempt means for the tile. `silent` leaves the
/// current state alone (picker cancelled), `cleared` restores the normal
/// tile after a successful link, `message` shows actionable feedback and
/// keeps the entry Missing so Locate File… can be retried or the row
/// removed.
enum TrayRelinkFeedback: Equatable {
    case silent
    case cleared
    case message(String)
}

/// One Locate File attempt, with the picker injectable so tests drive the
/// cancel / wrong-file / retry paths without a real NSOpenPanel.
@MainActor
enum TrayRelinkFlow {
    /// `pick` returns the chosen file URL, or nil when the picker is
    /// cancelled. Cancel is silent by design: no store call, no message.
    static func run(item: ShelfTrayStore.Item, in tray: ShelfTrayStore,
                    pick: (ShelfTrayStore.Item) -> URL?) -> TrayRelinkFeedback {
        guard let url = pick(item) else { return .silent }
        switch tray.relink(id: item.id, to: url) {
        case .linked:
            return .cleared
        case .wrongFile:
            return .message(L10n.s("That isn't the missing file. Try the original again."))
        case .vanished:
            return .message(L10n.s("That file is no longer available. Try again or remove the entry."))
        case .alreadyInTray:
            return .message(L10n.s("That file is already in the tray."))
        case .notAFile:
            return .message(L10n.s("Choose a file, not a folder."))
        case .notEligible:
            return .message(L10n.s("This entry can't be relinked."))
        }
    }

    /// The production picker: a single-file open panel raised above the
    /// island, starting in the missing file's last known folder when it
    /// still exists.
    static func pickFile(for item: ShelfTrayStore.Item) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = L10n.s("Locate File")
        panel.prompt = L10n.s("Locate File")
        let parent = item.url.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: parent.path) { panel.directoryURL = parent }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }
}
