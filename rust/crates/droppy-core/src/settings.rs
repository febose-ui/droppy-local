//! `SettingsRoute` + `SettingsModel.matches` + `SettingsTransfer` — the
//! settings window's searchable route table and the `settings.*` export/
//! import pipeline. Preferences stay a seam (`PrefValue` in/out).

use crate::text::fold;
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

// MARK: - SettingsRoute

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum SettingsRoute {
    General,
    Store,
    Shelf,
    Basket,
    Clipboard,
    LockScreen,
    Shortcuts,
    LiveActivities,
    About,
    AudioControl,
    Converter,
    DropletsParity,
    Integrations,
    Appearance,
    Permissions,
    Account,
}

impl SettingsRoute {
    /// `CaseIterable` order.
    pub const ALL: [Self; 16] = [
        Self::General,
        Self::Store,
        Self::Shelf,
        Self::Basket,
        Self::Clipboard,
        Self::LockScreen,
        Self::Shortcuts,
        Self::LiveActivities,
        Self::About,
        Self::AudioControl,
        Self::Converter,
        Self::DropletsParity,
        Self::Integrations,
        Self::Appearance,
        Self::Permissions,
        Self::Account,
    ];

    /// `sidebarGroups` — the grouped sidebar sections.
    pub const SIDEBAR_GROUPS: [[Self; 3]; 3] = [
        [Self::General, Self::Account, Self::Store],
        [Self::Shelf, Self::Basket, Self::Clipboard],
        [Self::Shortcuts, Self::LiveActivities, Self::About],
    ];
    /// `dropletRows` — the bottom droplet section. Note the Swift array has
    /// four entries: `.audioControl, .converter, .dropletsParity,
    /// .integrations`.
    pub const DROPLET_ROWS: [Self; 4] = [
        Self::AudioControl,
        Self::Converter,
        Self::DropletsParity,
        Self::Integrations,
    ];

    pub fn raw_value(self) -> &'static str {
        match self {
            Self::General => "general",
            Self::Store => "store",
            Self::Shelf => "shelf",
            Self::Basket => "basket",
            Self::Clipboard => "clipboard",
            Self::LockScreen => "lockScreen",
            Self::Shortcuts => "shortcuts",
            Self::LiveActivities => "liveActivities",
            Self::About => "about",
            Self::AudioControl => "audioControl",
            Self::Converter => "converter",
            Self::DropletsParity => "dropletsParity",
            Self::Integrations => "integrations",
            Self::Appearance => "appearance",
            Self::Permissions => "permissions",
            Self::Account => "account",
        }
    }

    /// The catalog key is the English title.
    pub fn title(self) -> &'static str {
        match self {
            Self::Account => "Local Account",
            Self::General => "General",
            Self::Store => "Droplet Store",
            Self::Shelf => "Shelf",
            Self::Basket => "Basket",
            Self::Clipboard => "Clipboard",
            Self::LockScreen => "Lock screen",
            Self::Shortcuts => "Shortcuts",
            Self::LiveActivities => "Live Activities",
            Self::About => "About",
            Self::AudioControl => "Audio Control",
            Self::Converter => "Converter",
            Self::DropletsParity => "Droplets",
            Self::Integrations => "Integrations",
            Self::Appearance => "Appearance",
            Self::Permissions => "Permissions",
        }
    }

    /// The sidebar row that stays lit for this page.
    pub fn sidebar_row(self) -> Self {
        match self {
            Self::Appearance | Self::Permissions => Self::General,
            other => other,
        }
    }

    /// Words the sidebar search matches against (the catalog key).
    pub fn keywords(self) -> &'static str {
        match self {
            Self::Account => "profile local account name delete sync icloud",
            Self::General => "launch login visibility menu bar dock icon appearance permissions notch right-click reveal haptic mission control screenshots hide apps file handling auto-remove protect originals quick actions automation text images smart export tracked folders",
            Self::Store => "droplets install community plugins local handbook repository",
            Self::DropletsParity => "droplets timer weather calculator window snap voice transcribe ring emoji translate camera breather batteries teleprompter text capture obsidian cleaner",
            Self::Integrations => "integrations finder services url scheme shortcuts alfred mcp server loopback claude codex cursor approval",
            Self::Shelf => "size widgets custom favorites behavior auto-collapse collapse delay auto-expand animation speed gestures navigation retention sync basket keyboard shortcuts",
            Self::Basket => "instant appear shake sensitivity auto-hide sync shelf multi-basket keyboard shortcuts",
            Self::Clipboard => "locations appearance layout type filters titles source animation tags favorite auto-focus history limit entries pinned duplicates import privacy passwords excluded",
            Self::LockScreen => "high alert artwork now playing edge sliders volume brightness screensaver awake widget backgrounds timer status",
            Self::Shortcuts => "shelf basket clipboard keyboard shortcuts",
            Self::LiveActivities => "volume brightness battery caps lock recording airpods headphones internet vpn wi-fi drives agents external displays physical notch fullscreen media meetings call controls",
            Self::About => "version update channel privacy tracking data troubleshooting export import reset changelog introduction",
            Self::AudioControl => "volumes paused apps system sounds curve reset",
            Self::Converter => "files convert",
            Self::Appearance => "accent colour color surface finish menu icon theme",
            Self::Permissions => "calendar automation accessibility access",
        }
    }
}

