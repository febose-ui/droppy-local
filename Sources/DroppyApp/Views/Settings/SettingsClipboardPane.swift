import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Clipboard

struct ClipboardPane: View {
    @ObservedObject private var clipboard = ClipboardService.shared
    @ObservedObject private var sync = ClipboardSync.shared
    @AppStorage(SettingsKey.noEntryLimit, store: .droppy) private var noEntryLimit = false
    @AppStorage(ClipboardService.sizeCapKey, store: .droppy) private var sizeCapMB = ClipboardService.defaultSizeCapMB
    @ObservedObject private var shortcuts = ShortcutCenter.shared
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            // Same rhythm as the other pages: a titled section over one card.
            // The checkboxes carry their own labels, so the card needs no
            // second title repeating the section's.
            SSection(title: L10n.s("Clipboard locations")) {
                SCard {
                    SRowSeparator()
                    HStack(spacing: 18) {
                        SCheck(L10n.s("Menu bar"), key: "clipboard.locationMenuBar")
                        SCheck(L10n.s("Shelf right-click menu"), key: "clipboard.locationShelf")
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .help(L10n.s("Where else the clipboard can be opened from."))
                }
            }
            SSection(title: L10n.s("Clipboard appearance")) {
                SCard {
                    VStack(spacing: 0) {
                        SRowSeparator()
                        // Follow the card's inner width so the preview never
                        // spills past the 704pt column when it has to shrink.
                        GeometryReader { proxy in
                            CloudBanner(
                                width: min(SettingsMetrics.innerWidth, max(1, proxy.size.width)),
                                height: 188,
                                seed: 12
                            ) {
                                ClipCardsMock()
                            }
                        }
                        .frame(height: 188)
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                    }
                    SMenuRow(title: L10n.s("Clipboard layout"), help: L10n.s("How entries are arranged."), key: "clipboard.layout", options: ["New clipboard", "Classic list"], selected: "New clipboard", symbols: ["New clipboard": "rectangle.stack.fill", "Classic list": "list.bullet"])
                    SRow(title: L10n.s("Show")) {
                        HStack(spacing: 18) {
                            SCheck(L10n.s("Type filters"), key: "clipboard.showFilters")
                            SCheck(L10n.s("Titles"), key: "clipboard.showTitles", on: true)
                            SCheck(L10n.s("Source app icon"), key: "clipboard.showSource", on: true)
                        }
                    }
                    SSpeedRow(L10n.s("Animation speed"), key: "clipboard.animationSpeed", help: speedHelp)
                }
            }
            SSection(title: L10n.s("Behavior")) {
                SCard {
                    SRow(title: L10n.s("Keyboard shortcuts"), help: shortcutsHelp, height: 40) {
                        SSetUp(label: shortcuts.summary(for: .clipboard) ?? L10n.s("Set up")) { model.shortcutSheet = .clipboard }
                    }
                    SToggleRow(L10n.s("Tags"), key: "clipboard.tags", on: true, help: L10n.s("Label entries so they are easy to find."))
                    SToggleRow(L10n.s("Star when copied again"), key: "clipboard.copyFavorite", help: L10n.s("A copy that repeats an entry stars it. Has no effect while Skip duplicates is on."))
                    SToggleRow(L10n.s("Focus search when opened"), key: "clipboard.autoFocus", help: L10n.s("Put the cursor in search when the clipboard opens."))
                }
            }
            SSection(title: L10n.s("History"), subtitle: historySubtitle) {
                SCard {
                    SSliderRow(L10n.s("History limit"), key: SettingsKey.historyLimit, range: 10...500, initial: Double(ClipboardService.maximumItems), snap: 10, help: L10n.s("The most entries to keep."), trackWidth: 247, chip: false) { value in
                        L10n.f("%lld of %lld items saved", clipboard.items.count, Int(value))
                    }
                    // The cap only applies without No entry limit; dim the row
                    // rather than let it look like it is still in charge.
                    .disabled(noEntryLimit)
                    .opacity(noEntryLimit ? 0.45 : 1)
                    SToggleRow(L10n.s("No entry limit"), key: SettingsKey.noEntryLimit, help: L10n.s("Keep entries without a cap."))
                    SMenuRow(title: L10n.s("Keep entries for"), help: L10n.s("Delete entries older than this. Pinned clips stay."), key: "clipboard.keepFor", options: ["1 day", "1 week", "1 month", "∞ Forever"], selected: "∞ Forever")
                    SRow(title: L10n.s("Size cap"), help: L10n.s("Delete the oldest clips once saved text and copied images pass this size. Pinned clips stay; 0 uses the 1,000 MB safety cap.")) {
                        HStack(spacing: 9) {
                            Stepper("", value: $sizeCapMB, in: 0...1000, step: 10)
                                .labelsHidden()
                                .controlSize(.small)
                                .accessibilityLabel(L10n.s("Size cap"))
                                .accessibilityValue(sizeCapText)
                            Text(sizeCapText)
                                .font(DroppyUI.emphasisFont())
                                .fixedSize()
                                .padding(.horizontal, DroppyUI.Space.m)
                                .frame(height: 26)
                                .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
                                .accessibilityHidden(true)
                        }
                    }
                    SMenuRow(title: L10n.s("Pinned entries"), help: L10n.s("Where pinned entries sort."), key: "clipboard.pinnedOrder", options: ["Before favorites", "After favorites"], selected: "Before favorites")
                    SToggleRow(L10n.s("Skip duplicates"), key: SettingsKey.rejectDuplicates, help: L10n.s("Ignore a copy that is already saved."))
                    SToggleRow(L10n.s("Sync clipboard history"), key: ClipboardSync.enabledKey, help: L10n.s("Share text clips with your other Macs through iCloud Drive. Files, images and passwords stay here."))
                    if sync.isEnabled, let problem = sync.writeProblem {
                        SRowSeparator()
                        SyncProblemNotice(problem: problem)
                    }
                    SButtonRow(title: L10n.s("Import from another app"), help: L10n.s("A JSON export, or text with clips split by blank lines."), button: L10n.s("Import history…")) { importHistory() }
                }
                clearActions
            }
            SSection(title: L10n.s("Importers"), subtitle: L10n.s("Read a file you choose. Nothing is written back to the other app.")) {
                SCard {
                    SButtonRow(title: L10n.s("Maccy"), help: L10n.s("Choose a Maccy history export (JSON)."), button: L10n.s("Choose file…")) { importMaccy() }
                    SButtonRow(title: L10n.s("Raycast"), help: L10n.s("Choose a Raycast clipboard export, or its local database for a read-only query."), button: L10n.s("Choose file…")) { importRaycast() }
                }
            }
            SSection(title: L10n.s("Encryption")) {
                SCard {
                    SRow(title: L10n.s("Encrypt history"), help: Self.encryptionHelp) {
                        SSwitch(isOn: encryptionBinding, label: L10n.s("Encrypt history"))
                            .accessibilityLabel(L10n.s("Encrypt history"))
                    }
                    if clipboard.historyUnavailable {
                        SRowSeparator()
                        ClipboardStatusNotice(
                            title: L10n.s("History can’t be decrypted"),
                            detail: L10n.s("The saved clips were left untouched. Without the Keychain key they cannot be recovered, so nothing is shown rather than a made-up value.")
                        )
                    }
                }
            }
            SSection(title: L10n.s("Privacy")) {
                SCard {
                    SToggleRow(L10n.s("Skip passwords"), key: "clipboard.skipPasswords", on: true, help: L10n.s("Never save items a password manager marks as private."))
                    SToggleRow(L10n.s("Clear history on quit"), key: SettingsKey.clearOnQuit, help: L10n.s("Empty the clipboard history when Droppy quits. Pinned clips stay."))
                }
            }
            SSection(title: L10n.s("Excluded apps"), subtitle: L10n.s("Copies made in these apps stay out of the history."), trailingSpace: 0) {
                SAppList(key: SettingsKey.excludedApps)
            }
        }
    }

    /// The History header says why it may be empty, and whether tracking is
    /// paused. Encryption failures are explained by their own notice instead,
    /// so an empty list is never presented as "nothing was ever copied".
    private var historySubtitle: String? {
        if clipboard.isPaused { return L10n.s("History paused") }
        if clipboard.historyUnavailable { return nil }
        return clipboard.items.isEmpty ? L10n.s("Clipboard is empty") : nil
    }

    private var sizeCapText: String {
        L10n.f("%lld MB", sizeCapMB == 0 ? ClipboardService.absoluteMaximumSizeCapMB : sizeCapMB)
    }

    /// Clearing keeps a 20-second undo in the service; the row appears only
    /// while that undo really exists, so it never promises a recovery window
    /// that has already closed.
    private var clearActions: some View {
        HStack(spacing: 10) {
            if clipboard.canUndoClear {
                SSetUp(label: L10n.s("Undo clear"), name: L10n.s("Undo clear"), chevron: false) {
                    clipboard.undoClear()
                    model.show(L10n.s("Clipboard clear undone"))
                }
            }
            Spacer(minLength: 8)
            SSetUp(label: L10n.s("Clear history (pinned clips stay)"), name: L10n.s("Clear history (pinned clips stay)"), chevron: false) {
                clipboard.clearAll()
                model.show(clipboard.canUndoClear
                           ? L10n.s("Clipboard cleared · undo available")
                           : L10n.s("Nothing was removed."))
            }
        }
    }

    private var encryptionBinding: Binding<Bool> {
        Binding(
            get: { clipboard.isEncryptionEnabled },
            set: { enabled in
                if let problem = clipboard.setEncryptionEnabled(enabled) {
                    model.show(problem)
                } else {
                    model.show(enabled ? L10n.s("History is now encrypted") : L10n.s("History is now stored unencrypted"))
                }
            }
        )
    }

    /// Reads another app's export with an open panel; nothing is written back.
    @MainActor
    private func importHistory() {
        guard let url = chooseImportFile(message: L10n.s("Choose a clipboard history export")) else { return }
        let loader = OffMainValueLoader<[String]?> {
            guard let data = Self.readBoundedImport(from: url) else { return nil }
            return ClipboardService.parseImport(data)
        }
        let ticket = loader.loadFresh()
        let fileName = url.lastPathComponent
        Task { @MainActor in
            guard let resolved = await loader.resolved(ticket), let texts = resolved else { return }
            guard !texts.isEmpty else {
                model.show(L10n.f("No clips found in %@", fileName))
                return
            }
            let added = clipboard.importTexts(texts)
            model.show(added == 0 ? L10n.s("Everything there is already saved")
                                  : L10n.f(added == 1 ? "Imported %lld clip" : "Imported %lld clips", added))
        }
    }

    private static var encryptionHelp: String { L10n.s("""
    Off until you switch it on. A random key is kept in this Mac’s Keychain (local.febose.droppy.clipboard). Turning this on encrypts the saved history once; turning it off writes it back as plain text. If the key is lost the history cannot be recovered — Droppy says so instead of showing invented clips.
    """) }

    /// Both importers begin with a file the owner picks. No automatic scan.
    @MainActor
    private func chooseImportFile(message: String, allowOther: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText, .text]
        panel.allowsOtherFileTypes = allowOther
        panel.allowsMultipleSelection = false
        panel.message = message
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    @MainActor
    private func importMaccy() {
        guard let url = chooseImportFile(message: L10n.s("Choose a Maccy history export")) else { return }
        let loader = OffMainValueLoader<[String]> {
            ClipImporters.parseMaccy(Self.readBoundedImport(from: url) ?? Data())
        }
        finishImport(loader: loader, source: .maccy, fileName: url.lastPathComponent)
    }

    @MainActor
    private func importRaycast() {
        guard let url = chooseImportFile(message: L10n.s("Choose a Raycast clipboard export or database"), allowOther: true) else { return }
        let isDatabase = ["sqlite", "sqlite3", "db"].contains(url.pathExtension.lowercased())
        let loader = OffMainValueLoader<[String]> {
            if isDatabase { return ClipImporters.raycastDatabaseTexts(database: url) }
            return ClipImporters.parseRaycastExport(Self.readBoundedImport(from: url) ?? Data())
        }
        finishImport(loader: loader, source: .raycast, fileName: url.lastPathComponent)
    }

    @MainActor
    private func finishImport(loader: OffMainValueLoader<[String]>, source: ClipImporters.Source, fileName: String) {
        let ticket = loader.loadFresh()
        Task { @MainActor in
            guard let texts = await loader.resolved(ticket) else { return }
            let clips = ClipImporters.items(from: texts, source: source)
            let added = clipboard.importClips(clips)
            model.show(added == 0 ? L10n.f("No new clips in %@", fileName)
                                  : L10n.f(added == 1 ? "Imported %lld clip from %@" : "Imported %lld clips from %@", added, source.label))
        }
    }

    nonisolated private static func readBoundedImport(from url: URL, maxBytes: Int = 50 * 1024 * 1024) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maxBytes else { return nil }
        return try? Data(contentsOf: url)
    }
}

