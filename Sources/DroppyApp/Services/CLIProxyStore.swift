import Foundation

/// Observable store connecting Settings › Usage to CLIProxyAPI via Keychain.
@MainActor
final class CLIProxyStore: ObservableObject {
    static let shared = CLIProxyStore()

    @Published var baseURL: String {
        didSet {
            baseURLDefaults.set(baseURL, forKey: CLIProxySettings.baseURLKey)
        }
    }
    @Published private(set) var hasKey: Bool
    @Published private(set) var isLoading = false
    @Published private(set) var loadingAccountIDs: Set<String> = []
    @Published private(set) var totalFetchCount = 0
    @Published private(set) var completedFetchCount = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var snapshot: CLIProxySnapshot?
    /// Local cooldown set when CLIProxyAPI answers HTTP 429. Repeated manual
    /// refreshes are a no-op until this passes; nothing resumes automatically.
    @Published private(set) var retryAfter: Date? = nil

    /// Conservative fallback when a 429 carries no usable `Retry-After`.
    nonisolated static let defaultRateLimitCooldown: TimeInterval = 30

    /// True while a local 429 cooldown blocks explicit refresh presses.
    var isQuotaRefreshCoolingDown: Bool {
        guard let retryAfter else { return false }
        return clock() < retryAfter
    }

    /// Retained for API compatibility. Quotas are only fetched when the user
    /// explicitly asks (Refresh / Connect); no path uses this window to poll.
    nonisolated static let defaultFreshnessInterval: TimeInterval = 30

    private let client: CLIProxyClient
    private let keychainLoad: @Sendable () -> String?
    private let keychainSave: @Sendable (String) -> Bool
    private let keychainClear: @Sendable () -> Void
    private let cacheDefaults: UserDefaults?
    private let baseURLDefaults: UserDefaults
    private let clock: () -> Date
    private var activeFetchTask: Task<Bool, Never>?
    /// Bumped whenever a tracked fetch is cancelled or the store is reset.
    /// Stale tasks compare against it before touching published state.
    private var fetchGeneration: UInt64 = 0
    private var lastSuccessfulFetch: Date?

    init(
        client: CLIProxyClient = .shared,
        keychainLoad: @escaping @Sendable () -> String? = { CLIProxyKeychain.load() },
        keychainSave: @escaping @Sendable (String) -> Bool = { CLIProxyKeychain.save($0) },
        keychainClear: @escaping @Sendable () -> Void = { CLIProxyKeychain.clear() },
        cacheDefaults: UserDefaults? = (AppRuntime.isIsolated || NSClassFromString("XCTestCase") != nil) ? nil : .droppy,
        baseURLDefaults: UserDefaults = .droppy,
        clock: @escaping () -> Date = { Date() }
    ) {
        self.client = client
        self.keychainLoad = keychainLoad
        self.keychainSave = keychainSave
        self.keychainClear = keychainClear
        self.cacheDefaults = cacheDefaults
        self.baseURLDefaults = baseURLDefaults
        self.clock = clock
        self.baseURL = baseURLDefaults.string(forKey: CLIProxySettings.baseURLKey)
            ?? CLIProxySettings.defaultBaseURL
        // Never touch securityd from init: the shared store is first reached
        // while the island renders. A restored snapshot is itself evidence
        // that a key was present when it was written; the next explicit sync
        // or refresh reconciles the live Keychain state lazily.
        if let data = cacheDefaults?.data(forKey: CLIProxySettings.cachedSnapshotKey),
           let cached = try? JSONDecoder().decode(CLIProxySnapshot.self, from: data) {
            self.snapshot = cached
            self.hasKey = true
        } else {
            self.hasKey = false
        }
    }

    /// Re-checks whether a management key exists in Keychain without making
    /// any network request. Tests use this synchronous form with an in-memory
    /// closure; interactive surfaces use `syncKeyStatusOffMain` so securityd
    /// can never stall their first frame.
    func syncKeyStatus() {
        applyKeyPresence(keychainLoad() != nil)
    }

    /// Interactive keychain reconciliation. The Security framework read is
    /// performed off the main actor; only the small published-state update
    /// returns here.
    func syncKeyStatusOffMain() async {
        let load = keychainLoad
        let present = await StructuredOffMain.immediate(priority: .userInitiated) { load() != nil }
        applyKeyPresence(present)
    }

