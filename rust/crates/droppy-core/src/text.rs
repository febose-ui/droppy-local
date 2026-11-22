//! `cleanPrompt`/`cleanReply`/`SecretRedactor`, ported verbatim — the patterns
//! are regex-shaped and kept identical so redaction parity is testable.

use regex::Regex;
use std::sync::LazyLock;

const MASK: &str = "••••";

static SECRET_PATTERNS: LazyLock<Vec<Regex>> = LazyLock::new(|| {
    vec![
    // NAME_KEY=value, NAME_TOKEN: value, NAME_SECRET="value", NAME_PASSWORD=value
    r#"(?i)\b([A-Z0-9_]*(?:_KEY|_TOKEN|_SECRET|_PASSWORD|_PASSWD|_PWD|APIKEY|API_KEY))(\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s"']+)"#.to_string(),
    // Well-known token shapes.
    r"\bsk_(?:live|test)_[A-Za-z0-9]{8,}".to_string(),
    r"\b(?:rk|pk)_live_[A-Za-z0-9]{8,}".to_string(),
    r"\bsk-(?:ant-|proj-)?[A-Za-z0-9_\-]{16,}".to_string(),
    r"\bgh[pousr]_[A-Za-z0-9]{20,}".to_string(),
    r"\bgithub_pat_[A-Za-z0-9_]{20,}".to_string(),
    r"\bxox[abprs]-[A-Za-z0-9\-]{10,}".to_string(),
    r"\bAKIA[0-9A-Z]{16}\b".to_string(),
    r"\bAIza[0-9A-Za-z_\-]{30,}".to_string(),
    r"(?i)\bBearer\s+[A-Za-z0-9._\-]{16,}".to_string(),
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----".to_string(),
].into_iter().map(|p| Regex::new(&p).unwrap()).collect()
});

// Paired tags need a backreference, which `regex` doesn't support — same
// pattern, same semantics, via fancy-regex.
static TAG_RE: LazyLock<fancy_regex::Regex> =
    LazyLock::new(|| fancy_regex::Regex::new(r"<([A-Za-z_][\w-]*)[^>]*>[\s\S]*?</\1>").unwrap());