/// An honest notice for a failing clipboard sync write, shown only while sync
/// is on and the last write failed. Not a control: there is nothing to toggle
/// here, and it never asks for a permission.
struct SyncProblemNotice: View {
    let problem: String

    var body: some View {
        ClipboardStatusNotice(title: L10n.s("Sync couldn’t save"), detail: problem)
    }
}

/// A status line inside a card: a symbol, a short title and a wrapped
/// explanation. It never draws a control, so a status can not look actionable
/// when there is nothing behind it.
struct ClipboardStatusNotice: View {
    var symbol = "exclamationmark.triangle.fill"
    var tint = DroppyUI.caution
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(DroppyUI.systemFont(.s15))
                .foregroundStyle(tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DroppyUI.emphasisFont(.semibold))
                Text(detail)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(DroppyUI.Space.ml)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.f("%@. %@", title, detail))
    }
}

struct ClipCardsMock: View {
    /// The bleed past the banner's bottom edge is a default-type detail. Once
    /// the labels scale with Dynamic Type, keeping it would push them outside
    /// the blue banner and leave them floating on the pane, so they stay
    /// inside instead.
    static func bleedsBelowBanner(scale: CGFloat = DroppyUI.typeScale) -> Bool {
        scale < 1.05
    }

    private var bleedsBelowBanner: Bool { Self.bleedsBelowBanner() }

