//! `ShelfTrayStore` ported — basket items, folder groups, retention prune,
//! pinned folders, failed-copy placeholders, mass drag, and the
//! `ownedCopyDirectory` persistence guard. IO (`file_exists`, directory
//! listing, symlink/meta checks, deletes) and persistence are injected seams
//! so tests never touch the real store.

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

pub const MAIN_TRAY_KEY: &str = "shelf.tray.v1";
pub const RETENTION_KEY: &str = "settings.shelf.retention";
/// A second store can never grow this one past this many entries.
pub const SYNC_LIMIT: usize = 200;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Item {
    #[serde(default = "new_id")]
    pub id: String,
    pub path: String,
    #[serde(default)]
    pub added: f64,
    /// The original, when `path` is a private copy (Protect originals).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
    /// Protect originals was on but the private copy could not be made.
    #[serde(default)]
    pub copy_failed: bool,
    /// A pinned item outlives retention, together with its private copy.
    #[serde(default)]
    pub pinned: bool,
    /// Set when the file arrived as part of a dropped folder.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder_id: Option<String>,
}

fn new_id() -> String {
    uuid_simple()
}

/// `Folder.id` mints "folder-<uuid>" like the Swift side.
pub fn uuid_simple() -> String {
    // Format only — uniqueness comes from the OS's urandom.
    let mut b = [0u8; 16];
    let _ = std::fs::File::open("/dev/urandom")
        .and_then(|mut f| std::io::Read::read_exact(&mut f, &mut b));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    format!("{:02x}{:02x}{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
        b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])
}

impl Item {
    pub fn name(&self) -> String {
        Path::new(&self.path)
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default()
    }
}

/// A named group of files that arrived from one folder, newest first.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Folder {
    pub id: String,
    pub name: String,
    pub path: String,
}

/// Makes a folder identity from a name. No IO: callers keep the value.
pub fn new_folder(name: &str, path: Option<&str>) -> Folder {
    Folder {
        id: format!("folder-{}", uuid_simple()),
        name: name.to_string(),
        path: path.unwrap_or(name).to_string(),
    }
}

/// How long a file stays, from the Shelf pane's File retention menu.
pub fn retention(setting: &str) -> Option<f64> {
    match setting {
        "1 hour" => Some(3600.0),
        "1 week" => Some(7.0 * 86400.0),
        "Forever" => None,
        _ => Some(86400.0), // "1 day" and everything else
    }
}

/// The seams: everything the Swift store asks FileManager/UserDefaults for.
/// Tests inject an in-memory FS + a captured persist; the app injects the
/// real filesystem and a defaults write.
type Flag<'a> = Box<dyn Fn(&str) -> bool + 'a>;
type Meta<'a> = Box<dyn Fn(&str) -> Option<bool> + 'a>;
type DirList<'a> = Box<dyn Fn(&str) -> Vec<String> + 'a>;
type Persist<'a, T> = Box<dyn Fn(&str, &[T]) + 'a>;
type Remove<'a> = Box<dyn Fn(&str) + 'a>;

pub struct TrayIo<'a> {
    pub file_exists: Flag<'a>,
    pub is_directory: Flag<'a>,
    /// Directory member names (not paths).
    pub list_dir: DirList<'a>,
    /// `resourceValues(isSymbolicLinkKey)` — None when the stat fails.
    pub is_symlink: Meta<'a>,
    /// `resourceValues(isDirectoryKey)` for the guard — None when it fails.
    pub is_dir_meta: Meta<'a>,
    pub remove_dir: Remove<'a>,
    pub persist: Persist<'a, Item>,
    pub persist_folders: Persist<'a, Folder>,
    pub persist_strings: Persist<'a, String>,
    /// "name is settled, not a download still in progress" — TrackedFolders.
    pub is_settled: Flag<'a>,
}

pub struct TrayStore<'a> {
    pub items: Vec<Item>,
    /// Folder groups, newest first.
    pub folders: Vec<Folder>,
    /// On-disk folder paths whose contents stay in the tray through prune.
    pub pinned_folders: Vec<String>,
    pub clear_after_drop: bool,
    pub key: String,
    pub copies_folder: String,
    pub io: TrayIo<'a>,
}

impl<'a> TrayStore<'a> {
    fn pinned_folders_key(&self) -> String {
        format!("{}.pinnedFolders", self.key)
    }
    fn folders_key(&self) -> String {
        format!("{}.folders", self.key)
    }

