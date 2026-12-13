import Foundation

/// Every hand-written regular expression in the app. Keeping the immutable,
/// thread-safe compiled objects in one typed namespace means patterns are
/// compiled once, reviewed once and covered by one positive/negative table
/// instead of being duplicated beside whichever parser needed them first.
enum StaticRegexes {
    // Notes and editor rows.
    static let noteTagStrip = compile(#"(?:^|(?<=\s))#[\p{L}\p{N}][\p{L}\p{N}_-]*"#)
    static let noteTagCapture = compile(#"(?:^|(?<=\s))#([\p{L}\p{N}][\p{L}\p{N}_-]*)"#)
    static let checklistLine = compile(#"^\s*(?:[-*]\s*)?\[( |x|X)\]\s*(.+?)\s*$"#)

    // CLI proxy privacy redaction.
    static let emailAddress = compile(#"\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#, [.caseInsensitive])
    static let jsonWebToken = compile(#"\b[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}\b"#)
    static let secretPrefix = compile(#"\b(?:sk|pk|xox[a-z]?|ghp|apikey|api_key)[-_][A-Za-z0-9_-]{6,}\b"#, [.caseInsensitive])

    // Calendar and agent activity parsing.
    static let classCodeSuffix = compile(#"\s*\(\d{1,2}[A-Za-z]*/[^)]*\)\s*$"#)
    /// Matches the start of a real shell command segment, not the words
    /// "git commit" inside another command's arguments. The command token is
    /// exactly `commit` (so `commit-tree` is not a commit), optionally with
    /// one `git -C <path>` form supported by both agent telemetry readers.
    static let gitCommitCommand = compile(#"(?:^|[;&|])\s*git(?:\s+-C\s+\S+)?\s+commit(?=\s|$)"#)
    static let gitCommitHash = compile(#"\[[^\]\s]+(?: \([^)]*\))? ([0-9a-f]{7,40})\]"#)
    static let shellPrefix = compile(#"^(/bin/)?(ba|z)?sh\s+-l?c\s+"#)
    static let agentSubcommand = compile(#"^[a-z][a-z0-9:_-]*$"#)
    static let trailingPathComponent = compile(#"(?:/[^/\s]+)+/([^/\s]+)"#)

    // Natural-language note dates.
    static let noteInDuration = compile(#"\bin\s+(\d{1,3}|an?)\s*(m|mins?|minutes?|h|hrs?|hours?|d|days?|w|wks?|weeks?)\b"#, [.caseInsensitive])
    static let noteRelativeWord = compile(#"\b(today|tonight|tomorrow|tmrw|tmr|next\s+week)\b"#, [.caseInsensitive])
    static let noteWeekday = compile(#"(?<!\bthe\s)\b(?:on\s+)?(next\s+|this\s+)?(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\b"#, [.caseInsensitive])
    static let noteDayMonth = compile(#"\b(?:on\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\b"#, [.caseInsensitive])
    static let noteMonthDay = compile(#"\b(?:on\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, [.caseInsensitive])
    static let noteAMPMTime = compile(#"\b(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b"#, [.caseInsensitive])
    static let noteMilitaryTime = compile(#"\b(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)\b(?!\s*(?:am|pm))"#, [.caseInsensitive])
    static let noteAtHour = compile(#"\bat\s+(\d{1,2})\b(?!\s*(?::|am|pm|\d|%|st|nd|rd|th))"#, [.caseInsensitive])
    static let noteNoonMidnight = compile(#"\b(?:at\s+)?(noon|midday|midnight)\b"#, [.caseInsensitive])

    // Agent transcript cleanup.
    static let codeFence = compile(#"```[\s\S]*?```"#)
    static let markdownNoise = compile(#"[`*_#>]"#)
    static let repeatedWhitespace = compile(#"\s+"#)
    static let xmlTag = compile(#"<([A-Za-z_][\w-]*)[^>]*>[\s\S]*?</\1>"#)
    static let imageAttachment = compile(#"\[(Attached image|Image)[^\]]*\]"#)

    // Clipboard HTML privacy stripping.
    static let htmlScriptTag = compile(#"(?is)<script\b[^>]*>.*?</script>|<script\b[^>]*/?>"#)
    static let htmlRemoteImage = compile(#"(?is)<img\b[^>]*\bsrc\s*=\s*['"]?https?://[^>]*>"#)

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// Static expressions are programmer-owned constants. A compile failure
    /// is therefore an unshippable implementation error, not user input or
    /// runtime corruption; report it as such without a force-try crash site.
    private static func compile(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("invalid static regex: \(error.localizedDescription)")
        }
    }
}
