//! `ClipboardSync` + `MediaScriptRunner` — keys, identity/watermark merge
//! rules, wire format (ref-date seconds like `JSONEncoder`), the script
//! envelope and its decode.

use droppy_core::clips::{ClipType, ClipboardItem};
use droppy_core::clipsync::*;
use droppy_core::mediascript::*;
use std::collections::HashMap;

fn clip(text: &str, ty: ClipType, date: f64) -> ClipboardItem {
    let mut c = ClipboardItem::new(ty, text);
    c.date = date;
    c
}

// MARK: - ClipboardSync

#[test]
fn enabled_key_and_machine_id_contract() {
    assert_eq!(ENABLED_KEY, "settings.clipboard.icloudSync");
    assert_eq!(MACHINE_KEY, "clipboard.sync.machineID");
    assert_eq!(MERGED_KEY, "clipboard.sync.merged");
    assert_eq!(SEEN_KEY, "clipboard.sync.seen");
    assert_eq!(MAXIMUM_SHARED, 200);
    // Missing / false reads off.
    assert!(!is_enabled(|_| None));
    assert!(!is_enabled(|_| Some(false)));
    assert!(is_enabled(|_| Some(true)));

    // A stored valid UUID is kept; a corrupt one is reminted and stored.
    let stored = "1E4C1B5A-1F2A-4E2A-9B2D-3A4B5C6D7E8F".to_string();
    let id = machine_id(
        |k| (k == MACHINE_KEY).then(|| stored.clone()),
        |_, _| panic!("must not rewrite a valid id"),
        || panic!("must not mint"),
    );
    assert_eq!(id, stored);

    let mut writes = Vec::new();
    let id = machine_id(
        |_| Some("not-a-uuid".into()),
        |k, v| writes.push((k.to_string(), v.to_string())),
        || "2F4C1B5A-1F2A-4E2A-9B2D-3A4B5C6D7E8F".into(),
    );
    assert_eq!(id, "2F4C1B5A-1F2A-4E2A-9B2D-3A4B5C6D7E8F");
    assert_eq!(
        writes,
        [(MACHINE_KEY.to_string(), id.clone())],
        "the minted id is persisted"
    );

    assert!(is_uuid("1E4C1B5A-1F2A-4E2A-9B2D-3A4B5C6D7E8F"));
    assert!(
        is_uuid("1e4c1b5a1f2a4e2a9b2d3a4b5c6d7e8f"),
        "uuid_parse's 32-hex form"
    );
    assert!(!is_uuid("zzz"));
    assert!(!is_uuid("1E4C1B5A-1F2A-4E2A-9B2D-3A4B5C6D7E8"));
}

#[test]
fn shareable_keeps_text_kinds_bounded() {
    let mut items = vec![
        clip("hello", ClipType::All, 10.0),
        clip("/tmp/a.png", ClipType::Files, 11.0),
        clip("fn main() {}", ClipType::Code, 12.0),
        clip("img", ClipType::Images, 13.0),
        clip("tail", ClipType::All, 14.0),
    ];
    let shared = shareable(&items);
    assert_eq!(
        shared.iter().map(|c| c.text.as_str()).collect::<Vec<_>>(),
        ["hello", "fn main() {}", "tail"],
        "files and images never leave the Mac"
    );
    assert_eq!(shared[0].date, 10.0, "dates pass through verbatim");

    items = (0..250)
        .map(|i| clip(&format!("clip {i}"), ClipType::All, i as f64))
        .collect();
    assert_eq!(shareable(&items).len(), 200, "bounded at maximumShared");
}

