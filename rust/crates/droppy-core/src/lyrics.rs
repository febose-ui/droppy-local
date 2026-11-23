//! `LyricsService` + `LyricsCacheStore` — the lrclib.net lyrics droplet's
//! pure halves: LRC/plain parsing, even distribution, the FNV-1a disk key,
//! bounded eviction, and the on-disk cache. Network fetch and the player's
//! observation stay shell seams.

use serde::{Deserialize, Serialize};

/// `enabledKey` — off until switched on in the Droplet Store.
pub const ENABLED_KEY: &str = "settings.droplet.lyrics";
/// `cacheEnabledKey` — on by default; disables the on-disk cache.
pub const CACHE_ENABLED_KEY: &str = "settings.media.lyrics.cache";
/// The tag shown next to estimated lines.
pub const UNSYNCED_LABEL: &str = "Unsynced";

/// `cacheEnabled(in:)` — absent defaults to on.
pub fn cache_enabled(get: impl Fn(&str) -> Option<bool>) -> bool {
    get(CACHE_ENABLED_KEY).unwrap_or(true)
}

/// `LyricsService.Line` — `approximate` marks a time estimated from a
/// plain lyric's position.
#[derive(Clone, Debug, PartialEq)]
pub struct Line {
    pub time: f64,
    pub text: String,
    pub approximate: bool,
}

/// `Fetched` — the two raw strings the public API returns.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Fetched {
    pub synced: Option<String>,
    pub plain: Option<String>,
}

/// The in-memory key for one song: artist + \u{1F} + track.
pub fn track_key(track: &str, artist: &str) -> String {
    format!("{artist}\u{1F}{track}")
}

/// `trackChanged`'s gate — lines only exist while the droplet is on and a
/// player source is live. Returns false when the caller should clear.
pub fn wants_lyrics(enabled: bool, has_source: bool) -> bool {
    enabled && has_source
}

/// `line(in:at:)` — the line being sung at `elapsed`, or nil before the
/// first one. A line whose text is empty reports nil too.
pub fn line_at(lines: &[Line], elapsed: f64) -> Option<&str> {
    let line = lines.iter().rev().find(|l| l.time <= elapsed)?;
    if line.text.is_empty() {
        None
    } else {
        Some(line.text.as_str())
    }
}

/// `buildLines(_:duration:)` — synced lines when lrclib has them;
/// otherwise plain lines spread over the track and flagged approximate.
/// The bool is the honesty flag.
pub fn build_lines(fetched: Option<&Fetched>, duration: f64) -> (Vec<Line>, bool) {
    let Some(fetched) = fetched else {
        return (Vec::new(), false);
    };
    if let Some(synced) = fetched.synced.as_ref().filter(|s| !s.is_empty()) {
        let timed = parse_lrc(synced);
        if !timed.is_empty() {
            return (timed, false);
        }
    }
    if let Some(plain) = fetched.plain.as_ref().filter(|p| !p.is_empty()) {
        return (distribute(&parse_plain(plain), duration), true);
    }
    (Vec::new(), false)
}

/// `parsePlain(_:)` — one line per newline, trimmed; blank lines are
/// instrumental gaps and are dropped.
pub fn parse_plain(text: &str) -> Vec<String> {
    text.lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(str::to_string)
        .collect()
}

/// `distribute(_:duration:)` — spread plain lines evenly; every time is
/// within `[0, duration)`. No usable duration ⇒ no invented lines.
pub fn distribute(texts: &[String], duration: f64) -> Vec<Line> {
    if duration <= 0.0 || texts.is_empty() {
        return Vec::new();
    }
    let count = texts.len() as f64;
    texts
        .iter()
        .enumerate()
        .map(|(index, text)| Line {
            time: duration * index as f64 / count,
            text: text.clone(),
            approximate: true,
        })
        .collect()
}

