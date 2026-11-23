//! `ClipboardService`'s pure core — the clip model, ordering, retention,
//! entry-count and byte caps, dedupe, imports, and the encryption state
//! machine. Pasteboard reads, file IO and UserDefaults are injected seams.

use serde::{Deserialize, Serialize};
use std::collections::HashSet;

pub const STORAGE_KEY: &str = "droppy.clipboard.v1";
/// A separate key keeps the migration reversible: plaintext is never
/// overwritten in place before a verified ciphertext has been written.
pub const ENCRYPTED_STORAGE_KEY: &str = "droppy.clipboard.v1.encrypted";
pub const SIZE_CAP_KEY: &str = "settings.clipboard.sizeCapMB";
pub const DEFAULT_SIZE_CAP_MB: i64 = 50;
pub const MAXIMUM_ITEMS: usize = 50;
pub const COPIED_IMAGE_DETAIL: &str = "Copied image";
pub const TAGS: [&str; 3] = ["Work", "School", "Personal"];
const RETENTION_DISPLAY_CHECK_INTERVAL: f64 = 60.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ClipType {
    /// Plain text is stored as `all`, which is also the "everything" filter.
    All,
    Images,
    Files,
    Code,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ClipboardItem {
    pub id: String,
    #[serde(rename = "type")]
    pub clip_type: ClipType,
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
    pub date: f64,
    #[serde(default)]
    pub is_starred: bool,
    #[serde(default)]
    pub is_pinned: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preview_base64: Option<String>,
    /// Sanitized RTF for a rich copy; `text` stays the plain fallback.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rich_rtf_base64: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source_bundle_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tag: Option<String>,
    /// All URLs in a Finder copy, unique and in order; nil in older entries
    /// and single files, where `text` is the only path.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub file_paths: Option<Vec<String>>,
}

impl ClipboardItem {
    pub fn new(clip_type: ClipType, text: &str) -> Self {
        Self {
            id: crate::tray::uuid_simple(),
            clip_type,
            text: text.to_string(),
            detail: None,
            date: 0.0,
            is_starred: false,
            is_pinned: false,
            preview_base64: None,
            rich_rtf_base64: None,
            source_bundle_id: None,
            tag: None,
            file_paths: None,
        }
    }

    pub fn has_same_content(&self, other: &Self) -> bool {
        self.clip_type == other.clip_type
            && self.text == other.text
            && self.file_paths == other.file_paths
    }

    /// Unique paths in their original order, or nil unless there are at
    /// least two — a single file is never a group.
    pub fn group_paths(paths: Option<Vec<String>>) -> Option<Vec<String>> {
        let paths = paths?;
        let mut seen = HashSet::new();
        let unique: Vec<String> = paths
            .into_iter()
            .filter(|p| seen.insert(p.clone()))
            .collect();
        (unique.len() > 1).then_some(unique)
    }

    /// All URLs in a Finder copy — files/images only.
    pub fn file_urls(&self) -> Vec<String> {
        if !matches!(self.clip_type, ClipType::Files | ClipType::Images) {
            return Vec::new();
        }
        self.file_paths
            .clone()
            .unwrap_or_else(|| vec![self.text.clone()])
    }

    /// Files and images keep their path in `text`; show just the name.
    pub fn preview_text(&self) -> String {
        match self.clip_type {
            ClipType::Files | ClipType::Images => {
                if self.file_urls().len() > 1 {
                    return format!("{} files", self.file_urls().len());
                }
                if self.detail.as_deref() == Some(COPIED_IMAGE_DETAIL) {
                    return "Image".to_string();
                }
                self.text
                    .rsplit('/')
                    .next()
                    .unwrap_or(&self.text)
                    .to_string()
            }
            _ => self.text.clone(),
        }
    }

    pub fn type_label(&self) -> &'static str {
        match self.clip_type {
            ClipType::All => "Text",
            ClipType::Images => "Image",
            ClipType::Files => "File",
            ClipType::Code => "Code",
        }
    }

    /// Same values, fresh date — "copying again" moves it to the top.
    pub fn touched(&self, date: f64) -> Self {
        let mut copy = self.clone();
        copy.date = date;
        copy
    }
}

