//! `ClipboardService` fixture tests — the pure model: ordering, caps,
//! dedupe identity, retention, imports, and the encryption write tree.

use droppy_core::clips::*;
use std::cell::RefCell;
use std::collections::{HashMap, HashSet};

struct Env {
    history_limit: i64,
    no_entry_limit: bool,
    pinned_first: bool,
    size_cap_mb: i64,
    retention: String,
    sizes: HashMap<String, u64>,
    deleted: RefCell<Vec<String>>,
    saved: RefCell<Vec<Vec<u8>>>,
    files: HashSet<String>,
}

impl Env {
    fn store(&self) -> ClipStore<'_> {
        ClipStore {
            items: Vec::new(),
            history_limit: Box::new(|| self.history_limit),
            no_entry_limit: Box::new(|| self.no_entry_limit),
            pinned_first: Box::new(|| self.pinned_first),
            size_cap_mb: Box::new(|| self.size_cap_mb),
            retention: Box::new(|| self.retention.clone()),
            file_size: Box::new(|p| self.sizes.get(p).copied()),
            delete_file: Box::new(|p| {
                self.deleted.borrow_mut().push(p.to_string());
            }),
            file_exists: Box::new(|p| self.files.contains(p)),
            images_folder: "/clipimg".to_string(),
            persist: Box::new(|data| {
                self.saved.borrow_mut().push(data.to_vec());
            }),
            last_retention_check: f64::MIN,
        }
    }
}

fn env() -> Env {
    Env {
        history_limit: 0,
        no_entry_limit: false,
        pinned_first: true,
        size_cap_mb: 50,
        retention: "Never".to_string(),
        sizes: HashMap::new(),
        deleted: RefCell::new(Vec::new()),
        saved: RefCell::new(Vec::new()),
        files: HashSet::new(),
    }
}

fn clip(text: &str, date: f64) -> ClipboardItem {
    let mut c = ClipboardItem::new(ClipType::All, text);
    c.id = text.to_string();
    c.date = date;
    c
}

#[test]
fn ordered_ranks_pin_and_star_both_ways() {
    let mut a = clip("plain", 1.0);
    let mut p = clip("pin", 2.0);
    p.is_pinned = true;
    let mut s = clip("star", 3.0);
    s.is_starred = true;
    let mut ps = clip("pin+star", 4.0);
    ps.is_pinned = true;
    ps.is_starred = true;
    a.id = "a".into();
    let items = vec![a, s.clone(), p.clone(), ps.clone()];
    let texts = |its: &[ClipboardItem], pf: bool| {
        ordered(its, pf)
            .iter()
            .map(|i| i.text.clone())
            .collect::<Vec<_>>()
    };
    assert_eq!(
        texts(&items, true),
        ["pin+star", "pin", "star", "plain"],
        "pinned first"
    );
    assert_eq!(
        texts(&items, false),
        ["pin+star", "star", "pin", "plain"],
        "favorites first"
    );
}

#[test]
fn group_paths_needs_two_unique() {
    assert_eq!(ClipboardItem::group_paths(None), None);
    assert_eq!(ClipboardItem::group_paths(Some(vec!["/a".into()])), None);
    assert_eq!(
        ClipboardItem::group_paths(Some(vec!["/a".into(), "/a".into()])),
        None
    );
    assert_eq!(
        ClipboardItem::group_paths(Some(vec!["/b".into(), "/a".into(), "/b".into()])),
        Some(vec!["/b".into(), "/a".into()])
    );
}

#[test]
fn preview_text_shows_name_count_or_image() {
    let mut f = ClipboardItem::new(ClipType::Files, "/work/report.pdf");
    assert_eq!(f.preview_text(), "report.pdf");
    f.file_paths = Some(vec!["/a".into(), "/b".into()]);
    assert_eq!(f.preview_text(), "2 files");
    let mut img = ClipboardItem::new(ClipType::Images, "/clipimg/x.png");
    img.detail = Some(COPIED_IMAGE_DETAIL.into());
    assert_eq!(img.preview_text(), "Image");
    assert_eq!(clip("hello", 0.0).preview_text(), "hello");
}

