//! `ShelfTrayStore` fixture tests — the pure store logic mirrors
//! `BasketFeatureTests`, `BasketAuditTests`, and the Swift regression pins.
//! All IO and persistence are injected; nothing touches real user stores.

use droppy_core::tray::*;
use std::cell::RefCell;
use std::collections::{HashMap, HashSet};

/// An in-memory filesystem + captured persists — the `TrayIo` seam.
struct Fake {
    files: HashSet<String>,
    dirs: HashSet<String>,
    links: HashSet<String>,
    children: HashMap<String, Vec<String>>,
    removed: RefCell<Vec<String>>,
    persisted_items: RefCell<Vec<Item>>,
}

impl Fake {
    fn io(&self) -> TrayIo<'_> {
        TrayIo {
            file_exists: Box::new(|p| self.files.contains(p) || self.dirs.contains(p)),
            is_directory: Box::new(|p| self.dirs.contains(p)),
            list_dir: Box::new(|d| self.children.get(d).cloned().unwrap_or_default()),
            is_symlink: Box::new(|p| Some(self.links.contains(p))),
            is_dir_meta: Box::new(|p| Some(self.dirs.contains(p))),
            remove_dir: Box::new(|p| {
                self.removed.borrow_mut().push(p.to_string());
            }),
            persist: Box::new(|_, items| {
                *self.persisted_items.borrow_mut() = items.to_vec();
            }),
            persist_folders: Box::new(|_, _| {}),
            persist_strings: Box::new(|_, _| {}),
            is_settled: Box::new(|n| !n.ends_with(".download") && !n.ends_with(".crdownload")),
        }
    }

    fn store(&self, key: &str) -> TrayStore<'_> {
        TrayStore {
            items: Vec::new(),
            folders: Vec::new(),
            pinned_folders: Vec::new(),
            clear_after_drop: false,
            key: key.to_string(),
            copies_folder: "/copies".to_string(),
            io: self.io(),
        }
    }
}

fn item(path: &str) -> Item {
    Item {
        id: new_id_for(path),
        path: path.to_string(),
        added: 1000.0,
        source: None,
        copy_failed: false,
        pinned: false,
        folder_id: None,
    }
}

fn new_id_for(seed: &str) -> String {
    // Deterministic test ids; production ids are UUIDs.
    format!("id-{seed}")
}

#[test]
fn delivery_clears_slot_only_for_copy_or_move() {
    assert!(TrayStore::delivery_clears_slot(true, false));
    assert!(TrayStore::delivery_clears_slot(false, true));
    assert!(!TrayStore::delivery_clears_slot(false, false));
}

