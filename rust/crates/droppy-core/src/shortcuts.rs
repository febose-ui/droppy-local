//! `ShortcutCenter` pure core — `KeyCombo` parse/display/load, the Carbon
//! key tables, and the `ShortcutAction`/`ShortcutGroup` registry. Carbon
//! hotkey registration and `NSEvent` flags stay platform-side.

// Carbon modifier bits (HIToolbox Events.h).
pub const CMD_KEY: i32 = 256;
pub const SHIFT_KEY: i32 = 512;
pub const OPTION_KEY: i32 = 2048;
pub const CONTROL_KEY: i32 = 4096;

// kVK codes used by the tables/defaults.
pub const VK_RETURN: i32 = 36;
pub const VK_TAB: i32 = 48;
pub const VK_SPACE: i32 = 49;
pub const VK_DELETE: i32 = 51;
pub const VK_ESCAPE: i32 = 53;
pub const VK_LEFT: i32 = 123;
pub const VK_RIGHT: i32 = 124;
pub const VK_DOWN: i32 = 125;
pub const VK_UP: i32 = 126;
pub const VK_F1: i32 = 122;
pub const VK_F2: i32 = 120;
pub const VK_F3: i32 = 99;
pub const VK_F4: i32 = 118;
pub const VK_F5: i32 = 96;
pub const VK_F6: i32 = 97;
pub const VK_F7: i32 = 98;
pub const VK_F8: i32 = 100;
pub const VK_F9: i32 = 101;
pub const VK_F10: i32 = 109;
pub const VK_F11: i32 = 103;
pub const VK_F12: i32 = 111;
pub const VK_ANSI_A: i32 = 0;
pub const VK_ANSI_S: i32 = 1;
pub const VK_ANSI_D: i32 = 2;
pub const VK_ANSI_P: i32 = 35;

fn function_key(code: i32) -> Option<&'static str> {
    Some(match code {
        VK_F1 => "F1",
        VK_F2 => "F2",
        VK_F3 => "F3",
        VK_F4 => "F4",
        VK_F5 => "F5",
        VK_F6 => "F6",
        VK_F7 => "F7",
        VK_F8 => "F8",
        VK_F9 => "F9",
        VK_F10 => "F10",
        VK_F11 => "F11",
        VK_F12 => "F12",
        _ => return None,
    })
}

fn named_key(code: i32) -> Option<&'static str> {
    Some(match code {
        VK_RETURN => "↩",
        VK_TAB => "⇥",
        VK_DELETE => "⌫",
        VK_ESCAPE => "⎋",
        VK_LEFT => "←",
        VK_RIGHT => "→",
        VK_UP => "↑",
        VK_DOWN => "↓",
        _ => return None,
    })
}

fn letter_key(code: i32) -> Option<&'static str> {
    Some(match code {
        0 => "A",
        11 => "B",
        8 => "C",
        2 => "D",
        14 => "E",
        3 => "F",
        5 => "G",
        4 => "H",
        34 => "I",
        38 => "J",
        40 => "K",
        37 => "L",
        46 => "M",
        45 => "N",
        31 => "O",
        35 => "P",
        12 => "Q",
        15 => "R",
        1 => "S",
        17 => "T",
        32 => "U",
        9 => "V",
        13 => "W",
        7 => "X",
        16 => "Y",
        6 => "Z",
        29 => "0",
        18 => "1",
        19 => "2",
        20 => "3",
        21 => "4",
        23 => "5",
        22 => "6",
        26 => "7",
        28 => "8",
        25 => "9",
        27 => "-",
        24 => "=",
        43 => ",",
        47 => ".",
        44 => "/",
        41 => ";",
        39 => "'",
        33 => "[",
        30 => "]",
        42 => "\\",
        50 => "`",
        _ => return None,
    })
}

/// `keyName` — "Space" localizes (it's the one name that lands inside
/// sentences); everything else is a locale-free glyph.
pub fn key_name(code: i32, space: &str) -> String {
    if code == VK_SPACE {
        return space.to_string();
    }
    function_key(code)
        .or_else(|| named_key(code))
        .or_else(|| letter_key(code))
        .map(str::to_string)
        .unwrap_or_else(|| format!("Key {code}"))
}

/// A key plus Carbon modifiers, stored as `"keyCode:modifiers"`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KeyCombo {
    pub key_code: i32,
    pub modifiers: i32,
}

impl KeyCombo {
    /// `init?(stored:)` — exactly two integer parts, keyCode 0…127,
    /// modifiers fitting a UInt32.
    pub fn from_stored(stored: &str) -> Option<Self> {
        let mut parts = stored.split(':');
        let key_code: i32 = parts.next()?.parse().ok()?;
        let modifiers: i64 = parts.next()?.parse().ok()?;
        if parts.next().is_some() || !(0..=127).contains(&key_code) {
            return None;
        }
        if !(0..=u32::MAX as i64).contains(&modifiers) {
            return None;
        }
        Some(Self {
            key_code,
            modifiers: modifiers as i32,
        })
    }

