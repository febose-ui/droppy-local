import AppKit

/// User-initiated Locate Original flow for a missing modern single-file Clip.
///
/// Mirrors `TrayRelinkFlow` while keeping Clips' stricter identity contract:
/// - Only single-file clips with one captured stable v2 `FileIdentity` qualify.
/// - Only the exact moved original (matching volume UUID + file number) is
///   accepted; selecting any other file fails closed with guidance to copy it
///   as a new clip.
/// - Cancel is silent; stale clips (removed, recreated, or already repaired
///   while the picker was open) leave history untouched.
@MainActor
enum ClipLocateOriginal {
    struct Feedback: Equatable {
        let title: String
        let symbol: String
        let tint: String
    }

    enum Outcome: Equatable {
        case cancelled
        case repaired(ClipboardItem, Feedback)
        case refused(ClipboardService.LocateOriginalResult, Feedback)
    }

    /// Runs one Locate Original attempt for `item` (captured when the action
    /// began so stale changes while the picker is open are detected).
    @discardableResult
    static func run(
        item: ClipboardItem,
        in clipboard: ClipboardService,
        pick: @MainActor (ClipboardItem) -> URL? = { pickFile(for: $0) }
    ) -> Outcome {
        let expected = ClipAvailabilityKey(item)
        guard let url = pick(item) else { return .cancelled }
        let result = clipboard.locateOriginal(id: item.id, expected: expected, to: url)
        switch result {
        case .repaired(let updated):
            return .repaired(updated, feedback(for: result))
        default:
            return .refused(result, feedback(for: result))
        }
    }

    static func feedback(for result: ClipboardService.LocateOriginalResult) -> Feedback {
        switch result {
        case .repaired:
            return Feedback(
                title: L10n.s("Original file linked."),
                symbol: "checkmark.circle.fill",
                tint: DroppyUI.successHex
            )
        case .wrongFile:
            return Feedback(
                title: L10n.s("That isn't the original file. Select the moved original, or copy this file as a new clip."),
                symbol: "doc.badge.ellipsis",
                tint: DroppyUI.amberHex
            )
        case .unverifiable:
            return Feedback(
                title: L10n.s("Couldn't verify that file or volume. Copy the desired file as a new clip instead."),
                symbol: "exclamationmark.triangle.fill",
                tint: DroppyUI.amberHex
            )
        case .duplicateDestination:
            return Feedback(
                title: L10n.s("Another clip already uses that file."),
                symbol: "doc.on.doc",
                tint: DroppyUI.amberHex
            )
        case .vanished:
            return Feedback(
                title: L10n.s("That file is no longer available. Try again or remove the clip."),
                symbol: "doc.badge.ellipsis",
                tint: DroppyUI.amberHex
            )
        case .stale:
            return Feedback(
                title: L10n.s("This clip changed while the picker was open."),
                symbol: "clock.arrow.circlepath",
                tint: DroppyUI.amberHex
            )
        case .notEligible:
            return Feedback(
                title: L10n.s("This clip can't be repaired. Copy the desired file as a new clip instead."),
                symbol: "doc.badge.ellipsis",
                tint: DroppyUI.amberHex
            )
        }
    }

    /// Configures a native single-item `NSOpenPanel` starting in the missing
    /// file's last known parent folder if it still exists (no auto-search, no
    /// new privileges). Separated from `runModal()` so tests verify panel setup
    /// without showing a modal window or activating the app.
    static func configurePanel(for item: ClipboardItem) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.s("Locate Original")
        panel.prompt = L10n.s("Locate Original")
        let parent = URL(fileURLWithPath: item.text).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: parent.path) {
            panel.directoryURL = parent
        }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        return panel
    }

    static func pickFile(for item: ClipboardItem) -> URL? {
        let panel = configurePanel(for: item)
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }
}