    fn save(&self) {
        (self.io.persist)(&self.key, &self.items)
    }
    fn save_folders(&self) {
        (self.io.persist_folders)(&self.folders_key(), &self.folders)
    }
    fn save_pinned(&self) {
        (self.io.persist_strings)(&self.pinned_folders_key(), &self.pinned_folders)
    }

    /// Directories register a pinned folder + settled files; plain files go
    /// through `add_files`. A directory is never a tray item itself.
    pub fn add(&mut self, urls: &[String], now: f64, into_folder: Option<&str>) {
        let mut plain = Vec::new();
        for url in urls {
            if (self.io.is_directory)(url) {
                self.add_folder(url, now);
            } else {
                plain.push(url.clone())
            }
        }
        if plain.is_empty() {
            return;
        }
        let folder_id = into_folder.and_then(|id| {
            self.folders
                .iter()
                .any(|f| f.id == id)
                .then(|| id.to_string())
        });
        self.add_files(&plain, now, folder_id.as_deref(), false);
    }

    /// The non-protected-originals path; `add_copies` covers the copy side.
    pub fn add_files(&mut self, urls: &[String], now: f64, folder_id: Option<&str>, pinned: bool) {
        let removed = self.remove_failed_placeholders(&urls.iter().cloned().collect());
        self.insert(
            urls.iter()
                .map(|u| Item {
                    id: new_id(),
                    path: u.clone(),
                    added: now,
                    source: None,
                    copy_failed: false,
                    pinned,
                    folder_id: folder_id.map(str::to_string),
                })
                .collect(),
        );
        if removed {
            self.save()
        }
    }

    /// A directory drop registers a pinned folder and lists its settled files.
    fn add_folder(&mut self, folder: &str, now: f64) {
        let name = Path::new(folder)
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let info = new_folder(&name, Some(&standardize(folder)));
        self.folders
            .retain(|f| f.path != info.path && f.id != info.id);
        self.folders.insert(0, info.clone());
        self.save_folders();
        if !self.pinned_folders.contains(&info.path) {
            self.pinned_folders.insert(0, info.path.clone());
            self.save_pinned();
        }
        let files = self.settled_files(folder);
        if files.is_empty() {
            return;
        }
        self.add_files(&files, now, Some(&info.id), true);
    }

    /// Hidden names and downloads still in progress stay out.
    fn settled_files(&self, folder: &str) -> Vec<String> {
        let mut names: Vec<String> = (self.io.list_dir)(folder)
            .into_iter()
            .filter(|n| !n.starts_with('.') && (self.io.is_settled)(n))
            .collect();
        names.sort();
        names
            .into_iter()
            .map(|n| format!("{folder}/{n}"))
            .filter(|p| !(self.io.is_directory)(p))
            .collect()
    }

    /// What `addCopies` produces: tagged copies plus placeholders for the
    /// failures — a failed copy must not deduplicate a later retry.
    pub fn apply_copies(
        &mut self,
        fresh: &[String],
        copies: Vec<Item>,
        now: f64,
        folder_id: Option<&str>,
        pinned: bool,
    ) {
        let removed = self.remove_failed_placeholders(&fresh.iter().cloned().collect());
        let succeeded: HashSet<&str> = copies
            .iter()
            .map(|c| c.source.as_deref().unwrap_or(&c.path))
            .collect();
        let placeholders: Vec<Item> = fresh
            .iter()
            .filter(|u| !succeeded.contains(u.as_str()))
            .map(|u| Item {
                id: new_id(),
                path: u.clone(),
                added: now,
                source: None,
                copy_failed: true,
                pinned,
                folder_id: folder_id.map(str::to_string),
            })
            .collect();
        let tagged: Vec<Item> = copies
            .into_iter()
            .map(|c| Item {
                pinned,
                folder_id: folder_id.map(str::to_string),
                ..c
            })
            .collect();
        // A copy made for a path already known is swept at once.
        let known = self.known_sources();
        for c in &tagged {
            if known.contains(c.source.as_deref().unwrap_or(&c.path)) {
                self.delete_copy_of(c);
            }
        }
        self.insert([tagged, placeholders].concat());
        if removed {
            self.save()
        }
    }

    /// Failed placeholders are not real entries; they leave a source retryable.
    fn known_sources(&self) -> HashSet<String> {
        self.items
            .iter()
            .filter(|i| !i.copy_failed)
            .map(|i| i.source.clone().unwrap_or_else(|| i.path.clone()))
            .collect()
    }