/// Pinned and favorite clips lead, otherwise newest first, as they arrive.
/// `pinned_first` mirrors "settings.clipboard.pinnedOrder" != "After favorites".
pub fn ordered(items: &[ClipboardItem], pinned_first: bool) -> Vec<ClipboardItem> {
    fn rank(item: &ClipboardItem, pinned_first: bool) -> u8 {
        if item.is_pinned && item.is_starred {
            return 0;
        }
        if item.is_pinned {
            return if pinned_first { 1 } else { 2 };
        }
        if item.is_starred {
            return if pinned_first { 2 } else { 1 };
        }
        3
    }
    let mut indexed: Vec<(usize, &ClipboardItem)> = items.iter().enumerate().collect();
    indexed.sort_by_key(|(offset, item)| (rank(item, pinned_first), *offset));
    indexed.into_iter().map(|(_, i)| i.clone()).collect()
}

/// The Settings window's "Keep entries for", or no expiry.
pub fn retention_age(setting: &str) -> Option<f64> {
    match setting {
        "1 day" => Some(86400.0),
        "1 week" => Some(7.0 * 86400.0),
        "1 month" => Some(30.0 * 86400.0),
        _ => None,
    }
}

/// The newest arrival(s) — every clip in an imported batch shares a date,
/// so protect all of them, not just whichever happens to sort first.
pub fn newest_ids(items: &[ClipboardItem]) -> HashSet<String> {
    let Some(newest) = items.iter().map(|i| i.date).reduce(f64::max) else {
        return HashSet::new();
    };
    items
        .iter()
        .filter(|i| i.date == newest)
        .map(|i| i.id.clone())
        .collect()
}

/// `importClips`'s identity: a path copied as text and the file at that
/// path are different clips — dedupe on type + text, not text alone.
fn identity(item: &ClipboardItem) -> String {
    let t = match item.clip_type {
        ClipType::All => "all",
        ClipType::Images => "images",
        ClipType::Files => "files",
        ClipType::Code => "code",
    };
    format!("{t}\0{}", item.text)
}

/// The store: items plus the seams Swift reads from defaults/files.
type Get<'a, T> = Box<dyn Fn() -> T + 'a>;
type StrFn<'a, T> = Box<dyn Fn(&str) -> T + 'a>;
type Bytes<'a> = Box<dyn Fn(&[u8]) + 'a>;

pub struct ClipStore<'a> {
    pub items: Vec<ClipboardItem>,
    /// "settings.clipboard.historyLimit" int and "…noEntryLimit" bool.
    pub history_limit: Get<'a, i64>,
    pub no_entry_limit: Get<'a, bool>,
    /// "settings.clipboard.pinnedOrder" != "After favorites".
    pub pinned_first: Get<'a, bool>,
    /// "settings.clipboard.sizeCapMB" — unset/invalid → default.
    pub size_cap_mb: Get<'a, i64>,
    /// "Keep entries for" retention setting.
    pub retention: Get<'a, String>,
    /// On-disk bytes for an own-image path; a missing file counts as 0.
    pub file_size: StrFn<'a, Option<u64>>,
    /// Delete a cached image this service wrote.
    pub delete_file: StrFn<'a, ()>,
    /// Whether a path still exists (`isMissing`).
    pub file_exists: StrFn<'a, bool>,
    /// The ClipImages folder this service writes, standardized.
    pub images_folder: String,
    /// Persist the JSON array — UserDefaults.data(forKey:) in the app.
    pub persist: Bytes<'a>,
    /// The display-time prune rides a 60 s gate, like Swift's.
    pub last_retention_check: f64,
}

impl<'a> ClipStore<'a> {
    /// The Settings window's limit, or the built-in default when unset.
    pub fn entry_limit(&self) -> usize {
        if (self.no_entry_limit)() {
            return usize::MAX;
        }
        let stored = (self.history_limit)();
        if stored > 0 {
            stored as usize
        } else {
            MAXIMUM_ITEMS
        }
    }