    /// `init?(event:)` — a bare letter/number is not a shortcut: needs a
    /// real modifier, or be a function key.
    pub fn from_event(
        key_code: i32,
        command: bool,
        shift: bool,
        option: bool,
        control: bool,
    ) -> Option<Self> {
        let mut modifiers = 0;
        if command {
            modifiers |= CMD_KEY;
        }
        if shift {
            modifiers |= SHIFT_KEY;
        }
        if option {
            modifiers |= OPTION_KEY;
        }
        if control {
            modifiers |= CONTROL_KEY;
        }
        if modifiers & (CMD_KEY | OPTION_KEY | CONTROL_KEY) == 0 && function_key(key_code).is_none()
        {
            return None;
        }
        Some(Self {
            key_code,
            modifiers,
        })
    }

    pub fn stored(&self) -> String {
        format!("{}:{}", self.key_code, self.modifiers)
    }

    /// `display` — "⌃ ⌥ ⇧ ⌘ D" in that fixed order.
    pub fn display(&self, space_name: &str) -> String {
        let mut parts: Vec<String> = Vec::new();
        if self.modifiers & CONTROL_KEY != 0 {
            parts.push("⌃".into());
        }
        if self.modifiers & OPTION_KEY != 0 {
            parts.push("⌥".into());
        }
        if self.modifiers & SHIFT_KEY != 0 {
            parts.push("⇧".into());
        }
        if self.modifiers & CMD_KEY != 0 {
            parts.push("⌘".into());
        }
        parts.push(key_name(self.key_code, space_name));
        parts.join(" ")
    }
}

// MARK: - Registry

/// `ShortcutGroup` — the Settings window's "Set up" buttons.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShortcutGroup {
    Shelf,
    Basket,
    MultiBasket,
    Clipboard,
}

/// `ShortcutAction` — every global shortcut the app offers.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ShortcutAction {
    ToggleIsland,
    ShelfNowPlaying,
    FloatingPlayer,
    CallBasket,
    CloseBaskets,
    NewBasket,
    GatherBaskets,
    OpenClipboard,
    PauseClipboard,
    ClearClipboard,
    NewNote,
}

impl ShortcutAction {
    /// `CaseIterable` order.
    pub const ALL: [Self; 11] = [
        Self::ToggleIsland,
        Self::ShelfNowPlaying,
        Self::FloatingPlayer,
        Self::CallBasket,
        Self::CloseBaskets,
        Self::NewBasket,
        Self::GatherBaskets,
        Self::OpenClipboard,
        Self::PauseClipboard,
        Self::ClearClipboard,
        Self::NewNote,
    ];

    pub fn raw_value(self) -> &'static str {
        match self {
            Self::ToggleIsland => "toggleIsland",
            Self::ShelfNowPlaying => "shelfNowPlaying",
            Self::FloatingPlayer => "floatingPlayer",
            Self::CallBasket => "callBasket",
            Self::CloseBaskets => "closeBaskets",
            Self::NewBasket => "newBasket",
            Self::GatherBaskets => "gatherBaskets",
            Self::OpenClipboard => "openClipboard",
            Self::PauseClipboard => "pauseClipboard",
            Self::ClearClipboard => "clearClipboard",
            Self::NewNote => "newNote",
        }
    }

    pub fn group(self) -> ShortcutGroup {
        match self {
            Self::ToggleIsland | Self::ShelfNowPlaying | Self::FloatingPlayer | Self::NewNote => {
                ShortcutGroup::Shelf
            }
            Self::CallBasket | Self::CloseBaskets => ShortcutGroup::Basket,
            Self::NewBasket | Self::GatherBaskets => ShortcutGroup::MultiBasket,
            Self::OpenClipboard | Self::PauseClipboard | Self::ClearClipboard => {
                ShortcutGroup::Clipboard
            }
        }
    }

    /// `defaultCombo` — only three ship a default.
    pub fn default_combo(self) -> Option<KeyCombo> {
        let mods = CMD_KEY | OPTION_KEY | CONTROL_KEY;
        match self {
            Self::ToggleIsland => Some(KeyCombo {
                key_code: VK_ANSI_D,
                modifiers: mods,
            }),
            Self::FloatingPlayer => Some(KeyCombo {
                key_code: VK_ANSI_P,
                modifiers: mods,
            }),
            Self::OpenClipboard => Some(KeyCombo {
                key_code: VK_SPACE,
                modifiers: mods,
            }),
            _ => None,
        }
    }

    pub fn storage_key(self) -> String {
        format!("settings.shortcut.{}", self.raw_value())
    }
}

/// `ShortcutCenter.none` — clearing keeps "none" so a default doesn't return.
pub const NONE_SENTINEL: &str = "none";

/// `ShortcutCenter.load` — a stored string parses to its combo (invalid
/// parses drop the action), a missing key falls back to `defaultCombo`.
pub fn load(read: impl Fn(&str) -> Option<String>) -> Vec<(ShortcutAction, KeyCombo)> {
    let mut out = Vec::new();
    for action in ShortcutAction::ALL {
        match read(&action.storage_key()) {
            None => {
                if let Some(combo) = action.default_combo() {
                    out.push((action, combo));
                }
            }
            Some(stored) => {
                if let Some(combo) = KeyCombo::from_stored(&stored) {
                    out.push((action, combo));
                }
            }
        }
    }
    out
}