    fn remove_failed_placeholders(&mut self, paths: &HashSet<String>) -> bool {
        let before = self.items.len();
        self.items.retain(|i| {
            !(i.copy_failed && paths.contains(&i.source.clone().unwrap_or_else(|| i.path.clone())))
        });
        self.items.len() != before
    }

    fn insert(&mut self, new: Vec<Item>) {
        let mut known = self.known_sources();
        let fresh: Vec<Item> = new
            .into_iter()
            .filter(|i| known.insert(i.source.clone().unwrap_or_else(|| i.path.clone())))
            .collect();
        if fresh.is_empty() {
            return;
        }
        let mut merged = fresh;
        merged.append(&mut self.items);
        self.items = merged;
        self.save();
    }

    pub fn remove(&mut self, item: &Item) {
        self.items.retain(|i| i.id != item.id);
        self.delete_copy_of(item);
        self.save();
    }

    /// Off the list but still on disk: the receiving app may not have read it.
    pub fn remove_after_drag(&mut self, item: &Item) {
        self.items.retain(|i| i.id != item.id);
        self.save();
    }

    /// `delete_copies: false` keeps private copies for the receiving app; the
    /// next launch's orphan sweep reclaims them.
    pub fn clear(&mut self, delete_copies: bool) {
        if delete_copies {
            for i in self.items.clone() {
                self.delete_copy_of(&i);
            }
        }
        self.items.clear();
        self.save();
    }

    /// A drag is a real delivery only for copy or move.
    pub fn delivery_clears_slot(copy: bool, mv: bool) -> bool {
        copy || mv
    }

    /// With clear-after-drop on, a delivered copy/move empties this slot.
    /// Cancelled or generic drags leave everything in place.
    pub fn clear_after_delivery(&mut self, copy: bool, mv: bool) {
        if self.clear_after_drop && Self::delivery_clears_slot(copy, mv) {
            self.clear(false);
        }
    }

    /// Files a "Drag all" session carries: distinct by path, still on disk,
    /// never failed-copy placeholders. Store order is kept.
    pub fn mass_drag_urls(&self) -> Vec<String> {
        let mut seen = HashSet::new();
        self.items
            .iter()
            .filter(|i| {
                !i.copy_failed && (self.io.file_exists)(&i.path) && seen.insert(i.path.clone())
            })
            .map(|i| i.path.clone())
            .collect()
    }

    fn delete_copy_of(&self, item: &Item) {
        if item.source.is_none() {
            return;
        }
        if let Some(dir) = owned_copy_directory(
            &item.path,
            &self.copies_folder,
            &*self.io.is_symlink,
            &*self.io.is_dir_meta,
        ) {
            (self.io.remove_dir)(&dir);
        }
    }

    /// Items a startup sweep must not delete: UUID dirs of private copies.
    pub fn in_use_copy_dirs(&self) -> HashSet<String> {
        self.items
            .iter()
            .filter(|i| i.source.is_some())
            .map(|i| {
                Path::new(&i.path)
                    .parent()
                    .and_then(|p| p.file_name())
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_default()
            })
            .collect()
    }

    // MARK: - Pins and folders

    pub fn toggle_pin(&mut self, id: &str) {
        if let Some(i) = self.items.iter_mut().find(|i| i.id == id) {
            i.pinned = !i.pinned;
            self.save();
        }
    }

    pub fn toggle_pinned_folder(&mut self, path: &str) {
        let root = standardize(path);
        if let Some(index) = self.pinned_folders.iter().position(|p| *p == root) {
            self.pinned_folders.remove(index);
        } else {
            self.pinned_folders.insert(0, root);
        }
        self.save_pinned();
    }

    pub fn is_under_pinned_folder(&self, path: &str) -> bool {
        let file = standardize(path);
        self.pinned_folders.iter().any(|root| {
            let folder = standardize(root);
            file.starts_with(&format!("{folder}/"))
        })
    }

    /// Pure: items in any of `ids`, distinct by path and in store order.
    pub fn gather(ids: &HashSet<String>, items: &[Item], result: &mut Vec<Item>) {
        let mut seen: HashSet<String> = result.iter().map(|i| i.path.clone()).collect();
        for item in items {
            if item
                .folder_id
                .as_ref()
                .map(|id| ids.contains(id))
                .unwrap_or(false)
                && seen.insert(item.path.clone())
            {
                result.push(item.clone());
            }
        }
    }

