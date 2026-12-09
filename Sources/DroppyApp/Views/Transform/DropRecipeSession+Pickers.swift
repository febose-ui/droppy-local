import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension DropRecipeSession {
    // MARK: - Default native pickers

    static func defaultPickDestination(current: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.title = L10n.s("Choose Destination Folder")
        panel.prompt = L10n.s("Choose")
        if let current, FileManager.default.fileExists(atPath: current.path) {
            panel.directoryURL = current
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    static func defaultPickInputFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg]
        panel.title = L10n.s("Choose Screenshots")
        panel.prompt = L10n.s("Add to Recipe")
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }

}
