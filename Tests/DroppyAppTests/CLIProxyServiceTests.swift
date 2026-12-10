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
        var loads = 0
        let store = CLIProxyStore(
            client: CLIProxyClient { _ in throw CLIProxyError.unexpectedResponse },
            keychainLoad: { loads += 1; return "saved-key" },
            keychainSave: { _ in true },
            keychainClear: {}
        )
        XCTAssertEqual(loads, 0, "init must not read the keychain")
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
            keychainClear: { keychain.value = nil }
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
    func testRefreshIfNeededSkipsRepeatedKeychainAndNetworkWorkWithinTTL() async {
        var keychainReads = 0
        let client = CLIProxyClient { request in
            let url = request.url!
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if url.path.hasSuffix("/v0/management/auth-files") {
                return (Data(#"{"files":[]}"#.utf8), resp)
            }
            return (Data(#"{"total_requests":1,"total_tokens":10}"#.utf8), resp)
        }
        let store = CLIProxyStore(
            client: client,
            keychainLoad: {
                keychainReads += 1
                return nil
            },
            keychainSave: { _ in true },
            keychainClear: {}
        )

        let t0 = Date()
        await store.refreshIfNeeded(maxAge: 15, now: t0)
        XCTAssertEqual(keychainReads, 1)

        // Second switch into Usage within 15s must not re-read Keychain
        await store.refreshIfNeeded(maxAge: 15, now: t0.addingTimeInterval(2))
        XCTAssertEqual(keychainReads, 1)

        // Explicit refresh always reads Keychain again
        await store.refreshIfConfigured()
        XCTAssertEqual(keychainReads, 2)
    }
}
