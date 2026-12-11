import Foundation
import Security

extension CLIProxyClient {
    // MARK: - Parsers

    struct ParsedAuthAccount: Sendable {
        let rawProvider: String
        let supportsQuota: Bool
        let chatgptAccountID: String?
        let account: CLIProxyAccountLimit
    }

    struct ParsedQuotaDetails: Sendable {
        let windows: [CLIProxyLimitWindow]
        let plan: String?
        let errorMessage: String?
    }

    static func parseAuthFiles(from data: Data, now: Date = Date()) -> [ParsedAuthAccount] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let dict = root as? [String: Any] {
            rows = (dict["files"] as? [[String: Any]])
                ?? (dict["credentials"] as? [[String: Any]])
                ?? (dict["entries"] as? [[String: Any]])
                ?? []
        } else if let array = root as? [[String: Any]] {
            rows = array
        } else {
            return []
        }

        return rows.compactMap { row in
            let rawName = stringValue(row["name"]) ?? stringValue(row["id"]) ?? ""
            let rawProvider = stringValue(row["provider"]) ?? stringValue(row["type"]) ?? "unknown"
            let authIndex = stringValue(row["auth_index"]) ?? stringValue(row["AuthIndex"])
            let id = authIndex ?? (!rawName.isEmpty ? rawName : UUID().uuidString)

            let email = stringValue(row["email"])
            let accountField = stringValue(row["account"])
            let label = stringValue(row["label"])
            let displayCandidate = label ?? email ?? accountField ?? cleanedFileName(rawName)
            let displayName = displayCandidate.isEmpty
                ? canonicalProvider(rawProvider)
                : CLIProxyPrivacy.maskedAccountDisplay(displayCandidate)

            let disabled = boolValue(row["disabled"]) ?? false
            let unavailable = boolValue(row["unavailable"]) ?? false
            let statusStr = stringValue(row["status"])?.lowercased() ?? ""
            let statusMsg = CLIProxyPrivacy.redactedText(stringValue(row["status_message"]) ?? stringValue(row["message"]))

            let status: CLIProxyAccountStatus
            if disabled {
                status = .disabled
            } else if statusStr == "cooldown" || statusStr == "rate_limited" || (statusMsg?.lowercased().contains("quota") ?? false) || (statusMsg?.lowercased().contains("rate") ?? false) {
                status = .coolingDown(statusMsg)
            } else if unavailable || statusStr == "error" || statusStr == "unavailable" {
                status = .unavailable(statusMsg)
            } else {
                status = .active
            }

            let idToken = row["id_token"] as? [String: Any]
            let plan = stringValue(row["chatgpt_plan_type"])
                ?? stringValue(row["plan_type"])
                ?? stringValue(row["tier_name"])
                ?? stringValue(row["plan"])
                ?? idToken.flatMap { stringValue($0["plan_type"]) }
            let chatgptAccountID = stringValue(row["chatgpt_account_id"])
                ?? idToken.flatMap { stringValue($0["chatgpt_account_id"]) }

            let supportsQuota = boolValue(row["supports_quota"]) ?? false
            let passive = extractQuotaWindows(from: row, now: now)

            return ParsedAuthAccount(
                rawProvider: rawProvider,
                supportsQuota: supportsQuota,
                chatgptAccountID: chatgptAccountID,
                account: CLIProxyAccountLimit(
                    id: id,
                    authIndex: authIndex,
                    rawName: rawName,
                    displayName: displayName,
                    provider: canonicalProvider(rawProvider),
                    plan: plan,
                    status: status,
                    windows: passive.windows,
                    quotaError: passive.errorMessage
                )
            )
        }
    }

    static func parseSupportedProviders(from data: Data?) -> Set<String> {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let list = (root["providers"] as? [String])
            ?? (root["supported_providers"] as? [String])
            ?? []
        return Set(list.map { $0.lowercased() })
    }

    static func parseUsageSummary(from data: Data?) -> (requests: Int?, tokens: Int?) {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil)
        }
        let reqs = intValue(root["total_requests"]) ?? intValue(root["requests"])
        let toks = intValue(root["total_tokens"]) ?? intValue(root["tokens"])
        return (reqs, toks)
    }

    static func canonicalProvider(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("claude") || lower.contains("anthropic") { return "Claude" }
        if lower.contains("codex") { return "Codex" }
        if lower.contains("antigravity") { return "Antigravity" }
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("devin") { return "Devin" }
        if lower.contains("kimi") { return "Kimi" }
        if lower.contains("xai") || lower.contains("grok") { return "xAI" }
        if lower.contains("qwen") { return "Qwen" }
        return raw.capitalized
    }

    private static func cleanedFileName(_ name: String) -> String {
        var s = name
        if s.hasSuffix(".json") { s.removeLast(5) }
        for prefix in ["claude-", "codex-", "antigravity-", "gemini-", "devin-"] where s.lowercased().hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
        return s
    }

    static func normalizedFraction(_ value: Double) -> Double {
        let scaled = value > 1.0 ? (value / 100.0) : value
        return max(0, min(1, scaled))
    }

    static func stringValue(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        return nil
    }

    static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        return nil
    }

    static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    static func parseDate(_ raw: Any?) -> Date? {
        if let str = raw as? String, !str.isEmpty {
            return FastISO8601.parse(str)
        }
        if let num = doubleValue(raw), num > 0 {
            // Unix timestamp in seconds or milliseconds
            return Date(timeIntervalSince1970: num > 10_000_000_000 ? (num / 1000.0) : num)
        }
        return nil
    }
}
