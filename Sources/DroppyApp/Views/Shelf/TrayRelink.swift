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
    /// The file moved but Locate File can find it: the headline becomes a
    /// button that locates it and then continues the blocked action.
    var offersLocate = false

    static let width: CGFloat = 66
    static let minimumScale: CGFloat = 0.85
    static let fontSize: CGFloat = 7

    /// Whether the headline fits the tile's line at full size. Shrinking to
    /// `minimumScale` is only a fallback for font differences; an offscreen
    /// render showed SwiftUI truncating before it scaled, so the test
    /// allows no shrink at all.
    @MainActor var fitsTile: Bool {
        let font = NSFont.systemFont(ofSize: Self.fontSize, weight: .semibold)
        let chrome: CGFloat = offersLocate ? Self.buttonPadding * 2 + Self.iconAllowance : 0
        return (short as NSString).size(withAttributes: [.font: font]).width + chrome <= Self.width
    }

    /// Horizontal padding inside the Locate headline's capsule.
    static let buttonPadding: CGFloat = 3
    /// The magnifier glyph and its gap in the Locate headline.
    static let iconAllowance: CGFloat = 11
}

/// A tile action that can be blocked by a moved file and resumed once
/// Locate File has found it.
enum TrayFileAction: Equatable {
    case share
    case quickLook
    case shareWithDroppy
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

    /// Locate File started from a blocked action's notice. Only a
    /// successful link resumes `action`, exactly once; cancel and refusals
    /// drop it. `perform` re-resolves and re-verifies the file itself, so
    /// resuming never trusts the path picked here.
    static func locate(item: ShelfTrayStore.Item, in tray: ShelfTrayStore,
                       pick: (ShelfTrayStore.Item) -> URL?,
                       thenResume action: TrayFileAction?,
                       perform: (TrayFileAction) -> Void) -> TrayRelinkFeedback {
        let feedback = run(item: item, in: tray, pick: pick)
        if feedback == .cleared, let action { perform(action) }
        return feedback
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
        case .unreadable:
            return TrayTileNotice(short: L10n.s("Unreadable file"),
                                  detail: L10n.s("The chosen file can’t be read. Check its permissions."))
        case .saveFailed:
            return TrayTileNotice(short: L10n.s("Couldn’t relink"),
                                  detail: L10n.s("Droppy couldn’t save the new location. Try again."))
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
