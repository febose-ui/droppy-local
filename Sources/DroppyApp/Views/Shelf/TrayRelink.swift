import AppKit

/// What one Locate File attempt means for the tile. `silent` leaves the
/// current state alone (picker cancelled), `cleared` restores the normal
/// tile after a successful link, `message` shows actionable feedback and
/// keeps the entry Missing so Locate File… can be retried or the row
/// removed.
enum TrayRelinkFeedback: Equatable {
    case silent
    case cleared
    case message(TrayTileNotice)
}

/// What the tray tile says on its one message line. The full sentence never
/// fit there: the line is 66pt of 7pt text, so even the shortest messages
/// were cut to "This file is missing. Choose Lo…". `short` is the headline
/// the tile draws (one line, shrinking at most to `minimumScale`); `detail`
/// is the whole explanation, used for the tooltip, the accessibility label
/// and the VoiceOver announcement.
struct TrayTileNotice: Equatable, Hashable {
    let short: String
    let detail: String

    static let width: CGFloat = 66
    static let minimumScale: CGFloat = 0.85
    static let fontSize: CGFloat = 7

    /// Whether `short` fits the tile's line at the smallest allowed scale.
    @MainActor var fitsTile: Bool {
        let font = NSFont.systemFont(ofSize: Self.fontSize, weight: .semibold)
        return (short as NSString).size(withAttributes: [.font: font]).width * Self.minimumScale <= Self.width
    }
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
        guard let notice = notice(for: tray.relink(id: item.id, to: url)) else { return .cleared }
        return .message(notice)
    }

    /// The tile notice for a refused pick; nil when the pick linked.
    static func notice(for result: ShelfTrayStore.RelinkResult) -> TrayTileNotice? {
        switch result {
        case .linked:
            return nil
        case .wrongFile:
            return TrayTileNotice(short: L10n.s("Wrong file"),
                                  detail: L10n.s("That isn't the missing file. Try the original again."))
        case .vanished:
            return TrayTileNotice(short: L10n.s("Unavailable"),
                                  detail: L10n.s("That file is no longer available. Try again or remove the entry."))
        case .alreadyInTray:
            return TrayTileNotice(short: L10n.s("Already here"),
                                  detail: L10n.s("That file is already in the tray."))
        case .notAFile:
            return TrayTileNotice(short: L10n.s("Not a file"),
                                  detail: L10n.s("Choose a file, not a folder."))
        case .notEligible:
            return TrayTileNotice(short: L10n.s("Can't relink"),
                                  detail: L10n.s("This entry can't be relinked."))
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
