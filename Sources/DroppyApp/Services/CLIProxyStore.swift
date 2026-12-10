import Foundation
import Security

/// Observable store connecting Settings › Usage to CLIProxyAPI via Keychain.
@MainActor
final class CLIProxyStore: ObservableObject {
    static let shared = CLIProxyStore()

    @Published var baseURL: String {
        didSet {
            UserDefaults.droppy.set(baseURL, forKey: CLIProxySettings.baseURLKey)
            lastConfiguredCheckAt = nil
        }
    }
    @Published private(set) var hasKey: Bool
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var snapshot: CLIProxySnapshot?

    private let client: CLIProxyClient
    private let keychainLoad: () -> String?
    private let keychainSave: (String) -> Bool
    private let keychainClear: () -> Void
    private var lastConfiguredCheckAt: Date?
    private var cachedKey: String?

    init(
        client: CLIProxyClient = .shared,
        keychainLoad: @escaping () -> String? = { CLIProxyKeychain.load() },
        keychainSave: @escaping (String) -> Bool = { CLIProxyKeychain.save($0) },
        keychainClear: @escaping () -> Void = { CLIProxyKeychain.clear() }
    ) {
        self.client = client
        self.keychainLoad = keychainLoad
        self.keychainSave = keychainSave
        self.keychainClear = keychainClear
        self.baseURL = UserDefaults.droppy.string(forKey: CLIProxySettings.baseURLKey)
            ?? CLIProxySettings.defaultBaseURL
        // Never read the keychain here: a SecItemCopyMatching round-trip can
        // block on securityd (or an access prompt when the item was written by
        // a differently signed copy), and `shared` is first touched while the
        // pill renders on the main thread. `refreshIfConfigured` establishes
        // key state lazily and off the main thread.
        self.hasKey = false
    }

    static func preview(snapshot: CLIProxySnapshot) -> CLIProxyStore {
        let store = CLIProxyStore(
            client: CLIProxyClient { _ in throw CLIProxyError.unexpectedResponse },
            keychainLoad: { "preview" },
            keychainSave: { _ in true },
            keychainClear: {}
        )
        store.snapshot = snapshot
        store.hasKey = true
        return store
    }

    /// Keychain reads run off the caller's thread: a synchronous
    /// SecItemCopyMatching can block on securityd and stall the main run loop.
    private func loadKeyOffThread() async -> String? {
        let load = keychainLoad
        return await Task.detached(priority: .userInitiated) { load() }.value
    }

    func refreshIfConfigured() async {
        let key = await loadKeyOffThread()
        cachedKey = key
        lastConfiguredCheckAt = Date()
        hasKey = key != nil
        guard let key, !key.isEmpty else {
            snapshot = nil
            errorMessage = nil
            return
        }
        await performFetch(url: baseURL, key: key, saveOnSuccess: false)
    }

    /// Skips repeated Keychain reads and network fetches on rapid tab switches
    /// while a recent check or snapshot is still fresh.
    func refreshIfNeeded(maxAge: TimeInterval = 15, now: Date = Date()) async {
        if let lastCheck = lastConfiguredCheckAt, now.timeIntervalSince(lastCheck) < maxAge {
            guard let key = cachedKey, !key.isEmpty else { return }
            if let fetchedAt = snapshot?.fetchedAt, now.timeIntervalSince(fetchedAt) < maxAge {
                return
            }
            hasKey = true
            await performFetch(url: baseURL, key: key, saveOnSuccess: false)
            return
        }
        await refreshIfConfigured()
    }

    @discardableResult
    func connect(baseURL targetURL: String, managementKey rawKey: String) async -> Bool {
        baseURL = targetURL
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = CLIProxyError.missingKey.localizedDescription
            return false
        }
        return await performFetch(url: targetURL, key: trimmed, saveOnSuccess: true)
    }

    func disconnect() {
        keychainClear()
        cachedKey = nil
        lastConfiguredCheckAt = nil
        hasKey = false
        snapshot = nil
        errorMessage = nil
    }

    @discardableResult
    private func performFetch(url: String, key: String, saveOnSuccess: Bool) async -> Bool {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result = try await client.fetch(baseURL: url, managementKey: key)
            if saveOnSuccess {
                _ = keychainSave(key)
                cachedKey = key
                lastConfiguredCheckAt = Date()
                hasKey = true
            }
            snapshot = result
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
