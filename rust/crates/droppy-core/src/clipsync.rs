//! `ClipboardSync` — one JSON file per Mac in the iCloud Drive folder;
//! each Mac writes its own and merges the others'. Off unless the new
//! `settings.clipboard.icloudSync` switch is on (the old key did nothing
//! and was on by default — its saved value must not start uploading).
//! Only `all`/`code` text clips ever leave the Mac. Tickers, tasks and
//! the iCloud filesystem itself stay seams; the keys, identity rule,
//! merge and file format are 1:1.

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

/// Apple reference-date epoch → unix seconds, like `notesdb`'s REFDATE.
/// `SharedClip.date` — and `ClipboardItem.date` — carry reference-date
/// seconds both in memory and on the wire, matching the raw serde the
/// rest of the port uses. The offset is added only where the Swift calls
/// `timeIntervalSince1970` (`identity`, the `merged` watermark).
const REFDATE: f64 = 978_307_200.0;

/// `enabledKey` — deliberately new; a stale value under the old key must
/// never turn sync on.
pub const ENABLED_KEY: &str = "settings.clipboard.icloudSync";
pub const MACHINE_KEY: &str = "clipboard.sync.machineID";
pub const MERGED_KEY: &str = "clipboard.sync.merged";
/// `seenKey` — per-file identities already imported; a watermark alone
/// would hide a genuinely new clip carrying an older date.
pub const SEEN_KEY: &str = "clipboard.sync.seen";
pub const MAXIMUM_SHARED: usize = 200;
/// The iCloud Drive folder, relative to home.
pub const SYNC_FOLDER_REL: &str =
    "Library/Mobile Documents/com~apple~CloudDocs/Droppy Local/Clipboard";
/// `recordWriteResult(false)` — the Settings-visible failure, verbatim.
pub const WRITE_PROBLEM_MESSAGE: &str = "Couldn’t write this Mac’s clips to iCloud Drive. Check that iCloud Drive is turned on in System Settings and has free space. Droppy keeps trying.";

/// `SharedClip` — `date` is reference-date seconds, verbatim from
/// `ClipboardItem.date` and verbatim on the wire (`JSONEncoder` writes
/// `timeIntervalSinceReferenceDate`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SharedClip {
    pub text: String,
    pub date: f64,
}

/// `timeIntervalSince1970` for a ref-seconds `date` — the two places the
/// Swift crosses epochs.
fn unix_seconds(date: f64) -> f64 {
    date + REFDATE
}

/// `JSONEncoder().encode(clips)` — declaration order like Foundation:
/// text then date.
pub fn encode_shared(clips: &[SharedClip]) -> Option<Vec<u8>> {
    serde_json::to_vec(clips).ok()
}

/// `JSONDecoder().decode([SharedClip].self, from:)` — a malformed file is
/// skipped whole, never partially merged.
pub fn decode_shared(data: &[u8]) -> Option<Vec<SharedClip>> {
    serde_json::from_slice(data).ok()
}

/// `isEnabled` — `object(forKey:) as? Bool ?? false`: only a real Bool
/// true counts; missing, false and non-Bool all read off.
pub fn is_enabled(get: impl Fn(&str) -> Option<bool>) -> bool {
    get(ENABLED_KEY).unwrap_or(false)
}

/// `machineID` — a stored, still-valid UUID or a minted one. `get`/`set`
/// are the preferences seam; `mint` is `UUID().uuidString`.
pub fn machine_id(
    get: impl Fn(&str) -> Option<String>,
    mut set: impl FnMut(&str, &str),
    mint: impl Fn() -> String,
) -> String {
    if let Some(id) = get(MACHINE_KEY) {
        if is_uuid(&id) {
            return id;
        }
    }
    let id = mint();
    set(MACHINE_KEY, &id);
    id
}

/// `UUID(uuidString:)` — `uuid_parse` accepts 8-4-4-4-12 hex or a plain
/// 32-char hex string, case-insensitive.
pub fn is_uuid(s: &str) -> bool {
    if s.len() == 32 {
        return s.chars().all(|c| c.is_ascii_hexdigit());
    }
    let parts: Vec<&str> = s.split('-').collect();
    if parts.len() != 5 {
        return false;
    }
    let lens = [8, 4, 4, 4, 12];
    parts
        .iter()
        .zip(lens)
        .all(|(p, n)| p.len() == n && p.chars().all(|c| c.is_ascii_hexdigit()))
}

/// `shareable(_:)` — text-shaped clips only (all + code), newest 200,
/// in the order they sit in history.
pub fn shareable(items: &[crate::clips::ClipboardItem]) -> Vec<SharedClip> {
    items
        .iter()
        .filter(|i| {
            i.clip_type == crate::clips::ClipType::All
                || i.clip_type == crate::clips::ClipType::Code
        })
        .take(MAXIMUM_SHARED)
        .map(|i| SharedClip {
            text: i.text.clone(),
            date: i.date,
        })
        .collect()
}

