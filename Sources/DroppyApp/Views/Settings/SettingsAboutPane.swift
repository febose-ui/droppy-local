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

    var body: some View {
        SPage {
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
                                Text(AppIdentity.displayName).font(.system(size: 13, weight: .semibold))
                                Text("Version \(version)").font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 50)
                    }
                    SMenuRow(title: "Update channel", help: "Which builds to follow.", key: "about.channel", options: ["Stable", "Beta"], selected: "Stable", symbols: ["Stable": "checkmark.seal", "Beta": "testtube.2"])
                    SToggleRow("Update droplets automatically", key: "about.updateDroplets", on: true, help: "Keep installed droplets current.")
                }
            }
            SSection(title: "Privacy") {
                SCard {
                    value("Tracking", "Off", help: "Droppy doesn’t track you.")
                    value("On-device data", "Stays on your Mac", help: "Your data isn’t uploaded.")
                    value("Online features", "Opt-in", help: "Nothing online runs unless you turn it on.")
                    SToggleRow("Anonymous install counter", key: "about.installCounter", on: true, help: "Count installs without identifying you.")
                }
            }
            SSection(title: "Troubleshooting", trailingSpace: 10) {
                SCard {
                    SRow(title: "Transfer settings", help: "Move these settings to another Mac.", height: 40) {
                        HStack(spacing: 8) {
                            SSetUp(label: "Export…", chevron: false, action: exportSettings)
                            SSetUp(label: "Import…", chevron: false, action: importSettings)
                        }
                    }
                    SButtonRow(title: "Reset panel size", help: "Return the island to its default size.", button: "Reset") {
                        UserDefaults.standard.removeObject(forKey: "settings.shelf.size")
                        model.show("Panel size reset")
                    }
                    SButtonRow(title: "Hard reset", help: "Put every setting in this window back to its default.", button: "Reset…") { confirmReset = true }
                }
            }
            SCard {
                SButtonRow(title: "Changelog", help: "See what changed.", button: "Open")
                SButtonRow(title: "Introduction", help: "Play the opening of the island again.", button: "Replay", action: onReplayIntro)
            }
            .padding(.bottom, 12)
            Text("A personal build of Droppy.")
                .font(.system(size: 11))
                .foregroundStyle(SettingsMetrics.secondary)
                .padding(.leading, 10)
        }
        .confirmationDialog("Reset every setting in this window?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                SettingsTransfer.reset()
                model.show("Settings reset")
            }
        } message: {
            Text("Your notes, homework and clipboard history are not affected.")
        }
    }

    private func value(_ title: String, _ detail: String, help: String) -> some View {
        SRow(title: title, help: help) {
            Text(detail).font(.system(size: 13)).foregroundStyle(SettingsMetrics.secondary)
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Droppy Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.export(to: url)
            model.show("Settings exported")
        } catch {
            model.show("Couldn’t export settings")
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.importSettings(from: url)
            model.show("Settings imported")
        } catch {
            model.show("That file isn’t a Droppy settings export")
        }
    }
}

/// Moves the `settings.*` preferences in and out of a JSON file.
enum SettingsTransfer {
    enum Failure: Error { case notSettings }

    static func currentValues(in defaults: UserDefaults = .standard) -> [String: Any] {
        defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("settings.") }
    }

    static func export(to url: URL, defaults: UserDefaults = .standard) throws {
        let data = try JSONSerialization.data(withJSONObject: currentValues(in: defaults), options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    static func importSettings(from url: URL, defaults: UserDefaults = .standard) throws {
        let data = try Data(contentsOf: url)
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.notSettings }
        let settings = values.filter { $0.key.hasPrefix("settings.") }
        // Validate the entire payload before changing a single preference.
        // JSON null is not a UserDefaults property-list value.
        guard !settings.isEmpty,
              PropertyListSerialization.propertyList(settings, isValidFor: .binary) else { throw Failure.notSettings }
        for (key, value) in settings { defaults.set(value, forKey: key) }
    }

    static func reset(in defaults: UserDefaults = .standard) {
        for key in currentValues(in: defaults).keys { defaults.removeObject(forKey: key) }
    }
}
