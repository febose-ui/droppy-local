import Foundation

extension CLIProxyClient {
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

    static func cleanedFileName(_ name: String) -> String {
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

    static func boolValue(_ raw: Any?) -> Bool? {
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
