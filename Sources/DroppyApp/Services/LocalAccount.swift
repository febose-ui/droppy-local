import Foundation

/// A local identity, not an account with the official Droppy service.
@MainActor
final class LocalAccount: ObservableObject {
    static let shared = LocalAccount()
    static let key = "localAccount.v1"
    struct Profile: Codable, Equatable {
        let id: UUID
        var name: String
    }
    @Published private(set) var profile: Profile?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        profile = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Profile.self, from: $0) }
    }

    func save(name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else { throw AccountError.invalidName }
        let updated = Profile(id: profile?.id ?? UUID(), name: name)
        defaults.set(try JSONEncoder().encode(updated), forKey: Self.key)
        profile = updated
    }

    /// Deliberately scoped to the local identity, leaving notes and files alone.
    func delete() {
        defaults.removeObject(forKey: Self.key)
        profile = nil
    }

    enum AccountError: LocalizedError {
        case invalidName
        var errorDescription: String? { L10n.s("Enter a name between 1 and 80 characters.") }
    }
}