    var body: some View {
        HStack(spacing: 7) {
            card(selected: true, kind: L10n.s("Screenshot"), symbol: "circle.fill", tint: DroppyUI.Palette.screenshotBlue) {
                Image(systemName: "photo").font(DroppyUI.font(26)).foregroundStyle(DroppyUI.whiteForeground(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            card(kind: L10n.s("Text"), symbol: "minus", tint: DroppyUI.caution) {
                sample(L10n.s("Meeting moved to three, notes are in the shared folder."))
            }
            card(kind: L10n.s("Work"), symbol: "circle.fill", tint: DroppyUI.Palette.screenshotBlue) {
                sample(L10n.s("Back up the project before Friday and tag the release."))
            }
        }
        .padding(7)
        .background(.black, in: RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous))
        .padding(.horizontal, DroppyUI.Space.ml)
        .padding(.top, 50)
        .padding(.bottom, bleedsBelowBanner ? -14 : 8)
    }

    private func sample(_ text: String) -> some View {
        Text(text)
            .font(DroppyUI.captionFont(.medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(DroppyUI.Space.m)
    }

    private func card<Content: View>(selected: Bool = false, kind: String, symbol: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .bottom) {
            content()
            HStack(spacing: 4) {
                Image(systemName: symbol).font(DroppyUI.captionFont()).foregroundStyle(tint)
                Text(kind).font(DroppyUI.captionFont(.bold)).foregroundStyle(.white)
            }
            .padding(.horizontal, DroppyUI.Space.sm)
            .frame(minHeight: 18 * DroppyUI.typeScale)
            .background(.white.opacity(selected ? 0.12 : 0), in: Capsule())
            .padding(.bottom, DroppyUI.Space.xs)
        }
        .frame(maxWidth: .infinity)
        .background(DroppyUI.Palette.recessedPanel, in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                .strokeBorder(selected ? .white.opacity(DroppyUI.Opacity.a90) : .white.opacity(DroppyUI.Opacity.a12), lineWidth: selected ? 2 : 1)
        }
    }
}