    /// 0 = no cap. Unset or invalid reads the default.
    pub fn size_cap_bytes(&self) -> Option<i64> {
        let mb = (self.size_cap_mb)().max(0);
        (mb > 0).then(|| mb * 1024 * 1024)
    }

    /// The URL of an image file this service wrote into ClipImages — a clip
    /// of the user's own file is never "ours".
    fn own_image_path(&self, item: &ClipboardItem) -> Option<String> {
        if item.detail.as_deref() != Some(COPIED_IMAGE_DETAIL) {
            return None;
        }
        let dir = item
            .text
            .rsplit('/')
            .nth(1)
            .map(|_| item.text.rsplit_once('/').map(|(d, _)| d).unwrap_or(""))?;
        (dir.trim_end_matches('/') == self.images_folder.trim_end_matches('/'))
            .then(|| item.text.clone())
    }

    /// Stored bytes for one clip: its text plus the cached image file.
    fn stored_footprint(&self, item: &ClipboardItem) -> i64 {
        let mut bytes = item.text.len() as i64;
        if let Some(path) = self.own_image_path(item) {
            bytes += (self.file_size)(&path).unwrap_or(0) as i64;
        }
        bytes
    }

    fn delete_own_image(&self, item: &ClipboardItem) {
        if self.own_image_path(item).is_some() {
            (self.delete_file)(&item.text)
        }
    }

    /// Drops clips older than "Keep entries for". Pinned clips always stay.
    pub fn prune_expired(&mut self, now: f64) {
        let Some(age) = retention_age(&(self.retention)()) else {
            return;
        };
        let kept: Vec<ClipboardItem> = self
            .items
            .iter()
            .filter(|i| i.is_pinned || now - i.date < age)
            .cloned()
            .collect();
        if kept.len() == self.items.len() {
            return;
        }
        for item in self
            .items
            .iter()
            .filter(|i| !kept.iter().any(|k| k.id == i.id))
        {
            self.delete_own_image(item);
        }
        self.items = kept;
        self.save();
    }

    /// Caps history length without ever dropping a pinned clip or a batch
    /// that has just been added. Evicts by capture date, not array position.
    pub fn trim(&mut self, protecting: &HashSet<String>) {
        while self.items.len() > self.entry_limit() {
            let victim = self
                .items
                .iter()
                .enumerate()
                .filter(|(_, i)| !i.is_pinned && !protecting.contains(&i.id))
                .min_by(|(ao, a), (bo, b)| {
                    a.date
                        .partial_cmp(&b.date)
                        .unwrap_or(std::cmp::Ordering::Equal)
                        .then(ao.cmp(bo))
                });
            let Some((index, _)) = victim else { break };
            let removed = self.items.remove(index);
            self.delete_own_image(&removed);
        }
    }

    /// Evicts the oldest unpinned clips until the stored footprint fits the
    /// cap. The protected newcomer's own arrival never evicts it.
    pub fn enforce_size_cap(&mut self, protecting: &HashSet<String>) {
        let Some(cap) = self.size_cap_bytes() else {
            return;
        };
        let mut total: i64 = self.items.iter().map(|i| self.stored_footprint(i)).sum();
        if total <= cap {
            return;
        }
        let candidates: Vec<ClipboardItem> = {
            let mut indexed: Vec<(usize, &ClipboardItem)> = self
                .items
                .iter()
                .enumerate()
                .filter(|(_, i)| !i.is_pinned && !protecting.contains(&i.id))
                .collect();
            indexed.sort_by(|(ao, a), (bo, b)| {
                a.date
                    .partial_cmp(&b.date)
                    .unwrap_or(std::cmp::Ordering::Equal)
                    .then(ao.cmp(bo))
            });
            indexed.into_iter().map(|(_, i)| i.clone()).collect()
        };
        let mut changed = false;
        for item in candidates {
            if total <= cap {
                break;
            }
            let Some(index) = self.items.iter().position(|i| i.id == item.id) else {
                continue;
            };
            total -= self.stored_footprint(&item);
            let removed = self.items.remove(index);
            self.delete_own_image(&removed);
            changed = true;
        }
        if changed {
            self.save()
        }
    }

