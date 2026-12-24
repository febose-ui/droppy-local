import Foundation

/// Masks secrets before anything is kept or shown in a replay, lap or export:
/// `export STRIPE_KEY=sk_live_…` becomes `export STRIPE_KEY=••••`.
enum SecretRedactor {
    static let mask = "\u{2022}\u{2022}\u{2022}\u{2022}"

    private static let patterns: [NSRegularExpression] = [
        // NAME_KEY=value, X-API-Key: value, NAME_TOKEN: value, password=value, token=value, secret=value
        #"(?i)\b([A-Z0-9_\-]*(?:[_-]KEY|[_-]TOKEN|[_-]SECRET|[_-]PASSWORD|[_-]PASSWD|[_-]PWD)|PASSWORD|PASSWD|SECRET|TOKEN|APIKEY|API[_-]KEY)(\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s"']+)"#,
        // URL userinfo secrets: https://user:secret@host -> https://user:••••@host
        #"(?i)([a-z][a-z0-9+.\-]*://[^/\s:@]+:)([^/\s@]+)(@)"#,
        // Well-known token shapes.
        #"\bsk_(?:live|test)_[A-Za-z0-9]{8,}"#,
        #"\b(?:rk|pk)_live_[A-Za-z0-9]{8,}"#,
        #"\bsk-(?:ant-|proj-)?[A-Za-z0-9_\-]{16,}"#,
        #"\bgh[pousr]_[A-Za-z0-9]{20,}"#,
        #"\bgithub_pat_[A-Za-z0-9_]{20,}"#,
        #"\bxox[abprs]-[A-Za-z0-9\-]{10,}"#,
        #"\bAKIA[0-9A-Z]{16}\b"#,
        #"\bAIza[0-9A-Za-z_\-]{30,}"#,
        #"\bnpm_[A-Za-z0-9]{20,}"#,
        #"\bglpat-[A-Za-z0-9_\-]{20,}"#,
        #"\bhf_[A-Za-z0-9]{20,}"#,
        #"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#,
        #"(?i)\b(?:Bearer|Basic)\s+[A-Za-z0-9._\-+/=]{16,}"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func redact(_ text: String) -> String {
        var result = text
        for (index, pattern) in patterns.enumerated() {
            let range = NSRange(result.startIndex..., in: result)
            if index == 0 {
                result = pattern.stringByReplacingMatches(in: result, range: range, withTemplate: "$1$2\(mask)")
            } else if index == 1 {
                result = pattern.stringByReplacingMatches(in: result, range: range, withTemplate: "$1\(mask)$3")
            } else {
                result = pattern.stringByReplacingMatches(in: result, range: range, withTemplate: mask)
            }
        }
        return result
    }
}
