//! `L10n` — runtime resolver for `Resources/Localizable.xcstrings`. The
//! catalog ships as raw JSON inside the SwiftPM bundle; keys are the English
//! text and every lookup degrades to English, never to a blank string.

use std::collections::HashMap;

/// `key → locale → translated value`, parsed from the shipped catalog.
#[derive(Clone, Debug, Default)]
pub struct Catalog {
    entries: HashMap<String, HashMap<String, String>>,
}

impl Catalog {
    /// `loadCatalog()` — `strings.*.localizations.*.stringUnit.value`.
    pub fn from_xcstrings(json: &str) -> Self {
        let mut entries = HashMap::new();
        let Ok(root) = serde_json::from_str::<serde_json::Value>(json) else {
            return Self { entries };
        };
        let Some(strings) = root.get("strings").and_then(|s| s.as_object()) else {
            return Self { entries };
        };
        for (key, raw) in strings {
            let Some(localizations) = raw.get("localizations").and_then(|l| l.as_object()) else {
                continue;
            };
            let mut langs = HashMap::new();
            for (locale, loc) in localizations {
                if let Some(value) = loc
                    .get("stringUnit")
                    .and_then(|u| u.get("value"))
                    .and_then(|v| v.as_str())
                {
                    langs.insert(locale.clone(), value.to_string());
                }
            }
            entries.insert(key.clone(), langs);
        }
        Self { entries }
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Locales present for a key — used by the completeness test.
    pub fn locales(&self, key: &str) -> Vec<&str> {
        self.entries
            .get(key)
            .map(|m| m.keys().map(String::as_str).collect())
            .unwrap_or_default()
    }

    pub fn keys(&self) -> impl Iterator<Item = &String> {
        self.entries.keys()
    }

    /// `L10n.s(_:)` — entry → exact locale → pt-prefix compat → en → key.
    pub fn s(&self, key: &str, locale: &str) -> String {
        let empty = HashMap::new();
        let entry = self.entries.get(key).unwrap_or(&empty);
        if let Some(v) = entry.get(locale) {
            if !v.is_empty() {
                return v.clone();
            }
        }
        // Allow "pt" lookups to satisfy a "pt-PT" request and vice versa.
        if locale.starts_with("pt") {
            if let Some(v) = entry
                .iter()
                .find(|(k, v)| k.starts_with("pt") && !v.is_empty())
                .map(|(_, v)| v)
            {
                return v.clone();
            }
        }
        entry
            .get("en")
            .filter(|v| !v.is_empty())
            .cloned()
            .unwrap_or_else(|| key.to_string())
    }
}

/// `"pt"` / `"pt_PT"` / `"pt-pt"` all normalize to the required `"pt-PT"`.
pub fn normalize(code: Option<&str>) -> Option<String> {
    let code = code?;
    if code.is_empty() {
        return None;
    }
    let c = code.replace('_', "-").to_lowercase();
    Some(if c.starts_with("pt") {
        "pt-PT".to_string()
    } else {
        c
    })
}

/// `resolveLocale` — in-app override, then stored `AppleLanguages`, then the
/// system's preferred list, then "en".
pub fn resolve_locale(
    override_: Option<&str>,
    stored: Option<&[String]>,
    preferred: &[String],
) -> String {
    if let Some(o) = override_ {
        return normalize(Some(o)).unwrap_or_else(|| o.to_string());
    }
    if let Some(first) = stored.and_then(|s| s.first()).filter(|s| !s.is_empty()) {
        return normalize(Some(first)).unwrap_or_else(|| first.clone());
    }
    if let Some(first) = preferred.first().filter(|s| !s.is_empty()) {
        return normalize(Some(first)).unwrap_or_else(|| first.clone());
    }
    "en".to_string()
}

/// `pickerLocales` — the language picker's rows.
pub const PICKER_LOCALES: [(&str, &str); 3] = [
    ("", "System"),
    ("en", "English"),
    ("pt-PT", "Português (Europeu)"),
];
