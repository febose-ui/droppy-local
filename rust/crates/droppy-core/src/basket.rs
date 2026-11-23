//! `BasketSlots` + `BasketDelivery` + the `TrackedFolders` pure core —
//! outside-app file deliveries (URL scheme, Services menu, tracked folders,
//! MCP `tray.*`) park in one of up to four basket slots.

use crate::tray::Item;
use std::collections::HashSet;

pub const MAXIMUM: usize = 4;
/// Off by default: settled files also park in the Basket, in addition to
/// Clips. The Shelf settings pane's switch.
pub const TRAY_DESTINATION_KEY: &str = "settings.general.trackedFoldersToTray";
/// `settings.general.trackedFolders` gates watching; the list lives under
/// `SettingsKey.trackedFolderList` as bundle-encoded entries.
pub const TRACKED_FOLDERS_KEY: &str = "settings.general.trackedFolders";

/// A slot's persisted list and private-copies folder, shared with the
/// delivery code so both agree on where a slot lives.
pub fn store_key(slot: usize) -> String {
    format!("basket.slot{slot}.v1")
}
pub fn copies_folder_name(slot: usize) -> String {
    format!("BasketCopies{slot}")
}

/// The slot a delivery lands in. With multi off, always slot 0. Otherwise:
/// the first visible empty slot, then the smallest parked-but-hidden slot,
/// then a free slot, then the last visible one.
pub fn choose(visible: &HashSet<usize>, filled: &HashSet<usize>, multi: bool) -> usize {
    if !multi {
        return 0;
    }
    let mut sorted: Vec<usize> = visible.iter().copied().collect();
    sorted.sort_unstable();
    if let Some(empty) = sorted.iter().find(|s| !filled.contains(s)) {
        return *empty;
    }
    if let Some(parked) = filled.difference(visible).min() {
        return *parked;
    }
    if let Some(free) = (0..MAXIMUM).find(|s| !visible.contains(s)) {
        return free;
    }
    visible.iter().max().copied().unwrap_or(0)
}

/// Every original path parked in any slot — `source ?? path`, the same
/// identity the stores dedupe on. Failed-copy placeholders don't block a
/// retry, matching `knownSources`.
pub fn parked_paths(items: &[Item]) -> HashSet<String> {
    items
        .iter()
        .filter(|i| !i.copy_failed)
        .map(|i| i.source.clone().unwrap_or_else(|| i.path.clone()))
        .collect()
}

/// Which slot and how many files actually parked after dedupe. `None`/0
/// when nothing was taken.
pub struct Delivery {
    pub slot: i32,
    pub added: usize,
}

/// `BasketDelivery.deliver`: pick a slot like a shake would, skip files
/// already parked under any slot's identity, hand the rest to that store's
/// `add`. `slot_count` is how many stores the controller actually runs.
pub fn deliver(
    files: &[String],
    parked: &HashSet<String>,
    visible: &HashSet<usize>,
    filled: &HashSet<usize>,
    multi: bool,
    slot_count: usize,
) -> (Option<usize>, Vec<String>) {
    if slot_count == 0 {
        return (None, Vec::new());
    }
    let slot = choose(visible, filled, multi).min(slot_count - 1);
    let fresh: Vec<String> = files
        .iter()
        .filter(|f| !parked.contains(*f))
        .cloned()
        .collect();
    if fresh.is_empty() {
        return (Some(slot), Vec::new());
    }
    (Some(slot), fresh)
}

/// `BasketDelivery.deliverySlot`: the slot with no controller running —
/// the smallest already-parked slot, so files stay together.
pub fn delivery_slot(persisted_counts: &[usize], multi: bool) -> usize {
    let filled: HashSet<usize> = persisted_counts
        .iter()
        .enumerate()
        .filter(|(_, &n)| n > 0)
        .map(|(i, _)| i)
        .collect();
    choose(&HashSet::new(), &filled, multi)
}

/// `BasketDelivery.items`: persisted order is per-slot newest first, so the
/// union is re-sorted by `added` descending.
pub fn all_items(slots_items: Vec<Vec<Item>>) -> Vec<Item> {
    let mut items: Vec<Item> = slots_items.concat();
    items.sort_by(|a, b| {
        b.added
            .partial_cmp(&a.added)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    items
}

/// `TrackedFolders.isSettled`: browsers and Office write under a temporary
/// name and rename when done — a partial name must never report.
pub fn is_settled(name: &str) -> bool {
    if name.starts_with('~') {
        return false;
    }
    let lower = name.to_lowercase();
    ![".crdownload", ".download", ".part"]
        .iter()
        .any(|s| lower.ends_with(s))
}

/// `TrackedFolders.listing`: hidden names never report either.
pub fn listing(names: impl IntoIterator<Item = String>) -> HashSet<String> {
    names
        .into_iter()
        .filter(|n| !n.starts_with('.') && is_settled(n))
        .collect()
}

/// `TrackedFolders.finish`: the diff between the just-listed names and the
/// remembered set — sorted, joined to the folder path — is what reports.
/// Returns `Some(sorted fresh urls)` when anything new settled.
pub fn fresh_files(
    folder: &str,
    names: &HashSet<String>,
    known: &HashSet<String>,
) -> Option<Vec<String>> {
    let fresh: HashSet<&String> = names.difference(known).collect();
    if fresh.is_empty() {
        return None;
    }
    let mut sorted: Vec<&String> = fresh.into_iter().collect();
    sorted.sort();
    Some(sorted.iter().map(|n| format!("{folder}/{n}")).collect())
}
