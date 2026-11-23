//! `MeetingLinks` ported — recognises video-meeting links so the island can
//! offer Join. Detection is pure and never opens anything.

const PROVIDERS: &[(&str, &str)] = &[
    ("zoom.us", "Zoom"),
    ("meet.google.com", "Google Meet"),
    ("teams.microsoft.com", "Microsoft Teams"),
    ("teams.live.com", "Microsoft Teams"),
    ("webex.com", "Webex"),
];

/// "Zoom", "Google Meet", … for a recognised link, otherwise None.
pub fn provider(url: &str) -> Option<&'static str> {
    let parsed = url::Url::parse(url).ok()?;
    let scheme = parsed.scheme().to_lowercase();
    if scheme != "http" && scheme != "https" {
        return None;
    }
    let host = parsed.host_str()?.to_lowercase();
    PROVIDERS
        .iter()
        .find(|(h, _)| host == *h || host.ends_with(&format!(".{h}")))
        .map(|(_, n)| *n)
}

pub fn is_meeting(url: &str) -> bool {
    provider(url).is_some()
}

/// A meeting link on its own or inside pasted invite text. Trailing
/// punctuation is trimmed so "Join https://zoom.us/j/123." still works.
pub fn meeting_url(text: &str) -> Option<String> {
    let punctuation = ['<', '>', '"', '\'', '.', ',', ';', ':', ')', ']', '}'];
    for word in text.split_whitespace() {
        let trimmed = word.trim_matches(|c| punctuation.contains(&c));
        if is_meeting(trimmed) {
            return Some(trimmed.to_string());
        }
    }
    None
}