#[test]
fn add_item_dedupes_and_keeps_pin_star_tag() {
    let e = env();
    let mut s = e.store();
    let mut old = clip("text", 1.0);
    old.is_pinned = true;
    old.is_starred = true;
    old.tag = Some("Work".into());
    s.items = vec![old];
    s.add_item(clip("text", 2.0));
    assert_eq!(s.items.len(), 1);
    assert!(s.items[0].is_pinned && s.items[0].is_starred);
    assert_eq!(s.items[0].tag.as_deref(), Some("Work"));
    assert_eq!(
        s.items[0].date, 2.0,
        "the re-add refreshed the date at the top"
    );
}

#[test]
fn trim_evicts_by_date_not_position_and_keeps_pins() {
    let e = Env {
        history_limit: 3,
        ..env()
    };
    let mut s = e.store();
    let mut pinned_old = clip("pinned-old", 0.0);
    pinned_old.is_pinned = true;
    s.items = vec![
        clip("newest", 4.0),
        clip("mid", 3.0),
        clip("old", 1.0),
        pinned_old,
    ];
    s.trim(&HashSet::new());
    let texts: Vec<&str> = s.items.iter().map(|i| i.text.as_str()).collect();
    assert_eq!(
        texts,
        ["newest", "mid", "pinned-old"],
        "the oldest unpinned goes, wherever it sat"
    );
}

#[test]
fn trim_protects_the_import_batch_at_tail() {
    let e = Env {
        history_limit: 3,
        ..env()
    };
    let mut s = e.store();
    s.items = vec![clip("a", 1.0), clip("b", 2.0), clip("c", 3.0)];
    // An import lands behind history with the newest dates — trimming the
    // tail would throw it away; date-order eviction keeps it.
    let batch: Vec<ClipboardItem> = ["x", "y"].iter().map(|t| clip(t, 9.0)).collect();
    assert_eq!(s.import_clips(batch), 2);
    let texts: Vec<&str> = s.items.iter().map(|i| i.text.as_str()).collect();
    assert_eq!(
        texts,
        ["c", "x", "y"],
        "older clips made room, not the import"
    );
}

#[test]
fn size_cap_evicts_oldest_unpinned_by_footprint() {
    let mut e = Env {
        size_cap_mb: 1,
        ..env()
    };
    e.sizes
        .insert("/clipimg/big.png".to_string(), 2 * 1024 * 1024);
    let mut s = e.store();
    let mut own = ClipboardItem::new(ClipType::Images, "/clipimg/big.png");
    own.id = "own".into();
    own.date = 1.0;
    own.detail = Some(COPIED_IMAGE_DETAIL.into());
    let mut keep = clip("new", 5.0);
    keep.id = "keep".into();
    let mut pinned = ClipboardItem::new(ClipType::All, "pinned");
    pinned.id = "p".into();
    pinned.date = 0.0;
    pinned.is_pinned = true;
    s.items = vec![keep, own, pinned];
    s.enforce_size_cap(&HashSet::new());
    let ids: Vec<&str> = s.items.iter().map(|i| i.id.as_str()).collect();
    assert_eq!(
        ids,
        ["keep", "p"],
        "the 2 MB own-image is evicted first; the pin stays"
    );
    assert_eq!(e.deleted.borrow().as_slice(), ["/clipimg/big.png"]);
}

#[test]
fn protected_newcomer_survives_an_oversized_arrival() {
    let e = Env {
        size_cap_mb: 1,
        ..env()
    };
    let mut s = e.store();
    let mut big = clip(&"x".repeat(2 * 1024 * 1024), 9.0);
    big.id = "big".into();
    let mut old = clip("old", 1.0);
    old.id = "old".into();
    s.items = vec![old, big.clone()];
    s.enforce_size_cap(&["big".to_string()].into_iter().collect());
    let ids: Vec<&str> = s.items.iter().map(|i| i.id.as_str()).collect();
    assert_eq!(
        ids,
        ["big"],
        "old went; the protected oversized newcomer stays"
    );
}

