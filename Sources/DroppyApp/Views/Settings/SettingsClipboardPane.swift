import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Clipboard

struct ClipboardPane: View {
    @ObservedObject private var clipboard = ClipboardService.shared
    @ObservedObject private var sync = ClipboardSync.shared
    @AppStorage(SettingsKey.historyLimit, store: .droppy) private var historyLimit = Double(ClipboardService.maximumItems)
    @AppStorage(ClipboardService.sizeCapKey, store: .droppy) private var sizeCapMB = ClipboardService.defaultSizeCapMB
    @ObservedObject private var shortcuts = ShortcutCenter.shared
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        SPage {
            SSection {
                SCard {
                    SRow(title: "Clipboard locations", help: "Where else the clipboard can be opened from.") {
                        HStack(spacing: 18) {
                            SCheck("Menu bar", key: "clipboard.locationMenuBar")
                            SCheck("Shelf right-click menu", key: "clipboard.locationShelf")
                        }
                    }
                }
            }
            SSection(title: "Clipboard appearance") {
                SCard {
                    VStack(spacing: 0) {
                        SRowSeparator()
                        CloudBanner(width: SettingsMetrics.innerWidth, height: 188, seed: 12) { ClipCardsMock() }
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 8)
                    }
                    SMenuRow(title: "Clipboard layout", help: "How entries are arranged.", key: "clipboard.layout", options: ["New clipboard", "Classic list"], selected: "New clipboard", symbols: ["New clipboard": "rectangle.stack.fill", "Classic list": "list.bullet"])
                    SRow(title: "Show") {
                        HStack(spacing: 18) {
                            SCheck("Type filters", key: "clipboard.showFilters")
                            SCheck("Titles", key: "clipboard.showTitles", on: true)
                            SCheck("Source app icon", key: "clipboard.showSource", on: true)
                        }
                    }
                    SSpeedRow("Animation speed", key: "clipboard.animationSpeed", help: speedHelp)
                }
            }
            SSection(title: "Behavior") {
                SCard {
                    SRow(title: "Keyboard shortcuts", help: shortcutsHelp, height: 41) {
                        SSetUp(label: shortcuts.summary(for: .clipboard) ?? "Set up") { model.shortcutSheet = .clipboard }
                    }
                    SToggleRow("Tags", key: "clipboard.tags", on: true, help: "Label entries so they are easy to find.")
                    SToggleRow("Star when copied again", key: "clipboard.copyFavorite", help: "A copy that repeats an entry stars it. Has no effect while Skip duplicates is on.")
                    SToggleRow("Focus search when opened", key: "clipboard.autoFocus", help: "Put the cursor in search when the clipboard opens.")
                }
            }
            SSection(title: "History") {
                SCard {
                    SSliderRow("History limit", key: SettingsKey.historyLimit, range: 10...500, initial: Double(ClipboardService.maximumItems), snap: 10, help: "The most entries to keep.", trackWidth: 247, chip: false) { value in
                        "\(clipboard.items.count) of \(Int(value)) items saved"
                    }
                    SToggleRow("No entry limit", key: SettingsKey.noEntryLimit, help: "Keep entries without a cap.")
                    SMenuRow(title: "Keep entries for", help: "Delete entries older than this. Pinned clips stay.", key: "clipboard.keepFor", options: ["1 day", "1 week", "1 month", "∞ Forever"], selected: "∞ Forever")
                    SRow(title: "Size cap", help: "Delete the oldest clips once saved text and copied images pass this size. Pinned clips stay; 0 turns the cap off.") {
                        HStack(spacing: 9) {
                            Stepper("", value: $sizeCapMB, in: 0...1000, step: 10)
                                .labelsHidden()
                                .controlSize(.small)
                            Text(sizeCapMB == 0 ? "Off" : "\(sizeCapMB) MB")
                                .font(.system(size: 13))
                                .fixedSize()
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                    SMenuRow(title: "Pinned entries", help: "Where pinned entries sort.", key: "clipboard.pinnedOrder", options: ["Before favorites", "After favorites"], selected: "Before favorites")
                    SToggleRow("Skip duplicates", key: SettingsKey.rejectDuplicates, help: "Ignore a copy that is already saved.")
                    SToggleRow("Sync clipboard history", key: ClipboardSync.enabledKey, help: "Share text clips with your other Macs through iCloud Drive. Files, images and passwords stay here.")
                    if sync.isEnabled, let problem = sync.writeProblem {
                        SyncProblemNotice(problem: problem)
                    }
                    SButtonRow(title: "Import from another app", help: "A JSON export, or text with clips split by blank lines.", button: "Import history…") { importHistory() }
                }
                .padding(.bottom, 15)
                SLooseButton(title: "Clear all except pinned") {
                    clipboard.clearAll()
                    model.show("Cleared everything except pinned clips")
                }
            }
            SSection(title: "Importers", subtitle: "Read a file you choose. Nothing is written back to the other app.") {
                SCard {
                    SButtonRow(title: "Maccy", help: "Choose a Maccy history export (JSON).", button: "Choose file…") { importMaccy() }
                    SButtonRow(title: "Raycast", help: "Choose a Raycast clipboard export, or its local database for a read-only query.", button: "Choose file…") { importRaycast() }
                }
            }
            SSection(title: "Encryption") {
                SCard {
                    SRow(title: "Encrypt history", help: Self.encryptionHelp) {
                        Toggle("", isOn: Binding(
                            get: { clipboard.isEncryptionEnabled },
                            set: { enabled in
                                if let problem = clipboard.setEncryptionEnabled(enabled) {
                                    model.show(problem)
                                } else {
                                    model.show(enabled ? "History is now encrypted" : "History is now stored unencrypted")
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                    if clipboard.historyUnavailable {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(Color(hex: "#F0B249"))
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("History can’t be decrypted")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("The saved clips were left untouched. Without the Keychain key they cannot be recovered, so nothing is shown rather than a made-up value.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(12)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("History can’t be decrypted. The saved clips were left untouched.")
                    }
                }
            }
            SSection(title: "Privacy") {
                SCard {
                    SToggleRow("Skip passwords", key: "clipboard.skipPasswords", on: true, help: "Never save items a password manager marks as private.")
                    SToggleRow("Clear history on quit", key: SettingsKey.clearOnQuit, help: "Empty the clipboard history when Droppy quits. Pinned clips stay.")
                }
            }
            SSection(title: "Excluded apps", subtitle: "Copies made in these apps stay out of the history.", trailingSpace: 0) {
                SAppList(key: SettingsKey.excludedApps)
            }
        }
    }

    /// Reads another app's export with an open panel; nothing is written back.
    private func importHistory() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText, .text]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a clipboard history export"
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url) else { return }
        let texts = ClipboardService.parseImport(data)
        guard !texts.isEmpty else {
            model.show("No clips found in \(url.lastPathComponent)")
            return
        }
        let added = clipboard.importTexts(texts)
        model.show(added == 0 ? "Everything there is already saved" : "Imported \(added) clip\(added == 1 ? "" : "s")")
    }

    private static let encryptionHelp = """
    Off until you switch it on. A random key is kept in this Mac’s Keychain (local.febose.droppy.clipboard). Turning this on encrypts the saved history once; turning it off writes it back as plain text. If the key is lost the history cannot be recovered — Droppy says so instead of showing invented clips.
    """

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
        guard let url = chooseImportFile(message: "Choose a Maccy history export") else { return }
        let loader = OffMainValueLoader<[String]> {
            ClipImporters.parseMaccy((try? Data(contentsOf: url)) ?? Data())
        }
        finishImport(loader: loader, source: .maccy, fileName: url.lastPathComponent)
    }

    @MainActor
    private func importRaycast() {
        guard let url = chooseImportFile(message: "Choose a Raycast clipboard export or database", allowOther: true) else { return }
        let isDatabase = ["sqlite", "sqlite3", "db"].contains(url.pathExtension.lowercased())
        let loader = OffMainValueLoader<[String]> {
            if isDatabase { return ClipImporters.raycastDatabaseTexts(database: url) }
            return ClipImporters.parseRaycastExport((try? Data(contentsOf: url)) ?? Data())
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
            model.show(added == 0 ? "No new clips in \(fileName)" : "Imported \(added) clip\(added == 1 ? "" : "s") from \(source.label)")
        }
    }
}

/// An honest notice for a failing clipboard sync write, shown only while sync
/// is on and the last write failed. Not a control: there is nothing to toggle
/// here, and it never asks for a permission.
struct SyncProblemNotice: View {
    let problem: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Color(hex: "#F0B249"))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text("Sync couldn’t save")
                    .font(.system(size: 13, weight: .semibold))
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sync couldn’t save. \(problem)")
    }
}

struct ClipCardsMock: View {
    var body: some View {
        HStack(spacing: 7) {
            card(selected: true, kind: "Screenshot", symbol: "circle.fill", tint: Color(hex: "#60A5FA")) {
                Image(systemName: "photo").font(.system(size: 26)).foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            card(kind: "Text", symbol: "minus", tint: Color(hex: "#FBBF24")) {
                sample("Meeting moved to three, notes are in the shared folder.")
            }
            card(kind: "Work", symbol: "circle.fill", tint: Color(hex: "#60A5FA")) {
                sample("Back up the project before Friday and tag the release.")
            }
        }
        .padding(7)
        .background(.black, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 50)
        .padding(.bottom, -14)
    }

    private func sample(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(10)
    }

    private func card<Content: View>(selected: Bool = false, kind: String, symbol: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .bottom) {
            content()
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 6)).foregroundStyle(tint)
                Text(kind).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
            }
            .padding(.horizontal, 8)
            .frame(height: 18)
            .background(.white.opacity(selected ? 0.12 : 0), in: Capsule())
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity)
        .background(Color(hex: "#1A1A1A"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? .white.opacity(0.9) : .white.opacity(0.12), lineWidth: selected ? 2 : 1)
        }
    }
}
