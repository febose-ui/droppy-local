import os
import XCTest
import SwiftUI
@testable import DroppyApp

final class CLIProxyServiceTests: XCTestCase {
    func testSettingsRouteDeepLinkParsing() {
        XCTAssertEqual(DroppyURLRouter.parse("droppy-local://open/settings"), .success(.openSettings))
        XCTAssertEqual(
            DroppyURLRouter.parse("droppy-local://open/page?tab=usage"),
            .success(.openPage(tab: "usage"))
        )
        XCTAssertEqual(
            DroppyURLRouter.parse("droppy-local://open/settings?route=usage"),
            .success(.openSettingsRoute(.usage))
        )
        XCTAssertEqual(
            DroppyURLRouter.parse("droppy-local://open/settings?route=not-a-route"),
            .failure(.invalidTab)
        )
        XCTAssertEqual(
            DroppyURLRouter.parse("droppy-local://open/settings?x=1"),
            .failure(.unexpectedQueryKey("x"))
        )
    }

    func testClientParsesAuthFilesQuotaFetchAndUpstreamFallbacksWithoutTouchingRealKeychain() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-08T10:00:00Z")!

        actor RequestRecorder {
            var seenAuthHeaders: [String] = []
            func append(_ value: String) { seenAuthHeaders.append(value) }
        }
        let recorder = RequestRecorder()

        let client = CLIProxyClient { request in
            let url = request.url!
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            await recorder.append(auth)

            guard auth == "Bearer test-mgmt-key" else {
                let resp = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (Data(), resp)
            }

            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.path {
            case "/v0/management/auth-files":
                let json: [String: Any] = [
                    "files": [
                        [
                            "name": "antigravity-pro.json",
                            "provider": "antigravity",
                            "email": "ops@antigravity.dev",
                            "auth_index": "idx-ag",
                            "supports_quota": true,
                            "status": "active",
                        ],
                        [
                            "name": "claude-main.json",
                            "provider": "claude",
                            "email": "dev@anthropic.local",
                            "auth_index": "idx-claude",
                            "status": "active",
                        ],
                        [
                            "name": "codex-work.json",
                            "provider": "codex",
                            "account": "work-codex",
                            "auth_index": "idx-codex",
                            "chatgpt_account_id": "acct_123",
                            "status": "cooldown",
                            "status_message": "Rate limited briefly",
                        ],
                    ],
                ]
                return (try JSONSerialization.data(withJSONObject: json), resp)

            case "/v0/management/quota/providers":
                let json = ["supported_providers": ["antigravity"]]
                return (try JSONSerialization.data(withJSONObject: json), resp)

            case "/v0/management/usage-queue":
                let json = ["total_requests": 42, "total_tokens": 120_000]
                return (try JSONSerialization.data(withJSONObject: json), resp)

            case "/v0/management/quota/fetch":
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
                let authIndex = body["auth_index"] as? String
                if authIndex == "idx-ag" {
                    let json: [String: Any] = [
                        "subscription": ["tier_name": "Pro"],
                        "groups": [
                            [
                                "id": "gemini-pro",
                                "label": "Gemini Pro",
                                "remaining_fraction": 0.72,
                                "reset_time": "2026-12-08T13:30:00Z",
                            ],
                        ],
                    ]
                    return (try JSONSerialization.data(withJSONObject: json), resp)
                }
                let notFound = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (Data(), notFound)

            case "/v0/management/api-call":
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
                let headerDict = body["header"] as? [String: String]
                XCTAssertEqual(headerDict?["Authorization"], "Bearer $TOKEN$")
                let authIndex = body["auth_index"] as? String
                if authIndex == "idx-claude" {
                    let upstream = #"{"five_hour":{"utilization":25.0,"resets_at":"2026-12-08T12:00:00Z"},"seven_day":{"utilization":40.0,"resets_at":"2026-12-12T10:00:00Z"}}"#
                    let envelope: [String: Any] = ["status_code": 200, "body": upstream]
                    return (try JSONSerialization.data(withJSONObject: envelope), resp)
                }
                if authIndex == "idx-codex" {
                    let upstream: [String: Any] = [
                        "plan_type": "plus",
                        "rate_limit": [
                            "primary_window": ["used_percent": 15.0, "limit_window_seconds": 18_000, "reset_at": 1_796_728_400],
                            "secondary_window": ["used_percent": 62.0, "limit_window_seconds": 604_800, "reset_at": 1_797_156_000],
                        ],
                    ]
                    let upstreamData = try JSONSerialization.data(withJSONObject: upstream)
                    let envelope: [String: Any] = ["status_code": 200, "body": String(data: upstreamData, encoding: .utf8)!]
                    return (try JSONSerialization.data(withJSONObject: envelope), resp)
                }
                return (Data("{}".utf8), resp)

            default:
                let notFound = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (Data(), notFound)
            }
        }

        // Wrong key rejects with .unauthorized
        do {
            _ = try await client.fetch(baseURL: "http://127.0.0.1:8317", managementKey: "wrong", now: now)
            XCTFail("Expected unauthorized")
        } catch let error as CLIProxyError {
            XCTAssertEqual(error, .unauthorized)
        }

        // Valid key parses Antigravity, Claude, and Codex quotas cleanly
        let snapshot = try await client.fetch(baseURL: "127.0.0.1:8317", managementKey: "test-mgmt-key", now: now)
        XCTAssertEqual(snapshot.baseURL, "http://127.0.0.1:8317")
        XCTAssertEqual(snapshot.proxyRequests, 42)
        XCTAssertEqual(snapshot.proxyTokens, 120_000)
        XCTAssertEqual(snapshot.accounts.count, 3)

        let ag = try XCTUnwrap(snapshot.accounts.first { $0.provider == "Antigravity" })
        XCTAssertEqual(ag.plan, "Pro")
        XCTAssertEqual(ag.windows.first?.label, "Gemini Pro")
        XCTAssertEqual(ag.windows.first?.remainingPercent, 72)