#[test]
fn prune_expired_drops_aged_unpinned_only() {
    let e = Env {
        retention: "1 day".into(),
        ..env()
    };
    let mut s = e.store();
    let mut pinned = clip("pin", 0.0);
    pinned.is_pinned = true;
    s.items = vec![clip("fresh", 99_900.0), clip("aged", 10.0), pinned];
    s.prune_expired(100_000.0);
    let texts: Vec<&str> = s.items.iter().map(|i| i.text.as_str()).collect();
    assert_eq!(
        texts,
        ["fresh", "pin"],
        "aged drops; a pin outlives retention"
    );
    assert_eq!(retention_age("Never"), None);
    assert_eq!(retention_age("1 week"), Some(7.0 * 86400.0));
}

#[test]
fn record_capture_reject_duplicates_vs_touch() {
    let e = env();
    let mut s = e.store();
    s.items = vec![clip("dup", 1.0), clip("other", 0.5)];
    s.record_capture(clip("dup", 5.0), true, false);
    assert_eq!(s.items.len(), 2, "reject-duplicates leaves the saved entry");
    assert_eq!(s.items[0].text, "dup");
    assert_eq!(s.items[0].date, 1.0, "untouched");

    s.record_capture(clip("dup", 6.0), false, true);
    assert_eq!(s.items[0].date, 6.0, "a repeat refreshes and leads");
    assert!(s.items[0].is_starred, "copyFavorite stars a repeat");
}

#[test]
fn import_clips_dedupes_on_type_plus_text() {
    let e = env();
    let mut s = e.store();
    // A file clip at /x and a text clip "/x" are different clips.
    let file = ClipboardItem::new(ClipType::Files, "/x");
    s.items = vec![file];
    let text_clip = ClipboardItem::new(ClipType::All, "/x");
    assert_eq!(
        s.import_clips(vec![text_clip]),
        1,
        "identity is type+text: the text clip does not dedupe the file clip"
    );
    assert_eq!(s.items.len(), 2);
}

#[test]
fn parse_import_reads_strings_objects_wrappers_and_plain_text() {
    assert_eq!(parse_import(br#"["a","b"]"#), ["a", "b"]);
    assert_eq!(
        parse_import(br#"[{"text":"x"},{"content":"y"},{"other":1}]"#),
        ["x", "y"]
    );
    assert_eq!(parse_import(br#"{"clips":[{"string":"deep"}]}"#), ["deep"]);
    assert_eq!(
        parse_import(b"one\r\n\r\ntwo\n\nthree"),
        ["one", "two", "three"]
    );
    assert_eq!(parse_import(b"\xFF\xFE"), Vec::<String>::new());
    assert_eq!(ClipStore::import_type("func main()"), ClipType::Code);
    assert_eq!(
        ClipStore::import_type("import os\nprint(1)"),
        ClipType::Code
    );
    assert_eq!(ClipStore::import_type("plain words"), ClipType::All);
}

#[test]
fn demo_clips_strip_only_the_exact_pairs() {
    let mut demo = clip("git checkout -b feature/droppy-island", 1.0);
    demo.detail = Some("Terminal command".into());
    let mut same_text = clip("git checkout -b feature/droppy-island", 2.0);
    same_text.detail = Some("Copied text".into());
    let mut pinned_demo = clip("git checkout -b feature/droppy-island", 3.0);
    pinned_demo.detail = Some("Terminal command".into());
    pinned_demo.is_pinned = true;
    let kept = ClipStore::strip_demo_clips(vec![demo, same_text, pinned_demo]);
    assert_eq!(
        kept.len(),
        2,
        "the exact seed pair goes; a genuine copy and a pinned demo stay"
    );
}

#[test]
fn filtered_items_search_covers_text_paths_detail_tag() {
    let e = env();
    let mut s = e.store();
    let mut f = ClipboardItem::new(ClipType::Files, "/work/report.pdf");
    f.file_paths = Some(vec!["/work/report.pdf".into(), "/work/table.csv".into()]);
    let mut t = clip("plain", 2.0);
    t.tag = Some("School".into());
    s.items = vec![f, t];
    let hits = s.filtered_items(0.0, "table", ClipType::All);
    assert_eq!(hits.len(), 1);
    let hits = s.filtered_items(0.0, "school", ClipType::All);
    assert_eq!(hits.len(), 1);
    assert!(s.filtered_items(0.0, "", ClipType::Code).is_empty());
}