    private func applyKeyPresence(_ keyPresent: Bool) {
        hasKey = keyPresent
        if !keyPresent {
            invalidateFetch()
            isLoading = false
            snapshot = nil
            errorMessage = nil
            loadingAccountIDs = []
            totalFetchCount = 0
            completedFetchCount = 0
            retryAfter = nil
            lastSuccessfulFetch = nil
        }
    }

    static func preview(snapshot: CLIProxySnapshot?, hasKey: Bool = true,
                        loading: Bool = false, error: CLIProxyError? = nil) -> CLIProxyStore {
        let store = CLIProxyStore(
            client: CLIProxyClient { _ in throw CLIProxyError.unexpectedResponse },
            keychainLoad: { "preview" },
            keychainSave: { _ in true },
            keychainClear: {},
            cacheDefaults: nil
        )
        store.snapshot = snapshot
        store.hasKey = hasKey
        store.isLoading = loading
        store.errorMessage = error?.localizedDescription
        return store
    }

    /// Reconciles Keychain state and joins an in-flight fetch without starting
    /// one. Automatic quota refreshes are deliberately disabled: the owner
    /// asked for fetches only when Refresh or Connect is pressed.
    func refreshIfNeeded(maxAge: TimeInterval = CLIProxyStore.defaultFreshnessInterval, now: Date = Date()) async {
        let key = await loadKeyOffMain()
        hasKey = key != nil
        guard let key, !key.isEmpty else {
            invalidateFetch()
            isLoading = false
            snapshot = nil
            errorMessage = nil
            loadingAccountIDs = []
            totalFetchCount = 0
            completedFetchCount = 0
            retryAfter = nil
            lastSuccessfulFetch = nil
            return
        }
        _ = maxAge
        _ = now
        if let existing = activeFetchTask {
            _ = await existing.value
        }
    }

    /// The only refresh entry point that may start a request. `force: false`
    /// keeps the old API shape but never fetches on its own.
    func refreshIfConfigured(force: Bool = true) async {
        if !force {
            await refreshIfNeeded()
            return
        }
        // A local 429 cooldown makes every press a no-op: no request, no state
        // changes, and no automatic sweep when the date passes.
        if isQuotaRefreshCoolingDown { return }
        retryAfter = nil
        let key = await loadKeyOffMain()
        hasKey = key != nil
        guard let key, !key.isEmpty else {
            invalidateFetch()
            isLoading = false
            snapshot = nil
            errorMessage = nil
            loadingAccountIDs = []
            totalFetchCount = 0
            completedFetchCount = 0
            lastSuccessfulFetch = nil
            return
        }
        await performFetch(url: baseURL, key: key, saveOnSuccess: false)
    }

