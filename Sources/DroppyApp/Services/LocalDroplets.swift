import Foundation

/// Version one is a declarative text/link widget. No scripts or native code.
struct LocalDroplet: Codable, Identifiable, Equatable, Sendable {
    let version: Int
    let id: String
    let name: String
    let author: String
    let rows: [Row]

    struct Row: Codable, Equatable, Sendable {
        let label: String
        let value: String
        var link: String?
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 65_536 else { throw DropletError.invalid("Packages must be 64 KB or smaller.") }
        let item = try JSONDecoder().decode(Self.self, from: data)
        guard item.version == 1 else { throw DropletError.invalid("Unsupported droplet version.") }
        guard !item.id.isEmpty, item.id.count <= 64,
              item.id.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
            throw DropletError.invalid("IDs may contain lowercase letters, digits and hyphens only.")
        }
        guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, item.name.count <= 80,
              !item.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, item.author.count <= 80,
              (1...12).contains(item.rows.count), item.rows.allSatisfy({ !$0.label.isEmpty && $0.label.count <= 80 && $0.value.count <= 500 }) else {
            throw DropletError.invalid("Provide a name, author and 1–12 text rows within the documented limits.")
        }
        for row in item.rows {
            if let link = row.link {
                guard let url = URL(string: link), url.scheme?.lowercased() == "https", url.host != nil,
                      url.user == nil, url.password == nil, link.count <= 2048 else {
                    throw DropletError.invalid("Links must be HTTPS URLs without embedded credentials.")
                }
            }
        }
        return item
    }

    enum DropletError: LocalizedError {
        case invalid(String)
        var errorDescription: String? { switch self { case .invalid(let detail): detail } }
    }
}

/// All disk access is serialized off the UI executor. Installed packages are
/// private copies, so editing or deleting an import never changes its source.
actor LocalDropletRepository {
    let folder: URL
    init(folder: URL) { self.folder = folder }

    func installed() throws -> [LocalDroplet] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        return files.filter { $0.pathExtension == "json" }.prefix(100).compactMap { file in
            guard let item = try? read(file), file.lastPathComponent == item.id + ".json" else { return nil }
            return item
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func read(_ file: URL) throws -> LocalDroplet {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 65_536 else {
            throw LocalDroplet.DropletError.invalid("Choose a regular JSON file no larger than 64 KB.")
        }
        return try LocalDroplet.decode(Data(contentsOf: file))
    }

    func install(_ item: LocalDroplet) throws {
        let data = try JSONEncoder().encode(item)
        _ = try LocalDroplet.decode(data)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(item.id + ".json")
        if !FileManager.default.fileExists(atPath: target.path), try installed().count >= 100 {
            throw LocalDroplet.DropletError.invalid("Remove a droplet before installing more than 100.")
        }
        try data.write(to: target, options: .atomic)
    }

    func remove(_ item: LocalDroplet) throws {
        _ = try LocalDroplet.decode(JSONEncoder().encode(item))
        try FileManager.default.removeItem(at: folder.appendingPathComponent(item.id + ".json"))
    }
}

@MainActor
final class LocalDroplets: ObservableObject {
    static let shared = LocalDroplets()
    @Published private(set) var items: [LocalDroplet] = []
    let repository: LocalDropletRepository
    private var preview = false

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/local.febose.droppy/LocalDroplets")) {
        repository = LocalDropletRepository(folder: folder)
    }

    func seedForPreview(_ items: [LocalDroplet]) { preview = true; self.items = items }
    func reload() async throws {
        guard !preview else { return }
        items = try await repository.installed()
    }
    func install(_ item: LocalDroplet) async throws {
        try await repository.install(item)
        try await reload()
    }
    func remove(_ item: LocalDroplet) async throws {
        try await repository.remove(item)
        try await reload()
    }
}