        let claude = try XCTUnwrap(snapshot.accounts.first { $0.provider == "Claude" })
        XCTAssertEqual(claude.windows.map(\.label), ["5h session", "7d weekly"])
        XCTAssertEqual(claude.windows.map(\.remainingPercent), [75, 60])

        let codex = try XCTUnwrap(snapshot.accounts.first { $0.provider == "Codex" })
        XCTAssertEqual(codex.plan, "plus")
        XCTAssertEqual(codex.status, .coolingDown("Rate limited briefly"))
        XCTAssertEqual(codex.windows.map(\.remainingPercent), [85, 38])

        let headers = await recorder.seenAuthHeaders
        XCTAssertTrue(headers.contains("Bearer test-mgmt-key"))
    }

    func testAntigravityPoolingLowUtilizationAndModelQuotaSignals() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-08T10:00:00Z")!

        // Low utilization (< 1%) stays 99.5% left, not 50%
        let oauthEnvelope = Data(#"{"status_code":200,"body":"{\"five_hour\":{\"utilization\":0.5,\"resets_at\":\"2026-12-08T12:00:00Z\"}}"}"#.utf8)
        let oauthParsed = try XCTUnwrap(CLIProxyClient.parseAnthropicOAuthUsage(envelopeData: oauthEnvelope, now: now))
        XCTAssertEqual(oauthParsed.windows.first?.remainingPercent, 100)

        // Antigravity fetchAvailableModels groups into Claude, Gemini, Gemini Flash
        let agEnvelope = Data(#"{"status_code":200,"body":{"models":{"claude-opus-5-5-high":{"quotaInfo":{"remainingFraction":0.64,"resetTime":"2026-12-08T15:00:00Z"}},"claude-sonnet-5-5-high":{"quotaInfo":{"remainingFraction":0.80,"resetTime":"2026-12-08T15:00:00Z"}},"gemini-3-flash":{"quotaInfo":{"remainingFraction":0.95,"resetTime":"2026-12-08T15:00:00Z"}}}}}"#.utf8)
        let agParsed = try XCTUnwrap(CLIProxyClient.parseAntigravityModels(envelopeData: agEnvelope, now: now))
        XCTAssertEqual(agParsed.windows.map(\.label), ["Claude", "Gemini Flash"])
        XCTAssertEqual(agParsed.windows.map(\.remainingPercent), [64, 95])

        // Passive `model_quotas` unified headers + `id_token.plan_type`
        let authFilesData = Data(#"{"files":[{"name":"claude.json","provider":"claude","model_quotas":{"claude-opus-5-5":{"signals":{"Anthropic-Ratelimit-Unified-5h-Utilization":"0.12","Anthropic-Ratelimit-Unified-7d-Utilization":"0.09"}}}},{"name":"codex.json","provider":"codex","id_token":{"plan_type":"team"}}]}"#.utf8)
        let parsedAccounts = CLIProxyClient.parseAuthFiles(from: authFilesData, now: now)
        XCTAssertEqual(parsedAccounts[0].account.windows.map(\.remainingPercent), [88, 91])
        XCTAssertEqual(parsedAccounts[1].account.plan, "team")
    }

    @MainActor
    func testStoreInitNeverReadsTheKeychain() {
        // `CLIProxyStore.shared` is first touched while the pill renders on the
        // main thread. A synchronous keychain read there can block on securityd
        // (or an access prompt), so init must not perform one.
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let store = CLIProxyStore(
            client: CLIProxyClient { _ in throw CLIProxyError.unexpectedResponse },
            keychainLoad: { loads.withLock { $0 += 1 }; return "saved-key" },
            keychainSave: { _ in true },
            keychainClear: {}
        )
        XCTAssertEqual(loads.withLock { $0 }, 0, "init must not read the keychain")
        XCTAssertFalse(store.hasKey, "key state is unknown until a lazy refresh")
    }

    @MainActor
    func testRefreshReadsKeychainOffTheMainThread() async {
        final class Probe: @unchecked Sendable {
            var onMain = false
            var value: String?
        }
        let probe = Probe()
        probe.value = "saved-key"
        let store = CLIProxyStore(
            client: CLIProxyClient { request in
                let url = request.url!
                let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                if url.path == "/v0/management/auth-files" {
                    return (Data(#"{"files":[]}"#.utf8), ok)
                }
                return (Data("{}".utf8), ok)
            },
            keychainLoad: {
                if Thread.isMainThread { probe.onMain = true }
                return probe.value
            },
            keychainSave: { _ in true },
            keychainClear: {}
        )
        await store.refreshIfConfigured()
        XCTAssertFalse(probe.onMain, "the keychain read must not run on the main thread")
        XCTAssertTrue(store.hasKey)
    }

    @MainActor
    func testCLIProxyStoreConnectSaveAndDisconnectLifecycle() async {
        final class MemoryKeychain: @unchecked Sendable {
            var value: String?
        }
        let keychain = MemoryKeychain()
        let prefs = TestDefaults.make("CLIProxyLifecycle").defaults
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            guard auth == "Bearer good-key" else {
                return (Data(), HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if url.path == "/v0/management/auth-files" {
                return (Data(#"{"files":[{"name":"claude-personal.json","provider":"claude","email":"me@example.com","daily_quota_remaining_percent":82}]}"#.utf8), ok)
            }
            return (Data("{}".utf8), ok)
        }

        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs,
            baseURLDefaults: prefs
        )

        XCTAssertFalse(store.hasKey)
        let badOK = await store.connect(baseURL: "http://127.0.0.1:8317", managementKey: "bad-key")
        XCTAssertFalse(badOK)
        XCTAssertNil(keychain.value, "Failed connect must not persist an invalid management key")
        XCTAssertFalse(store.hasKey)

        let goodOK = await store.connect(baseURL: "http://127.0.0.1:8317", managementKey: "good-key")
        XCTAssertTrue(goodOK)
        XCTAssertEqual(keychain.value, "good-key")
        XCTAssertTrue(store.hasKey)
        XCTAssertEqual(store.snapshot?.accounts.first?.windows.first?.remainingPercent, 82)

        // Ensure Usage pane renders with populated CLIProxy limits without crashing
        let model = SettingsModel()
        let view = SettingsUsagePane(cliProxy: store, previewReport: .empty(window: .sevenDays)).environmentObject(model)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: SettingsMetrics.contentWidth, height: 900)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 250)

        // Ensure notch HUD IslandUsageView renders cleanly at notch sheet width
        let notchView = IslandUsageView(cliProxy: store, previewReport: .empty(window: .today))
        let notchHost = NSHostingView(rootView: notchView)
        notchHost.frame = NSRect(x: 0, y: 0, width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight)
        notchHost.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(notchHost.fittingSize.height, 200)

        // Active accounts with quota windows sort ahead of unavailable / empty ones
        let now = Date()
        let ordered = IslandUsageView.sortedAccounts([
            CLIProxyAccountLimit(id: "err", authIndex: nil, rawName: "", displayName: "old@x.com", provider: "Claude", plan: nil, status: .unavailable("invalid grant"), windows: [], quotaError: "invalid grant"),
            CLIProxyAccountLimit(id: "devin", authIndex: nil, rawName: "", displayName: "work", provider: "Devin", plan: nil, status: .active, windows: [], quotaError: nil),
            CLIProxyAccountLimit(id: "codex", authIndex: nil, rawName: "", displayName: "ops@team.com", provider: "Codex", plan: "team", status: .active, windows: [
                CLIProxyLimitWindow(id: "w1", label: "5h session", remainingFraction: 0.28, resetAt: now.addingTimeInterval(3600), remainingSeconds: 3600)
            ], quotaError: nil),
        ])
        XCTAssertEqual(ordered.map(\.id), ["codex", "devin", "err"])

        store.disconnect()
        XCTAssertNil(keychain.value)
        XCTAssertFalse(store.hasKey)
        XCTAssertNil(store.snapshot)
    }

    @MainActor
    func testCLIProxyStoreProgressiveUpdatesFreshnessCacheAndDeduplication() async throws {
        actor HitCounter {
            var authFilesCalls = 0
            var apiCallIndexes: [String] = []
            func recordAuth() { authFilesCalls += 1 }
            func recordAPICall(_ idx: String) { apiCallIndexes.append(idx) }
        }
        let counter = HitCounter()

        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.path {
            case "/v0/management/auth-files":
                await counter.recordAuth()
                let json: [String: Any] = [
                    "files": [
                        ["name": "claude-fast.json", "provider": "claude", "email": "fast@anthropic.local", "auth_index": 7, "status": "active"],
                        ["name": "claude-disabled.json", "provider": "claude", "email": "off@anthropic.local", "auth_index": "idx-off", "disabled": true],
                    ],
                ]
                return (try JSONSerialization.data(withJSONObject: json), ok)
            case "/v0/management/api-call":
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
                let authIndex = body["auth_index"] as? String ?? ""
                await counter.recordAPICall(authIndex)
                try? await Task.sleep(nanoseconds: 40_000_000)
                let upstream = #"{"five_hour":{"utilization":30.0,"resets_at":"2026-12-08T12:00:00Z"}}"#
                let envelope: [String: Any] = ["status_code": 200, "body": upstream]
                return (try JSONSerialization.data(withJSONObject: envelope), ok)
            default:
                return (Data("{}".utf8), ok)
            }
        }

        // Verify progressive onUpdate emits initial list before upstream completes,
        // parses integer auth_index, and skips disabled accounts.
        actor UpdateLog {
            var events: [(accountCount: Int, pendingCount: Int)] = []
            func add(_ accounts: Int, _ pending: Int) { events.append((accounts, pending)) }
        }
        let updates = UpdateLog()
        _ = try await client.fetch(baseURL: "http://127.0.0.1:8317", managementKey: "k") { snap, pending in
            await updates.add(snap.accounts.count, pending.count)
        }
        let log = await updates.events
        XCTAssertGreaterThanOrEqual(log.count, 2, "Expected initial auth-files update + progressive account update")
        XCTAssertEqual(log.first?.accountCount, 2)
        XCTAssertEqual(log.first?.pendingCount, 1, "Disabled account must be skipped from remote quota fetch")
        XCTAssertEqual(log.last?.pendingCount, 0)
        let calledIndexes = await counter.apiCallIndexes
        XCTAssertEqual(calledIndexes, ["7"], "Integer auth_index should normalize cleanly and disabled accounts should be skipped")

        // Verify freshness cache, persistence, and in-flight deduplication in CLIProxyStore
        let defaults = TestDefaults.make("CLIProxyCacheTest").defaults
        defer { TestDefaults.removeAll() }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { "k" },
            keychainSave: { _ in true },
            keychainClear: {},
            cacheDefaults: defaults,
            baseURLDefaults: defaults
        )
        let baselineAuthCalls = await counter.authFilesCalls

        // Opening store with a key makes ZERO network calls until Refresh is pressed
        XCTAssertEqual(baselineAuthCalls, 1)
        XCTAssertNil(store.snapshot)

        // Two concurrent refreshes coalesce into one network batch
        async let first: Void = store.refreshIfConfigured(force: true)
        async let second: Void = store.refreshIfConfigured(force: true)
        _ = await (first, second)
        let afterCoalesced = await counter.authFilesCalls
        XCTAssertEqual(afterCoalesced, baselineAuthCalls + 1, "Concurrent refreshes should deduplicate")
        XCTAssertEqual(store.snapshot?.accounts.first(where: { $0.id == "7" })?.windows.first?.remainingPercent, 70)

        // A new store restores the cached snapshot immediately with ZERO network requests
        let restored = CLIProxyStore(
            client: client,
            keychainLoad: { "k" },
            keychainSave: { _ in true },
            keychainClear: {},
            cacheDefaults: defaults,
            baseURLDefaults: defaults
        )
        XCTAssertEqual(restored.snapshot?.accounts.first(where: { $0.id == "7" })?.windows.first?.remainingPercent, 70)
        let afterRestore = await counter.authFilesCalls
        XCTAssertEqual(afterRestore, afterCoalesced, "Restoring cached snapshot must not fire any network calls")

        // Opening again within the freshness window must not spam another fetch
        await store.refreshIfNeeded(maxAge: 60)
        let afterCachedOpen = await counter.authFilesCalls
        XCTAssertEqual(afterCachedOpen, afterCoalesced, "Fresh snapshot should render immediately without re-fetching")

        // Explicit click refresh (force: true) always refreshes immediately
        await store.refreshIfConfigured(force: true)
        let afterForced = await counter.authFilesCalls
        XCTAssertEqual(afterForced, afterCoalesced + 1, "Forced refresh must always fetch fresh limits")
    }

    // MARK: - Refresh discipline, 429 handling, and enrichment caps

    @MainActor
    func testStoreInitRestoreAndSyncKeyStatusMakeNoNetworkCallsAndKeepLastGoodSnapshotOnFailure() async throws {
        actor RequestCounter {
            private(set) var paths: [String] = []
            func record(_ path: String) { paths.append(path) }
            func total() -> Int { paths.count }
            func count(of path: String) -> Int { paths.filter { $0 == path }.count }
        }
        let counter = RequestCounter()
        let keychain = CLIProxyTestKeychain(value: "saved-key")
        let prefs = TestDefaults.make("CLIProxyNoAccidentalRefresh")
        defer { TestDefaults.removeAll() }

        let seeded = CLIProxySnapshot(
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000),
            baseURL: "http://127.0.0.1:8317",
            accounts: [
                CLIProxyAccountLimit(
                    id: "cached-account",
                    authIndex: "idx-cached",
                    rawName: "claude.json",
                    displayName: "cached@example.com",
                    provider: "Claude",
                    plan: "pro",
                    status: .active,
                    windows: [
                        CLIProxyLimitWindow(
                            id: "five_hour",
                            label: "5h session",
                            remainingFraction: 0.42,
                            resetAt: nil,
                            remainingSeconds: 3600
                        )
                    ],
                    quotaError: nil
                )
            ],
            proxyRequests: 12,
            proxyTokens: 3_400
        )
        prefs.defaults.set(try JSONEncoder().encode(seeded), forKey: CLIProxySettings.cachedSnapshotKey)
        prefs.defaults.set("http://127.0.0.1:9999", forKey: CLIProxySettings.baseURLKey)

        let client = CLIProxyClient { request in
            await counter.record(request.url?.path ?? "")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 500,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(), response)
        }

        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults
        )

        let afterInit = await counter.total()
        XCTAssertEqual(afterInit, 0, "Store init must not touch the network")
        XCTAssertEqual(store.baseURL, "http://127.0.0.1:9999")
        XCTAssertEqual(store.snapshot, seeded, "Cached snapshot restores without a fetch")
        XCTAssertTrue(store.hasKey)
        XCTAssertNil(store.retryAfter)
        XCTAssertFalse(store.isQuotaRefreshCoolingDown)

        store.syncKeyStatus()
        let afterSync = await counter.total()
        XCTAssertEqual(afterSync, 0, "syncKeyStatus must only read the Keychain")

        await store.refreshIfNeeded(maxAge: 60)
        let afterIfNeeded = await counter.total()
        XCTAssertEqual(afterIfNeeded, 0, "No implicit refresh path may fetch quotas")

        await store.refreshIfConfigured(force: false)
        let afterNonForced = await counter.total()
        XCTAssertEqual(afterNonForced, 0, "A non-forced refresh must not fetch quotas")

        await store.refreshIfConfigured(force: true)
        let authCalls = await counter.count(of: "/v0/management/auth-files")
        XCTAssertEqual(authCalls, 1, "An explicit refresh runs exactly one sweep")
        XCTAssertEqual(store.snapshot, seeded, "A failed refresh keeps the last good snapshot")
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.isLoading)
        XCTAssertTrue(store.loadingAccountIDs.isEmpty)
    }

    @MainActor
    func testConcurrentExplicitRefreshesCoalesceIntoOneSweep() async throws {
        actor AuthCounter {
            private(set) var authCalls = 0
            func bump() { authCalls += 1 }
            func value() -> Int { authCalls }
        }
        let counter = AuthCounter()
        let prefs = TestDefaults.make("CLIProxyCoalesce")
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            guard url.path == "/v0/management/auth-files" else {
                return (Data("{}".utf8), ok)
            }
            await counter.bump()
            try? await Task.sleep(nanoseconds: 120_000_000)
            let body = Data(#"{"files":[{"name":"claude-main.json","provider":"claude","auth_index":"idx","status":"active"}]}"#.utf8)
            return (body, ok)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { "k" },
            keychainSave: { _ in true },
            keychainClear: {},
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults
        )

        async let first: Void = store.refreshIfConfigured(force: true)
        async let second: Void = store.refreshIfConfigured(force: true)
        async let third: Void = store.refreshIfConfigured(force: true)
        _ = await (first, second, third)

        let calls = await counter.value()
        XCTAssertEqual(calls, 1, "Overlapping explicit refreshes must share one sweep")
        XCTAssertNotNil(store.snapshot)
    }

    @MainActor
    func testConnectReplacesAnInFlightSweepAndStaleResultsCannotOverwriteIt() async throws {
        actor Gate {
            private(set) var oldAuthStarted = false
            func mark() { oldAuthStarted = true }
            func value() -> Bool { oldAuthStarted }
        }
        let gate = Gate()
        let keychain = CLIProxyTestKeychain(value: "old-key")
        let prefs = TestDefaults.make("CLIProxyReplace")
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            guard url.path == "/v0/management/auth-files" else {
                return (Data("{}".utf8), ok)
            }
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            if auth == "Bearer old-key" {
                await gate.mark()
                try? await Task.sleep(nanoseconds: 220_000_000)
                let body = Data(#"{"files":[{"name":"claude-old.json","provider":"claude","email":"old@example.com","auth_index":"old"}]}"#.utf8)
                return (body, ok)
            }
            let body = Data(#"{"files":[{"name":"claude-new.json","provider":"claude","email":"new@example.com","auth_index":"new"}]}"#.utf8)
            return (body, ok)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults
        )

        let refresh = Task { await store.refreshIfConfigured(force: true) }
        var started = false
        for _ in 0..<100 where !started {
            started = await gate.value()
            if !started { try await Task.sleep(nanoseconds: 5_000_000) }
        }
        XCTAssertTrue(started, "The first sweep should reach the transport before Connect replaces it")

        let connected = await store.connect(baseURL: "http://127.0.0.1:8317", managementKey: "new-key")
        XCTAssertTrue(connected)
        XCTAssertEqual(store.snapshot?.accounts.first?.displayName, "new@example.com")
        XCTAssertEqual(keychain.value, "new-key")

        _ = await refresh.value
        try await Task.sleep(nanoseconds: 280_000_000)
        XCTAssertEqual(
            store.snapshot?.accounts.first?.displayName,
            "new@example.com",
            "A replaced sweep must not write its late result over the new one"
        )
        XCTAssertFalse(store.isLoading)
    }

    func testQuotaEnrichmentConcurrencyIsCappedAtThreeAndKeepsCanonicalOrder() async throws {
        actor Probe {
            private var active = 0
            private(set) var maxActive = 0
            private(set) var finished = 0
            func begin() {
                active += 1
                maxActive = max(maxActive, active)
            }
            func end() {
                active = max(0, active - 1)
                finished += 1
            }
            func values() -> (maxActive: Int, finished: Int) { (maxActive, finished) }
        }
        actor UpdateLog {
            private(set) var events: [(accounts: Int, pending: Int)] = []
            func add(_ accounts: Int, _ pending: Int) { events.append((accounts, pending)) }
            func snapshot() -> [(accounts: Int, pending: Int)] { events }
        }
        let probe = Probe()
        let log = UpdateLog()
        let files = (0..<8).reversed().map { index -> [String: Any] in
            [
                "name": "claude-\(index).json",
                "provider": "claude",
                "email": "user\(index)@example.com",
                "auth_index": "idx-\(index)",
                "supports_quota": true,
                "status": "active",
            ]
        }
        let authData = try JSONSerialization.data(withJSONObject: ["files": files])
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.path {
            case "/v0/management/auth-files":
                return (authData, ok)
            case "/v0/management/quota/providers":
                return (Data(#"{"supported_providers":["claude"]}"#.utf8), ok)
            case "/v0/management/usage-queue":
                return (Data("{}".utf8), ok)
            case "/v0/management/quota/fetch":
                await probe.begin()
                try? await Task.sleep(nanoseconds: 40_000_000)
                await probe.end()
                return (Data(#"{"daily_quota_remaining_percent":50}"#.utf8), ok)
            default:
                return (Data("{}".utf8), ok)
            }
        }

        let snapshot = try await client.fetch(baseURL: "http://127.0.0.1:8317", managementKey: "k") { partial, pending in
            await log.add(partial.accounts.count, pending.count)
        }

        let values = await probe.values()
        XCTAssertEqual(values.maxActive, 3, "At most three per-account quota calls may overlap")
        XCTAssertEqual(values.finished, 8)
        let events = await log.snapshot()
        XCTAssertEqual(events.count, 9, "Initial update plus one per account")
        XCTAssertEqual(events.last?.pending, 0)
        XCTAssertEqual(snapshot.accounts.map(\.id), (0..<8).map { "idx-\($0)" }, "Final account order stays canonical")
    }

    func testHTTP429IsRateLimitedAndIsNotRetried() async throws {
        actor Counter {
            private(set) var authCalls = 0
            func bump() { authCalls += 1 }
            func value() -> Int { authCalls }
        }
        let counter = Counter()
        let client = CLIProxyClient { request in
            let url = request.url!
            guard url.path == "/v0/management/auth-files" else {
                let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data("{}".utf8), ok)
            }
            await counter.bump()
            let response = HTTPURLResponse(
                url: url,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "30"]
            )!
            return (Data(), response)
        }

        do {
            _ = try await client.fetch(baseURL: "http://127.0.0.1:8317", managementKey: "k")
            XCTFail("Expected a rateLimited error")
        } catch let error as CLIProxyError {
            XCTAssertEqual(error, .rateLimited(retryAfter: 30))
            XCTAssertTrue(error.localizedDescription.contains("429"))
        }

        try await Task.sleep(nanoseconds: 80_000_000)
        let calls = await counter.value()
        XCTAssertEqual(calls, 1, "A 429 must never be retried automatically")
    }

    func testRetryAfterParsesSecondsAndHTTPDate() {
        let now = ISO8601DateFormatter().date(from: "2026-12-08T10:00:00Z")!
        XCTAssertEqual(CLIProxyClient.parseRetryAfter("45", now: now), 45.0)
        XCTAssertEqual(CLIProxyClient.parseRetryAfter(" 120 ", now: now), 120.0)
        let httpDate = CLIProxyClient.parseRetryAfter("Tue, 08 Dec 2026 11:00:00 GMT", now: now)
        XCTAssertEqual(httpDate ?? -1, 3600, accuracy: 1)
        let rfc850 = CLIProxyClient.parseRetryAfter("Tuesday, 08-Dec-26 11:00:00 GMT", now: now)
        XCTAssertEqual(rfc850 ?? -1, 3600, accuracy: 1)
        let asctime = CLIProxyClient.parseRetryAfter("Tue Dec  8 11:00:00 2026", now: now)
        XCTAssertEqual(asctime ?? -1, 3600, accuracy: 1)
        XCTAssertNil(CLIProxyClient.parseRetryAfter(nil, now: now))
        XCTAssertNil(CLIProxyClient.parseRetryAfter("", now: now))
        XCTAssertNil(CLIProxyClient.parseRetryAfter("not a date", now: now))
        XCTAssertEqual(CLIProxyError.retryAfterLabel(45), "45s")
        XCTAssertEqual(CLIProxyError.retryAfterLabel(180), "3m")
        XCTAssertEqual(CLIProxyError.retryAfterLabel(.nan), "0s")
        XCTAssertEqual(CLIProxyError.retryAfterLabel(.infinity), "365d")
        XCTAssertEqual(CLIProxyError.retryAfterLabel(1e20), "365d")
    }

    func testNormalizedBaseURLUsesHTTPSForRemoteHostsAndGuardsNonFiniteWindows() {
        XCTAssertEqual(CLIProxySettings.normalizedBaseURL("127.0.0.1:8317")?.scheme, "http")
        XCTAssertEqual(CLIProxySettings.normalizedBaseURL("localhost:8317")?.scheme, "http")
        XCTAssertEqual(CLIProxySettings.normalizedBaseURL("[::1]:8317")?.scheme, "http")
        XCTAssertEqual(CLIProxySettings.normalizedBaseURL("proxy.example.com")?.scheme, "https")
        XCTAssertEqual(CLIProxySettings.normalizedBaseURL("http://proxy.example.com")?.scheme, "http")
        XCTAssertNil(CLIProxySettings.normalizedBaseURL("ftp://proxy.example.com"))

        let nonFinite = CLIProxyLimitWindow(id: "nf", label: "NF", remainingFraction: .nan, resetAt: nil, remainingSeconds: .infinity)
        XCTAssertEqual(nonFinite.remainingPercent, 0)
        XCTAssertEqual(nonFinite.quotaTier, .critical)
        XCTAssertNil(nonFinite.resetCountdown())
        let huge = CLIProxyLimitWindow(id: "h", label: "H", remainingFraction: 0.5, resetAt: nil, remainingSeconds: 1e20)
        XCTAssertEqual(huge.resetCountdown(), "365d")
    }

    func testFallbackDecisionSuppressesDuplicateCallOnlyForExplicitThrottlingErrors() {
        let window = CLIProxyLimitWindow(
            id: "w",
            label: "Window",
            remainingFraction: 0.5,
            resetAt: nil,
            remainingSeconds: 60
        )
        XCTAssertTrue(CLIProxyClient.shouldFetchUpstreamFallback(
            builtInAttempted: false,
            builtInWindows: [],
            builtInErrorMessage: "rate limit exceeded"
        ))
        XCTAssertFalse(CLIProxyClient.shouldFetchUpstreamFallback(
            builtInAttempted: true,
            builtInWindows: [window],
            builtInErrorMessage: nil
        ))
        XCTAssertTrue(CLIProxyClient.shouldFetchUpstreamFallback(
            builtInAttempted: true,
            builtInWindows: [],
            builtInErrorMessage: nil
        ))
        XCTAssertFalse(CLIProxyClient.shouldFetchUpstreamFallback(
            builtInAttempted: true,
            builtInWindows: [],
            builtInErrorMessage: "rate limit exceeded"
        ))
        XCTAssertFalse(CLIProxyClient.shouldFetchUpstreamFallback(
            builtInAttempted: true,
            builtInWindows: [],
            builtInErrorMessage: "Quota exhausted until 18:00"
        ))
        XCTAssertFalse(CLIProxyClient.shouldFetchUpstreamFallback(
            builtInAttempted: true,
            builtInWindows: [],
            builtInErrorMessage: "account cooldown active"
        ))
        XCTAssertTrue(CLIProxyClient.shouldFetchUpstreamFallback(
            builtInAttempted: true,
            builtInWindows: [],
            builtInErrorMessage: "quota not supported for this provider"
        ))
    }

    func testExplicitThrottlingErrorFromQuotaFetchSkipsAPICallFallback() async throws {
        actor Calls {
            private(set) var quota = 0
            private(set) var api = 0
            func bumpQuota() { quota += 1 }
            func bumpAPI() { api += 1 }
            func values() -> (quota: Int, api: Int) { (quota, api) }
        }
        let calls = Calls()
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.path {
            case "/v0/management/auth-files":
                let body = Data(#"{"files":[{"name":"claude-main.json","provider":"claude","auth_index":"idx","supports_quota":true,"status":"active"}]}"#.utf8)
                return (body, ok)
            case "/v0/management/quota/providers":
                return (Data(#"{"supported_providers":["claude"]}"#.utf8), ok)
            case "/v0/management/quota/fetch":
                await calls.bumpQuota()
                return (Data(#"{"error":"rate limit exceeded"}"#.utf8), ok)
            case "/v0/management/api-call":
                await calls.bumpAPI()
                return (Data("{}".utf8), ok)
            default:
                return (Data("{}".utf8), ok)
            }
        }

        let snapshot = try await client.fetch(baseURL: "http://127.0.0.1:8317", managementKey: "k")
        let account = try XCTUnwrap(snapshot.accounts.first)
        XCTAssertEqual(account.quotaError, "rate limit exceeded")
        XCTAssertTrue(account.windows.isEmpty)
        let values = await calls.values()
        XCTAssertEqual(values.quota, 1)
        XCTAssertEqual(values.api, 0, "An explicit rate limit must not be repeated against /api-call")
    }

    func test429FromQuotaFetchIsRecordedWithoutAPICallFallback() async throws {
        actor Counter {
            private(set) var api = 0
            func bump() { api += 1 }
            func value() -> Int { api }
        }
        let counter = Counter()
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.path {
            case "/v0/management/auth-files":
                let body = Data(#"{"files":[{"name":"codex-main.json","provider":"codex","auth_index":"idx","supports_quota":true,"status":"active"}]}"#.utf8)
                return (body, ok)
            case "/v0/management/quota/providers":
                return (Data(#"{"supported_providers":["codex"]}"#.utf8), ok)
            case "/v0/management/quota/fetch":
                let throttled = HTTPURLResponse(
                    url: url,
                    statusCode: 429,
                    httpVersion: nil,
                    headerFields: ["Retry-After": "60"]
                )!
                return (Data(), throttled)
            case "/v0/management/api-call":
                await counter.bump()
                return (Data("{}".utf8), ok)
            default:
                return (Data("{}".utf8), ok)
            }
        }

        let snapshot = try await client.fetch(baseURL: "http://127.0.0.1:8317", managementKey: "k")
        let account = try XCTUnwrap(snapshot.accounts.first)
        XCTAssertTrue(account.quotaError?.contains("429") == true)
        let apiCalls = await counter.value()
        XCTAssertEqual(apiCalls, 0, "A 429 on quota/fetch must not fall through to /api-call")
    }

    func testQuotaFetchWithoutExplicitErrorStillUsesUpstreamFallback() async throws {
        actor Counter {
            private(set) var api = 0
            func bump() { api += 1 }
            func value() -> Int { api }
        }
        let counter = Counter()
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.path {
            case "/v0/management/auth-files":
                let body = Data(#"{"files":[{"name":"claude-main.json","provider":"claude","auth_index":"idx","supports_quota":true,"status":"active"}]}"#.utf8)
                return (body, ok)
            case "/v0/management/quota/providers":
                return (Data(#"{"supported_providers":["claude"]}"#.utf8), ok)
            case "/v0/management/quota/fetch":
                let missing = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (Data(), missing)
            case "/v0/management/api-call":
                await counter.bump()
                let upstream = #"{"five_hour":{"utilization":20.0,"resets_at":"2026-12-08T12:00:00Z"}}"#
                let envelope: [String: Any] = ["status_code": 200, "body": upstream]
                return (try JSONSerialization.data(withJSONObject: envelope), ok)
            default:
                return (Data("{}".utf8), ok)
            }
        }

        let snapshot = try await client.fetch(baseURL: "http://127.0.0.1:8317", managementKey: "k")
        let account = try XCTUnwrap(snapshot.accounts.first)
        XCTAssertEqual(account.windows.first?.remainingPercent, 80)
        let apiCalls = await counter.value()
        XCTAssertEqual(apiCalls, 1, "No explicit error keeps the existing upstream fallback")
    }

    // MARK: - Local 429 cooldown

    @MainActor
    func testRateLimitedRefreshStartsCooldownAndImmediatePressesMakeNoRequests() async throws {
        actor Mode {
            private(set) var throttled = false
            func set(_ value: Bool) { throttled = value }
            func value() -> Bool { throttled }
        }
        actor Counter {
            private(set) var auth = 0
            func bump() { auth += 1 }
            func value() -> Int { auth }
        }
        let mode = Mode()
        let counter = Counter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = CLIProxyTestClock(start)
        let keychain = CLIProxyTestKeychain(value: "k")
        let prefs = TestDefaults.make("CLIProxyCooldownBlock")
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            guard url.path == "/v0/management/auth-files" else {
                return (Data("{}".utf8), ok)
            }
            await counter.bump()
            if await mode.value() {
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 429,
                    httpVersion: nil,
                    headerFields: ["Retry-After": "120"]
                )!
                return (Data(), response)
            }
            return (Data(#"{"files":[]}"#.utf8), ok)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults,
            clock: { clock.now }
        )

        // Seed a good snapshot so the cooldown path can prove it is retained.
        await store.refreshIfConfigured(force: true)
        let goodSnapshot = store.snapshot
        XCTAssertNotNil(goodSnapshot)
        XCTAssertNil(store.retryAfter)
        XCTAssertFalse(store.isQuotaRefreshCoolingDown)

        await mode.set(true)
        await store.refreshIfConfigured(force: true)
        let authAfter429 = await counter.value()
        XCTAssertEqual(authAfter429, 2)
        XCTAssertEqual(store.retryAfter, start.addingTimeInterval(120))
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)
        let message = try XCTUnwrap(store.errorMessage)
        XCTAssertTrue(message.contains("429"))
        XCTAssertEqual(store.snapshot, goodSnapshot)

        // Presses during the cooldown are no-ops and leave snapshot/error alone.
        await store.refreshIfConfigured(force: true)
        await store.refreshIfConfigured(force: true)
        let authAfterPresses = await counter.value()
        XCTAssertEqual(authAfterPresses, 2, "Presses during cooldown must make zero requests")
        XCTAssertEqual(store.snapshot, goodSnapshot)
        XCTAssertEqual(store.errorMessage, message)
        XCTAssertFalse(store.isLoading)
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)
    }

    @MainActor
    func testCooldownExpiryAllowsOneExplicitRefreshAndSuccessClearsIt() async throws {
        actor Mode {
            private(set) var throttled = true
            func set(_ value: Bool) { throttled = value }
            func value() -> Bool { throttled }
        }
        actor Counter {
            private(set) var auth = 0
            func bump() { auth += 1 }
            func value() -> Int { auth }
        }
        let mode = Mode()
        let counter = Counter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = CLIProxyTestClock(start)
        let keychain = CLIProxyTestKeychain(value: "k")
        let prefs = TestDefaults.make("CLIProxyCooldownExpiry")
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            guard url.path == "/v0/management/auth-files" else {
                return (Data("{}".utf8), ok)
            }
            await counter.bump()
            if await mode.value() {
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 429,
                    httpVersion: nil,
                    headerFields: ["Retry-After": "30"]
                )!
                return (Data(), response)
            }
            return (Data(#"{"files":[]}"#.utf8), ok)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults,
            clock: { clock.now }
        )

        await store.refreshIfConfigured(force: true)
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)
        let authAfter429 = await counter.value()
        XCTAssertEqual(authAfter429, 1)

        // Still inside the window: no request.
        clock.now = start.addingTimeInterval(29)
        await store.refreshIfConfigured(force: true)
        let authInsideWindow = await counter.value()
        XCTAssertEqual(authInsideWindow, 1)
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)

        // Past the window: the next explicit click is allowed exactly once.
        await mode.set(false)
        clock.now = start.addingTimeInterval(31)
        XCTAssertFalse(store.isQuotaRefreshCoolingDown)
        await store.refreshIfConfigured(force: true)
        let authAfterExpiry = await counter.value()
        XCTAssertEqual(authAfterExpiry, 2)
        XCTAssertNil(store.retryAfter)
        XCTAssertFalse(store.isQuotaRefreshCoolingDown)
        XCTAssertNil(store.errorMessage)
        XCTAssertNotNil(store.snapshot)
    }

    @MainActor
    func testDisconnectAndKeychainRemovalClearCooldown() async throws {
        actor Counter {
            private(set) var auth = 0
            func bump() { auth += 1 }
            func value() -> Int { auth }
        }
        let counter = Counter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = CLIProxyTestClock(start)
        let keychain = CLIProxyTestKeychain(value: "k")
        let prefs = TestDefaults.make("CLIProxyCooldownClear")
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            guard url.path == "/v0/management/auth-files" else {
                return (Data("{}".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            await counter.bump()
            let response = HTTPURLResponse(
                url: url,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "60"]
            )!
            return (Data(), response)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults,
            clock: { clock.now }
        )

        await store.refreshIfConfigured(force: true)
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)
        XCTAssertNotNil(store.retryAfter)

        store.disconnect()
        XCTAssertNil(store.retryAfter)
        XCTAssertFalse(store.isQuotaRefreshCoolingDown)
        XCTAssertFalse(store.hasKey)

        // Re-arm, then remove the Keychain entry behind the store's back.
        keychain.value = "k"
        await store.refreshIfConfigured(force: true)
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)
        let authAfterRearm = await counter.value()
        XCTAssertEqual(authAfterRearm, 2)

        keychain.value = nil
        store.syncKeyStatus()
        XCTAssertNil(store.retryAfter)
        XCTAssertFalse(store.isQuotaRefreshCoolingDown)
        XCTAssertFalse(store.hasKey)
    }

    @MainActor
    func testConnectBypassesAndClearsCooldown() async throws {
        actor Mode {
            private(set) var throttled = true
            func set(_ value: Bool) { throttled = value }
            func value() -> Bool { throttled }
        }
        actor Counter {
            private(set) var auth = 0
            func bump() { auth += 1 }
            func value() -> Int { auth }
        }
        let mode = Mode()
        let counter = Counter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = CLIProxyTestClock(start)
        let keychain = CLIProxyTestKeychain(value: "old-key")
        let prefs = TestDefaults.make("CLIProxyCooldownConnect")
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            guard url.path == "/v0/management/auth-files" else {
                return (Data("{}".utf8), ok)
            }
            await counter.bump()
            if await mode.value() {
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 429,
                    httpVersion: nil,
                    headerFields: ["Retry-After": "60"]
                )!
                return (Data(), response)
            }
            return (Data(#"{"files":[]}"#.utf8), ok)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults,
            clock: { clock.now }
        )

        await store.refreshIfConfigured(force: true)
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)
        let authBeforeConnect = await counter.value()
        XCTAssertEqual(authBeforeConnect, 1)

        await mode.set(false)
        let connected = await store.connect(baseURL: "http://127.0.0.1:9999", managementKey: "new-key")
        XCTAssertTrue(connected)
        let authAfterConnect = await counter.value()
        XCTAssertEqual(authAfterConnect, 2, "Connect is explicit and must fetch despite the cooldown")
        XCTAssertNil(store.retryAfter)
        XCTAssertFalse(store.isQuotaRefreshCoolingDown)
        XCTAssertEqual(keychain.value, "new-key")
        XCTAssertTrue(store.hasKey)
        XCTAssertEqual(store.baseURL, "http://127.0.0.1:9999")
    }

    @MainActor
    func testRateLimitWithoutRetryAfterUsesConservativeThirtySeconds() async throws {
        actor Counter {
            private(set) var auth = 0
            func bump() { auth += 1 }
        }
        let counter = Counter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = CLIProxyTestClock(start)
        let keychain = CLIProxyTestKeychain(value: "k")
        let prefs = TestDefaults.make("CLIProxyCooldownDefault")
        defer { TestDefaults.removeAll() }
        let client = CLIProxyClient { request in
            let url = request.url!
            guard url.path == "/v0/management/auth-files" else {
                return (Data("{}".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            await counter.bump()
            return (Data(), HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil)!)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: { keychain.value },
            keychainSave: { keychain.value = $0; return true },
            keychainClear: { keychain.value = nil },
            cacheDefaults: prefs.defaults,
            baseURLDefaults: prefs.defaults,
            clock: { clock.now }
        )

        await store.refreshIfConfigured(force: true)
        XCTAssertEqual(store.retryAfter, start.addingTimeInterval(30))
        XCTAssertEqual(CLIProxyStore.defaultRateLimitCooldown, 30)
        XCTAssertTrue(store.isQuotaRefreshCoolingDown)
        XCTAssertNotNil(store.errorMessage)
    }
}

/// Mutable clock so cooldown tests never sleep.
private final class CLIProxyTestClock: @unchecked Sendable {
    var now: Date

    init(_ now: Date) {
        self.now = now
    }
}

/// Shared in-memory Keychain stand-in for store tests.
private final class CLIProxyTestKeychain: @unchecked Sendable {
    var value: String?

    init(value: String? = nil) {
        self.value = value
    }
}
