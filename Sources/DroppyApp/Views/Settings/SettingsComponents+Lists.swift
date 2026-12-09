import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SAppList: View {
    @AppStorage private var stored: String

    init(key: String) {
        _stored = AppStorage(wrappedValue: "", key, store: .droppy)
    }

    private var apps: [String] {
        stored.split(separator: "\n").map(String.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if !apps.isEmpty {
                SCard {
                    ForEach(apps, id: \.self) { id in
                        SRow(title: name(of: id), tile: AnyView(icon(of: id))) {
                            Button { remove(id) } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(SettingsMetrics.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(IslandAccessibility.removeItem(kind: L10n.s("app"), name: name(of: id)))
                            .help(L10n.f("Remove %@", name(of: id)))
                        }
                    }
                }
            }
            SLooseButton(title: L10n.s("Add app…"), action: choose)
        }
    }

    private func location(of id: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    private func name(of id: String) -> String {
        location(of: id).map { FileManager.default.displayName(atPath: $0.path) } ?? id
    }

    @ViewBuilder
    private func icon(of id: String) -> some View {
        if let path = location(of: id)?.path {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 20, height: 20)
        }
    }

    private func remove(_ id: String) {
        stored = apps.filter { $0 != id }.joined(separator: "\n")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = L10n.s("Add")
        panel.begin { response in
            guard response == .OK else { return }
            let chosen = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            var list = apps
            for id in chosen where !list.contains(id) { list.append(id) }
            stored = list.joined(separator: "\n")
        }
    }
}

/// A list of folders, kept one path per line.
struct SFolderList: View {
    @AppStorage private var stored: String

    init(key: String) {
        _stored = AppStorage(wrappedValue: "", key, store: .droppy)
    }

    private var folders: [String] { stored.split(separator: "\n").map(String.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if !folders.isEmpty {
                SCard {
                    ForEach(folders, id: \.self) { path in
                        SRow(title: FileManager.default.displayName(atPath: path), tile: AnyView(icon(path))) {
                            Button { stored = folders.filter { $0 != path }.joined(separator: "\n") } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(SettingsMetrics.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(IslandAccessibility.removeItem(kind: L10n.s("folder"), name: FileManager.default.displayName(atPath: path)))
                            .help(L10n.s("Remove folder"))
                        }
                    }
                }
            }
            SLooseButton(title: L10n.s("Add folder…"), action: choose)
        }
    }

    private func icon(_ path: String) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 20, height: 20)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.s("Add")
        panel.begin { response in
            guard response == .OK else { return }
            var list = folders
            for url in panel.urls where !list.contains(url.path) { list.append(url.path) }
            stored = list.joined(separator: "\n")
        }
    }
}
