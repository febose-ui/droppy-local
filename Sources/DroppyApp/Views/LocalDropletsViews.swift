import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LocalDropletsSettings: View {
    @ObservedObject private var droplets = LocalDroplets.shared
    @EnvironmentObject private var model: SettingsModel
    @State private var pending: LocalDroplet?
    @State private var removing: LocalDroplet?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Local droplets").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Import…", action: choose).disabled(busy)
                Button("Open in island") { model.openIsland(.droplets) }
            }
            Text("Install text and link widgets from JSON files. These packages use Droppy Local’s format; official Droppy plugins are not compatible.")
                .font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
            ForEach(droplets.items) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.name).font(.system(size: 13, weight: .medium))
                        Text(item.author).font(.system(size: 11)).foregroundStyle(SettingsMetrics.secondary)
                    }
                    Spacer()
                    Button("Remove…") { removing = item }.disabled(busy)
                }
            }
            if droplets.items.isEmpty {
                Text("No local droplets installed.").font(.system(size: 12)).foregroundStyle(SettingsMetrics.secondary)
            }
        }
        .task { do { try await droplets.reload() } catch { model.show(error.localizedDescription) } }
        .sheet(item: $pending) { item in
            VStack(alignment: .leading, spacing: 16) {
                Text("Install \(item.name)?").font(.headline)
                Text("By \(item.author) · \(item.rows.count) rows")
                Text("This installs a private copy. A package with the same ID (\(item.id)) will be replaced. Links open only when clicked; no code runs.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") { pending = nil }
                    Button("Install") {
                        pending = nil
                        perform { try await droplets.install(item); model.show("\(item.name) installed") }
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 420)
        }
        .confirmationDialog("Remove \(removing?.name ?? "droplet")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                guard let item = removing else { return }
                removing = nil
                perform { try await droplets.remove(item); model.show("\(item.name) removed") }
            }
        } message: {
            Text("The installed copy is deleted. Your original import file is kept.")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { pending = try await droplets.repository.read(url) }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await work() } catch { model.show(error.localizedDescription) }
        }
    }
}

struct IslandLocalDropletsView: View {
    @ObservedObject private var droplets = LocalDroplets.shared
    @State private var error: String?

    var body: some View {
        IslandPageTemplate(icon: "puzzlepiece.extension.fill", iconTint: DroppyUI.mint,
                           title: "Local droplets", subtitle: "\(droplets.items.count) installed",
                           trailingHeader: { EmptyView() }, card: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error { Text(error).foregroundStyle(.secondary) }
                    if droplets.items.isEmpty {
                        Text("Import a JSON droplet in Settings → Droplet Store.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(droplets.items) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.name).font(.system(size: 13, weight: .semibold))
                            ForEach(item.rows.indices, id: \.self) { index in
                                let row = item.rows[index]
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.label).font(.system(size: 10)).foregroundStyle(.secondary)
                                    if let link = row.link, let url = URL(string: link) {
                                        Link(row.value.isEmpty ? link : row.value, destination: url)
                                    } else {
                                        Text(row.value)
                                    }
                                }.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                            }
                            Divider()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        })
        .task { do { try await droplets.reload(); error = nil } catch { self.error = error.localizedDescription } }
    }
}