#[test]
fn wire_format_keeps_reference_seconds() {
    // Foundation's JSONEncoder writes timeIntervalSinceReferenceDate.
    let clips = vec![SharedClip {
        text: "hello".into(),
        date: 783_475_200.5, // 2025-11-01-ish in ref seconds
    }];
    let data = encode_shared(&clips).unwrap();
    let raw = String::from_utf8(data).unwrap();
    assert!(raw.contains("\"date\":783475200.5"), "{raw}");
    assert!(raw.contains("\"text\":\"hello\""), "{raw}");
    // A file the Swift app wrote decodes to the same in-memory value.
    let decoded = decode_shared(br#"[{"text":"x","date":100.0}]"#).unwrap();
    assert_eq!(decoded[0].date, 100.0);
    assert!(decode_shared(b"not json").is_none());
    assert!(
        decode_shared(br#"{"text":"x"}"#).is_none(),
        "wrong shape skipped"
    );
}

#[test]
fn identity_is_unix_milliseconds_for_swift_compat() {
    // 0 ref-seconds = 2001-01-01 = 978307200 unix → ms is the unix value.
    let c = SharedClip {
        text: "x".into(),
        date: 0.0,
    };
    assert_eq!(identity(&c), "978307200000|x");
    let c2 = SharedClip {
        text: "y".into(),
        date: 1.5,
    };
    assert_eq!(identity(&c2), "978307201500|y");
}

#[test]
fn read_others_offers_only_new_identities_and_updates_seen() {
    let peer_a = encode_shared(&[
        SharedClip {
            text: "a1".into(),
            date: 10.0,
        },
        SharedClip {
            text: "a2".into(),
            date: 20.0,
        },
    ])
    .unwrap();
    let peer_b = encode_shared(&[SharedClip {
        text: "b1".into(),
        date: 5.0,
    }])
    .unwrap();
    let files = vec![
        ("own-uuid.json".to_string(), peer_a.clone()),
        ("peer-a.json".to_string(), peer_a),
        ("peer-b.json".to_string(), peer_b),
        ("not-json.txt".to_string(), b"junk".to_vec()),
        ("peer-bad.json".to_string(), b"{{".to_vec()),
    ];
    let mut merged = HashMap::new();
    let mut seen = HashMap::new();
    let incoming = read_others(&files, "own-uuid.json", &mut merged, &mut seen);
    let mut texts: Vec<_> = incoming.iter().map(|c| c.text.as_str()).collect();
    texts.sort();
    assert_eq!(
        texts,
        ["a1", "a2", "b1"],
        "own file + junk + bad json excluded"
    );
    // Watermarks are unix seconds (ref + 978307200).
    assert_eq!(merged["peer-a.json"], 978_307_220.0);
    assert_eq!(merged["peer-b.json"], 978_307_205.0);
    // seen holds every offered identity, sorted.
    assert_eq!(seen["peer-a.json"].len(), 2);
    assert!(seen["peer-a.json"][0] < seen["peer-a.json"][1]);

    // A second read offers nothing — identities are known.
    let incoming = read_others(&files, "own-uuid.json", &mut merged, &mut seen);
    assert!(incoming.is_empty());
    // But a file that GAINS a clip offers only the new one.
    let peer_b2 = encode_shared(&[
        SharedClip {
            text: "b1".into(),
            date: 5.0,
        },
        SharedClip {
            text: "b2".into(),
            date: 6.0,
        },
    ])
    .unwrap();
    let files2 = vec![("peer-b.json".to_string(), peer_b2)];
    let incoming = read_others(&files2, "own-uuid.json", &mut merged, &mut seen);
    assert_eq!(incoming.len(), 1);
    assert_eq!(incoming[0].text, "b2");
    // And a SHRUNK file shrinks `seen` to what's still on offer.
    let peer_b3 = encode_shared(&[SharedClip {
        text: "b3".into(),
        date: 7.0,
    }])
    .unwrap();
    let files3 = vec![("peer-b.json".to_string(), peer_b3)];
    let incoming = read_others(&files3, "own-uuid.json", &mut merged, &mut seen);
    assert_eq!(incoming.len(), 1);
    assert_eq!(incoming[0].text, "b3", "re-offer works after eviction");
    assert_eq!(seen["peer-b.json"].len(), 1);
}

#[test]
fn finish_merge_writes_only_changes_and_sorts_desc() {
    let mut previous_merged = HashMap::new();
    previous_merged.insert("a.json".to_string(), 100.0);
    let previous_seen = HashMap::new();
    let mut delta = HashMap::new();
    delta.insert("a.json".to_string(), 50.0); // older — max keeps 100
    delta.insert("b.json".to_string(), 300.0);
    let mut seen = HashMap::new();
    seen.insert("b.json".to_string(), vec!["1|x".to_string()]);

    let incoming = vec![
        SharedClip {
            text: "old".into(),
            date: 1.0,
        },
        SharedClip {
            text: "new".into(),
            date: 9.0,
        },
        SharedClip {
            text: "mid".into(),
            date: 5.0,
        },
    ];
    let mut out = finish_merge(&incoming, &delta, &seen, &previous_merged, &previous_seen);
    let merged = out.merged.take().expect("b.json is new");
    assert_eq!(merged["a.json"], 100.0, "max, never regress");
    assert_eq!(merged["b.json"], 300.0);
    assert!(out.seen.is_some());
    assert_eq!(out.import_texts, ["new", "mid", "old"], "newest first");

    // No delta change + same seen → nothing persisted.
    let out = finish_merge(&[], &delta, &seen, &merged, &seen);
    assert!(out.merged.is_none(), "unchanged watermark rewrites nothing");
    assert!(out.seen.is_none());
    assert!(out.import_texts.is_empty());
}

#[test]
fn sync_decisions_and_write_problem() {
    assert_eq!(apply_decision(true, false), SyncAction::Start);
    assert_eq!(apply_decision(true, true), SyncAction::Nothing);
    assert_eq!(apply_decision(false, true), SyncAction::Stop);
    assert_eq!(apply_decision(false, false), SyncAction::Stop);
    assert_eq!(merge_gate(false, false), MergeGate::Skip);
    assert_eq!(merge_gate(true, true), MergeGate::Skip);
    assert_eq!(merge_gate(true, false), MergeGate::Begin);
    assert!(merge_epoch_is_current(2, 2, true));
    assert!(!merge_epoch_is_current(1, 2, true), "stale read dropped");
    assert!(!merge_epoch_is_current(2, 2, false), "disabled drops");

    assert_eq!(write_problem(true), None);
    assert!(write_problem(false).unwrap().contains("iCloud Drive"));

    // Disabled → no write plan at all; enabled → own file + shared clips.
    let items = vec![clip("x", ClipType::All, 1.0)];
    assert!(write_plan(false, &items, "m1").is_none());
    let (file, clips) = write_plan(true, &items, "m1").unwrap();
    assert_eq!(file, "m1.json");
    assert_eq!(clips.len(), 1);
}

// MARK: - MediaScriptRunner

#[test]
fn wrapped_builds_the_numeric_envelope() {
    let script = wrapped("tell application \"Music\" to get name of current track");
    assert!(script.starts_with("try\ntell application \"Music\""));
    assert!(script.contains("on error errorText number errorNumber"));
    assert!(script.contains("return \"__DROPPY_SCRIPT_ERROR__\" & errorNumber"));
    assert!(script.ends_with("end try"));
    assert_eq!(ERROR_PREFIX, "__DROPPY_SCRIPT_ERROR__");
}

#[test]
fn decode_maps_status_and_envelope_numbers() {
    // Nonzero status never looks at the output.
    assert_eq!(
        decode(Some("anything"), 1),
        Err(MediaScriptFailure::Unavailable)
    );
    // Consent errors are their own failure.
    assert_eq!(
        decode(Some("__DROPPY_SCRIPT_ERROR__-1743"), 0),
        Err(MediaScriptFailure::AutomationDenied)
    );
    assert_eq!(
        decode(Some("__DROPPY_SCRIPT_ERROR__-1744"), 0),
        Err(MediaScriptFailure::AutomationDenied)
    );
    // Other script errors → unavailable.
    assert_eq!(
        decode(Some("__DROPPY_SCRIPT_ERROR__-1728"), 0),
        Err(MediaScriptFailure::Unavailable)
    );
    // A malformed envelope falls through to the plain output.
    assert_eq!(
        decode(Some("__DROPPY_SCRIPT_ERROR__oops"), 0),
        Ok(Some("__DROPPY_SCRIPT_ERROR__oops".into()))
    );
    assert_eq!(decode(Some("song title"), 0), Ok(Some("song title".into())));
    assert_eq!(decode(None, 0), Ok(None));
    assert!(MediaScriptFailure::AutomationDenied
        .message()
        .contains("Automation"));
    assert!(MediaScriptFailure::Unavailable
        .message()
        .contains("Music or Spotify"));
}