#[test]
fn clear_after_drop_per_slot_and_only_on_delivery() {
    let fake = Fake {
        files: ["/r/a.txt".to_string()].into_iter().collect(),
        dirs: HashSet::new(),
        links: HashSet::new(),
        children: HashMap::new(),
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    let mut s0 = fake.store("basket.slot0.v1");
    let s1 = fake.store("basket.slot1.v1");
    s0.add(&["/r/a.txt".to_string()], 1.0, None);
    assert!(!s0.clear_after_drop && !s1.clear_after_drop);
    s0.clear_after_drop = true;
    // cancelled / generic / link keep the files
    s0.clear_after_delivery(false, false);
    assert_eq!(s0.items.len(), 1);
    // copy delivers
    s0.clear_after_delivery(true, false);
    assert!(s0.items.is_empty());
    s0.add(&["/r/a.txt".to_string()], 2.0, None);
    s0.clear_after_delivery(false, true);
    assert!(s0.items.is_empty(), "a delivered move clears the slot");
}

#[test]
fn mass_drag_urls_distinct_existing_non_failed_stable() {
    let files: HashSet<String> = ["/r/a.txt", "/r/b.txt", "/r/c.txt"]
        .iter()
        .map(|s| s.to_string())
        .collect();
    let fake = Fake {
        files,
        dirs: HashSet::new(),
        links: HashSet::new(),
        children: HashMap::new(),
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    let mut store = fake.store("shelf.tray.v1");
    store.items = vec![
        item("/r/a.txt"),
        Item {
            copy_failed: true,
            ..item("/r/b.txt")
        },
        item("/r/gone.txt"),
        item("/r/a.txt"), // duplicate path
        item("/r/c.txt"),
    ];
    assert_eq!(
        store.mass_drag_urls(),
        ["/r/a.txt", "/r/c.txt"],
        "failed, missing and duplicate tiles are left out in order"
    );
}

#[test]
fn failed_placeholder_replaced_on_redrop() {
    let fake = Fake {
        files: ["/r/a.txt".to_string()].into_iter().collect(),
        dirs: HashSet::new(),
        links: HashSet::new(),
        children: HashMap::new(),
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    let mut store = fake.store("basket.slot0.v1");
    store.items = vec![Item {
        copy_failed: true,
        ..item("/r/a.txt")
    }];
    store.add(&["/r/a.txt".to_string()], 1.0, None);
    assert_eq!(store.items.len(), 1);
    assert!(
        !store.items[0].copy_failed,
        "the retry replaces the placeholder"
    );
}

#[test]
fn copies_keep_source_identity_and_tag_pin_folder() {
    let fake = Fake {
        files: HashSet::new(),
        dirs: HashSet::new(),
        links: HashSet::new(),
        children: HashMap::new(),
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    let mut store = fake.store("basket.slot0.v1");
    let copy = Item {
        id: "c1".into(),
        path: "/copies/UUID-1/a.txt".into(),
        added: 5.0,
        source: Some("/r/a.txt".into()),
        copy_failed: false,
        pinned: false,
        folder_id: None,
    };
    store.apply_copies(
        &["/r/a.txt".to_string(), "/r/b.txt".to_string()],
        vec![copy],
        5.0,
        Some("folder-x"),
        true,
    );
    assert_eq!(store.items.len(), 2);
    assert!(store.items[0].source.as_deref() == Some("/r/a.txt") && store.items[0].pinned);
    assert_eq!(store.items[0].folder_id.as_deref(), Some("folder-x"));
    assert!(
        store.items[1].copy_failed,
        "a failed copy is a placeholder, not an item"
    );
}

#[test]
fn prune_drops_missing_and_expired_but_not_pinned() {
    let files: HashSet<String> = ["/r/a.txt", "/r/old.txt", "/r/pin.txt", "/r/under.txt"]
        .iter()
        .map(|s| s.to_string())
        .collect();
    let fake = Fake {
        files,
        dirs: ["/r".to_string()].into_iter().collect(),
        links: HashSet::new(),
        children: HashMap::new(),
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    let mut store = fake.store("shelf.tray.v1");
    store.pinned_folders = vec!["/r".to_string()];
    store.items = vec![
        item("/r/a.txt"),    // kept by pinned folder
        item("/r/gone.txt"), // missing → dropped
        Item {
            added: 0.0,
            ..item("/r/old.txt")
        }, // kept by pinned folder
        Item {
            pinned: true,
            ..item("/r/pin.txt")
        },
        item("/r/under.txt"),
    ];
    store.prune(1000.0 + 2.0 * 86400.0, Some(86400.0));
    let paths: Vec<&str> = store.items.iter().map(|i| i.path.as_str()).collect();
    assert_eq!(
        paths,
        ["/r/a.txt", "/r/old.txt", "/r/pin.txt", "/r/under.txt"]
    );

    store.pinned_folders.clear();
    store.prune(1000.0 + 2.0 * 86400.0, Some(86400.0));
    let paths: Vec<&str> = store.items.iter().map(|i| i.path.as_str()).collect();
    assert_eq!(
        paths,
        ["/r/pin.txt"],
        "expired unpinned items prune; a pin outlives retention, not a missing file"
    );
}

#[test]
fn forever_retention_keeps_everything_that_exists() {
    let fake = Fake {
        files: ["/r/a.txt".to_string()].into_iter().collect(),
        dirs: HashSet::new(),
        links: HashSet::new(),
        children: HashMap::new(),
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    assert_eq!(retention("Forever"), None);
    assert_eq!(retention("1 hour"), Some(3600.0));
    assert_eq!(retention("1 week"), Some(7.0 * 86400.0));
    assert_eq!(retention("anything-else"), Some(86400.0));
    let mut store = fake.store("k");
    store.items = vec![Item {
        added: 0.0,
        ..item("/r/a.txt")
    }];
    store.prune(1e9, retention("Forever"));
    assert_eq!(store.items.len(), 1);
}

#[test]
fn union_is_bounded_ordered_and_keeps_the_pin() {
    let a = vec![
        item("/a"),
        Item {
            pinned: false,
            ..item("/b")
        },
    ];
    let b = vec![
        Item {
            pinned: true,
            ..item("/b")
        },
        item("/c"),
    ];
    let merged = TrayStore::union(&a, &b, SYNC_LIMIT);
    assert_eq!(merged.len(), 3);
    assert!(merged[1].pinned, "the pin survives the union either side");
    assert_eq!(
        TrayStore::union_paths(&["/x".into()], &["/x".into(), "/y".into()], 1),
        ["/x"]
    );
}

#[test]
fn folder_drop_registers_and_members_gather() {
    let children: HashMap<String, Vec<String>> = [(
        "/r/dir".to_string(),
        vec![
            "b.txt".into(),
            "a.txt".into(),
            ".hidden".into(),
            "wip.download".into(),
        ],
    )]
    .into_iter()
    .collect();
    let dirs: HashSet<String> = ["/r/dir".to_string()].into_iter().collect();
    let fake = Fake {
        files: HashSet::new(),
        dirs,
        links: HashSet::new(),
        children,
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    let mut store = fake.store("k");
    store.add(&["/r/dir".to_string()], 1.0, None);
    assert_eq!(store.folders.len(), 1);
    assert_eq!(
        store.pinned_folders,
        ["/r/dir"],
        "a folder drop pins the folder"
    );
    let id = store.folders[0].id.clone();
    let members = TrayStore::members(&id, &store.items);
    assert_eq!(
        members.iter().map(|i| i.path.as_str()).collect::<Vec<_>>(),
        ["/r/dir/a.txt", "/r/dir/b.txt"],
        "sorted settled files only — hidden and in-progress stay out"
    );
    assert!(members.iter().all(|i| i.pinned));

    let removed = TrayStore::remove_folder(&id, &mut store.folders, &mut store.items);
    assert_eq!(removed.len(), 2);
    assert!(store.folders.is_empty() && store.items.is_empty());
}

#[test]
fn owned_copy_directory_rejects_everything_but_a_uuid_child() {
    let ok_dir = "/copies/550e8400-e29b-41d4-a716-446655440000";
    let dirs: HashSet<String> = ["/copies".to_string(), ok_dir.to_string()]
        .into_iter()
        .collect();
    let no_links: HashSet<String> = HashSet::new();
    let is_link = |p: &str| Some(no_links.contains(p));
    let is_dir = |p: &str| Some(dirs.contains(p));
    assert_eq!(
        owned_copy_directory(&format!("{ok_dir}/a.txt"), "/copies", &is_link, &is_dir).as_deref(),
        Some(ok_dir)
    );
    for bad in [
        "/copies/a.txt", // file directly in root
        "/elsewhere/550e8400-e29b-41d4-a716-446655440000/a.txt",
        "/copies/not-a-uuid/a.txt",
        "/copies/deep/550e8400-e29b-41d4-a716-446655440000/a.txt",
    ] {
        assert_eq!(
            owned_copy_directory(bad, "/copies", &is_link, &is_dir),
            None,
            "{bad}"
        );
    }
    // A symlinked parent is refused even though it sits under the root.
    let linked: HashSet<String> = [ok_dir.to_string()].into_iter().collect();
    assert_eq!(
        owned_copy_directory(
            &format!("{ok_dir}/a.txt"),
            "/copies",
            &|p| Some(linked.contains(p)),
            &is_dir
        ),
        None
    );
}

#[test]
fn old_items_decode_with_defaults() {
    // A tray saved before copyFailed/pinned/folderID existed still loads.
    let json = r#"[{"path":"/r/a.txt"}]"#;
    let items: Vec<Item> = serde_json::from_str(json).unwrap();
    assert_eq!(items.len(), 1);
    assert!(!items[0].copy_failed && !items[0].pinned && items[0].folder_id.is_none());
}

#[test]
fn is_under_pinned_folder_only_inside_the_root() {
    let fake = Fake {
        files: HashSet::new(),
        dirs: HashSet::new(),
        links: HashSet::new(),
        children: HashMap::new(),
        removed: RefCell::new(Vec::new()),
        persisted_items: RefCell::new(Vec::new()),
    };
    let mut store = fake.store("k");
    store.pinned_folders = vec!["/r/dir".to_string()];
    assert!(store.is_under_pinned_folder("/r/dir/a.txt"));
    assert!(
        !store.is_under_pinned_folder("/r/dirX/a.txt"),
        "a prefix without the slash boundary is not inside"
    );
    store.toggle_pinned_folder("/r/dir");
    assert!(store.pinned_folders.is_empty(), "toggling off removes it");
}
