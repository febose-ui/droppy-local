//! `DroppyURLRouter` — strict, pure parser for `droppy-local://…` URLs.
//! Nothing here acts; the caller performs the returned command.

use url::Url;

/// URLComponents decodes %XX only — `+` stays a literal plus in a query
/// value (it is not form-urlencoded space). Decoding is bytewise, then UTF-8.
fn decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(v) = u8::from_str_radix(hex, 16) {
                    out.push(v);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8(out).unwrap_or_else(|e| String::from_utf8_lossy(e.as_bytes()).into_owned())
}

pub const SCHEME: &str = "droppy-local";
pub const ALLOWED_TABS: [&str; 7] = [
    "agents",
    "today",
    "homework",
    "notes",
    "home",
    "clipboard",
    "shelf",
];

const MAX_URL_CHARACTERS: usize = 8_192;
const MAX_TEXT_CHARACTERS: usize = 4_000;
const MAX_TRAY_FILES: usize = 16;

#[derive(Clone, Debug, PartialEq)]
pub enum Command {
    OpenIsland,
    OpenSettings,
    OpenPage(String),
    AddToTray(Vec<String>),
    CopyText(String),
}

#[derive(Clone, Debug, PartialEq)]
pub enum RouteError {
    TooLong,
    Malformed,
    UnsupportedScheme,
    UnexpectedUserInfo,
    UnexpectedPort,
    UnexpectedFragment,
    UnknownHost,
    UnknownPath,
    UnexpectedQueryKey(String),
    MissingValue(String),
    DuplicateValue(String),
    InvalidTab,
    InvalidFileUrl,
    TooManyFiles,
    EmptyText,
    TextTooLong,
}

/// `URLComponents.url`'s quirks that matter here: `Url::parse` lowercases
/// scheme+host, keeps username/password/port/fragment split, and
/// `query_pairs` percent-decodes names and values.
pub fn parse(input: &str) -> Result<Command, RouteError> {
    if input.chars().count() > MAX_URL_CHARACTERS {
        return Err(RouteError::TooLong);
    }
    let url = Url::parse(input).map_err(|_| RouteError::Malformed)?;
    // URLComponents refuses "droppy-local://" with no path at all (host nil,
    // path "") and so does the switch below via `malformed` — Url::parse
    // hands us host "" + path "/" for it, which routes the same.
    if !url.scheme().eq_ignore_ascii_case(SCHEME) {
        return Err(RouteError::UnsupportedScheme);
    }
    if !url.username().is_empty() || url.password().is_some() {
        return Err(RouteError::UnexpectedUserInfo);
    }
    if url.port().is_some() {
        return Err(RouteError::UnexpectedPort);
    }
    if url.fragment().is_some() {
        return Err(RouteError::UnexpectedFragment);
    }

    let host = url.host_str().unwrap_or("").to_lowercase();
    let path = url.path().to_string();
    // URLComponents.queryItems: repeated keys keep every pair, and `?k` —
    // no `=` — has a nil value where `?k=` has "". The nil/empty split is
    // what routes `?tab` to duplicateValue and `?tab=` to invalidTab.
    let items: Vec<(String, Option<String>)> = url
        .query()
        .map(|q| {
            q.split('&')
                .filter(|s| !s.is_empty())
                .map(|pair| match pair.split_once('=') {
                    Some((k, v)) => (decode(k), Some(decode(v))),
                    None => (decode(pair), None),
                })
                .collect()
        })
        .unwrap_or_default();
    let keys: std::collections::HashSet<&str> = items.iter().map(|(k, _)| k.as_str()).collect();

    // `guard keys == ["tab"]` — exact set equality. Extra keys surface
    // sorted-first; a wholly missing key is MissingValue.
    let require_only = |only: &str| -> Result<(), RouteError> {
        if keys.len() == 1 && keys.contains(only) {
            return Ok(());
        }
        let mut extra: Vec<&str> = keys.iter().copied().filter(|k| *k != only).collect();
        extra.sort();
        match extra.first() {
            Some(k) => Err(RouteError::UnexpectedQueryKey((*k).to_string())),
            None => Err(RouteError::MissingValue(only.to_string())),
        }
    };
    let one_value = |key: &str| -> Result<String, RouteError> {
        // compactMap(\.value): a nil-valued pair doesn't count at all.
        let values: Vec<&String> = items
            .iter()
            .filter(|(k, _)| k == key)
            .filter_map(|(_, v)| v.as_ref())
            .collect();
        if values.len() != 1 {
            return Err(RouteError::DuplicateValue(key.to_string()));
        }
        Ok(values[0].clone())
    };

    match (host.as_str(), path.as_str()) {
        ("open", "/island") => {
            if !keys.is_empty() {
                let mut k: Vec<&str> = keys.into_iter().collect();
                k.sort();
                return Err(RouteError::UnexpectedQueryKey(k[0].to_string()));
            }
            Ok(Command::OpenIsland)
        }
        ("open", "/settings") => {
            if !keys.is_empty() {
                let mut k: Vec<&str> = keys.into_iter().collect();
                k.sort();
                return Err(RouteError::UnexpectedQueryKey(k[0].to_string()));
            }
            Ok(Command::OpenSettings)
        }
        ("open", "/page") => {
            require_only("tab")?;
            let tab = one_value("tab")?;
            if !ALLOWED_TABS.contains(&tab.as_str()) {
                return Err(RouteError::InvalidTab);
            }
            Ok(Command::OpenPage(tab))
        }
        ("add", "/tray") => {
            require_only("url")?;
            let values: Vec<&String> = items
                .iter()
                .filter(|(k, _)| k == "url")
                .filter_map(|(_, v)| v.as_ref())
                .collect();
            if values.is_empty() {
                return Err(RouteError::MissingValue("url".to_string()));
            }
            if values.len() > MAX_TRAY_FILES {
                return Err(RouteError::TooManyFiles);
            }
            let mut files = Vec::new();
            for value in values {
                let file = Url::parse(value).map_err(|_| RouteError::InvalidFileUrl)?;
                if !file.scheme().eq_ignore_ascii_case("file")
                    || file.path().is_empty()
                    || file.path() == "/"
                {
                    return Err(RouteError::InvalidFileUrl);
                }
                files.push(file.path().to_string());
            }
            Ok(Command::AddToTray(files))
        }
        ("copy", "/text") => {
            require_only("text")?;
            let text = one_value("text")?;
            if text.is_empty() {
                return Err(RouteError::EmptyText);
            }
            if text.chars().count() > MAX_TEXT_CHARACTERS {
                return Err(RouteError::TextTooLong);
            }
            Ok(Command::CopyText(text))
        }
        _ => {
            if host.is_empty() || path.is_empty() {
                return Err(RouteError::Malformed);
            }
            Err(if host == "open" || host == "add" || host == "copy" {
                RouteError::UnknownPath
            } else {
                RouteError::UnknownHost
            })
        }
    }
}