    /// Pure: the members of one folder, distinct by path.
    pub fn members(id: &str, items: &[Item]) -> Vec<Item> {
        let mut result = Vec::new();
        Self::gather(&[id.to_string()].into_iter().collect(), items, &mut result);
        result
    }

    /// Pure: drops this folder header and clears `folder_id` on its items.
    /// Source files are not touched.
    pub fn remove_folder(id: &str, folders: &mut Vec<Folder>, items: &mut Vec<Item>) -> Vec<Item> {
        let removed = Self::members(id, items);
        folders.retain(|f| f.id != id);
        items.retain(|i| i.folder_id.as_deref() != Some(id));
        removed
    }

    /// Bounded union: primary entries keep their order, a duplicate identity
    /// keeps the pin from either side. `source` is the identity.
    pub fn union(primary: &[Item], secondary: &[Item], limit: usize) -> Vec<Item> {
        let mut result: Vec<Item> = Vec::new();
        let mut index_by_key: HashMap<String, usize> = HashMap::new();
        for item in primary.iter().chain(secondary) {
            let identity = item.source.clone().unwrap_or_else(|| item.path.clone());
            if let Some(&index) = index_by_key.get(&identity) {
                if item.pinned && !result[index].pinned {
                    result[index].pinned = true;
                }
                continue;
            }
            index_by_key.insert(identity, result.len());
            result.push(item.clone());
        }
        result.truncate(limit);
        result
    }

    pub fn union_paths(primary: &[String], secondary: &[String], limit: usize) -> Vec<String> {
        let mut seen = HashSet::new();
        primary
            .iter()
            .chain(secondary)
            .filter(|p| seen.insert((*p).clone()))
            .take(limit)
            .cloned()
            .collect()
    }

    pub fn union_folders(primary: &[Folder], secondary: &[Folder], limit: usize) -> Vec<Folder> {
        let mut ids = HashSet::new();
        let mut paths = HashSet::new();
        primary
            .iter()
            .chain(secondary)
            .filter(|f| ids.insert(f.id.clone()) && paths.insert(f.path.clone()))
            .take(limit)
            .cloned()
            .collect()
    }

    pub fn prune(&mut self, now: f64, retention: Option<f64>) {
        let kept: Vec<Item> = self
            .items
            .iter()
            .filter(|item| {
                // A pin outlives retention, not a missing file.
                if !(self.io.file_exists)(&item.path) {
                    return false;
                }
                // Pinned files and files inside a pinned folder outlive retention,
                // and their private copies are left on disk as well.
                if item.pinned || self.is_under_pinned_folder(&item.path) {
                    return true;
                }
                let Some(retention) = retention else {
                    return true;
                };
                now - item.added < retention
            })
            .cloned()
            .collect();
        if kept == self.items {
            return;
        }
        let dropped: Vec<Item> = self
            .items
            .iter()
            .filter(|i| !kept.contains(i))
            .cloned()
            .collect();
        for i in &dropped {
            self.delete_copy_of(i);
        }
        self.items = kept;
        self.save();
    }
}

fn standardize(path: &str) -> String {
    path.trim_end_matches('/').to_string()
}

/// Persisted paths are untrusted. Only direct UUID directories we own may be
/// removed, and neither the root nor the directory may redirect IO.
pub fn owned_copy_directory(
    file: &str,
    folder: &str,
    is_symlink: &dyn Fn(&str) -> Option<bool>,
    is_dir: &dyn Fn(&str) -> Option<bool>,
) -> Option<String> {
    let root = PathBuf::from(standardize(folder));
    let parent = Path::new(file).parent()?;
    if parent.parent()? != root {
        return None;
    }
    let name = parent.file_name()?.to_string_lossy();
    // UUID shape, not just any name.
    if !is_uuid(&name) {
        return None;
    }
    if is_symlink(root.to_str()?) != Some(false) {
        return None;
    }
    if is_symlink(parent.to_str()?) != Some(false) {
        return None;
    }
    if is_dir(parent.to_str()?) != Some(true) {
        return None;
    }
    Some(parent.to_string_lossy().into_owned())
}

fn is_uuid(s: &str) -> bool {
    let parts: Vec<&str> = s.split('-').collect();
    parts.len() == 5
        && [8usize, 4, 4, 4, 12]
            .iter()
            .zip(&parts)
            .all(|(n, p)| p.len() == *n && p.chars().all(|c| c.is_ascii_hexdigit()))
}