/// `SettingsModel.matches` — folded query ⊂ any of raw title, localized
/// title, raw keywords, localized keywords. `translate` resolves a catalog
/// key for the active locale (identity in the default en build).
pub fn settings_matches(
    row: SettingsRoute,
    search: &str,
    translate: impl Fn(&str) -> String,
) -> bool {
    let query = fold(search.trim());
    fold(row.title()).contains(&query)
        || fold(&translate(row.title())).contains(&query)
        || fold(row.keywords()).contains(&query)
        || fold(&translate(row.keywords())).contains(&query)
}

// MARK: - SettingsTransfer

/// `settings.export.version` — every export carries the marker so an
/// otherwise-empty settings set isn't rejected as a foreign file.
pub const EXPORT_MARKER_KEY: &str = "settings.export.version";
/// `$droppy.data.v1` — JSON has no Data type; real `Data` preferences wrap
/// as base64 under this single-key object.
pub const DATA_WRAPPER_KEY: &str = "$droppy.data.v1";

/// A preference value: JSON types plus raw `Data` (base64-wrapped on export).
#[derive(Clone, Debug, PartialEq)]
pub enum PrefValue {
    Json(Value),
    Data(Vec<u8>),
}

#[derive(Clone, Debug, PartialEq)]
pub enum TransferError {
    NotSettings,
}

fn wrap(value: &PrefValue) -> Value {
    match value {
        PrefValue::Json(v) => v.clone(),
        PrefValue::Data(bytes) => {
            json!({ DATA_WRAPPER_KEY: base64_encode(bytes) })
        }
    }
}

fn unwrap(value: &Value) -> Result<PrefValue, TransferError> {
    let Some(object) = value.as_object() else {
        return Ok(PrefValue::Json(value.clone()));
    };
    if !object.contains_key(DATA_WRAPPER_KEY) {
        return Ok(PrefValue::Json(value.clone()));
    }
    if object.len() != 1 {
        return Err(TransferError::NotSettings);
    }
    let Some(encoded) = object[DATA_WRAPPER_KEY].as_str() else {
        return Err(TransferError::NotSettings);
    };
    base64_decode(encoded)
        .map(PrefValue::Data)
        .ok_or(TransferError::NotSettings)
}

/// `currentValues` — only `settings.*` keys move.
pub fn current_values(all: &[(String, PrefValue)]) -> Vec<(String, PrefValue)> {
    all.iter()
        .filter(|(k, _)| k.starts_with("settings."))
        .cloned()
        .collect()
}

/// `export(to:)` — `settings.*` values + the marker, pretty-printed with
/// sorted keys (matching `JSONSerialization` `.prettyPrinted, .sortedKeys`).
pub fn export(prefs: &[(String, PrefValue)]) -> Vec<u8> {
    let mut values = Map::new();
    for (key, value) in current_values(prefs) {
        values.insert(key, wrap(&value));
    }
    values.insert(EXPORT_MARKER_KEY.to_string(), json!(1));
    // Pretty, sorted keys — a stable diff-friendly export.
    let mut keys: Vec<&String> = values.keys().collect();
    keys.sort();
    let object: Map<String, Value> = keys
        .iter()
        .map(|k| ((*k).clone(), values[*k].clone()))
        .collect();
    serde_json::to_vec_pretty(&object).unwrap_or_default()
}