/// `identity(of:)` — text + the unix millisecond it was copied
/// (`timeIntervalSince1970 * 1000`, so it stays compatible with `seen`
/// values a Swift build already stored), so a late clip with an old date
/// still counts as new.
pub fn identity(clip: &SharedClip) -> String {
    format!(
        "{}|{}",
        (unix_seconds(clip.date) * 1000.0).round() as i64,
        clip.text
    )
}

/// `readOthers` — every `*.json` in the folder except this Mac's own:
/// decode whole-or-skip, offer only clips whose identity is new, record
/// the exact identities still on offer (a capped union could evict a
/// clock-stepped clip and re-offer it), and keep the watermark for older
/// installs.
///
/// `files` is `(filename, contents)` pairs — the directory listing and
/// reads are the caller's seam.
pub fn read_others(
    files: &[(String, Vec<u8>)],
    own: &str,
    merged: &mut HashMap<String, f64>,
    seen: &mut HashMap<String, Vec<String>>,
) -> Vec<SharedClip> {
    let mut incoming = Vec::new();
    for (name, data) in files {
        if !name.ends_with(".json") || name == own {
            continue;
        }
        let Some(clips) = decode_shared(data) else {
            continue;
        };
        let known: HashSet<String> = seen
            .get(name.as_str())
            .map(|v| v.iter().cloned().collect())
            .unwrap_or_default();
        let mut identities: Vec<String> = clips.iter().map(identity).collect();
        identities.sort();
        identities.dedup();
        for clip in &clips {
            if !known.contains(&identity(clip)) {
                incoming.push(clip.clone());
            }
        }
        seen.insert(name.clone(), identities);
        // `merged` watermarks are unix seconds (`timeIntervalSince1970`).
        if let Some(newest) = clips.iter().map(|c| unix_seconds(c.date)).reduce(f64::max) {
            let entry = merged.entry(name.clone()).or_insert(0.0);
            *entry = entry.max(newest);
        }
    }
    incoming
}

/// `finishMerge` — merge the watermarks by max, replace `seen` only when
/// it actually changed, and hand the caller the texts to import newest
/// first. Nothing is written when nothing changed — merges run every
/// minute and an unchanged watermark must not touch the prefs file.
pub struct MergeOutcome {
    /// `merged` update to persist; `None` means identical to stored.
    pub merged: Option<HashMap<String, f64>>,
    /// `seen` to persist; `None` means identical to stored.
    pub seen: Option<HashMap<String, Vec<String>>>,
    /// Texts for `importTexts(detail: "From another Mac")`, newest first.
    pub import_texts: Vec<String>,
}

pub fn finish_merge(
    incoming: &[SharedClip],
    merged_delta: &HashMap<String, f64>,
    seen: &HashMap<String, Vec<String>>,
    previous_merged: &HashMap<String, f64>,
    previous_seen: &HashMap<String, Vec<String>>,
) -> MergeOutcome {
    let mut updated = previous_merged.clone();
    for (file, date) in merged_delta {
        let entry = updated.entry(file.clone()).or_insert(0.0);
        *entry = entry.max(*date);
    }
    let merged = (updated != *previous_merged).then_some(updated);
    let seen = (seen != previous_seen).then(|| seen.clone());
    let mut sorted = incoming.to_vec();
    sorted.sort_by(|a, b| {
        b.date
            .partial_cmp(&a.date)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    MergeOutcome {
        merged,
        seen,
        import_texts: sorted.into_iter().map(|c| c.text).collect(),
    }
}

/// `recordWriteResult` — `nil` on success, the failure line on false.
pub fn write_problem(ok: bool) -> Option<&'static str> {
    if ok {
        None
    } else {
        Some(WRITE_PROBLEM_MESSAGE)
    }
}

/// `apply` — what the settings-changed call must do.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SyncAction {
    /// Enabled and not running: observe, schedule a write, merge, tick.
    Start,
    /// Disabled: bump the epoch and tear everything down.
    Stop,
    /// Already in the asked state.
    Nothing,
}

pub fn apply_decision(enabled: bool, running: bool) -> SyncAction {
    if enabled && !running {
        SyncAction::Start
    } else if !enabled {
        SyncAction::Stop
    } else {
        SyncAction::Nothing
    }
}

/// `writeOwn`'s plan: the file this Mac owns and the clips to put in it;
/// disabled → no write at all.
pub fn write_plan(
    enabled: bool,
    items: &[crate::clips::ClipboardItem],
    machine: &str,
) -> Option<(String, Vec<SharedClip>)> {
    if !enabled {
        return None;
    }
    Some((format!("{machine}.json"), shareable(items)))
}

/// `mergeOthers`'s guard — disabled or one already running means no new
/// merge; the epoch guards a read landing after disable/re-enable.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MergeGate {
    Skip,
    Begin,
}

pub fn merge_gate(enabled: bool, merge_running: bool) -> MergeGate {
    if !enabled || merge_running {
        MergeGate::Skip
    } else {
        MergeGate::Begin
    }
}

/// The epoch check inside `finishMerge` — a read finishing after
/// disable/re-enable applies nothing.
pub fn merge_epoch_is_current(finish_epoch: u64, current_epoch: u64, enabled: bool) -> bool {
    enabled && finish_epoch == current_epoch
}
