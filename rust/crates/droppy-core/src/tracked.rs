//! `TrackedFolders` — the folder-watch state machine's pure half:
//! settled-file filtering, generation-guarded refresh coalescing, and
//! fresh-file reporting. `DispatchSource` watches and directory listings
//! stay shell seams. Also `LocalAccount`'s tiny profile core.

use std::collections::{HashMap, HashSet};

/// `TrackedFolders.trayDestinationKey` — settled files also park in the
/// Basket when on (default off).
pub const TRAY_DESTINATION_KEY: &str = "settings.general.trackedFoldersToTray";

/// `isSettled(_:)` — browsers and Office write a temporary name then
/// rename when done (`.crdownload`/`.download`/`.part`, `~` lock files).
/// A tilde prefix also means Office's `~$` lock files.
pub fn is_settled(name: &str) -> bool {
    if name.starts_with('~') {
        return false;
    }
    let lowered = name.to_lowercase();
    ![".crdownload", ".download", ".part"]
        .iter()
        .any(|suffix| lowered.ends_with(suffix))
}

/// `listing(of:)`'s name filter — no dotfiles, settled only.
pub fn listing_filter(names: impl Iterator<Item = String>) -> HashSet<String> {
    names
        .filter(|n| !n.starts_with('.') && is_settled(n))
        .collect()
}

/// `TrackedFolders` — path watchers keyed by generation so a stale async
/// callback can never resurrect a cancelled watch.
#[derive(Default)]
pub struct TrackedFolders {
    /// path → generation (uuid strings — the port keeps String ids).
    generations: HashMap<String, String>,
    /// path → last seen settled names.
    known: HashMap<String, HashSet<String>>,
    refreshing: HashSet<String>,
    dirty: HashSet<String>,
}

/// `applySettings`'s diff — watch paths missing from `wanted` are
/// cancelled; wanted paths without a generation get a watch.
pub fn apply_settings<'a>(
    generations: impl Iterator<Item = &'a String>,
    wanted: &HashSet<String>,
) -> (Vec<String>, Vec<String>) {
    let watching: HashSet<String> = generations.cloned().collect();
    let to_cancel: Vec<String> = watching.difference(wanted).cloned().collect();
    let to_watch: Vec<String> = wanted.difference(&watching).cloned().collect();
    (to_cancel, to_watch)
}

/// `finish`'s fresh-name computation — names minus the known set, sorted
/// for the `fresh.sorted()` handoff.
pub fn fresh_names(known: &HashSet<String>, names: &HashSet<String>) -> Vec<String> {
    let mut fresh: Vec<String> = names.difference(known).cloned().collect();
    fresh.sort();
    fresh
}

impl TrackedFolders {
    /// `watchedPaths`.
    pub fn watched_paths(&self) -> HashSet<String> {
        self.generations.keys().cloned().collect()
    }

    /// `watch`'s bookkeeping — a new generation replaces any old one.
    pub fn begin_watch(&mut self, path: &str, generation: &str) {
        self.generations
            .insert(path.to_string(), generation.to_string());
    }

    /// `cancel` — removes every trace of a path.
    pub fn cancel(&mut self, path: &str) {
        self.generations.remove(path);
        self.known.remove(path);
        self.refreshing.remove(path);
        self.dirty.remove(path);
    }

    /// `cancelFailedOpen`'s guard — only cancels while the generation
    /// still matches.
    pub fn cancel_failed_open(&mut self, path: &str, generation: &str) {
        if self.generations.get(path).map(String::as_str) == Some(generation) {
            self.cancel(path);
        }
    }

    /// `begin` — guards the generation, then records the initial listing
    /// and fires the first `folderChanged`.
    pub fn begin(&mut self, path: &str, names: HashSet<String>, generation: &str) -> bool {
        if self.generations.get(path).map(String::as_str) != Some(generation) {
            return false;
        }
        self.known.insert(path.to_string(), names);
        true
    }

    /// `folderChanged` — coalesce: a refresh in flight marks the folder
    /// dirty instead of launching a second listing.
    /// Returns `Started` when the caller should list + call `finish`.
    pub fn folder_changed(&mut self, path: &str) -> FolderChange {
        if self.refreshing.contains(path) {
            self.dirty.insert(path.to_string());
            FolderChange::Coalesced
        } else {
            self.refreshing.insert(path.to_string());
            FolderChange::Started
        }
    }

    /// `finish` — reports fresh files (sorted paths) when the generation
    /// still matches; a dirty folder re-triggers `folder_changed`.
    /// Returns (fresh file paths, tray-mirror eligible?) — the tray call
    /// is gated on the `settings.general.trackedFoldersToTray` pref at the
    /// call site; `tray_enabled` mirrors `defaults.bool(forKey:)`.
    pub fn finish(
        &mut self,
        path: &str,
        names: HashSet<String>,
        generation: &str,
        tray_enabled: bool,
    ) -> Option<(Vec<String>, bool)> {
        if self.generations.get(path).map(String::as_str) != Some(generation) {
            return None;
        }
        self.refreshing.remove(path);
        let fresh = fresh_names(self.known.get(path).unwrap_or(&EMPTY_SET), &names);
        self.known.insert(path.to_string(), names);
        let fresh_urls: Vec<String> = fresh
            .into_iter()
            .map(|name| format!("{path}/{name}"))
            .collect();
        let retrigger = self.dirty.remove(path);
        // `folderChanged` re-run happens after reporting; the fresh set
        // is delivered regardless.
        let report = if fresh_urls.is_empty() {
            Vec::new()
        } else {
            fresh_urls
        };
        if retrigger {
            self.folder_changed(path);
        }
        if report.is_empty() {
            None
        } else {
            Some((report, tray_enabled))
        }
    }

    /// Whether a path has a pending refresh (`refreshing`).
    pub fn is_refreshing(&self, path: &str) -> bool {
        self.refreshing.contains(path)
    }

    /// Whether a path got dirty while refreshing.
    pub fn is_dirty(&self, path: &str) -> bool {
        self.dirty.contains(path)
    }

    /// `stop` — cancels every watch.
    pub fn stop(&mut self) {
        let paths: Vec<String> = self.generations.keys().cloned().collect();
        for path in paths {
            self.cancel(&path);
        }
    }
}

static EMPTY_SET: std::sync::LazyLock<HashSet<String>> = std::sync::LazyLock::new(HashSet::new);

/// `folderChanged`'s outcome.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FolderChange {
    /// A listing should run, then `finish`.
    Started,
    /// A refresh is already in flight — the folder went dirty.
    Coalesced,
}

// MARK: - LocalAccount

/// `LocalAccount.key`.
pub const LOCAL_ACCOUNT_KEY: &str = "localAccount.v1";

/// `LocalAccount.Profile` — the local identity, not a service account.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct LocalProfile {
    pub id: String,
    pub name: String,
}

/// `AccountError.invalidName`'s message.
pub const INVALID_NAME_MESSAGE: &str = "Enter a name between 1 and 80 characters.";

/// `save(name:)`'s validation — trimmed, non-empty, ≤ 80 chars.
/// Returns the name to persist or None (the `invalidName` throw).
pub fn validated_account_name(name: &str) -> Option<String> {
    let trimmed = name.trim();
    if trimmed.is_empty() || trimmed.chars().count() > 80 {
        None
    } else {
        Some(trimmed.to_string())
    }
}
