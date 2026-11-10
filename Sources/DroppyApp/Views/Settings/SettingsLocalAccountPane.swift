import AppKit
import SwiftUI

struct LocalAccountPane: View {
    @ObservedObject private var account = LocalAccount.shared
    @EnvironmentObject private var model: SettingsModel
    @State private var name = ""
    @State private var confirmDelete = false

    var body: some View {
        SPage {
            SHero(route: .account, subtitle: "Your identity on this Mac")
            SSection(title: "Local account") {
                SCard {
                    SRow(title: "Name", help: "Stored only in Droppy Local.") {
                        TextField("Your name", text: $name)
                            .textFieldStyle(.roundedBorder).frame(width: 220)
                    }
                    SButtonRow(title: account.profile == nil ? "Create local account" : "Save changes",
                               help: "No email, password or online account is required.", button: "Save") {
                        do { try account.save(name: name); model.show("Local account saved") }
                        catch { model.show(error.localizedDescription) }
                    }
                }
            }
            SSection(title: "Sync") {
                SCard {
                    SToggleRow("Sync clipboard history", key: ClipboardSync.enabledKey, on: false,
                               help: "Text only, through your Mac’s iCloud Drive account.")
                    SButtonRow(title: "Clipboard sync settings", help: "Review what is shared and manage history.", button: "Open") {
                        model.go(.clipboard)
                    }
                }
                Text("Sync uses the Apple Account configured in macOS. This local account does not sign in to Droppy or sync your profile.")
                    .font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
            }
            if account.profile != nil {
                SSection(title: "Delete account") {
                    SCard {
                        SButtonRow(title: "Delete local account", help: "Remove your saved name and local account ID.", button: "Delete…") {
                            confirmDelete = true
                        }
                    }
                }
            }
        }
        .onAppear { name = account.profile?.name ?? "" }
        .confirmationDialog("Delete this local account?", isPresented: $confirmDelete) {
            Button("Delete local account", role: .destructive) {
                account.delete(); name = ""; model.show("Local account deleted")
            }
        } message: {
            Text("This removes your name and account ID from this Mac. Notes, files, clipboard history and iCloud data remain. Clipboard sync keeps its current setting.")
        }
    }
}