    @discardableResult
    func connect(baseURL targetURL: String, managementKey rawKey: String) async -> Bool {
        baseURL = targetURL
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = CLIProxyError.missingKey.localizedDescription
            return false
        }
        // Connect is explicit: a new key or target bypasses the old cooldown.
        retryAfter = nil
        return await performFetch(url: targetURL, key: trimmed, saveOnSuccess: true)
    }

    func disconnect() {
        invalidateFetch()
        keychainClear()
        cacheDefaults?.removeObject(forKey: CLIProxySettings.cachedSnapshotKey)
        hasKey = false
        isLoading = false
        loadingAccountIDs = []
        totalFetchCount = 0
        completedFetchCount = 0
        snapshot = nil
        errorMessage = nil
        retryAfter = nil
        lastSuccessfulFetch = nil
    }

    /// Cancels and forgets the tracked fetch. Bumping the generation is what
    /// stops a cancelled transport, which may ignore cancellation, from
    /// writing stale loading/error/snapshot state later.
    private func invalidateFetch() {
        fetchGeneration &+= 1
        activeFetchTask?.cancel()
        activeFetchTask = nil
    }

    /// Keychain lookups can block on securityd; explicit refreshes are async,
    /// so they must pay that cost off the island's main actor.
    private func loadKeyOffMain() async -> String? {
        let load = keychainLoad
        return await StructuredOffMain.immediate(priority: .userInitiated) { load() }
    }

    @discardableResult
    private func performFetch(url: String, key: String, saveOnSuccess: Bool) async -> Bool {
        // Non-connect refreshes are single-flight: join whatever is running.
        if !saveOnSuccess, let existing = activeFetchTask {
            return await existing.value
        }
        // Connect is user-initiated and may replace an in-flight sweep, but it
        // leaves exactly one tracked task behind.
        if saveOnSuccess {
            invalidateFetch()
        }
        let generation = fetchGeneration

        let previousAccountsByID: [String: CLIProxyAccountLimit] = Dictionary(
            uniqueKeysWithValues: (snapshot?.accounts ?? []).map { ($0.id, $0) }
        )

        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            guard self.fetchGeneration == generation else { return false }
            self.isLoading = true
            self.errorMessage = nil
            self.totalFetchCount = 0
            self.completedFetchCount = 0
            self.loadingAccountIDs = []
            defer {
                if self.fetchGeneration == generation {
                    self.isLoading = false
                    self.loadingAccountIDs = []
                    self.activeFetchTask = nil
                }
            }

            do {
                let result = try await self.client.fetch(
                    baseURL: url,
                    managementKey: key,
                    progressLimit: 24,
                    onUpdate: { partial, pendingIDs in
                        await self.applyProgressiveUpdate(
                            partial: partial,
                            pendingIDs: pendingIDs,
                            previousByID: previousAccountsByID,
                            generation: generation
                        )
                    }
                )
                guard !Task.isCancelled, self.fetchGeneration == generation else { return false }
                if saveOnSuccess {
                    _ = self.keychainSave(key)
                    self.hasKey = true
                }
                self.snapshot = result
                self.loadingAccountIDs = []
                self.completedFetchCount = self.totalFetchCount
                self.retryAfter = nil
                self.lastSuccessfulFetch = Date()
                if let encoded = try? JSONEncoder().encode(result) {
                    self.cacheDefaults?.set(encoded, forKey: CLIProxySettings.cachedSnapshotKey)
                }
                return true
            } catch {
                guard !Task.isCancelled, self.fetchGeneration == generation else { return false }
                // Keep the last good snapshot visible; only the message changes.
                self.errorMessage = error.localizedDescription
                if let proxyError = error as? CLIProxyError,
                   case .rateLimited(let serverDelay) = proxyError {
                    let delay = serverDelay ?? Self.defaultRateLimitCooldown
                    self.retryAfter = self.clock().addingTimeInterval(delay)
                }
                return false
            }
        }
        activeFetchTask = task
        return await task.value
    }

    private func applyProgressiveUpdate(
        partial: CLIProxySnapshot,
        pendingIDs: Set<String>,
        previousByID: [String: CLIProxyAccountLimit],
        generation: UInt64
    ) {
        guard fetchGeneration == generation, !Task.isCancelled else { return }
        if totalFetchCount == 0 && !pendingIDs.isEmpty {
            totalFetchCount = pendingIDs.count
        }
        if totalFetchCount > 0 {
            completedFetchCount = max(0, totalFetchCount - pendingIDs.count)
        }
        let merged = Self.mergingPendingWindows(
            partial: partial,
            pendingIDs: pendingIDs,
            previousByID: previousByID
        )
        snapshot = merged
        loadingAccountIDs = pendingIDs
    }

    /// Keeps previously loaded quota bars visible for accounts still awaiting a
    /// fresh upstream reply so clicking Refresh updates smoothly in place.
    private static func mergingPendingWindows(
        partial: CLIProxySnapshot,
        pendingIDs: Set<String>,
        previousByID: [String: CLIProxyAccountLimit]
    ) -> CLIProxySnapshot {
        guard !pendingIDs.isEmpty, !previousByID.isEmpty else { return partial }
        let mergedAccounts = partial.accounts.map { account -> CLIProxyAccountLimit in
            guard pendingIDs.contains(account.id),
                  account.windows.isEmpty,
                  let prior = previousByID[account.id],
                  !prior.windows.isEmpty
            else {
                return account
            }
            return CLIProxyAccountLimit(
                id: account.id,
                authIndex: account.authIndex,
                rawName: account.rawName,
                displayName: account.displayName,
                provider: account.provider,
                plan: account.plan ?? prior.plan,
                status: account.status,
                windows: prior.windows,
                quotaError: account.quotaError
            )
        }
        return CLIProxySnapshot(
            fetchedAt: partial.fetchedAt,
            baseURL: partial.baseURL,
            accounts: mergedAccounts,
            proxyRequests: partial.proxyRequests,
            proxyTokens: partial.proxyTokens
        )
    }
}
