import XCTest
@testable import DroppyApp

/// Recorded CLIProxyAPI management/upstream response shapes. Provider credential
/// fields and bearer material are placeholders; the parsers must never need the
/// real secrets to extract quota state.
final class CLIProxyParserFixtureTests: XCTestCase {
    private enum Recorded {
        static let authFiles = #"""
        {
          "files": [
            {
              "name": "claude-main.json",
              "provider": "claude",
              "email": "claude-user@example.test",
              "auth_index": "idx-claude",
              "access_token": "<ACCESS_TOKEN>",
              "model_quotas": {
                "claude-opus-5-5": {
                  "signals": {
                    "Anthropic-Ratelimit-Unified-5h-Utilization": "0.12",
                    "Anthropic-Ratelimit-Unified-7d-Utilization": "0.09"
                  }
                }
              }
            },
            {
              "name": "codex-team.json",
              "provider": "codex",
              "account": "codex-team-example",
              "auth_index": "idx-codex",
              "status": "cooldown",
              "status_message": "Rate limited by upstream provider",
              "id_token": { "plan_type": "team", "access_token": "<ACCESS_TOKEN>" }
            },
            {
              "name": "antigravity-pro.json",
              "provider": "antigravity",
              "email": "ag-user@example.test",
              "auth_index": "idx-ag",
              "supports_quota": true,
              "status": "active"
            },
            {
              "name": "claude-disabled.json",
              "provider": "claude",
              "auth_index": "idx-disabled",
              "disabled": true
            }
          ]
        }
        """#

        static let anthropicOAuthEnvelope = #"""
        {
          "status_code": 200,
          "body": "{\"five_hour\":{\"utilization\":25.0,\"resets_at\":\"2026-12-08T12:00:00Z\"},\"seven_day\":{\"utilization\":40.0,\"resets_at\":\"2026-12-12T10:00:00Z\"}}"
        }
        """#

        static let codexWhamEnvelope = #"""
        {
          "status_code": 200,
          "body": "{\"plan_type\":\"plus\",\"rate_limit\":{\"primary_window\":{\"used_percent\":15.0,\"limit_window_seconds\":18000,\"reset_at\":1796728400},\"secondary_window\":{\"used_percent\":62.0,\"limit_window_seconds\":604800,\"reset_at\":1797156000}}}"
        }
        """#

        static let antigravityModelsEnvelope = #"""
        {
          "status_code": 200,
          "body": {
            "models": {
              "claude-opus-5-5-high": { "quotaInfo": { "remainingFraction": 0.64, "resetTime": "2026-12-08T15:00:00Z" } },
              "claude-sonnet-5-5-high": { "quotaInfo": { "remainingFraction": 0.80, "resetTime": "2026-12-08T15:00:00Z" } },
              "gemini-3-pro": { "quotaInfo": { "remainingFraction": 0.71, "resetTime": "2026-12-08T15:00:00Z" } },
              "gemini-3-flash": { "quotaInfo": { "remainingFraction": 0.95, "resetTime": "2026-12-08T15:00:00Z" } }
            }
          }
        }
        """#
    }

    func testRecordedAuthFilesFixtureParsesProviderStatesAndPassiveQuotas() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-08T10:00:00Z"))
        let parsed = CLIProxyClient.parseAuthFiles(from: Data(Recorded.authFiles.utf8), now: now)
        XCTAssertEqual(parsed.count, 4)

        let claude = try XCTUnwrap(parsed.first { $0.account.provider == "Claude" && $0.account.id == "idx-claude" })
        XCTAssertEqual(claude.account.windows.map(\.label), ["5h session", "7d weekly"])
        XCTAssertEqual(claude.account.windows.map(\.remainingPercent), [88, 91])
        XCTAssertEqual(claude.account.status, .active)

        let codex = try XCTUnwrap(parsed.first { $0.account.provider == "Codex" })
        XCTAssertEqual(codex.account.status, .coolingDown("Rate limited by upstream provider"))
        XCTAssertEqual(codex.account.plan, "team")
        XCTAssertTrue(codex.account.windows.isEmpty, "a cooldown record without quota details must not invent a full quota")

        let antigravity = try XCTUnwrap(parsed.first { $0.account.provider == "Antigravity" })
        XCTAssertTrue(antigravity.supportsQuota)
        XCTAssertEqual(antigravity.chatgptAccountID, nil)

        let disabled = try XCTUnwrap(parsed.first { $0.account.id == "idx-disabled" })
        XCTAssertEqual(disabled.account.status, .disabled)
    }

    func testAccountEmailsAndCredentialLikeNamesAreMasked() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-08T10:00:00Z"))
        let parsed = CLIProxyClient.parseAuthFiles(from: Data(Recorded.authFiles.utf8), now: now)
        let claude = try XCTUnwrap(parsed.first { $0.account.id == "idx-claude" })
        // Main's service lifecycle owns the canonical snapshot model and expects
        // the raw identity for replacement/order equality. Privacy is therefore
        // applied at the render boundary, not by rewriting the stored model.
        XCTAssertEqual(claude.account.displayName, "claude-user@example.test")
        XCTAssertEqual(claude.account.displayNameForDisplay, "c•••@e•••.test")
        XCTAssertFalse(claude.account.displayNameForDisplay.contains("claude-user@example.test"))

        XCTAssertEqual(CLIProxyPrivacy.maskedAccountDisplay("codex-team-example"), "codex-team-example")
        XCTAssertFalse(CLIProxyPrivacy.maskedAccountDisplay("Claude claude-user@example.test work").contains("claude-user@example.test"))
        let token = "sk-example1234567890abcdef"
        let maskedToken = CLIProxyPrivacy.maskedAccountDisplay(token)
        XCTAssertFalse(maskedToken.contains(token))
        XCTAssertTrue(maskedToken.hasPrefix("••••"))
    }

    func testStatusAndQuotaMessagesRedactEmailsAndTokens() {
        let secret = "sk-example1234567890abcdef"
        let redacted = CLIProxyPrivacy.redactedText("invalid grant for claude-user@example.test using \(secret)")
        XCTAssertNotNil(redacted)
        XCTAssertFalse(redacted?.contains("claude-user@example.test") ?? true)
        XCTAssertFalse(redacted?.contains(secret) ?? true)
        XCTAssertTrue(redacted?.contains("invalid grant") ?? false)
    }

    func testRecordedProviderEnvelopeFixturesParseQuotas() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-08T10:00:00Z"))

        let anthropic = try XCTUnwrap(CLIProxyClient.parseAnthropicOAuthUsage(
            envelopeData: Data(Recorded.anthropicOAuthEnvelope.utf8), now: now
        ))
        XCTAssertEqual(anthropic.windows.map(\.label), ["5h session", "7d weekly"])
        XCTAssertEqual(anthropic.windows.map(\.remainingPercent), [75, 60])

        let codex = try XCTUnwrap(CLIProxyClient.parseCodexWhamUsage(
            envelopeData: Data(Recorded.codexWhamEnvelope.utf8), now: now
        ))
        XCTAssertEqual(codex.plan, "plus")
        XCTAssertEqual(codex.windows.map(\.label), ["5h session", "7d limit"])
        XCTAssertEqual(codex.windows.map(\.remainingPercent), [85, 38])

        let antigravity = try XCTUnwrap(CLIProxyClient.parseAntigravityModels(
            envelopeData: Data(Recorded.antigravityModelsEnvelope.utf8), now: now
        ))
        XCTAssertEqual(antigravity.windows.map(\.label), ["Claude", "Gemini", "Gemini Flash"])
        XCTAssertEqual(antigravity.windows.map(\.remainingPercent), [64, 71, 95])
    }

    /// The generic quota seam accepts either a flat management payload or the
    /// nested response wrapper. Recursive extraction must preserve the first
    /// window for an id rather than duplicating it in the menu model.
    func testNestedQuotaPayloadsAreExtractedOnceInStableOrder() throws {
        let payload = Data(#"{"plan_type":"team","quota":{"daily_quota_remaining_percent":25,"groups":[{"id":"daily","remaining_fraction":0.5},{"id":"weekly","remaining_percent":75}]}}"#.utf8)
        let parsed = CLIProxyClient.parseQuotaFetchResponse(data: payload, now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(parsed.plan, "team")
        XCTAssertEqual(parsed.windows.map(\.id), ["daily", "weekly"])
        XCTAssertEqual(parsed.windows.map(\.remainingFraction), [0.25, 0.75])
    }

    func testMalformedRecordedShapesFailClosed() {
        XCTAssertTrue(CLIProxyClient.parseAuthFiles(from: Data("not-json".utf8)).isEmpty)
        XCTAssertNil(CLIProxyClient.parseAnthropicOAuthUsage(envelopeData: Data(#"{"status_code":200,"body":"{"#.utf8)))
        XCTAssertNil(CLIProxyClient.parseCodexWhamUsage(envelopeData: Data(#"{"status_code":500}"#.utf8)))
        XCTAssertNil(CLIProxyClient.parseAntigravityModels(envelopeData: Data(#"{"status_code":200,"body":{"models":[]}}"#.utf8)))
    }
}
