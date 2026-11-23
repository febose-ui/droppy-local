//! `SettingsRoute`/`SettingsModel.matches`/`SettingsTransfer` fixtures —
//! mirrors `SettingsTests` and the export/import contract.

use droppy_core::settings::*;
use serde_json::{json, Value};

#[test]
fn route_metadata_is_complete() {
    assert_eq!(SettingsRoute::ALL.len(), 16);
    let mut raws: Vec<&str> = SettingsRoute::ALL.iter().map(|r| r.raw_value()).collect();
    raws.sort_unstable();
    raws.dedup();
    assert_eq!(raws.len(), 16, "raw values are unique");
    for route in SettingsRoute::ALL {
        assert!(!route.title().is_empty());
        assert!(!route.keywords().is_empty());
    }
    // appearance and permissions are general pages shown as their own rows.
    assert_eq!(
        SettingsRoute::Appearance.sidebar_row(),
        SettingsRoute::General
    );
    assert_eq!(
        SettingsRoute::Permissions.sidebar_row(),
        SettingsRoute::General
    );
    assert_eq!(SettingsRoute::Shelf.sidebar_row(), SettingsRoute::Shelf);
    // Sidebar groups cover the non-droplet routes in order.
    let flat: Vec<_> = SettingsRoute::SIDEBAR_GROUPS.concat();
    assert_eq!(
        flat,
        [
            SettingsRoute::General,
            SettingsRoute::Account,
            SettingsRoute::Store,
            SettingsRoute::Shelf,
            SettingsRoute::Basket,
            SettingsRoute::Clipboard,
            SettingsRoute::Shortcuts,
            SettingsRoute::LiveActivities,
            SettingsRoute::About,
        ]
    );
    assert_eq!(
        SettingsRoute::DROPLET_ROWS,
        [
            SettingsRoute::AudioControl,
            SettingsRoute::Converter,
            SettingsRoute::DropletsParity,
            SettingsRoute::Integrations
        ]
    );
}

#[test]
fn search_folds_case_diacritics_and_uses_keywords() {
    let en = |k: &str| k.to_string();
    assert!(
        settings_matches(SettingsRoute::General, "HAPTIC", en),
        "keyword fold"
    );
    assert!(settings_matches(
        SettingsRoute::Clipboard,
        "históry",
        |k| k.to_string()
    ));
    // Localized keywords: a pt-PT word matches its pane.
    let pt = |k: &str| {
        if k.contains("haptic") {
            k.replace("haptic", "háptico")
        } else {
            k.to_string()
        }
    };
    assert!(
        settings_matches(SettingsRoute::General, "háptico", pt),
        "translated keyword"
    );
    assert!(!settings_matches(SettingsRoute::Basket, "zanzibar", en));
    assert!(settings_matches(SettingsRoute::Integrations, "mcp", en));
    // Empty query matches everything (substring of "" is everything).
    assert!(settings_matches(SettingsRoute::About, "   ", en));
}

#[test]
fn export_carries_marker_and_wraps_data() {
    let prefs = vec![
        ("settings.shelf.size".to_string(), PrefValue::Json(json!(2))),
        (
            "settings.language".to_string(),
            PrefValue::Json(json!("pt-PT")),
        ),
        ("other.key".to_string(), PrefValue::Json(json!("skip me"))),
        (
            "settings.home.layout".to_string(),
            PrefValue::Data(vec![1, 2, 3, 4]),
        ),
    ];
    let bytes = export(&prefs);
    let parsed: Value = serde_json::from_slice(&bytes).unwrap();
    assert_eq!(parsed["settings.export.version"], json!(1));
    assert_eq!(parsed["settings.shelf.size"], json!(2));
    assert_eq!(parsed["settings.language"], json!("pt-PT"));
    assert!(
        parsed.get("other.key").is_none(),
        "non-settings keys never export"
    );
    let wrapped = &parsed["settings.home.layout"];
    assert_eq!(wrapped.as_object().unwrap().len(), 1);
    assert_eq!(wrapped[DATA_WRAPPER_KEY], json!("AQIDBA=="));
}

#[test]
fn import_round_trip_restores_exactly() {
    let prefs = vec![
        ("settings.shelf.size".to_string(), PrefValue::Json(json!(2))),
        (
            "settings.home.layout".to_string(),
            PrefValue::Data(vec![9, 8, 7]),
        ),
        (
            "settings.export.version".to_string(),
            PrefValue::Json(json!(1)),
        ),
    ];
    let bytes = export(&prefs);
    let imported = import(&bytes).unwrap();
    assert_eq!(imported["settings.shelf.size"], PrefValue::Json(json!(2)));
    assert_eq!(
        imported["settings.home.layout"],
        PrefValue::Data(vec![9, 8, 7])
    );
    // The marker arrives decoded; the seam skips writing it.
    assert!(imported.contains_key(EXPORT_MARKER_KEY));
}

#[test]
fn import_rejects_foreign_and_half_imports() {
    assert_eq!(import(b"not json"), Err(TransferError::NotSettings));
    assert_eq!(import(b"[1,2]"), Err(TransferError::NotSettings));
    // No settings.* keys at all → foreign file.
    assert_eq!(import(br#"{"other": 1}"#), Err(TransferError::NotSettings));
    // A corrupt wrapper must not leave a half-import.
    assert_eq!(
        import(br#"{"settings.a": {"$droppy.data.v1": "!!bad!!"}, "settings.b": 2}"#),
        Err(TransferError::NotSettings)
    );
    // Wrapper object with an extra key → notSettings.
    assert_eq!(
        import(br#"{"settings.a": {"$droppy.data.v1": "AA==", "x": 1}}"#),
        Err(TransferError::NotSettings)
    );
    // JSON null is not a property-list value → whole import rejected.
    assert_eq!(
        import(br#"{"settings.a": null}"#),
        Err(TransferError::NotSettings)
    );
    // Marker alone is a legitimate (empty) export.
    assert!(import(br#"{"settings.export.version": 1}"#).is_ok());
}

#[test]
fn reset_lists_every_settings_key() {
    let prefs = vec![
        ("settings.a".to_string(), PrefValue::Json(json!(1))),
        ("other".to_string(), PrefValue::Json(json!(2))),
        ("settings.b".to_string(), PrefValue::Json(json!(3))),
    ];
    let mut keys = reset_keys(&prefs);
    keys.sort();
    assert_eq!(keys, ["settings.a", "settings.b"]);
    assert_eq!(EXPORT_MARKER_KEY, "settings.export.version");
    assert_eq!(DATA_WRAPPER_KEY, "$droppy.data.v1");
}