static ATTACH_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\[(Attached image|Image)[^\]]*\]").unwrap());
static WS_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\s+").unwrap());
static FENCE_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"```[\s\S]*?```").unwrap());
static MD_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[`*_#>]").unwrap());
static SHELL_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^(/bin/)?(ba|z)?sh\s+-l?c\s+").unwrap());

/// Every stored and exported string goes through this.
pub fn redact(text: &str) -> String {
    let mut result = text.to_string();
    for (i, pattern) in SECRET_PATTERNS.iter().enumerate() {
        result = if i == 0 {
            pattern.replace_all(&result, "$1$2••••").into_owned()
        } else {
            pattern.replace_all(&result, MASK).into_owned()
        };
    }
    result
}

/// Drops the tags and attachment notes tools add around what the person typed.
pub fn clean_prompt(raw: &str) -> Option<String> {
    let no_tags = TAG_RE.replace_all(raw, " ").into_owned();
    let no_attach = ATTACH_RE.replace_all(&no_tags, " ");
    let cleaned = WS_RE.replace_all(&no_attach, " ").trim().to_string();
    (!cleaned.is_empty()).then_some(cleaned)
}

/// Collapses markdown clutter and whitespace into one readable, redacted reply line.
pub fn clean_reply(raw: &str, limit: usize) -> Option<String> {
    let no_fences = FENCE_RE.replace_all(raw, " ");
    let stripped = clean_prompt(&no_fences).unwrap_or_default();
    let trimmed = WS_RE
        .replace_all(&MD_RE.replace_all(&stripped, ""), " ")
        .trim()
        .to_string();
    if trimmed.is_empty() {
        return None;
    }
    let redacted = redact(&trimmed);
    if redacted.chars().count() <= limit {
        return Some(redacted);
    }
    let cut: String = redacted.chars().take(limit - 1).collect();
    Some(format!("{}…", cut.trim_end()))
}

/// `/bin/zsh -lc "swift test 2>&1 | tail"` reads as "swift test".
pub fn command_words(raw: &str) -> Option<String> {
    let text = SHELL_RE.replace(raw.trim(), "");
    let text = text.trim_matches(|c| c == '"' || c == '\'' || c == ' ');
    // The first command of a chain, without leading `cd x &&` or env assignments.
    let first = text
        .split(|c| "|;&\n".contains(c))
        .map(str::trim)
        .find(|s| !s.is_empty() && !s.starts_with("cd "))
        .unwrap_or("");
    let mut tokens = first
        .split(' ')
        .filter(|t| !t.contains('=') || t.starts_with('-'));
    let head = tokens.next()?;
    let name = head.rsplit('/').next().unwrap_or(head);
    if name.is_empty() {
        return None;
    }
    let mut words = vec![name.to_string()];
    if let Some(next) = tokens.next() {
        if next.chars().count() <= 16 && SUBWORD_RE.is_match(next) {
            words.push(next.to_string());
        }
    }
    Some(redact(&words.join(" ")))
}

static SUBWORD_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[a-z][a-z0-9:_-]*$").unwrap());
static TOOL_WORD_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[`*_#>]").unwrap());

/// Claude's tool titles through T3: "Read /x/y/notch.png" → "Reading notch.png".
pub fn tool_words(title: &str) -> Option<String> {
    let trimmed = title.trim();
    if trimmed.is_empty() {
        return None;
    }
    let mut parts = trimmed.splitn(2, ' ');
    let verb = parts.next()?;
    let rest = parts.next();
    let name = rest.map(|r| r.rsplit('/').next().unwrap_or(r).to_string());
    let out = match verb {
        "Read" => Some(format!("Reading {}", name.as_deref().unwrap_or("a file"))),
        "Edit" | "Write" | "MultiEdit" => {
            Some(format!("Editing {}", name.as_deref().unwrap_or("a file")))
        }
        "Grep" | "Glob" => Some("Searching the code".to_string()),
        "WebFetch" | "WebSearch" => Some("Searching the web".to_string()),
        "Task" | "Agent" => Some("Running a subagent".to_string()),
        "Bash" => Some("Running a command".to_string()),
        "TodoWrite" => Some("Planning".to_string()),
        _ => None,
    };
    out.or_else(|| Some(short_title(trimmed)))
}

/// Tool titles are capped the same way the page caps steps.
pub fn short_title(title: &str) -> String {
    let t = TOOL_WORD_RE.replace_all(title.trim(), "");
    let t = t.trim();
    t.chars().take(60).collect()
}

/// "continue", "ok go", "do that then": a nudge, not a description of the work.
pub fn is_follow_up(prompt: &str) -> bool {
    prompt.split_whitespace().count() <= 4 && prompt.chars().count() < 28
}

/// ISO-8601 with optional fractional seconds and offset — the timestamp
/// shape every agent transcript uses.
pub fn iso_date(raw: &str) -> Option<f64> {
    // ISO8601DateFormatter's internet-date-time shape is RFC 3339: Z or
    // ±hh:mm, optional fractional seconds.
    time::OffsetDateTime::parse(raw, &time::format_description::well_known::Rfc3339)
        .ok()
        .map(|t| t.unix_timestamp() as f64)
}

/// Case- and diacritic-insensitive fold (`String.folding(.caseInsensitive, .diacriticInsensitive)`).
pub fn fold(s: &str) -> String {
    let lowered = s.to_lowercase();
    lowered
        .chars()
        .map(|c| match c {
            'á' | 'à' | 'â' | 'ä' | 'ã' | 'å' | 'ā' => 'a',
            'é' | 'è' | 'ê' | 'ë' | 'ē' => 'e',
            'í' | 'ì' | 'î' | 'ï' | 'ī' => 'i',
            'ó' | 'ò' | 'ô' | 'ö' | 'õ' | 'ō' => 'o',
            'ú' | 'ù' | 'û' | 'ü' | 'ū' => 'u',
            'ç' | 'č' => 'c',
            'ñ' => 'n',
            'ß' => 's',
            'ý' | 'ÿ' => 'y',
            _ => c,
        })
        .collect()
}