/// Recursive plist-validity check: every JSON null and non-property-list
/// shape rejects the whole import before any write (Swift calls
/// `PropertyListSerialization.propertyList(_:isValidFor:.binary)`).
fn plist_valid(value: &PrefValue) -> bool {
    match value {
        PrefValue::Data(_) => true,
        PrefValue::Json(v) => json_plist_valid(v),
    }
}

fn json_plist_valid(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(_) | Value::Number(_) | Value::String(_) => true,
        Value::Array(a) => a.iter().all(json_plist_valid),
        Value::Object(o) => o.values().all(json_plist_valid),
    }
}

/// `importSettings(from:)` — decode → `settings.*` filter → unwrap *all*
/// values → plist-validate → only then hand the map to the seam that writes
/// the preferences. A corrupt wrapper or JSON null never half-imports.
/// Returns the decoded map plus whether a language key was imported.
pub fn import(data: &[u8]) -> Result<BTreeMap<String, PrefValue>, TransferError> {
    let raw: Value = serde_json::from_slice(data).map_err(|_| TransferError::NotSettings)?;
    let object = raw.as_object().ok_or(TransferError::NotSettings)?;
    let mut decoded = BTreeMap::new();
    for (key, value) in object.iter().filter(|(k, _)| k.starts_with("settings.")) {
        decoded.insert(key.clone(), unwrap(value)?);
    }
    if decoded.is_empty() || !decoded.values().all(plist_valid) {
        return Err(TransferError::NotSettings);
    }
    Ok(decoded)
}

/// `reset` — every `settings.*` key is removed.
pub fn reset_keys(all: &[(String, PrefValue)]) -> Vec<String> {
    all.iter()
        .filter(|(k, _)| k.starts_with("settings."))
        .map(|(k, _)| k.clone())
        .collect()
}

const B64: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

fn base64_encode(bytes: &[u8]) -> String {
    let mut out = String::new();
    for chunk in bytes.chunks(3) {
        let b = [
            chunk[0],
            *chunk.get(1).unwrap_or(&0),
            *chunk.get(2).unwrap_or(&0),
        ];
        out.push(B64[(b[0] >> 2) as usize] as char);
        out.push(B64[(((b[0] & 0x03) << 4) | (b[1] >> 4)) as usize] as char);
        out.push(if chunk.len() > 1 {
            B64[(((b[1] & 0x0f) << 2) | (b[2] >> 6)) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            B64[(b[2] & 0x3f) as usize] as char
        } else {
            '='
        });
    }
    out
}

fn base64_decode(text: &str) -> Option<Vec<u8>> {
    let bytes: Vec<u8> = text.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
    if bytes.is_empty() || !bytes.len().is_multiple_of(4) {
        return None;
    }
    let mut out = Vec::with_capacity(bytes.len() / 4 * 3);
    for chunk in bytes.chunks(4) {
        let mut vals = [0u8; 4];
        let mut pads = 0;
        for (i, &c) in chunk.iter().enumerate() {
            match c {
                b'=' if i >= 2 => {
                    vals[i] = 0;
                    pads += 1;
                }
                b'A'..=b'Z' => vals[i] = c - b'A',
                b'a'..=b'z' => vals[i] = c - b'a' + 26,
                b'0'..=b'9' => vals[i] = c - b'0' + 52,
                b'+' => vals[i] = 62,
                b'/' => vals[i] = 63,
                _ => return None,
            }
        }
        if pads > 2 || (pads > 0 && chunk[3] != b'=') {
            return None;
        }
        out.push((vals[0] << 2) | (vals[1] >> 4));
        if pads < 2 {
            out.push((vals[1] << 4) | (vals[2] >> 2));
        }
        if pads == 0 {
            out.push((vals[2] << 6) | vals[3]);
        }
    }
    Some(out)
}
