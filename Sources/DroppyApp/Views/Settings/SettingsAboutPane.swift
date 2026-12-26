import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - About

struct AboutPane: View {
    let version: String
    let appIcon: NSImage?
    let onReplayIntro: () -> Void
    @EnvironmentObject private var model: SettingsModel
    @State private var confirmReset = false
    @State private var confirmPanelReset = false

    var body: some View {
        SPage {
            SHero(route: .about, subtitle: L10n.s("A personal build of Droppy."))

            SSection {
                SCard {
                    VStack(spacing: 0) {
                        SRowSeparator()
                        HStack(spacing: 10) {
                            if let appIcon {
                                Image(nsImage: appIcon).resizable().frame(width: 32, height: 32)
                            } else {
                                SettingsTile(route: .store, size: 32)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(AppIdentity.displayName)
                                    .font(DroppyUI.emphasisFont(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .help(AppIdentity.displayName)
                                Text(L10n.f("Version %@", version))
                                    .font(DroppyUI.bodyFont())
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(L10n.f("Version %@", version))
                            }
                            Spacer()
                        }
                        .padding(.horizontal, DroppyUI.Space.m)
                        .frame(height: 50)
                        .accessibilityElement(children: .combine)
                    }
                    value("App updates", "Manual", help: L10n.s("Install a new local build to update this app."))
                }
            }
            SSection(title: L10n.s("Privacy")) {
                SCard {
                    value("Tracking", "Off", help: L10n.s("This build has no analytics or install counter."))
                    value("Clipboard sync", "Optional iCloud Drive", help: L10n.s("Off by default. When enabled, text history is saved to your iCloud Drive."))
                    value("Lyrics", "Optional LRCLIB lookup", help: L10n.s("When enabled, song title, artist and duration are sent to lrclib.net."))
                }
            }
            SSection(title: L10n.s("Troubleshooting"), trailingSpace: 10) {
                SCard {
                    SRow(title: L10n.s("Transfer settings"), help: L10n.s("Move these settings to another Mac."), height: 40) {
                        HStack(spacing: 8) {
                            SSetUp(label: L10n.s("Export…"), chevron: false, action: exportSettings)
                            SSetUp(label: L10n.s("Import…"), chevron: false, action: importSettings)
                        }
                        // Each setup button can expand to 260pt; keep the pair
                        // at label width so "Transfer settings" never truncates.
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    SButtonRow(title: L10n.s("Reset panel size"), help: L10n.s("Return the island to its default size."), button: L10n.s("Reset…")) { confirmPanelReset = true }
                    SButtonRow(title: L10n.s("Hard reset"), help: L10n.s("Put the preferences in this window back to their defaults. Accent, surface and menu icon are kept."), button: L10n.s("Reset…")) { confirmReset = true }
                }
            }
            SCard {
                SButtonRow(title: L10n.s("Introduction"), help: L10n.s("Play the opening of the island again."), button: L10n.s("Replay"), action: onReplayIntro)
            }
            .padding(.bottom, 12)
        }

        .confirmationDialog(L10n.s("Reset the island panel size?"), isPresented: $confirmPanelReset) {
            Button(L10n.s("Reset"), role: .destructive) {
                UserDefaults.droppy.removeObject(forKey: SettingsKey.shelfSize)
                model.show(L10n.s("Panel size reset"))
            }
        } message: {
            Text(L10n.s("This forgets the custom island width and height and returns the panel to its default size. Other settings are not affected."))
        }
        .confirmationDialog(L10n.s("Reset the preferences in this window?"), isPresented: $confirmReset) {
            Button(L10n.s("Reset"), role: .destructive) {
                SettingsTransfer.reset()
                model.show(L10n.s("Settings reset"))
            }
        } message: {
            Text(L10n.s("Accent, surface and menu icon stay as they are — so do launch at login, sound and the other app-level choices. Your notes, homework and clipboard history are not affected."))
        }
    }

    private func value(_ title: String, _ detail: String, help: String) -> some View {
        SRow(title: L10n.s(title), help: help) {
            Text(L10n.s(detail))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(SettingsMetrics.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Droppy Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.export(to: url)
            model.show(L10n.s("Settings exported"))
        } catch {
            model.show(L10n.s("Couldn’t export settings"))
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.importSettings(from: url)
            model.show(L10n.s("Settings imported"))
        } catch {
            model.show(L10n.s("That file isn’t a Droppy settings export"))
        }
    }
}

/// Moves the `settings.*` preferences in and out of a JSON file.
enum SettingsTransfer {
    enum Failure: Error { case notSettings }

    /// Every export carries this marker. On a fresh install (or after Hard
    /// reset) there are no non-default `settings.*` values, so an unmarked
    /// export would be an empty object that Import rejects as a foreign file.
    /// The marker is never applied as a preference.
    static let exportMarkerKey = "settings.export.version"
    private static let exportMarkerValue = 1

    /// JSON has no Data type, but real settings do: the Home layout, launcher
    /// snippets and the Obsidian vault bookmark are all `Data` preferences.
    /// A wrapper keeps those bytes intact instead of failing the whole export.
    static let dataWrapperKey = "$droppy.data.v1"

    static func currentValues(in defaults: UserDefaults = .droppy) -> [String: Any] {
        defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("settings.") }
    }

    private static func wrapped(_ value: Any) -> Any {
        guard let data = value as? Data else { return value }
        return [dataWrapperKey: data.base64EncodedString()]
    }

    private static func unwrapped(_ value: Any) throws -> Any {
        guard let object = value as? [String: Any], object.keys.contains(dataWrapperKey) else { return value }
        guard object.count == 1, let encoded = object[dataWrapperKey] as? String,
              let data = Data(base64Encoded: encoded) else { throw Failure.notSettings }
        return data
    }

    static func export(to url: URL, defaults: UserDefaults = .droppy) throws {
        var values = currentValues(in: defaults).mapValues(wrapped)
        values[Self.exportMarkerKey] = Self.exportMarkerValue
        let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    /// `applyLanguage` re-applies an imported `settings.language` immediately;
    /// inject a recorder in tests — a test-domain import has no live locale to
    /// retarget, so the seam exists instead of a `.droppy`-only call.
    static let maxImportBytes = 10 * 1024 * 1024

    static func importSettings(from url: URL, defaults: UserDefaults = .droppy,
                               applyLanguage: ((String) -> Void)? = nil,
                               maxBytes: Int = maxImportBytes) throws {
        let valuesMeta = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard valuesMeta.isRegularFile == true,
              let fileSize = valuesMeta.fileSize,
              fileSize > 0, fileSize <= maxBytes else { throw Failure.notSettings }
        let data = try Data(contentsOf: url)
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.notSettings }
        let settings = values.filter { $0.key.hasPrefix("settings.") }
        // Decode and validate the entire payload before changing a preference,
        // so a corrupt wrapper or JSON null never leaves a half-import.
        // JSON null is not a UserDefaults property-list value.
        let decoded = try settings.mapValues(unwrapped)
        guard !decoded.isEmpty,
              PropertyListSerialization.propertyList(decoded, isValidFor: .binary) else { throw Failure.notSettings }
        for (key, value) in decoded where key != Self.exportMarkerKey { defaults.set(value, forKey: key) }
        // An imported language applies now, not on the next launch — the
        // picker's own write path is the only place `overrideLocale` updates.
        if let code = defaults.string(forKey: SettingsKey.language),
           decoded.keys.contains(SettingsKey.language) {
            if let applyLanguage { applyLanguage(code) }
            else if defaults === UserDefaults.droppy { L10n.applyOverride(code) }
        }
    }

    static func reset(in defaults: UserDefaults = .droppy) {
        for key in currentValues(in: defaults).keys { defaults.removeObject(forKey: key) }
    }
}