/// `parseLRC(_:)` — `[mm:ss.xx] words`, any number of time tags per line,
/// sorted by time.
pub fn parse_lrc(text: &str) -> Vec<Line> {
    let mut result = Vec::new();
    for raw in text.lines() {
        let mut rest = raw;
        let mut times = Vec::new();
        while rest.starts_with('[') {
            let Some(close) = rest.find(']') else { break };
            let tag = &rest[1..close];
            let parts: Vec<&str> = tag.splitn(2, ':').collect();
            // `split(separator: ":", omittingEmptySubsequences: false)` —
            // exactly two parts, minutes integer ≥0, seconds finite 0..60.
            if parts.len() == 2 {
                if let (Ok(minutes), Ok(seconds)) =
                    (parts[0].parse::<i64>(), parts[1].parse::<f64>())
                {
                    if minutes >= 0 && seconds.is_finite() && (0.0..60.0).contains(&seconds) {
                        times.push(minutes as f64 * 60.0 + seconds);
                    }
                }
            }
            rest = &rest[close + 1..];
        }
        let words = rest.trim().to_string();
        result.extend(times.into_iter().map(|time| Line {
            time,
            text: words.clone(),
            approximate: false,
        }));
    }
    result.sort_by(|a, b| {
        a.time
            .partial_cmp(&b.time)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    result
}

/// `fetch`'s URL — `https://lrclib.net/api/get?track_name=…&artist_name=…`
/// with `duration` appended only when positive (rounded to an int).
/// `URLRequest` gets UA "Droppy Local" and a 10 s timeout shell-side.
pub fn fetch_url(track: &str, artist: &str, duration: f64) -> Option<String> {
    let mut url = url::Url::parse("https://lrclib.net/api/get").ok()?;
    {
        let mut query = url.query_pairs_mut();
        query.append_pair("track_name", track);
        query.append_pair("artist_name", artist);
        if duration > 0.0 {
            query.append_pair("duration", &format!("{}", duration.round() as i64));
        }
    }
    Some(url.to_string())
}

/// `fetch`'s decode — either raw field non-empty keeps the result; the
/// fields are read independently (a missing key is nil, not an exit).
pub fn decode_fetch(json: &serde_json::Value) -> Option<Fetched> {
    let synced = json
        .get("syncedLyrics")
        .and_then(|v| v.as_str())
        .map(str::to_string);
    let plain = json
        .get("plainLyrics")
        .and_then(|v| v.as_str())
        .map(str::to_string);
    if synced.as_ref().is_some_and(|s| !s.is_empty())
        || plain.as_ref().is_some_and(|p| !p.is_empty())
    {
        Some(Fetched { synced, plain })
    } else {
        None
    }
}

// MARK: - LyricsCacheStore

/// `defaultLimit` — the bounded recent-song cache.
pub const CACHE_LIMIT: usize = 50;
/// `folderName`.
pub const CACHE_FOLDER: &str = "LyricsCache";

/// `LyricsCacheEntry` — track/artist + the two raw strings + savedAt.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsCacheEntry {
    pub track: String,
    pub artist: String,
    pub synced_lyrics: Option<String>,
    pub plain_lyrics: Option<String>,
    /// Apple reference-date seconds, matching `JSONEncoder`'s Date layout.
    pub saved_at: f64,
}

/// `key(track:artist:)` — FNV-1a 64-bit of `artist\u{1F}track`, rendered
/// as 16 lowercase hex digits. No song text reaches the filesystem.
pub fn cache_key(track: &str, artist: &str) -> String {
    let text = format!("{artist}\u{1F}{track}");
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in text.as_bytes() {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{hash:016x}")
}

/// `evictable(_:limit:)` — oldest-modified first, just enough to get back
/// under the limit.
pub fn evictable<T: Clone>(files: &[(T, f64)], limit: usize) -> Vec<T> {
    if files.len() <= limit {
        return Vec::new();
    }
    let mut sorted = files.to_vec();
    sorted.sort_by(|a, b| a.1.partial_cmp(&b.1).unwrap_or(std::cmp::Ordering::Equal));
    sorted
        .into_iter()
        .take(files.len() - limit)
        .map(|(t, _)| t)
        .collect()
}

/// `fileURL(in:key:)` — `<key>.json` inside the cache directory.
pub fn file_path(directory: &std::path::Path, key: &str) -> std::path::PathBuf {
    directory.join(format!("{key}.json"))
}

/// `load(key:directory:)` — decode or nil; a malformed file is skipped.
pub fn cache_load(directory: &std::path::Path, key: &str) -> Option<LyricsCacheEntry> {
    let data = std::fs::read(file_path(directory, key)).ok()?;
    serde_json::from_slice(&data).ok()
}

/// `save(_:key:directory:limit:)` — creates the folder 0700, writes the
/// JSON atomically at 0600, then evicts oldest-first back under `limit`.
/// `list` supplies (name, modified-unix) pairs so the eviction walk is
/// testable without a real directory.
pub fn cache_save(
    entry: &LyricsCacheEntry,
    key: &str,
    directory: &std::path::Path,
    limit: usize,
    list: impl Fn(&std::path::Path) -> Vec<(String, f64)>,
    remove: impl Fn(&std::path::Path),
) -> bool {
    if std::fs::create_dir_all(directory).is_err() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(directory, std::fs::Permissions::from_mode(0o700));
    }
    let Ok(data) = serde_json::to_vec(entry) else {
        return false;
    };
    let file = file_path(directory, key);
    // Atomic write like `Data.write(to:options:.atomic)`: temp + rename.
    let tmp = file.with_extension("json.tmp");
    if std::fs::write(&tmp, &data).is_err() || std::fs::rename(&tmp, &file).is_err() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600));
    }

    let files: Vec<(String, f64)> = list(directory)
        .into_iter()
        .filter(|(name, _)| name.ends_with(".json"))
        .collect();
    for name in evictable(&files, limit) {
        remove(&directory.join(name));
    }
    true
}
