import AppKit
import SwiftUI

struct LocalAccountPane: View {
    @ObservedObject private var account = LocalAccount.shared
    @EnvironmentObject private var model: SettingsModel
    @State private var name = ""
    @State private var confirmDelete = false

    var body: some View {
        SPage {
            SHero(route: .account, subtitle: L10n.s("Your identity on this Mac"))
            SSection(title: L10n.s("Local account"),
                     subtitle: account.profile == nil ? L10n.s("No email, password or online account is required.") : nil) {
                SCard {
                    SRow(title: L10n.s("Name"), help: L10n.s("Stored only in Droppy Local.")) {
                        TextField(L10n.s("Your name"), text: $name)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1)
                            .frame(width: 220)
                            .accessibilityLabel(L10n.s("Name"))
                            .accessibilityHint(L10n.s("Stored only in Droppy Local."))
                    }
                    if let profile = account.profile {
                        // The ID is a UUID: keep it on one line, truncate the
                        // middle so both ends stay recognisable, and let it be
                        // selected. The full value stays in the tooltip.
                        SRow(title: L10n.s("Details"), help: L10n.s("Stored only in Droppy Local.")) {
                            Text(profile.id.uuidString)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(width: 244, alignment: .trailing)
                                .textSelection(.enabled)
                                .help(profile.id.uuidString)
                                .accessibilityLabel(L10n.s("Details"))
                                .accessibilityValue(profile.id.uuidString)
                        }
                    }
                    SButtonRow(title: account.profile == nil ? L10n.s("Create local account") : L10n.s("Save changes"),
                               help: L10n.s("No email, password or online account is required."), button: L10n.s("Save")) {
                        save()
                    }
                }
            }
            SSection(title: L10n.s("Clipboard sync"), trailingSpace: account.profile == nil ? 0 : 29) {
                SCard {
                    SToggleRow(L10n.s("Sync clipboard history"), key: ClipboardSync.enabledKey, on: false,
                               help: L10n.s("Text only, through your Mac’s iCloud Drive account."))
                    SButtonRow(title: L10n.s("Clipboard sync settings"), help: L10n.s("Review what is shared and manage history."), button: L10n.s("Open")) {
                        model.go(.clipboard)
                    }
                }
                Text(L10n.s("Sync uses the Apple Account configured in macOS. This local account does not sign in to Droppy or sync your profile."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if account.profile != nil {
                SSection(title: L10n.s("Delete account"), trailingSpace: 0) {
                    SCard {
                        SButtonRow(title: L10n.s("Delete local account"), help: L10n.s("Remove your saved name and local account ID."), button: L10n.s("Delete…")) {
                            confirmDelete = true
                        }
                    }
                }
            }
        }
        .onAppear { name = account.profile?.name ?? "" }
        .confirmationDialog(L10n.s("Delete this local account?"), isPresented: $confirmDelete) {
            Button(L10n.s("Delete local account"), role: .destructive) {
                account.delete(); name = ""; model.show(L10n.s("Local account deleted"))
            }
        } message: {
            Text(L10n.s("This removes your name and account ID from this Mac. Notes, files, clipboard history and iCloud data remain. Clipboard sync keeps its current setting."))
        }
    }

    private func save() {
        do {
            try account.save(name: name)
            name = account.profile?.name ?? name
            model.show(L10n.s("Local account saved"))
        } catch {
            model.show(error.localizedDescription)
        }
    }
}
