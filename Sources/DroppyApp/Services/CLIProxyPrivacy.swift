import Foundation

enum CLIProxyPrivacy {
    static func maskedAccountDisplay(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if trimmed.contains("@") {
            if let masked = maskedEmail(trimmed) { return masked }
            return redactedText(trimmed) ?? trimmed
        }
        if isSecretLike(trimmed) { return maskedSecret(trimmed) }
        return trimmed
    }

    static func redactedText(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return value }
        var result = value
        for pattern in [emailPattern, jwtPattern, secretPrefixPattern] {
            result = pattern.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..<result.endIndex, in: result),
                withTemplate: "••••"
            )
        }
        return result
    }

    private static func maskedEmail(_ value: String) -> String? {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, let local = parts[0].first else { return nil }
        let domain = String(parts[1])
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard let firstLabel = labels.first, let leading = firstLabel.first else { return nil }
        let suffix = labels.count > 1 ? "." + labels.dropFirst().joined(separator: ".") : ""
        return "\(local)•••@\(leading)•••\(suffix)"
    }

    private static func isSecretLike(_ value: String) -> Bool {
        let lower = value.lowercased()
        if lower.hasPrefix("sk-") || lower.hasPrefix("pk-") || lower.hasPrefix("xox") ||
            lower.hasPrefix("ghp_") || lower.hasPrefix("github_pat_") || lower.hasPrefix("eyj") ||
            lower.hasPrefix("bearer ") || lower.hasPrefix("apikey") || lower.hasPrefix("api_key") {
            return true
        }
        if value.split(separator: ".").count == 3, value.count >= 30 { return true }
        guard value.count >= 32, !value.contains(where: { $0.isWhitespace }) else { return false }
        return value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    private static func maskedSecret(_ value: String) -> String {
        let suffix = value.suffix(4)
        return suffix.isEmpty ? "••••" : "••••" + suffix
    }

    private static let emailPattern = try! NSRegularExpression(
        pattern: #"\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#,
        options: [.caseInsensitive]
    )
    private static let jwtPattern = try! NSRegularExpression(
        pattern: #"\b[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}\b"#
    )
    private static let secretPrefixPattern = try! NSRegularExpression(
        pattern: #"\b(?:sk|pk|xox[a-z]?|ghp|apikey|api_key)[-_][A-Za-z0-9_-]{6,}\b"#,
        options: [.caseInsensitive]
    )
}