    /// Re-adding a saved clip moves it to the top but keeps pin/fav/tag.
    pub fn add_item(&mut self, item: ClipboardItem) {
        let kept = self
            .items
            .iter()
            .find(|i| i.has_same_content(&item))
            .cloned();
        self.items.retain(|i| !i.has_same_content(&item));
        let mut stored = item;
        if let Some(kept) = kept {
            stored.is_pinned = kept.is_pinned;
            stored.is_starred = kept.is_starred;
            stored.tag = kept.tag;
        }
        let id = stored.id.clone();
        self.items.insert(0, stored);
        self.trim(&HashSet::new());
        self.enforce_size_cap(&[id].into_iter().collect());
        self.save();
    }

    /// `recordCapture`: a duplicate refreshes its date unless "Reject
    /// duplicates" is on; "copyFavorite" stars a repeat.
    pub fn record_capture(
        &mut self,
        new_item: ClipboardItem,
        reject_duplicates: bool,
        copy_favorite: bool,
    ) {
        let protected_id;
        if let Some(index) = self
            .items
            .iter()
            .position(|i| i.has_same_content(&new_item))
        {
            if reject_duplicates {
                return;
            }
            let previous = self.items.remove(index);
            let mut again = previous.touched(previous.date.max(new_item.date));
            if copy_favorite {
                again.is_starred = true
            }
            protected_id = again.id.clone();
            self.items.insert(0, again);
        } else {
            protected_id = new_item.id.clone();
            self.items.insert(0, new_item);
        }
        self.items.sort_by(|a, b| {
            b.date
                .partial_cmp(&a.date)
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        self.trim(&HashSet::new());
        self.enforce_size_cap(&[protected_id].into_iter().collect());
        self.save();
    }

    /// Texts from a picker or drop, in given order at the top. An image
    /// extension decides `.images` vs `.files`; no file is read.
    pub fn add_files(&mut self, urls: &[String], now: f64, detail: &str) {
        let mut seen = HashSet::new();
        let unique: Vec<&String> = urls.iter().filter(|u| seen.insert((*u).clone())).collect();
        for url in unique.iter().rev() {
            let mut item = ClipboardItem::new(
                if is_image_extension(url) {
                    ClipType::Images
                } else {
                    ClipType::Files
                },
                url,
            );
            item.date = now;
            item.detail = Some(detail.to_string());
            self.add_item(item);
        }
    }

    /// A file/image clip whose file was moved or deleted since it arrived.
    pub fn is_missing(&self, item: &ClipboardItem) -> bool {
        item.file_urls().iter().any(|p| !(self.file_exists)(p))
    }

    /// Search + type filter + pinned/star order, as the page shows it.
    pub fn filtered_items(
        &mut self,
        now: f64,
        query: &str,
        filter: ClipType,
    ) -> Vec<ClipboardItem> {
        self.prune_expired_for_display(now);
        let mut result: Vec<ClipboardItem> = self
            .items
            .iter()
            .filter(|i| filter == ClipType::All || i.clip_type == filter)
            .cloned()
            .collect();
        let q = query.trim().to_lowercase();
        if !q.is_empty() {
            result.retain(|i| {
                i.text.to_lowercase().contains(&q)
                    || i.file_paths
                        .as_ref()
                        .map(|ps| ps.iter().any(|p| p.to_lowercase().contains(&q)))
                        .unwrap_or(false)
                    || i.detail
                        .as_deref()
                        .map(|d| d.to_lowercase().contains(&q))
                        .unwrap_or(false)
                    || i.tag
                        .as_deref()
                        .map(|t| t.to_lowercase().contains(&q))
                        .unwrap_or(false)
            });
        }
        ordered(&result, (self.pinned_first)())
    }

    /// Age retention can elapse during a long idle with no copy: prune when
    /// the history is shown, rate-limited to once a minute. The size cap
    /// rides the same pass, protecting every clip sharing the newest date.
    pub fn prune_expired_for_display(&mut self, now: f64) {
        if now - self.last_retention_check < RETENTION_DISPLAY_CHECK_INTERVAL {
            return;
        }
        self.last_retention_check = now;
        self.prune_expired(now);
        self.enforce_size_cap(&newest_ids(&self.items));
    }

    /// `importTexts`'s type guess.
    pub fn import_type(text: &str) -> ClipType {
        if text.contains("func ") || text.contains("import ") || text.contains("class ") {
            ClipType::Code
        } else {
            ClipType::All
        }
    }

    /// `importClips`: deduped, appended behind history, protected from its
    /// own arrival by both caps. Returns how many were added.
    pub fn import_clips(&mut self, clips: Vec<ClipboardItem>) -> usize {
        let mut known: HashSet<String> = self.items.iter().map(identity).collect();
        let mut added_ids = HashSet::new();
        let mut added = 0;
        for candidate in clips {
            if known.insert(identity(&candidate)) {
                added_ids.insert(candidate.id.clone());
                self.items.push(candidate);
                added += 1;
            }
        }
        if added == 0 {
            return 0;
        }
        self.trim(&added_ids);
        self.enforce_size_cap(&added_ids);
        self.save();
        added
    }

    /// `clearAll`: history clears but pinned clips stay.
    pub fn clear_all(&mut self) {
        for item in self.items.iter().filter(|i| !i.is_pinned) {
            self.delete_own_image(item)
        }
        self.items.retain(|i| i.is_pinned);
        self.save();
    }

    /// Earlier builds seeded three demo clips; match the exact
    /// (detail, text) pair so a genuine copy of the same string stays.
    pub fn strip_demo_clips(items: Vec<ClipboardItem>) -> Vec<ClipboardItem> {
        let demos: HashSet<&str> = [
            "Terminal command|git checkout -b feature/droppy-island",
            "Design link|https://droppy.design/island-spec.pdf",
            "Study notes|Physics Chapter 4: Electric Potential and Capacitance",
        ]
        .into_iter()
        .collect();
        items
            .into_iter()
            .filter(|i| {
                i.is_pinned
                    || !demos.contains(
                        format!("{}|{}", i.detail.as_deref().unwrap_or(""), i.text).as_str(),
                    )
            })
            .collect()
    }

    fn save(&self) {
        if let Ok(data) = serde_json::to_vec(&self.items) {
            (self.persist)(&data)
        }
    }
}

/// Texts from another clipboard app's export: a JSON array of strings, or
/// objects carrying the text under a common key, or a wrapper whose first
/// matching nested array wins, or plain text split on blank lines.
pub fn parse_import(data: &[u8]) -> Vec<String> {
    let keys = ["text", "string", "content", "value", "plainText", "body"];
    fn texts(json: &serde_json::Value, keys: &[&str]) -> Option<Vec<String>> {
        if let Some(strings) = json.as_array() {
            if strings.iter().all(|s| s.is_string()) {
                return Some(
                    strings
                        .iter()
                        .filter_map(|s| s.as_str().map(str::to_string))
                        .collect(),
                );
            }
            // compactMap: each object gives the text under its first
            // common key, or nothing.
            let objects: Vec<String> = strings
                .iter()
                .filter_map(|object| {
                    keys.iter()
                        .filter_map(|k| object[*k].as_str())
                        .next()
                        .map(str::to_string)
                })
                .collect();
            return Some(objects);
        }
        if let Some(wrapper) = json.as_object() {
            for value in wrapper.values() {
                if let Some(found) = texts(value, keys) {
                    if !found.is_empty() {
                        return Some(found);
                    }
                }
            }
        }
        None
    }
    let raw: Vec<String> = if let Ok(json) = serde_json::from_slice::<serde_json::Value>(data) {
        texts(&json, &keys).unwrap_or_default()
    } else if let Ok(string) = std::str::from_utf8(data) {
        string
            .replace("\r\n", "\n")
            .split("\n\n")
            .map(str::to_string)
            .collect()
    } else {
        Vec::new()
    };
    raw.into_iter()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect()
}

/// The extension table `UTType.conforms(to: .image)` answers for the common
/// kinds; unknown extensions stay files.
pub fn is_image_extension(path: &str) -> bool {
    let ext = path.rsplit('.').next().unwrap_or("").to_lowercase();
    [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp", "svg", "ico",
        "icns", "raw", "avif",
    ]
    .contains(&ext.as_str())
}
