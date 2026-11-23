//! `KeyCombo`/`ShortcutAction` fixtures — storage format, display order,
//! capture guard, load fallback.

use droppy_core::shortcuts::*;

#[test]
fn stored_round_trip_and_validation() {
    let combo = KeyCombo {
        key_code: VK_ANSI_D,
        modifiers: CMD_KEY | OPTION_KEY | CONTROL_KEY,
    };
    assert_eq!(combo.stored(), "2:6400");
    assert_eq!(KeyCombo::from_stored("2:6400"), Some(combo));
    // Exactly two integer parts, keyCode 0...127, modifiers a UInt32.
    assert_eq!(KeyCombo::from_stored("128:0"), None);
    assert_eq!(KeyCombo::from_stored("2:6400:1"), None);
    assert_eq!(KeyCombo::from_stored("abc:0"), None);
    assert_eq!(KeyCombo::from_stored("2:-1"), None);
    assert_eq!(KeyCombo::from_stored("2:4294967296"), None); // > u32::MAX
    assert_eq!(KeyCombo::from_stored("none"), None);
}

#[test]
fn capture_requires_modifier_or_function_key() {
    // Bare "d" is typing, not a shortcut.
    assert_eq!(
        KeyCombo::from_event(VK_ANSI_D, false, false, false, false),
        None
    );
    // Shift alone doesn't count.
    assert_eq!(
        KeyCombo::from_event(VK_ANSI_D, false, true, false, false),
        None
    );
    assert_eq!(
        KeyCombo::from_event(VK_ANSI_D, true, false, true, true),
        Some(KeyCombo {
            key_code: VK_ANSI_D,
            modifiers: CMD_KEY | OPTION_KEY | CONTROL_KEY
        })
    );
    // A bare function key does count.
    assert_eq!(
        KeyCombo::from_event(VK_F5, false, false, false, false),
        Some(KeyCombo {
            key_code: VK_F5,
            modifiers: 0
        })
    );
}

#[test]
fn display_order_is_ctrl_opt_shift_cmd_then_key() {
    let combo = KeyCombo {
        key_code: VK_ANSI_D,
        modifiers: CMD_KEY | OPTION_KEY | CONTROL_KEY | SHIFT_KEY,
    };
    assert_eq!(combo.display("Space"), "⌃ ⌥ ⇧ ⌘ D");
    let space = KeyCombo {
        key_code: VK_SPACE,
        modifiers: CMD_KEY | OPTION_KEY | CONTROL_KEY,
    };
    assert_eq!(space.display("Espaço"), "⌃ ⌥ ⌘ Espaço");
    let bare = KeyCombo {
        key_code: VK_F5,
        modifiers: 0,
    };
    assert_eq!(bare.display("Space"), "F5");
    assert_eq!(key_name(VK_ESCAPE, "Space"), "⎋");
    assert_eq!(key_name(999, "Space"), "Key 999");
}

#[test]
fn registry_groups_defaults_and_load() {
    assert_eq!(ShortcutAction::ALL.len(), 11);
    assert_eq!(ShortcutAction::ToggleIsland.group(), ShortcutGroup::Shelf);
    assert_eq!(
        ShortcutAction::GatherBaskets.group(),
        ShortcutGroup::MultiBasket
    );
    assert_eq!(
        ShortcutAction::ClearClipboard.group(),
        ShortcutGroup::Clipboard
    );
    assert_eq!(
        ShortcutAction::ToggleIsland.storage_key(),
        "settings.shortcut.toggleIsland"
    );
    // Three defaults, all ⌃⌥⌘.
    let triple = CMD_KEY | OPTION_KEY | CONTROL_KEY;
    assert_eq!(
        ShortcutAction::ToggleIsland
            .default_combo()
            .unwrap()
            .modifiers,
        triple
    );
    assert_eq!(
        ShortcutAction::OpenClipboard
            .default_combo()
            .unwrap()
            .key_code,
        VK_SPACE
    );
    assert_eq!(ShortcutAction::NewNote.default_combo(), None);

    // load: missing → default, stored → parsed (invalid drops), "none" drops.
    let combos = load(|key| match key {
        "settings.shortcut.newBasket" => Some("50:256".to_string()), // ⌘`
        "settings.shortcut.newNote" => Some("garbage".to_string()),
        "settings.shortcut.pauseClipboard" => Some(NONE_SENTINEL.to_string()),
        _ => None,
    });
    let get = |a: ShortcutAction| combos.iter().find(|(x, _)| *x == a).map(|(_, c)| *c);
    assert_eq!(
        get(ShortcutAction::ToggleIsland),
        ShortcutAction::ToggleIsland.default_combo()
    );
    assert_eq!(
        get(ShortcutAction::NewBasket),
        Some(KeyCombo {
            key_code: 50,
            modifiers: CMD_KEY
        })
    );
    assert_eq!(get(ShortcutAction::NewNote), None); // invalid stored → dropped
    assert_eq!(get(ShortcutAction::PauseClipboard), None); // "none" stays off
}
